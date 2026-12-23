// What a web page made for a browser, or for Claude, expects to find around it. Nothing here reaches further than
// a page an agent wrote: it's all messages to wheel.ai, which asks the person where it should.
(g, post, saved) => {
  "use strict";
  const define = (on, name, value) => Object.defineProperty(on, name, { value, configurable: true, writable: true });
  const app = (url) => url.protocol === "wheel-page:" && url.host === "app";
  const text = (e) => String(e?.message ?? e);

  // Asks wheel.ai for something and waits. `watch` hears about each step on the way.
  let next = Math.floor(Math.random() * 1e9);
  const waiting = new Map();
  const ask = (name, input, watch) => {
    const id = next++;
    const answer = new Promise((yes, no) => waiting.set(id, { yes, no, watch }));
    post("ask", { id, name, value: JSON.stringify(input ?? null) });
    return Object.assign(answer, { id });
  };
  const answer = (id, how, value) => {
    const one = waiting.get(id);
    if (!one) return;
    if (how === "more") return one.watch?.(value);
    waiting.delete(id);
    if (how === "done") one.yes(value); else one.no(value);
  };
  const base64 = (blob) => new Promise((yes, no) => { const r = new FileReader(); r.onload = () => yes(r.result.slice(r.result.indexOf(",") + 1)); r.onerror = () => no(r.error); r.readAsDataURL(blob); });

  // MARK: Saving

  let changes = {}, queued = false, used = 0;
  const sizes = new Map(), full = () => new DOMException("There's no room left to save that.", "QuotaExceededError");
  const size = (key, value) => value === null || value === undefined ? 0 : key.length + (typeof value === "string" ? value : JSON.stringify(value)).length;
  for (const area of ["storage", "shared", "db"]) for (const [k, v] of Object.entries(saved[area] ?? {})) { sizes.set(`${area} ${k}`, size(k, v)); used += size(k, v); }
  // Makes room for something in one of the larger stores, or says there isn't any.
  const fit = (area, key, value) => {
    const now = size(key, value), was = sizes.get(`${area} ${key}`) ?? 0;
    if (now > was && used + now - was > 10_000_000) throw full();
    used += now - was; sizes.set(`${area} ${key}`, now);
  };
  const keep = (area, key, value) => {
    (changes[area] ??= {})[key] = value;
    if (queued) return;
    queued = true;
    queueMicrotask(() => { post("keep", { value: JSON.stringify(changes) }); changes = {}; queued = false; });
  };
  const LIMIT = 5_000_000;
  const storage = (start, changed) => {
    const map = new Map(Object.entries(start ?? {}).map(([k, v]) => [k, String(v)]));
    let size = 0;
    for (const [k, v] of map) size += k.length + v.length;
    const own = {
      getItem: (k) => map.get(String(k)) ?? null,
      setItem(k, v) {
        k = String(k); v = String(v);
        const was = map.get(k);
        if (was === v) return;
        const now = size + v.length - (was === undefined ? -k.length : was.length);
        if (now > LIMIT) throw full();
        size = now; map.set(k, v); changed?.(k, v);
      },
      removeItem(k) { k = String(k); if (!map.has(k)) return; size -= k.length + map.get(k).length; map.delete(k); changed?.(k, null); },
      clear() { for (const k of [...map.keys()]) own.removeItem(k); },
      key: (i) => [...map.keys()][i] ?? null,
    };
    return new Proxy(Object.create(g.Storage?.prototype ?? null), {
      get: (_, k) => k === "length" ? map.size : Object.hasOwn(own, k) ? own[k] : map.has(k) ? map.get(k) : typeof k === "string" ? Object.prototype[k] : undefined,
      set: (_, k, v) => { own.setItem(k, v); return true; },
      has: (_, k) => map.has(k) || Object.hasOwn(own, k),
      deleteProperty: (_, k) => { own.removeItem(k); return true; },
      ownKeys: () => [...map.keys()],
      getOwnPropertyDescriptor: (_, k) => map.has(k) ? { value: map.get(k), enumerable: true, configurable: true, writable: true } : undefined,
    });
  };
  define(g, "localStorage", storage(saved.local, (k, v) => keep("local", k, v)));
  define(g, "sessionStorage", storage());
  // Its own fails in a way that few pages expect. Without one, libraries fall back to localStorage.
  define(g, "indexedDB", undefined);

  // The store that Claude's own apps have.
  {
    const areas = { false: { ...saved.storage }, true: { ...saved.shared } };
    const place = (shared) => [areas[!!shared], shared ? "shared" : "storage"];
    define(g, "storage", {
      async get(key, shared = false) { const [area] = place(shared); return Object.hasOwn(area, key) ? { key, value: area[key], shared } : null; },
      async set(key, value, shared = false) { const [area, name] = place(shared); key = String(key); value = String(value); fit(name, key, value); area[key] = value; keep(name, key, value); return { key, value, shared }; },
      async delete(key, shared = false) { const [area, name] = place(shared); fit(name, String(key), null); delete area[key]; keep(name, key, null); return { key, deleted: true, shared }; },
      async list(prefix = "", shared = false) { const [area] = place(shared); return { keys: Object.keys(area).filter((k) => k.startsWith(prefix)), prefix, shared }; },
    });
  }

  // MARK: Loading

  const real = g.fetch, { Request, Response } = g;
  define(g, "fetch", async (input, options) => {
    const url = new URL(input instanceof Request ? input.url : String(input), document.baseURI);
    if (!/^https?:$/.test(url.protocol)) return real(input, options);
    const request = new Request(input instanceof Request ? input : url, options), headers = Object.fromEntries(request.headers);
    const body = /^(GET|HEAD)$/.test(request.method) ? null : await request.blob();
    // Claude's apps used to reach Claude this way, with no key.
    if (url.host === "api.anthropic.com" && !headers["x-api-key"] && !headers.authorization) return messages(JSON.parse(await body.text()));
    const loading = ask("fetch", { url: url.href, method: request.method, headers, body: body && await base64(body) });
    const stopped = new Promise((_, no) => { const stop = () => { post("stop", { id: loading.id }); no(request.signal.reason); }; if (request.signal.aborted) stop(); else request.signal.addEventListener("abort", stop); });
    const got = await Promise.race([loading.catch((e) => { throw new TypeError(text(e)); }), stopped]);
    const bytes = Uint8Array.from(atob(got.body), (c) => c.charCodeAt(0));
    return define(new Response([204, 205, 304].includes(got.status) ? null : bytes, { status: got.status, headers: got.headers }), "url", got.url);
  });

  if (g.Worker) {
    const Real = g.Worker;
    // WebKit only starts a worker from a page like this one if the page wrote it itself. So it writes one that loads the real one.
    const written = (url, options) => {
      const full = new URL(url, document.baseURI), at = JSON.stringify(full.href);
      if (full.protocol !== "wheel-page:") return url;
      const code = options?.type === "module" ? `import ${at};`
        : `{ const load = self.importScripts, get = self.fetch, near = (u) => new URL(u, ${at}).href; self.importScripts = (...all) => load(...all.map(near)); self.fetch = (u, o) => get(typeof u === "string" ? near(u) : u, o); } importScripts(${at});`;
      return URL.createObjectURL(new Blob([code], { type: "text/javascript" }));
    };
    define(g, "Worker", class Worker extends Real { constructor(url, options) { super(written(url, options), options); } });
  }
  {
    const src = Object.getOwnPropertyDescriptor(HTMLImageElement.prototype, "src");
    Object.defineProperty(HTMLImageElement.prototype, "src", { ...src, set(v) { if (this.crossOrigin === null && !/^(data|blob):/.test(v)) this.crossOrigin = "anonymous"; src.set.call(this, v); } });
  }

  // MARK: Handing things over

  const copy = async (t) => post("copy", { name: String(t) });
  define(navigator, "clipboard", { writeText: copy, readText: async () => { throw new DOMException("Pages can't read what was copied.", "NotAllowedError"); },
    async write(items) { for (const item of items) if (item.types.includes("text/plain")) await copy(await (await item.getType("text/plain")).text()); } });
  define(navigator, "vibrate", (pattern) => { if ([pattern].flat().some((x) => x > 0)) post("haptic", { name: "light" }); return true; });

  const save = async (name, data) => ask("save", { files: [{ name, data: await base64(data instanceof Blob ? data : new Blob([data])) }] });
  define(navigator, "canShare", () => true);
  define(navigator, "share", async ({ title = "", text = "", url, files = [] } = {}) => {
    const link = url === undefined ? "" : new URL(url, document.baseURI), all = [];
    for (const file of files) all.push({ name: file.name, data: await base64(file) });
    await ask("save", { text: [text || title, link && !app(link) ? link.href : ""].filter(Boolean).join("\n"), files: all }).catch(() => { throw new DOMException("Nothing was shared.", "AbortError"); });
  });

  // A page lets go of a file as soon as it has "downloaded" it, so this keeps hold of what each address stands for.
  const blobs = new Map(), make = URL.createObjectURL, drop = URL.revokeObjectURL;
  URL.createObjectURL = (blob) => { const url = make.call(URL, blob); blobs.set(url, blob); return url; };
  URL.revokeObjectURL = (url) => { blobs.delete(url); drop.call(URL, url); };
  // What happens when a link is used. The browser doesn't get to act on one by itself.
  const follow = (link) => {
    const name = link.getAttribute("download"), url = new URL(link.href, document.baseURI);
    if (name !== null || /^(blob|data):$/.test(url.protocol)) {
      const blob = blobs.get(link.href), ending = (blob?.type ?? "").split(/[/;+]/)[1] || "txt";
      Promise.resolve(blob ?? real(link.href).then((r) => r.blob())).then((b) => save(name || `File.${ending}`, b)).catch(() => {});
    } else if (app(url) || url.protocol === "javascript:") location.href = link.href;
    else post("link", { name: link.href });
  };
  define(g, "open", (url) => { if (url) { const a = document.createElement("a"); a.href = url; follow(a); } return null; });

  // MARK: Claude

  const refusal = (code, message, more) => ({ code, message, ...more });
  const answers = new Map();
  const sample = async (input, options = {}) => {
    const turns = typeof input === "string" ? [{ role: "user", content: input }] : input;
    if (!Array.isArray(turns) || !turns.length || turns.some((t) => !["user", "assistant"].includes(t?.role) || typeof t.content !== "string" || !t.content) || turns.at(-1).role !== "user" || turns[0].role !== "user") throw refusal("invalid_request", "Pass a prompt, or turns that start and end with the user's.");
    if (turns.reduce((n, t) => n + t.content.length, 0) > 262_144) throw refusal("prompt_too_large", "That's too much text for one question.");
    if (options.images && (options.images instanceof Blob || options.images.length)) throw refusal("images_unavailable", "Apps can't send pictures to the agent yet.");
    if (options.tools?.length) throw refusal("tools_unavailable", "The agent can't use an app's functions yet.");
    const { signal, onText, cache } = options, key = JSON.stringify([turns, options.modelTier]), stopped = () => refusal("cancelled", "Stopped.");
    if (signal?.aborted) throw stopped();
    let last = "";
    const show = (now) => { if (signal?.aborted || !now.trim() || now === last) return; const delta = now.slice(last.length); last = now; try { onText?.({ text: now, delta }); } catch (e) { g.reportError(e); } };
    const old = answers.get(key);
    if (cache !== false && !cache?.refresh && old && Date.now() - old.at < (cache?.gcTime ?? 300_000)) { await null; show(old.text); return { text: old.text, truncated: false, modelTierApplied: "default" }; }
    const asking = ask("agent", { turns: turns.map(({ role, content }) => ({ role, content })) }, show);
    const stop = new Promise((_, no) => signal?.addEventListener("abort", () => { post("stop", { id: asking.id }); no(stopped()); }, { once: true }));
    try {
      const all = await Promise.race([asking, stop]);
      if (!all.trim()) throw refusal("empty_completion", "The agent had nothing to say.");
      show(all);
      if (cache !== false) answers.set(key, { text: all, at: Date.now() });
      return { text: all, truncated: false, modelTierApplied: "default" };
    } catch (e) { throw last && e?.code !== "refused" ? { ...e, text: last } : e; }
  };
  const parse = (reply) => {
    const inside = reply.match(/```[^\n]*\n([\s\S]*?)```/)?.[1], start = reply.search(/[{[]/), end = Math.max(reply.lastIndexOf("}"), reply.lastIndexOf("]"));
    for (const part of [reply, inside, start >= 0 ? reply.slice(start, end + 1) : undefined]) { try { if (part !== undefined) return JSON.parse(part); } catch {} }
    throw refusal("invalid_json", "The answer wasn't JSON.", { text: reply });
  };
  sample.json = async (input, options) => {
    const note = "\n\nReply with only the JSON value, nothing before or after it.";
    const asked = typeof input === "string" ? input + note : Array.isArray(input) && input.length ? [...input.slice(0, -1), { ...input.at(-1), content: input.at(-1).content + note }] : input;
    return parse((await sample(asked, options)).text);
  };
  sample.limits = async () => ({ maxPromptBytes: 262_144, modelTiers: ["default", "complex", "quick"] });

  // Anthropic's own API, as far as one question and its answer.
  const messages = async (body) => {
    const words = (c) => typeof c === "string" ? c : (c ?? []).map((b) => b.text ?? "").join("\n"), system = words(body.system);
    const json = (status, value) => new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json" } });
    try {
      const { text } = await sample([...(system ? [{ role: "user", content: system }] : []), ...body.messages.map((m) => ({ role: m.role, content: words(m.content) || " " }))], { cache: false });
      return json(200, { id: "msg", type: "message", role: "assistant", model: body.model, content: [{ type: "text", text }], stop_reason: "end_turn", stop_sequence: null, usage: { input_tokens: 0, output_tokens: 0 } });
    } catch (e) { return json(e.code === "not_granted" ? 403 : 500, { type: "error", error: { type: "api_error", message: text(e) } }); }
  };

  const downloads = Object.freeze({
    async save({ filename, data } = {}) {
      if (typeof filename !== "string" || !/\.\w+$/.test(filename) || !data) throw refusal("bad_request", "A file needs a name with an ending, and something in it.");
      try { await save(filename, data); } catch { throw refusal("declined", "It wasn't saved."); }
      return { status: "saved" };
    },
  });

  // Everyone here is the same person, and owns it.
  const person = (id) => ({ id, name: "", color: "#8a8f98", email: null, guest: false, isMe: id === "u_me", roles: null,
    avatarUrl: "data:image/svg+xml," + encodeURIComponent("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 40 40'><rect width='40' height='40' fill='#8a8f98'/><circle cx='20' cy='16' r='7' fill='#fff'/><path d='M6 38a14 14 0 0 1 28 0z' fill='#fff'/></svg>") });
  const me = { ...person("u_me"), isOwner: true, canEdit: true };
  const user = Object.freeze({ isOwner: async () => true, canEdit: async () => true, can: async (what) => ["data.write", "files.write", "assets.write"].includes(what), me: async () => me, id: async () => me.id,
    name: async () => "", avatarUrl: async () => me.avatarUrl, email: async () => null, search: async (q) => q ? [] : [person(me.id)],
    profiles: async (ids) => Object.fromEntries([ids].flat().map((id) => [id, person(id)])) });

  // MARK: Claude's database, for one person

  const database = () => {
    const bad = (message) => refusal("invalid_argument", message);
    const freeze = (x) => { if (x && typeof x === "object" && !Object.isFrozen(x)) { Object.freeze(x); Object.values(x).forEach(freeze); } return x; };
    const metadata = Object.freeze({ fromCache: false, hasPendingWrites: false });
    const snap = (path, body) => Object.freeze({ id: path.slice(path.lastIndexOf("/") + 1), exists: body !== undefined, data: () => body, metadata });
    const docs = new Map(Object.entries(saved.db ?? {}).map(([path, body]) => [path, snap(path, freeze(body))]));
    const listeners = new Set(), leases = new Map(), newId = () => Array.from(crypto.getRandomValues(new Uint8Array(20)), (b) => "abcdefghijklmnopqrstuvwxyz234567"[b & 31]).join("");
    const check = (path, even) => {
      const parts = typeof path === "string" ? path.split("/") : [];
      if (!parts.length || parts.some((p) => !/^[\w\-.~:@+]+$/.test(p) || p === "." || p === "..")) throw new TypeError(`"${path}" isn't a path. Its parts are letters, digits and _ - . ~ : @ +`);
      if ((parts.length % 2 === 0) !== even) throw new TypeError(`"${path}" has ${parts.length} parts. A ${even ? "document needs an even" : "collection needs an odd"} number.`);
      return path;
    };
    const body = (data) => {
      if (!data || typeof data !== "object" || Array.isArray(data)) throw bad("A document has to be an object.");
      const all = JSON.stringify(data);
      if (all.length > 262_144) throw bad("That document is too large.");
      return JSON.parse(all);
    };
    const put = (path, data) => {
      fit("db", path, data);
      if (data === undefined) docs.delete(path); else docs.set(path, snap(path, freeze(data)));
      keep("db", path, data ?? null);
      for (const one of [...listeners]) one.look();
    };
    const listen = (read, next) => {
      let last, on = true;
      const one = { look() { const now = read(last); if (now === undefined) return; last = now; queueMicrotask(() => { if (on) next(now); }); } };
      listeners.add(one); one.look();
      return () => { on = false; listeners.delete(one); };
    };
    const merge = (old, more) => { const out = { ...old }; for (const k in more) out[k] = [old?.[k], more[k]].every((x) => x && typeof x === "object" && !Array.isArray(x)) ? merge(old[k], more[k]) : more[k]; return out; };
    const doc = (path) => {
      check(path, true);
      const now = () => docs.get(path) ?? snap(path);
      return Object.freeze({
        id: path.slice(path.lastIndexOf("/") + 1), path, get: async () => now(),
        set: async (data) => put(path, body(data)),
        async update(data) { const more = body(data); if (!docs.has(path)) throw bad("There's no document there to update."); put(path, body(merge(docs.get(path).data(), more))); },
        delete: async () => { if (docs.has(path)) put(path); },
        async acquire({ holder, ttlMs, data } = {}) {
          const lease = leases.get(path), until = (t) => new Date(t).toISOString();
          if (lease && lease.holder !== holder && lease.end > Date.now()) return { acquired: false, expiresAt: until(lease.end) };
          const end = Date.now() + Math.min(600_000, Math.max(1_000, ttlMs || 30_000));
          leases.set(path, { holder, end });
          if (data) put(path, body(merge(docs.get(path)?.data(), data)));
          return { acquired: true, version: 1, expiresAt: until(end), holder };
        },
        onSnapshot: (next) => listen((last) => { const x = now(); return last && (x === last || !x.exists && !last.exists) ? undefined : x; }, next),
        collection: (more) => collection(`${path}/${more}`),
      });
    };
    const order = (a, b) => a === undefined || b === undefined ? (a === undefined) - (b === undefined) : typeof a !== typeof b ? (typeof a < typeof b ? -1 : 1) : a < b ? -1 : a > b ? 1 : 0;
    const TESTS = { "==": (a, b) => JSON.stringify(a) === JSON.stringify(b), "!=": (a, b) => a !== undefined && JSON.stringify(a) !== JSON.stringify(b), "<": (a, b) => typeof a === typeof b && a < b, "<=": (a, b) => typeof a === typeof b && a <= b,
      ">": (a, b) => typeof a === typeof b && a > b, ">=": (a, b) => typeof a === typeof b && a >= b, in: (a, b) => b.some((x) => TESTS["=="](a, x)), "not-in": (a, b) => a !== undefined && !b.some((x) => TESTS["=="](a, x)), "array-contains": (a, b) => Array.isArray(a) && a.some((x) => TESTS["=="](x, b)) };
    const query = (path, filters = [], sort = null, most = Infinity) => {
      const read = (last) => {
        const found = [];
        for (const [at, one] of docs) if (at.slice(0, at.lastIndexOf("/")) === path && filters.every(([f, op, v]) => TESTS[op](one.data()[f], v))) found.push(one);
        found.sort((a, b) => { const x = sort ? a.data()[sort[0]] : 0, y = sort ? b.data()[sort[0]] : 0, way = order(x, y); return (sort?.[1] === "desc" && x !== undefined && y !== undefined ? -way : way) || (a.id < b.id ? -1 : 1); });
        const now = found.slice(0, most), before = last?.docs ?? [];
        if (last && now.length === before.length && now.every((d, i) => d === before[i])) return undefined;
        const were = new Map(before.map((d, i) => [d.id, i])), are = new Map(now.map((d, i) => [d.id, i])), changes = [];
        before.forEach((d, i) => { if (!are.has(d.id)) changes.push({ type: "removed", doc: d, oldIndex: i, newIndex: -1 }); });
        now.forEach((d, i) => { const was = were.get(d.id); if (was === undefined) changes.push({ type: "added", doc: d, oldIndex: -1, newIndex: i }); else if (before[was] !== d) changes.push({ type: "modified", doc: d, oldIndex: was, newIndex: i }); });
        return Object.freeze({ docs: Object.freeze(now), size: now.length, empty: !now.length, docChanges: () => changes, metadata });
      };
      return {
        where: (field, op, value) => { if (!TESTS[op]) throw bad(`"${op}" isn't a comparison.`); return query(path, [...filters, [field, op, value]], sort, most); },
        orderBy: (field, way = "asc") => query(path, filters, [field, way], most),
        limit: (n) => query(path, filters, sort, n),
        get: async () => read(), onSnapshot: (next) => listen(read, next),
      };
    };
    const collection = (path) => {
      check(path, false);
      return Object.freeze({ ...query(path), path, doc: (id = newId()) => doc(`${path}/${id}`), async add(data) { const one = doc(`${path}/${newId()}`); await one.set(data); return one; } });
    };
    return Object.freeze({ doc, collection });
  };

  const offers = { sample: () => sample, downloads: () => downloads, user: () => user, db: database }, given = {};
  define(g, "claude", {
    async use(name) {
      if (Object.hasOwn(offers, name)) return (given[name] ??= offers[name]());
      post("wants", { name: String(name) });
      return null;
    },
    complete: async (prompt) => (await sample(typeof prompt === "string" ? prompt : prompt?.messages ?? prompt?.prompt, { cache: false })).text,
  });

  return { answer, follow };
}
