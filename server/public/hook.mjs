// Sends the pages your agent makes to wheel.ai on your iPhone.
//
//   node ~/.wheel-ai/hook.mjs connect CODE [--artifacts-only]
//   node ~/.wheel-ai/hook.mjs disconnect
//
// Claude Code, Codex and Grok Build run it after they use a tool. An artifact goes as soon as it's published. A web page the
// agent wrote as a file goes at the end of its turn, if it's a whole page that works by itself. Nothing else is read or sent.

import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { appendFileSync, chmodSync, copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, renameSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, extname, isAbsolute, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const me = fileURLToPath(import.meta.url), home = dirname(me), config = join(home, "agents.json"), outbox = join(home, "outbox"), lock = join(home, "sending"), tried = join(home, "tried");
// What the published artifacts are made of, the files each session wrote, the ones that were an artifact's, and what each page was when it was last sent.
const kept = join(home, "pages"), touched = join(home, "touched"), sources = join(home, "sources"), sent = join(home, "sent");
const most = 11_000_000;

const hash = (data) => createHash("sha256").update(data).digest("hex");
const key = (text) => hash(text).slice(0, 24);
const age = (file) => { try { return Date.now() - statSync(file).mtimeMs; } catch { return Infinity; } };
const minute = 60_000, day = 1440 * minute;
const load = (file, other) => { try { return JSON.parse(readFileSync(file, "utf8")); } catch { return other; } };
const store = (file, value) => { mkdirSync(dirname(file), { recursive: true, mode: 0o700 }); writeFileSync(`${file}.${process.pid}`, JSON.stringify(value), { mode: 0o600 }); renameSync(`${file}.${process.pid}`, file); };

// ---- The agents this can work with

const publishing = "mcp__.*[Aa]rtifacts?__(publish_files|publish_version|edit_version)";
const agents = {
  claude: { name: "Claude Code", file: () => join(process.env.CLAUDE_CONFIG_DIR ?? join(homedir(), ".claude"), "settings.json"), tools: `^(Artifact|Write|Edit|MultiEdit|${publishing})$` },
  codex: { name: "Codex", file: () => join(process.env.CODEX_HOME ?? join(homedir(), ".codex"), "hooks.json"), tools: `^(apply_patch|${publishing})$`, after: "Codex asks before it runs a new hook. Open Codex, type /hooks and allow both of wheel.ai's." },
  // It hasn't said what its tools are called, so this looks at all of them.
  grok: { name: "Grok Build", file: () => join(homedir(), ".grok", "hooks", "wheel-ai.json") },
};
const which = (name) => /grok/i.test(name) ? "grok" : /codex/i.test(name) ? "codex" : /claude/i.test(name) ? "claude" : null;

// ---- Putting the hook in and taking it out

const isOurs = (hook) => typeof hook?.command === "string" && hook.command.includes(me);

/** Changes only this script's own entries, and leaves a copy of how the file was. */
function change(agent, add) {
  const { file, tools } = agents[agent], path = file(), there = existsSync(path);
  if (!there && !add) return;
  const real = there ? realpathSync(path) : path, text = there ? readFileSync(real, "utf8") : "{}";
  let settings;
  try { settings = JSON.parse(text); } catch { throw new Error(`${path} isn't valid JSON, so ${add ? "the hook wasn't added. Fix the file and get a new code." : "the hook is still in it. Fix the file and try again."}`); }
  settings.hooks ??= {};
  let found = false;
  for (const event of ["PostToolUse", "Stop"]) {
    // Somebody may have put a hook of their own beside this one.
    const others = (settings.hooks[event] ?? []).flatMap((group) => {
      if (!group.hooks?.some(isOurs)) return [group];
      found = true;
      const hooks = group.hooks.filter((hook) => !isOurs(hook));
      return hooks.length ? [{ ...group, hooks }] : [];
    });
    const group = { ...(event === "PostToolUse" && tools ? { matcher: tools } : {}), hooks: [{ type: "command", command: `node "${me}" ${agent}`, timeout: 10 }] };
    if (add) others.push(group);
    if (others.length) settings.hooks[event] = others; else delete settings.hooks[event];
  }
  if (!add && !found) return;
  if (!Object.keys(settings.hooks).length) delete settings.hooks;
  if (there) copyFileSync(real, `${real}.before-wheel-ai`); else mkdirSync(dirname(real), { recursive: true });
  const indent = text.match(/^\{\r?\n([ \t]+)/)?.[1] ?? "  ";
  writeFileSync(`${real}.${process.pid}`, JSON.stringify(settings, null, indent) + "\n", { mode: there ? statSync(real).mode : 0o600 });
  renameSync(`${real}.${process.pid}`, real);
}

async function connect([code, ...options]) {
  if (!code) throw new Error("Add the code from wheel.ai on your iPhone: Agent, Pages from Your Agents.");
  const server = process.env.WHEEL_SERVER ?? "https://wheel-ai.tobygodat.workers.dev";
  const answer = await fetch(`${server}/connect`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ code }) });
  const body = await answer.json();
  if (!answer.ok) throw new Error(body.error);
  const agent = which(body.name);
  if (!agent) throw new Error(`This works with Claude Code, Codex and Grok Build. ${body.name} isn't one of them.`);
  change(agent, true);
  store(config, { ...load(config, {}), [agent]: { server, token: body.token, artifactsOnly: options.includes("--artifacts-only") } });
  chmodSync(config, 0o600);
  console.log(`Connected. Pages ${agents[agent].name} makes on this computer now go to wheel.ai on your iPhone.`);
  console.log("It starts with the next session. To stop, remove it in wheel.ai, or run: node ~/.wheel-ai/hook.mjs disconnect");
  if (agents[agent].after) console.log(agents[agent].after);
}

