import { DurableObject } from "cloudflare:workers";

/** Something that may put pages in an inbox: "Claude", or "Grok". */
export type Sender = { id: string; name: string };
/** One sender's way in. */
export type Pass = { inbox: string; sender: string };
/** What the bytes of a page are: one web page or React component, a zip, or JSON of `{path: base64}`. */
export type Kind = "page" | "zip" | "files";
export type Saved = { id: string; title: string; saved: number };

/** An answer, or why not in words for the person or the agent. Errors lose their class between Workers and objects, so these aren't thrown there. */
export type Answer<T> = { value: T } | { refused: string; later?: boolean };
/** `later` means that trying again can work, once the phone has been here. */
class Refusal extends Error { constructor(words: string, readonly later = false) { super(words); } }
function answer<T>(work: () => T): Answer<T> {
  try { return { value: work() }; } catch (error) {
    if (error instanceof Refusal) return { refused: error.message, later: error.later };
    throw error;
  }
}

export const limits = { page: 15_000_000, waiting: 60_000_000, pages: 100, names: 200, senders: 30, days: 30 };
const part = 1_500_000, day = 86_400_000;

export const secret = (bytes = 24) => btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(bytes)))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
export const hash = async (text: string) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)))].map((byte) => byte.toString(16).padStart(2, "0")).join("");

/**
 * Where one phone's pages wait. It's named after a hash of the key that phone made up, so there are no accounts, and nobody
 * can ask for an inbox they don't have the key to. A page's contents are deleted once the phone has them.
 */
export class Inbox extends DurableObject<Env> {
  private sql = this.ctx.storage.sql;

  /** False until the first agent is let in. Asking about an inbox that doesn't exist mustn't make one, or anybody could fill the place with them. */
  private isThere = this.sql.exec("SELECT 1 FROM sqlite_master WHERE name = 'senders'").toArray().length > 0;

