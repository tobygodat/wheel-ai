// Lives with a new app for a month before the person does: opens it, works its controls, waits, closes it
// and comes back another day, all on a pretend clock. Runs in a context of its own, where nothing it does
// is real. Swift calls `turn()` until it says it's done, because what an app awaits only arrives between calls.
(function (g) {
  "use strict";
  const { prelude, code, pages, looks, apps, saved, sent, doing, noted } = g.__month;
  delete g.__month;

  // Most of a month is like the days before it, so the days thin out. Swift stops it wherever it has got to.
  const DAYS = [1, 2, 3, 5, 8, 14, 21, 30], STEPS = 14;
  const WORDS = ["Sam", "Fern", "Ana", "Milk", "Rent", "Test"], NUMBERS = ["135", "7", "12", "0", ""], POINT = (1.5).toLocaleString().charAt(1), DECIMALS = [`12${POINT}50`, `2${POINT}5`];
  const DROPPED = "The connection dropped.", OPENING = "Open the app";
  // Words that are meant to be there: in the person's data, or written out in the code.
  const quoted = (code.match(/"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`/g) ?? []).map((q) => q.slice(1, -1).replace(/\$\{[^}]*\}/g, ""));
  const known = [saved ?? "", JSON.stringify(looks), JSON.stringify(apps), ...quoted.filter((q) => /\s/.test(q))];
  const literals = new Set(quoted), names = new Set(code.match(/[\p{L}\p{N}_$]+/gu));
  // A word that's written out more than once, such as "done", is a state something can be in. A title in the sample is only there once.
  const isState = (word, data) => literals.has(word) && ((code + pages).split(word).length > 2 || data.some((text) => text.split(JSON.stringify(word)).length > 2));

  // MARK: A clock and luck that are the same every time

  const RealDate = Date, first = new RealDate();
  let clock = 0, seed = 1, began = 0;
  const random = () => { let x = seed = (seed + 0x6D2B79F5) | 0; x = Math.imul(x ^ (x >>> 15), x | 1); x ^= x + Math.imul(x ^ (x >>> 7), x | 61); return ((x ^ (x >>> 14)) >>> 0) / 4294967296; };
  const pick = (list) => list[Math.floor(random() * list.length)];
  const morning = (day) => new RealDate(first.getFullYear(), first.getMonth(), first.getDate() + day - 1, 7, 30).getTime();
  // Each look at the clock moves it a little, so an app that waits for time to pass isn't stuck.
  const tick = () => Math.floor(clock += 0.02);
  g.Date = new Proxy(RealDate, {
    construct: (_, args) => new RealDate(...(args.length ? args : [tick()])), apply: () => String(new RealDate(tick())),
    get: (_, k) => (k === "now" ? tick : RealDate[k]),
  });
  Math.random = random;
  // Swift takes a turn that lasts too long for an app that hangs, so a slow app gets less done in each.
  const late = () => RealDate.now() - began > 400;

  // MARK: What it notices

  // Someone who starts with nothing, and someone who has had the app for a while. Each has their own data.
  const lives = [{ saved: saved ?? null, whose: "", paged: false }], found = new Map(), tried = new Map();
  let life = lives[0], day = 1, trail = [], now = OPENING;
  // `sure` is for what is wrong in any app. The rest is worth one look by whoever wrote it. The same `cause` is only told once.
  // What a page would send by now is a good guess and no more, so nothing after one of those is sure.
  const note = (sure, what, cause = what) => {
    sure = sure && !life.paged;
    if (found.has(cause) ? found.get(cause).sure || !sure : found.size >= 40) return;
    found.set(cause, { sure, what, cause, day, whose: life.whose, trail: trail.slice(-4) });
    noted(told());
  };
  const told = () => { const all = [...found.values()]; return JSON.stringify([...all.filter((f) => f.sure).slice(0, 8), ...all.filter((f) => !f.sure).slice(0, 5)]); };
  // A name of something on the screen or in the data, safe to put between quotes and arrows.
  const tag = (text) => String(text).replace(/["›\n]/g, "'").replace(/, after: /g, ", ").slice(0, 60);
  // Only names from the code go without quotes. Any other is a word of the person's.
  const at = (path, k) => (names.has(k) ? `${path}.${k}` : `${path}["${tag(k)}"]`);
  const broke = (what, e) => {
    const message = String((e && e.message) || e).replace(/^(\w*Error: )+/, "").slice(0, 300);
    if (message === DROPPED) { const when = `When a connection fails ${failing(blame ?? what)}`; return note(true, `${when}: ${DROPPED}`, when); }
    const cause = message + (e && e.line ? ` (line ${e.line})` : "");
    note(true, `${what}: ${cause}`, e && e.line ? cause : undefined);
  };
  const failing = (what) => (what === OPENING ? "as the app opens" : `after ${what}`);
  const attempt = (what, fn) => { now = what; try { return fn(); } catch (e) { broke(what, e); return null; } };

  const walk = (n, fn) => { fn(n); n.kids.forEach((k) => walk(k, fn)); for (const s of Object.values(n.slots)) s.forEach((k) => walk(k, fn)); };
  const everywhere = (fn) => [page.tree, ...Object.values(page.screens)].forEach((root) => walk(root, fn));
  const read = (text, where) => {
    const odd = /\b(NaN|undefined|null|Infinity|Invalid Date)\b|\[object Object\]/.exec(text)?.[0];
    if (!odd || known.some((k) => k.includes(odd))) return;
    // All of it may be what they meant to say, such as an answer in a quiz.
    if (!literals.has(text)) note(true, `${where} shows ${odd}${text === odd ? "" : `, in "${tag(text)}"`}`, `${where} shows ${odd}`);
    else if (text === "undefined") note(false, `${where} shows undefined`);
  };
  const isNumber = (x) => Number.isFinite(Number(x ?? NaN));
  const look = () => {
    if (page.glance) read(page.glance, "The glance line");
    for (const r of page.reminders ?? []) read(`${r.title} ${r.body ?? ""}`, "A reminder");
    everywhere((n) => {
      const p = n.props;
      for (const k of ["text", "detail", "value", "footer"]) if (typeof p[k] === "string" && n.kind !== "TextField" && n.kind !== "TextArea") read(p[k], n.kind);
      // One with no value at all is still loading.
      if ((n.kind === "Ring" || n.kind === "Progress") && "value" in p && !isNumber(p.value)) note(true, `${n.kind} has a value that isn't a number`);
      if (n.kind === "Countdown" && !isNumber(p.until ?? p.since)) note(true, "Countdown has no moment to count to or from");
      if (n.kind === "Chart") for (const d of p.data ?? []) if (d && !((d.y ?? d.value ?? null) === null || isNumber(d.y ?? d.value))) note(true, "Chart has a y that isn't a number");
    });
  };
  // What comes back different after the app is closed.
  const lost = (x, path) => {
    if (typeof x === "function" || (typeof x === "number" && !Number.isFinite(x)) || (x && typeof x === "object" && !plain(x)))
      note(true, `${path} is ${typeof x === "object" ? `a ${x.constructor?.name}` : typeof x === "function" ? "a function" : x}, which can't be saved`);
    else if (plain(x)) for (const k of Object.keys(x)) lost(x[k], Array.isArray(x) ? `${path}[]` : at(path, k));
  };

  // MARK: Names that don't exist

  const plain = (x) => x !== null && typeof x === "object" && (Array.isArray(x) || [Object.prototype, null].includes(Object.getPrototypeOf(x)));
  // One letter added, dropped or swapped, either for another or with the one after it.
  const near = (a, b) => {
    const long = Math.max(a.length, b.length), short = Math.min(a.length, b.length);
    let i = 0, j = 0;
    while (i < short && a[i] === b[i]) i++;
    while (j < short - i && a[a.length - 1 - j] === b[b.length - 1 - j]) j++;
    return long - i - j <= 1 || (long === short && long - i - j === 2 && a[i] === b[i + 1] && a[i + 1] === b[i]);
  };
  // JavaScript says nothing about `plant.nmae`. The app gets its data through this, which does.
  const watched = new WeakMap(), originals = new WeakMap();
  // The data itself, with nothing watched left anywhere in it.
  const bare = (x, seen = new Set()) => {
    x = originals.get(x) ?? x;
    if (!plain(x) || seen.has(x) || Object.isFrozen(x)) return x;
    seen.add(x);
    for (const k of Object.keys(x)) { const v = bare(x[k], seen); if (v !== x[k]) x[k] = v; }
    return x;
  };
  // Which names each thing has had, which have been read from it, and what looks like a slip until one of those says otherwise.
  const there = new Map(), readings = new Map(), slips = [];
  const those = (map, path) => { if (!map.has(path)) map.set(path, new Set()); return map.get(path); };
  // Not `deep` for `ui`, which can have the very things in it that the code compares with, such as one of its own constants.
  const watch = (x, path, deep, top) => {
    x = originals.get(x) ?? x;
    if (!plain(x) || Object.isFrozen(x)) return x;
    if (watched.has(x)) return watched.get(x);
    const list = Array.isArray(x), has = those(there, path), reads = those(readings, path);
    if (!list) for (const k of Object.keys(x)) has.add(k);
    const doubt = (k, verb) => {
      // Names with digits in them are usually days and ids. Ones that aren't in the code come from the data.
      if (list || typeof k !== "string" || k.length < 3 || /\d/.test(k) || k in x || !names.has(k) || slips.some((slip) => slip.path === path && slip.k === k)) return;
      const like = Object.keys(x).find((name) => name.length > 2 && near(name, k));
      // One that's only in the code once is never read.
      if (like || (top && verb === "sets" && code.split(k).length === 2)) slips.push({ k, verb, path, like, day, life, trail: [...trail] });
    };
    const proxy = new Proxy(x, {
      get(x, k) { if (!list) { doubt(k, "reads"); reads.add(k); } return deep ? watch(x[k], list ? path : at(path, String(k)), true) : (watched.get(x[k]) ?? x[k]); },
      set(x, k, v) { doubt(k, "sets"); has.add(k); x[k] = bare(v); return true; },
    });
    watched.set(x, proxy); originals.set(proxy, x);
    return proxy;
  };

  // MARK: Opening the app

  let wheel, page = null, s, ui, blank = "{}", open, timers, asks, calls, effects, stale, asked, dropped, blame = null, time = 0;
  function show(text) {
    page = JSON.parse(text);
    // The app has already gone back to how it was before this.
    if (page.problem) broke(now, page.problem);
    if (page.state !== null) life.saved = page.state;
    look();
  }
  function launch() {
    page = null; ui = null; open = []; time = 0; timers = new Map(); asks = []; calls = []; effects = 0; stale = false; asked = dropped = null;
    trail = [OPENING]; tell();
    const does = () => { effects++; };
    const says = (text) => { effects++; read(text, "A message"); };
    // Data that's copied or sent as it is can have anything in it.
    const hands = (text) => { effects++; try { if (typeof JSON.parse(text) === "object") return; } catch {} read(text, "What it copies or shares"); };
    const call = (more) => { effects++; calls.push({ ...more, what: now }); asked ??= { what: now, before: page && drawing() }; };
    g.__host = {
      me: "me", haptic: does, copy: hands, share: hands, open: does, back() { effects++; open.pop(); stale = true; },
      fail(message, line) { stale = true; broke(trail[trail.length - 1], { message, line }); },
      ask(title, message, action, destructive, fn) { says(`${title} ${message}`); if (fn) asks.push({ title, fn }); },
      get: (url, yes, no) => call({ no }),
      tool: (connector, name, args, yes, no) => call({ tool: `${connector}/${name}`, args: JSON.parse(args), yes, no }),
      other: (id, yes, no) => call({ text: apps[id], yes, no }),
      timer(id, seconds, repeats) { effects++; timers.set(id, { seconds, repeats, at: clock + seconds * 1000 }); },
      cancel(id) { effects++; timers.delete(id); },
    };
    let migrates = false;
    attempt(OPENING, () => {
      (0, eval)(prelude);
      wheel = g.__wheel; delete g.__wheel;
      const app = g.app;
      g.app = (d) => {
        d = { ...d };
        migrates = typeof d.migrate === "function";
        for (const k of ["view", "appear", "glance", "reminders"]) {
          const fn = d[k];
          if (typeof fn === "function") d[k] = (a, b) => { s = a; if (b) { if (!ui) blank = JSON.stringify(b); ui = b; } return fn.call(d, watch(a, "s", true, true), watch(b, "ui", false, true)); };
        }
        app(d);
      };
      (0, eval)(code + "\n//# sourceURL=app.js");
      if (!saved && lives.length < 2) attempt("sample()", () => { const text = wheel.sample(); if (text) { known.push(text); lives.push({ saved: text, whose: "that began with your sample data", paged: false }); } });
      now = OPENING;
      if (migrates && life.saved) {
        const once = wheel.data(life.saved), again = wheel.data(once);
        if (tidy(once) !== tidy(again)) note(true, "migrate changes data that is already in the new shape. It runs every time the app opens, so it has to leave that alone");
      }
      show(wheel.start(life.saved));
    });
  }
  const drawing = (it = page) => JSON.stringify([it.tree, it.screens]);
  // Whether the screen would look different if `ui` were as it was before the app began to load something.
  const showsWaiting = () => {
    const now = { ...ui }, put = (values) => { for (const k in ui) delete ui[k]; Object.assign(ui, values); };
    try { put(JSON.parse(blank)); return drawing(JSON.parse(wheel.render())) !== drawing(); } catch { return false; } finally { put(now); }
  };
  const tidy = (text) => JSON.stringify(JSON.parse(text, (_, x) => (plain(x) && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : 1))) : x)));

  // MARK: Using it

  // Only what a finger could reach: a sheet covers the screen, and a pushed screen covers the one before.
  function reachable() {
    const out = [], top = page.screens[open[open.length - 1]];
    if (!top) open = [];
    let root = top ?? page.tree, sheet = null;
    // It can belong to a screen further back, or to another sheet.
    const find = (from) => walk(from, (n) => { if (n.kind === "Sheet" && page.screens[n.id]) { sheet = n; find(page.screens[n.id]); } });
    [page.tree, ...open.map((id) => page.screens[id])].filter(Boolean).forEach(find);
    if (sheet) {
      root = page.screens[sheet.id];
      if (sheet.on.includes("close")) out.push({ name: "Close the sheet", node: sheet, event: "close" });
    } else if (open.length) out.push({ name: "Go back", path: () => open.slice(0, -1) });
    walk(root, (n) => {
      if (n.props.disabled) return;
      if (n.kind === "Page") {
        // The first day goes without, so what goes wrong then is sure to be wrong.
        if (day === 1) return;
        for (const event of n.on) {
          const touches = sent.filter((t) => t.page === n.props.text && t.event === event);
          if (touches.length) out.push({ name: `"${event}" from the page "${tag(n.props.text)}"`, node: n, event, touches });
        }
        return;
      }
      const name = `${n.kind}${n.props.text ? ` "${tag(n.props.text)}"` : ""}`;
      for (const event of n.on) if (event !== "draw" && event !== "close" && (event !== "move" || n.kids.length > 1)) out.push({ name: event === "tap" ? name : `${name} ${event}`, node: n, event });
      if (n.kind === "Link") out.push({ name: `Open ${name}`, path: () => [...open, n.id] });
    });
    return out;
  }
  // Every word in some data and how many there are of things, with the way to it. A star is for one of many.
  function contents(x, path = [], out = []) {
    const many = Array.isArray(x);
    if (many || typeof x === "number") out.push({ path, count: many ? x.length : x });
    // A large number is a time, which says which one just as well as an id.
    if (typeof x === "string" ? x : typeof x === "number" && (path[path.length - 1] === "id" || x > 1e9)) out.push({ path, word: x });
    if (plain(x)) for (const k of Object.keys(x)) {
      const key = !many && /\d/.test(k), way = [...path, many || key ? "*" + k : k];
      contents(x[k], way, out);
      if (key) out.push({ path: [...way, "key"], word: k });
    }
    return out;
  }
  // Whether a page would offer the same for both, going by what's on or off, there or not, and empty or not.
  function alike(a, b, data = [JSON.stringify(a) ?? "", JSON.stringify(b) ?? ""]) {
    a ??= null; b ??= null;
    if (Array.isArray(a) && Array.isArray(b)) return !a.length === !b.length;
    if (plain(a) && plain(b)) return [...new Set([...Object.keys(a), ...Object.keys(b)])].every((k) => /\d/.test(k) || alike(a[k], b[k], data));
    if (a === null || typeof a !== typeof b || typeof a === "boolean") return a === b;
    return typeof a !== "string" || a === b || (!a === !b && !(isState(a, data) && isState(b, data)));
  }
  // A page sends the same as when its controls were tried, but about something it shows now. Nil if there's no such thing,
  // or if it may not have that control now.
  function aimed({ value, data }, shown) {
    const all = [data, shown].map((x) => JSON.stringify(x) ?? "");
    if (!alike(data, shown, all)) return null;
    const was = contents(data), is = contents(shown), chosen = [], kind = (path) => path.map((k) => (k[0] === "*" ? "*" : k)).join("/");
    const shared = (a, b) => { let i = 0; while (i < a.length && a[i] === b[i]) i++; return i; };
    const reach = (x, path) => path.reduce((x, k) => x?.[k[0] === "*" ? k.slice(1) : k], x);
    const sameRow = (a, b) => a.every((k, i) => k[0] !== "*" || alike(reach(data, a.slice(0, i + 1)), reach(shown, b.slice(0, i + 1)), all));
    let gone = false;
    const aim = (x) => {
      if (Array.isArray(x)) { const there = new Set(is.map((w) => w.word)), lost = contents(x).some(({ word: a }) => a !== undefined && !there.has(a) && was.some((w) => w.word === a)); gone = gone || lost; return x; }
      if (plain(x)) return Object.fromEntries(Object.entries(x).map(([k, v]) => [k, aim(v)]));
      if (typeof x !== "string" && typeof x !== "number") return x;
      const close = (w) => Math.max(0, ...chosen.map((c) => shared(c.from, w.path)));
      const about = was.filter((w) => w.word !== undefined && (w.word === x || (typeof x === "string" && String(w.word).length > 2 && x.includes(w.word)))).sort((a, b) => String(b.word).length - String(a.word).length || close(b) - close(a))[0];
      if (about) {
        // Two things about the same row stay about the same row.
        const to = pick(is.filter((w) => w.word !== undefined && kind(w.path) === kind(about.path) && sameRow(about.path, w.path) && chosen.every((c) => shared(c.to, w.path) >= shared(c.from, about.path))));
        if (!to) { gone = true; return x; }
        chosen.push({ from: about.path, to: to.path });
        return x === about.word ? to.word : x.replace(about.word, to.word);
      }
      // It may be a place in a list, which has to be long enough still.
      if (/^\d{1,4}$/.test(x) && was.some((w) => w.count > x && is.some((n) => kind(n.path) === kind(w.path) && !(n.count > x)))) gone = true;
      return x;
    };
    const next = aim(value);
    return gone ? null : [next];
  }

  // What the control hands the app, one after the other. Nil if it can't be used now.
  function given({ node: { kind, props: p, kids }, event, touches }) {
    if (touches) return aimed(pick(touches), p.data);
    const at = (phase) => { const { width, height } = size(p); return { x: random() * width, y: random() * height, phase }; };
    if (event === "move") return [{ from: 0, to: 1 + Math.floor(random() * (kids.length - 1)) }];
    if (event === "drag") return ["start", "move", "end"].map(at);
    if (event === "tap" && kind === "Canvas") return [at("end")];
    if (event === "submit") return [String(p.value ?? "")];
    if (event !== "change") return [undefined];
    const way = random() < 0.6 ? 1 : -1, value = Number(p.value ?? NaN);
    switch (kind) {
      case "Toggle": return [!p.value];
      case "Stepper": { const next = (value || 0) + way * (p.step ?? 1); return next < (p.min ?? -Infinity) || next > (p.max ?? Infinity) ? null : [next]; }
      case "Slider": {
        const low = p.min ?? 0, high = p.max ?? 1, step = p.step > 0 ? p.step : (high - low) / 10, now = Number.isFinite(value) ? value : low;
        return [Math.min(high, Math.max(low, now + (now >= high ? -1 : now <= low ? 1 : way) * step))];
      }
      case "Picker": { const option = pick(p.options ?? [""]); return [option?.value ?? option?.id ?? option?.text ?? option?.label ?? option]; }
      case "DatePicker": {
        const next = new RealDate(Number.isFinite(value) ? value : Math.floor(clock));
        if (p.show === "time") next.setHours(Math.floor(random() * 24), Math.floor(random() * 60)); else next.setDate(next.getDate() + Math.floor(random() * 30) - 9);
        return [next.getTime()];
      }
      case "ColorPicker": return ["#3366FF"];
      default: return [pick(p.keyboard === "decimal" ? [...NUMBERS, ...DECIMALS] : p.keyboard === "number" ? NUMBERS : WORDS)];
    }
  }
  // As wide as the phone, unless it says otherwise.
  const size = (p) => ({ width: Math.min(p.width > 0 ? p.width : 361, 393), height: p.height > 0 ? p.height : 300 });
  const hasCanvas = () => { let any = false; everywhere((n) => { any = any || n.on.includes("draw"); }); return any; };
  // All that using something can have changed. Nil if that can't be told, as in a game, where it may be what's drawn.
  const evidence = () => { try { return hasCanvas() ? null : JSON.stringify([s, ui, open, page.tree, page.screens]) + effects; } catch { return null; } };

  const tell = () => doing(JSON.stringify({ sure: true, what: "", cause: "", day, whose: life.whose, trail: trail.slice(-4) }));
  // Where a button has worked. Only buttons, because a row may do nothing until the person is choosing some. A square that's taken does nothing, but it did before that.
  const works = new Set();
  function use(action) {
    const record = tried.get(action.name) ?? { times: 0, worked: false, tap: action.event === "tap" && action.node.kind === "Button", ids: new Set() };
    record.times++; tried.set(action.name, record);
    const args = action.path ? [] : given(action);
    if (!args || late()) return;
    // Whatever it still waits for may turn up on another screen now.
    asked = null;
    if (action.touches) life.paged = true;
    const before = record.tap && !record.worked ? evidence() : null, had = found.size;
    trail.push(action.touches ? `${JSON.stringify(tag(JSON.stringify(args[0] ?? null)))} sent as ${action.name}` : action.event === "change" ? `${action.name.slice(0, -7)} to ${JSON.stringify(typeof args[0] === "string" ? tag(args[0]) : args[0])}` : action.name);
    tell();
    attempt(action.name, () => {
      if (action.path) {
        const was = open;
        open = action.path();
        show(wheel.navigate(JSON.stringify(open)));
        if (page.problem) open = was;
      }
      for (const arg of args) {
        show(arg === undefined ? wheel.call(`${action.node.id}:${action.event}`) : wheel.call(`${action.node.id}:${action.event}`, JSON.stringify(arg)));
        if (page.problem) break;
      }
    });
    if (before === null || page.problem || found.size > had || evidence() !== before) { record.worked = true; if (action.node) works.add(action.node.id); } else record.ids.add(action.node.id);
  }

  function step() {
    const all = reachable(), isMain = (a) => a.event === "submit" || a.node?.props.style === "main";
    // Someone with a form in front of them mostly fills it in and presses its button.
    const blanks = all.filter((a) => a.event === "change" && /^Text/.test(a.node.kind) && !a.node.props.value);
    if (blanks.length && random() < 0.5) {
      // What's on the screen can change with each one.
      for (const { name } of blanks.slice(0, 6)) { const blank = reachable().find((a) => a.name === name && a.event === "change" && !a.node.props.value); if (blank) use(blank); }
      const next = reachable(), button = pick(next.filter(isMain)) ?? next.find((a) => a.node?.kind === "Button" && /\.(toolbar|bottom)\b/.test(a.node.id));
      if (button) use(button);
      return;
    }
    // People seldom delete things, mostly press the main button, and otherwise try what they've tried least.
    const rare = (a) => a.event === "remove" || a.node?.props.destructive;
    const choices = all.filter((a) => !rare(a) || random() < (tried.has(a.name) ? 0.01 : 0.15)), main = choices.filter(isMain);
    let best = null, least = Infinity;
    for (const a of main.length && random() < 0.35 ? main : choices) { const score = (tried.get(a.name)?.times ?? 0) + random() * 3; if (score < least) { least = score; best = a; } }
    if (best && flips.has(best.name) && !timers.size && !calls.length && random() < 0.5) bothWays(best); else if (best) use(best);
  }

  // What the phone and the services answer. Now and then a connection is slow, or drops.
  function answer() {
    let failed = false;
    const ask = asks.shift(), some = random() < 0.8 ? calls.splice(0) : [];
    for (const call of some) attempt("An answer from a connection", () => {
      const shared = (l) => Object.keys(call.args).filter((k) => JSON.stringify(l.arguments?.[k]) === JSON.stringify(call.args[k])).length;
      const text = call.text ?? looks.filter((l) => l.tool === call.tool).sort((a, b) => shared(b) - shared(a))[0]?.text;
      if (text !== undefined && random() < 0.85) call.yes(text); else { blame = call.what; call.no(DROPPED); failed = true; }
    });
    // What it asks for next is still because of what was pressed.
    if (some.length) now = some[some.length - 1].what;
    // Something on the screen may say that it's waiting. With nothing more to wait for, that has to go.
    if (failed && asked && (asked.before ? asked.before !== drawing() : showsWaiting())) dropped = { what: asked.what, waiting: drawing() };
    if (ask && random() < 0.7) { const name = `Agree to "${tag(ask.title)}"`; trail.push(name); attempt(name, () => ask.fn("")); }
    if (some.length || ask) stale = true;
    return some.length > 0 || !!ask;
  }

  function wait(seconds) {
    const until = clock + seconds * 1000;
    for (let i = 0; i < 4 && timers.size && !late(); i++) {
      const [id, t] = [...timers].sort((a, b) => a[1].at - b[1].at)[0];
      if (t.at > until) break;
      // The last one stands for all that would have come after it.
      clock = Math.max(clock, i === 3 ? until : t.at);
      if (t.repeats) t.at = clock + t.seconds * 1000; else timers.delete(id);
      attempt("A timer", () => show(wheel.fire(id)));
    }
    clock = Math.max(clock, until);
  }

  function redraw() {
    stale = false;
    attempt("Drawing the screen", () => show(wheel.render()));
  }
  function inspect() {
    redraw();
    if (late()) return;
    const before = JSON.stringify(s);
    attempt("Drawing the screen", () => wheel.render());
    if (JSON.stringify(s) !== before) note(true, "view changes the saved data each time it draws. Only handlers may change it");
    lost(s, "s");
  }

  function play() {
    const games = [];
    everywhere((n) => { if (n.on.includes("draw")) games.push(n); });
    if (!games.length || late()) return;
    for (const { id, props } of games) attempt("Drawing the canvas", () => {
      const { width, height } = size(props);
      for (let i = 0; i < 20 && !late(); i++) { clock += 16; time += 1 / 60; if (/"at":\[[^\]]*null/.test(wheel.frame(id, width, height, time))) note(true, "The canvas draws something at a place that isn't a number"); }
    });
    redraw();
  }

  // A button that turns into its opposite, such as "Switch to kilograms". Pressing it twice should change nothing.
  const flips = new Set();
  function bothWays({ name, node }) {
    const was = node.props.text, copy = () => JSON.parse(JSON.stringify(s)), start = copy();
    const label = () => { let text = null; walk(page.tree, (n) => { if (n.id === node.id) text = n.props.text ?? null; }); return text; };
    const press = () => { trail.push(name); tell(); show(wheel.call(`${node.id}:tap`)); return !page.problem && !asks.length; };
    const amount = (x) => typeof x === "string" && /^[\d.,]*$/.test(x) ? parseFloat(x.replace(",", ".")) || 0 : x;
    // A number that went somewhere and came back a little off. One that only went up is a count.
    const drift = (a, between, b, path) => {
      if (plain(a) && plain(b)) { for (const k of Object.keys(a)) { const d = drift(a[k], between?.[k], b[k], Array.isArray(a) ? `${path}[]` : at(path, k)); if (d) return d; } return null; }
      const [x, y, z] = [a, between, b].map(amount), off = Math.abs(z - x);
      return off > 0 && off <= Math.abs(x) / 4 && Math.abs(y - x) > off * 2 && x < 1e9 ? `${path} goes from ${JSON.stringify(a)} to ${JSON.stringify(b)}` : null;
    };
    attempt(name, () => {
      if (!press() || !was || !label() || label() === was) return;
      flips.add(name);
      const between = copy(), change = press() && label() === was && drift(start, between, copy(), "s");
      if (change) note(false, `Pressing ${name} and then pressing it again doesn't undo it: ${change}`, `Pressing ${name} and then`);
    });
  }
  // Each button gets an app that was just opened, because it can keep things of its own outside its data.
  function thereAndBack(from) {
    if (timers.size || calls.length) return;
    const again = () => { life.saved = from; launch(); }, isButton = (a) => a.node?.kind === "Button" && a.event === "tap";
    for (const name of [...new Set(reachable().filter(isButton).map((a) => a.name))].slice(0, 20)) {
      if (late()) break;
      again();
      const button = page && reachable().find((a) => isButton(a) && a.name === name);
      if (button) bothWays(button);
    }
    again();
  }

  // MARK: The month

  let visit = 0, left = 0;
  clock = morning(1);
  const visiting = () => {
    left--;
    // What an app awaits arrives once this call is over, so it's drawn in the next one.
    if (stale) redraw();
    if (dropped && !calls.length && !asks.length && ![...timers.values()].some((t) => !t.repeats) && drawing() === dropped.waiting) note(false, `When a connection fails ${failing(dropped.what)}, the screen stays as it was while it waited`, "stays as it was while it waited");
    dropped = null;
    if (!calls.length) asked = null;
    if (answer()) return;
    step();
    if (left % 4 === 0 && !late()) inspect();
    play();
    wait(pick([1, 5, 40, 400]));
  };
  const turn = () => {
    began = RealDate.now();
    // Something nobody thought of here says nothing about the app.
    if (left > 0) { try { visiting(); } catch {} return true; }
    // Both open it every day. The long wait after that can pass midnight.
    if (visit >= Math.max(2, lives.length)) { visit = 0; DAYS.shift(); if (DAYS.length) clock = Math.max(clock, morning(DAYS[0])); }
    if (!DAYS.length || !lives.length) return false;
    if (visit > 0) clock += pick([1, 4, 9]) * 36e5;
    day = DAYS[0];
    life = lives[visit % lives.length];
    visit++;
    const from = life.saved;
    launch();
    try { if (page && visit <= lives.length) thereAndBack(from); } catch {}
    if (!page) { lives.splice(lives.indexOf(life), 1); return true; }
    left = STEPS;
    try { play(); } catch {}
    return true;
  };
  const report = () => {
    for (const slip of slips) {
      const { k, verb, path, like } = slip;
      if ((verb === "reads" ? there : readings).get(path).has(k)) continue;
      ({ day, life, trail } = slip);
      note(false, `The code ${verb} ${path}.${k}, ${like ? `but there is only ${at(path, like)}` : "which nothing reads"}`);
    }
    for (const [name, t] of tried) if (t.tap && t.times > 4 && !t.worked && ![...t.ids].some((id) => works.has(id))) { trail = []; note(false, `Pressing ${name} never does anything`); }
    return told();
  };
  // Not left where the app could have something of the same name.
  return { turn, report, get day() { return day; } };
})(globalThis);