function disconnect() {
  for (const agent of Object.keys(agents)) change(agent, false);
  for (const path of [config, outbox, lock, tried, kept, touched, sources, sent]) rmSync(path, { recursive: true, force: true });
  console.log("Disconnected. Remove it in wheel.ai on your iPhone as well.");
}

// ---- What the agent just did

const first = (...values) => values.find((value) => value !== undefined);
const isPage = (path) => /\.html?$/i.test(path);

/** An artifact somebody published, as the files that changed. Nil if it isn't one, or it didn't work. */
function artifact(tool, input, response) {
  const answer = JSON.stringify(response ?? ""), files = {}, gone = input.remove ?? [];
  if (response?.isError || response?.is_error || typeof response === "string" && /^(<tool_use_)?error/i.test(response)) return null;
  // The same artifact, whether it's called by its id or by its link.
  const id = first(response?.artifact_id, answer.match(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{22}/)?.[0], input.slug);
  if (!id) return null;
  const read = (path, root = "") => readFileSync(isAbsolute(path) ? path : resolve(root, path));
  if (tool === "Artifact") {
    if (input.action && input.action !== "publish" || !input.file_path || !isPage(input.file_path)) return null;
    const root = input.root ?? dirname(input.file_path);
    files["index.html"] = read(input.file_path);
    const more = Array.isArray(input.files) ? input.files.map((one) => typeof one === "string" ? [one, one] : [one.as ?? one.path, one.path ?? one.from]) : Object.entries(input.files ?? {}).map(([as, one]) => [as, typeof one === "string" ? one : one?.from ?? one?.path]);
    for (const [as, path] of more) if (as && path) files[isAbsolute(as) ? relative(root, as) : as] = read(path, root);
  } else if (tool.endsWith("publish_files")) {
    for (const { as, path } of input.files ?? []) if (as && path) files[as] = read(path);
  } else if (tool.endsWith("publish_version")) {
    files["index.html"] = Buffer.from(input.content ?? "");
  } else return { id, edits: input.edits ?? [], path: input.path ?? "index.html", title: input.title };
  return { id, files, gone, fresh: input.mode === "replace", title: first(response?.title, input.title), path: input.file_path };
}