  private make() {
    if (this.isThere) return;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS senders (id TEXT PRIMARY KEY, name TEXT NOT NULL, token TEXT, joined INTEGER NOT NULL, used INTEGER);
      CREATE TABLE IF NOT EXISTS pages (sender TEXT NOT NULL, id TEXT NOT NULL, title TEXT NOT NULL, kind TEXT NOT NULL, seq INTEGER NOT NULL, size INTEGER NOT NULL, saved INTEGER NOT NULL, waiting INTEGER NOT NULL, PRIMARY KEY (sender, id));
      CREATE TABLE IF NOT EXISTS parts (sender TEXT NOT NULL, id TEXT NOT NULL, n INTEGER NOT NULL, bytes BLOB NOT NULL, PRIMARY KEY (sender, id, n));
      CREATE TABLE IF NOT EXISTS tickets (id TEXT PRIMARY KEY, sender TEXT NOT NULL, page TEXT NOT NULL, title TEXT NOT NULL, until INTEGER NOT NULL);`);
    this.isThere = true;
  }

  // MARK: The phone

  look() {
    if (!this.isThere) return { senders: [], pages: [] };
    const senders = this.sql.exec<{ id: string; name: string; used: number | null }>("SELECT id, name, used FROM senders ORDER BY joined").toArray();
    const pages = this.sql.exec<{ sender: string; id: string; title: string; kind: Kind; seq: number; size: number }>("SELECT sender, id, title, kind, seq, size FROM pages WHERE waiting = 1 ORDER BY saved").toArray();
    return { senders, pages };
  }

  /** With what it is now, because a newer one may have come since the phone looked. */
  read(sender: string, id: string): { seq: number; kind: Kind; bytes: Uint8Array } | null {
    const page = this.isThere && this.sql.exec<{ seq: number; kind: Kind }>("SELECT seq, kind FROM pages WHERE sender = ? AND id = ? AND waiting = 1", sender, id).toArray()[0];
    if (!page) return null;
    const parts = this.sql.exec<{ bytes: ArrayBuffer }>("SELECT bytes FROM parts WHERE sender = ? AND id = ? ORDER BY n", sender, id).toArray().map((row) => new Uint8Array(row.bytes));
    const whole = new Uint8Array(parts.reduce((sum, bytes) => sum + bytes.length, 0));
    parts.reduce((at, bytes) => (whole.set(bytes, at), at + bytes.length), 0);
    return { ...page, bytes: whole };
  }

  /** The phone has it. A newer one that arrived meanwhile stays. */
  done(sender: string, id: string, seq: number) {
    if (!this.isThere) return;
    const has = this.sql.exec("UPDATE pages SET waiting = 0 WHERE sender = ? AND id = ? AND seq = ?", sender, id, seq);
    if (has.rowsWritten) this.sql.exec("DELETE FROM parts WHERE sender = ? AND id = ?", sender, id);
  }

  leave(sender: string) {
    if (!this.isThere) return;
    for (const [table, column] of [["senders", "id"], ["pages", "sender"], ["parts", "sender"], ["tickets", "sender"]]) this.sql.exec(`DELETE FROM ${table} WHERE ${column} = ?`, sender);
  }

  // MARK: Agents

  /** Lets an agent in, and returns the token it can use if it can't sign in on a page. */
  async join(sender: Sender, withToken: boolean): Promise<Answer<string | null>> {
    this.make();
    const count = this.sql.exec<{ n: number }>("SELECT COUNT(*) AS n FROM senders").one().n;
    if (count >= limits.senders) return { refused: "That's as many agents as wheel.ai takes. Remove one on your phone first." };
    const token = withToken ? secret() : null, mark = token && (await hash(token));
    this.sql.exec("INSERT INTO senders (id, name, token, joined) VALUES (?, ?, ?, ?)", sender.id, sender.name, mark, Date.now());
    return { value: token };
  }

  async knows(sender: string, token: string): Promise<boolean> {
    if (!this.isThere) return false;
    const mark = await hash(token);
    return this.sql.exec("SELECT 1 FROM senders WHERE id = ? AND token = ?", sender, mark).toArray().length > 0;
  }

  save(sender: string, page: { id?: string; title: string; kind: Kind }, bytes: Uint8Array): Answer<string> { return answer(() => this.put(sender, page, bytes)); }

  private put(sender: string, page: { id?: string; title: string; kind: Kind }, bytes: Uint8Array): string {
    this.check(sender);
    if (!bytes.length) throw new Refusal("The page is empty.");
    if (bytes.length > limits.page) throw new Refusal("The page is larger than 15 MB. Make its pictures smaller, or leave some out.");
    const id = page.id ?? secret(6), title = page.title.replace(/\s+/g, " ").trim().slice(0, 100), now = Date.now();
    const others = this.sql.exec<{ size: number; mine: number }>("SELECT COALESCE(SUM(size), 0) AS size, COALESCE(SUM(sender = ?1), 0) AS mine FROM pages WHERE waiting = 1 AND NOT (sender = ?1 AND id = ?2)", sender, id).one();
    if (others.size + bytes.length > limits.waiting || others.mine >= limits.pages) throw new Refusal("There's no room for more pages until wheel.ai is opened on the phone.", true);
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM parts WHERE sender = ? AND id = ?", sender, id);
      for (let n = 0; n * part < bytes.length; n++) this.sql.exec("INSERT INTO parts VALUES (?, ?, ?, ?)", sender, id, n, bytes.slice(n * part, (n + 1) * part));
      this.sql.exec(`INSERT INTO pages VALUES (?1, ?2, ?3, ?4, ?6, ?5, ?6, 1)
        ON CONFLICT DO UPDATE SET title = ?3, kind = ?4, seq = MAX(seq + 1, ?6), size = ?5, saved = ?6, waiting = 1`, sender, id, title, page.kind, bytes.length, now);
      this.sql.exec("UPDATE senders SET used = ? WHERE id = ?", now, sender);
      this.sql.exec("DELETE FROM pages WHERE sender = ?1 AND waiting = 0 AND id NOT IN (SELECT id FROM pages WHERE sender = ?1 ORDER BY saved DESC LIMIT ?2)", sender, limits.names);
    });
    this.wake();
    return id;
  }

  /** What an agent has put here, newest first, so it can find the one it means to update. */
  list(sender: string): Answer<Saved[]> {
    return answer(() => {
      this.check(sender);
      return this.sql.exec<Saved>("SELECT id, title, saved FROM pages WHERE sender = ? ORDER BY saved DESC LIMIT 50", sender).toArray();
    });
  }

  /** A way to send one page's file from a shell, good once and for a quarter of an hour. */
  ticket(sender: string, page: { id?: string; title: string }): Answer<{ ticket: string; page: string }> {
    return answer(() => {
      this.check(sender);
      const ticket = secret(18), id = page.id ?? secret(6);
      this.sql.exec("DELETE FROM tickets WHERE until < ?", Date.now());
      this.sql.exec("INSERT INTO tickets VALUES (?, ?, ?, ?, ?)", ticket, sender, id, page.title, Date.now() + 900_000);
      return { ticket, page: id };
    });
  }

  redeem(ticket: string, bytes: Uint8Array): Answer<string> {
    return answer(() => {
      const found = this.isThere && this.sql.exec<{ sender: string; page: string; title: string }>("SELECT sender, page, title FROM tickets WHERE id = ? AND until > ?", ticket, Date.now()).toArray()[0];
      if (!found) throw new Refusal("This upload address has run out. Ask for another with upload_page.");
      const isZip = bytes[0] === 0x50 && bytes[1] === 0x4b && bytes[2] === 3 && bytes[3] === 4;
      this.put(found.sender, { id: found.page, title: found.title, kind: isZip ? "zip" : "page" }, bytes);
      // Only now, so a file that was refused can be tried again.
      this.sql.exec("DELETE FROM tickets WHERE id = ?", ticket);
      return found.page;
    });
  }

  private check(sender: string) {
    if (!this.isThere || !this.sql.exec("SELECT 1 FROM senders WHERE id = ?", sender).toArray().length) throw new Refusal("The person has removed this agent in wheel.ai. Don't try again unless they ask you to connect it.");
  }

  // MARK: Clearing out

  private wake() { this.ctx.waitUntil((async () => { if ((await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now() + day); })()); }

  /** Pages nobody came for go after a month. */
  override async alarm() {
    const old = Date.now() - limits.days * day;
    this.sql.exec("DELETE FROM parts WHERE EXISTS (SELECT 1 FROM pages WHERE pages.sender = parts.sender AND pages.id = parts.id AND saved < ?)", old);
    this.sql.exec("UPDATE pages SET waiting = 0 WHERE saved < ?", old);
    if (this.sql.exec("SELECT 1 FROM pages WHERE waiting = 1").toArray().length) await this.ctx.storage.setAlarm(Date.now() + day);
  }
}

/** What a code stands for while it's on the phone's screen. Each code is an object of its own, so wrong guesses touch nothing. */
export class Code extends DurableObject<Env> {
  static minutes = 15;

  async put(sender: Sender, inbox: string) {
    await this.ctx.storage.put("code", { sender, inbox, until: Date.now() + Code.minutes * 60_000 });
    await this.ctx.storage.setAlarm(Date.now() + Code.minutes * 60_000);
  }

  async peek(): Promise<{ sender: Sender; inbox: string } | null> {
    const code = await this.ctx.storage.get<{ sender: Sender; inbox: string; until: number }>("code");
    return code && code.until > Date.now() ? code : null;
  }

  /** Works once. */
  async take() {
    const code = await this.peek();
    await this.ctx.storage.deleteAll();
    return code;
  }

  override async alarm() { await this.ctx.storage.deleteAll(); }
}