/** Publishing again can send only what changed, so the rest comes from what was sent before. */
function whole(agent, made) {
  const file = join(kept, `${hash(`${agent} ${made.id}`)}.json`), before = load(file, null), now = made.fresh ? {} : { ...before?.files };
  if (made.edits) {
    if (!now[made.path]) return null;
    let text = Buffer.from(now[made.path], "base64").toString();
    for (const { old_text, new_text } of made.edits) { if (!text.includes(old_text)) return null; text = text.replace(old_text, () => new_text); }
    now[made.path] = Buffer.from(text).toString("base64");
  }
  for (const path of made.gone ?? []) delete now[path];
  for (const [path, data] of Object.entries(made.files ?? {})) now[path.replace(/^\.?\//, "")] = data.toString("base64");
  if (!now["index.html"]) return null;
  const page = { title: made.title ?? before?.title, files: now };
  store(file, page);
  return page;
}

/** The web pages among the files a tool wrote, wherever it says so. */
function written(input, cwd) {
  const paths = [input.file_path, input.path, input.filePath, input.target_file];
  for (const text of [input.command, input.patch, input.input]) if (typeof text === "string") for (const [, path] of text.matchAll(/^\*\*\* (?:Add File|Update File|Move to): (.+)$/gm)) paths.push(path.trim());
  return paths.filter((path) => typeof path === "string" && isPage(path)).map((path) => resolve(cwd, path));
}

/** True for a page that's finished and needs nothing beside it. A website's own files, templates and test pages aren't. */
function standsAlone(path, html) {
  if (/[\\/](node_modules|dist|build|out|coverage|vendor|public|templates?|fixtures?|tests?|__tests__)[\\/]/i.test(path)) return false;
  if (!/<html[\s>]|<!doctype html/i.test(html) || !/<\/html>|<\/body>/i.test(html) || /<%|\{%/.test(html)) return false;
  const tags = html.match(/<(script|link|img|source|video|audio|iframe)\b[^>]*>/gi) ?? [];
  const isNear = (address) => address && !/^(https?:|\/\/|data:|blob:|#|about:)/i.test(address);
  if (tags.some((tag) => isNear(tag.match(/\s(?:src|href)\s*=\s*["']?([^"'\s>]+)/i)?.[1]))) return false;
  return !/\b(?:import|from)\s*\(?\s*["']\.{0,2}\//.test(html);
}

const titled = (html, path) => html.match(/<title[^>]*>([^<]+)<\/title>/i)?.[1].trim() || basename(path, extname(path));

// ---- Sending

const letters = () => existsSync(outbox) ? readdirSync(outbox).filter((name) => name.endsWith(".json")) : [];
const letter = (agent, id) => join(outbox, `${agent}-${key(id)}.json`);

/** `mark` says what a file was like, so the same thing isn't sent twice. */
function post(agent, id, title, files, mark) {
  const body = JSON.stringify({ files });
  if (body.length > most * 4 / 3) return;
  store(letter(agent, id), { agent, page: key(id), title: title || "Untitled", body, mark });
}

/** Runs by itself afterwards, so the agent never waits for the network. */
function leave() {
  if (letters().length) spawn(process.execPath, [me, "send"], { detached: true, stdio: "ignore" }).unref();
}

/** One at a time, or an older version of a page could arrive after a newer one. One that was cut off doesn't hold up the rest for long. */
function begin() {
  if (age(lock) > 10 * minute) rmSync(lock, { force: true });
  try { writeFileSync(lock, String(process.pid), { flag: "wx", mode: 0o600 }); return true; } catch { return false; }
}
const end = () => { try { if (readFileSync(lock, "utf8") === String(process.pid)) rmSync(lock); } catch {} };

/** What couldn't be sent stays, and goes with the next one. */
async function send() {
  const done = new Set(), stamp = (file) => { try { const { ino, mtimeMs } = statSync(file); return `${file} ${ino} ${mtimeMs}`; } catch { return null; } };
  // Oldest first. A page that changed while it was on its way counts as another one.
  const next = () => letters().map((name) => join(outbox, name)).filter((file) => { const now = stamp(file); return now && !done.has(now); }).sort((a, b) => age(b) - age(a))[0];
  // Looks once more after letting go, because whoever came meanwhile left it to this one.
  while (next() && begin()) {
    try { for (let file; file = next();) { const now = stamp(file); done.add(now); if (await deliver(file)) { if (stamp(file) === now) rmSync(file, { force: true }); } } } finally { end(); }
  }
  if (letters().length) store(tried, 1); else rmSync(tried, { force: true });
  for (const [folder, days] of [[outbox, 30], [kept, 60], [touched, 60], [sources, 60], [sent, 60]]) if (existsSync(folder)) for (const name of readdirSync(folder)) if (age(join(folder, name)) > days * day) rmSync(join(folder, name), { force: true });
}

/** True once there's nothing left to do about it, whether it arrived or never will. */
async function deliver(file) {
  const { agent, page, title, body, mark } = load(file, {}), to = load(config, {})[agent];
  if (!to) return true;
  try { utimesSync(lock, new Date(), new Date()); } catch {}
  let answer;
  const time = minute + Math.round(body.length / 50);
  try {
    answer = await fetch(`${to.server}/pages/${page}?title=${encodeURIComponent(title)}`, { method: "POST", headers: { Authorization: `Bearer ${to.token}`, "Content-Type": "application/json" }, body, signal: AbortSignal.timeout(time) });
  } catch { return false; }
  if (answer.ok && mark) store(join(sent, page), mark);
  if (answer.status === 401) {
    // Removed on the phone. The hook stays, but has nothing left to do, unless it was connected again just now.
    const all = load(config, {});
    if (all[agent]?.token !== to.token) return false;
    delete all[agent];
    store(config, all);
  }
  // The phone's inbox being full isn't for good, and neither is a server that's down.
  return answer.ok || [400, 401, 413, 422].includes(answer.status);
}

// ---- Being the hook

function hook(agent) {
  const settings = load(config, {})[agent];
  if (!settings) return;
  const said = JSON.parse(readFileSync(0, "utf8"));
  // Grok Build also runs Claude Code's hooks. It has its own, and those pages aren't Claude's.
  if (agent !== "grok" && (process.env.GROK_HOOK_EVENT || said.hookEventName)) return;
  const event = String(first(said.hook_event_name, said.hookEventName, "")).toLowerCase().replaceAll("_", "");
  const session = join(touched, `${agent}-${key(String(first(said.session_id, said.sessionId, "")))}`), cwd = said.cwd ?? process.cwd();

  if (event === "posttooluse") {
    const tool = String(first(said.tool_name, said.toolName, "")), input = first(said.tool_input, said.toolInput, {}) ?? {};
    if (tool === "Artifact" || new RegExp(`^${publishing}$`).test(tool)) {
      const made = artifact(tool, input, first(said.tool_response, said.toolResponse)), page = made && whole(agent, made);
      if (!page) return;
      post(agent, made.id, page.title || titled(Buffer.from(page.files["index.html"], "base64").toString(), ""), page.files);
      // The file it was published from isn't another page.
      for (const path of [made.path, ...(input.files ?? []).map?.((one) => one?.path) ?? []]) if (typeof path === "string" && isPage(path)) store(join(sources, key(resolve(cwd, path))), 1);
      leave();
    } else if (!settings.artifactsOnly) {
      const paths = written(input, cwd);
      if (paths.length) { mkdirSync(touched, { recursive: true, mode: 0o700 }); appendFileSync(session, paths.join("\n") + "\n", { mode: 0o600 }); }
    }
  } else if (event === "stop") {
    const paths = existsSync(session) ? new Set(readFileSync(session, "utf8").split("\n").filter(Boolean)) : [];
    rmSync(session, { force: true });
    let isNew = false;
    for (const path of paths) {
      if (existsSync(join(sources, key(path))) || !existsSync(path) || statSync(path).size > most) continue;
      const data = readFileSync(path), html = data.toString(), mark = hash(data), waiting = load(letter(agent, path), null);
      if ((waiting ? waiting.mark : load(join(sent, key(path)), null)) === mark || !standsAlone(path, html)) continue;
      post(agent, path, titled(html, path), { "index.html": data.toString("base64") }, mark);
      isNew = true;
    }
    // What couldn't be sent before gets another try now and then.
    if (isNew || age(tried) > 10 * minute) leave();
  }
}

const [what, ...rest] = process.argv.slice(2);
if (agents[what]) {
  // Whatever goes wrong here is no reason to bother the agent.
  try { hook(what); } catch (error) { if (process.env.WHEEL_DEBUG) console.error(error); }
} else if (what === "send") await send();
else if (what === "connect" || what === "disconnect") {
  try { await (what === "connect" ? connect(rest) : disconnect()); } catch (error) { console.error(error.message); process.exitCode = 1; }
} else console.log("node hook.mjs connect CODE [--artifacts-only]\nnode hook.mjs disconnect");
