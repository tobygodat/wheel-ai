// The whole surface a mini app can touch. It runs in a bare JavaScriptCore context: no DOM, no
// network, no files. `__host` is the only way out, and Swift decides what each call may do.
(function (g) {
  "use strict";
  const host = g.__host, common = g.__common;
  delete g.__host; delete g.__common;

  const CONTAINERS = ["VStack", "HStack", "ZStack", "Grid"];
  const LAZY = ["Link", "Sheet"];
  const KINDS = [
    ...CONTAINERS, ...LAZY,
    "Screen", "Tabs", "Tab", "Section", "Row", "Card", "Spacer", "Divider",
    "Text", "Icon", "Countdown", "Progress", "Ring", "Chart", "Canvas", "Page",
    "Button", "Menu", "TextField", "TextArea", "Toggle", "Slider", "Stepper", "Picker", "DatePicker", "ColorPicker",
  ];
  const ALIASES = { onTap: "tap", onPress: "tap", action: "tap", onChange: "change", onSubmit: "submit", onDelete: "remove", onClose: "close", label: "text", title: "text", icon: "symbol" };

  let def = null, state = {}, ui = {}, saved = "", open = new Set(), handlers = {}, screens = {}, timers = {}, nextTimer = 1, nextId = null, visits = [], views = [], reminded = null, drawn = null, fault = null, moving = null;

  const isNode = (x) => x !== null && typeof x === "object" && x.__node === true;

  function node(kind, args) {
    const n = { __node: true, kind, props: {}, kids: [] };
    const words = [];
    const add = (a) => {
      if (a === null || a === undefined || a === false || a === true) return;
      if (Array.isArray(a)) return a.forEach(add);
      if (isNode(a)) return n.kids.push(a);
      if (typeof a === "function") { n.props[LAZY.includes(kind) ? "to" : "tap"] = a; return; }
      if (typeof a === "object") { for (const k in a) n.props[kind === "Page" ? k : ALIASES[k] ?? k] = a[k]; return; }
      if (CONTAINERS.includes(kind)) n.kids.push(node("Text", [a]));
      else words.push(String(a));
    };
    args.forEach(add);
    if (words.length && n.props.text === undefined) n.props.text = words.shift();
    if (words.length && n.props.detail === undefined) n.props.detail = words.shift();
    if (kind === "Page") n.props.part ??= n.props.text;
    return n;
  }
  for (const kind of KINDS) g[kind] = (...args) => node(kind, args);

  // Turns the tree into plain data. Functions stay here, filed under a path that is stable from
  // one render to the next, so SwiftUI keeps focus, scroll position and animations.
  function flatten(n, path) {
    const out = { id: path, kind: n.kind, props: {}, kids: [], slots: {}, on: [] };
    const on = (name, fn) => { handlers[path + ":" + name] = fn; out.on.push(name); };
    for (const name in n.props) {
      const v = n.props[name];
      if (v === undefined || v === null || name === "id") continue;
      if (name === "bind") {
        const [target, key] = v;
        out.props.value = target[key] ?? null;
        const numeric = typeof target[key] === "number";
        const after = n.props.change;
        on("change", (x) => { target[key] = numeric && typeof x === "string" ? parseFloat(x) || 0 : x; if (after) return after(x); });
      } else if (name === "to") {
        if (n.kind === "Sheet" ? n.props.open : open.has(path)) screens[path] = flatten(asScreen(v()), path + ">");
      } else if (typeof v === "function") {
        if (name !== "change" || !n.props.bind) on(name, v);
      } else if (isNode(v)) {
        out.slots[name] = [flatten(v, path + "." + name)];
      } else if (Array.isArray(v) && v.some(isNode)) {
        out.slots[name] = v.filter(isNode).map((k, i) => flatten(k, path + "." + name + "/" + (k.props.id ?? i)));
      } else {
        out.props[name] = v;
      }
    }
    // What a page that was brought in keeps goes with the rest of the app's data, under the name it's given.
    if (n.kind === "Page" && n.props.storage) on("#keep", (areas) => {
      const all = (state[n.props.storage] ??= {});
      // Only these, because the names come from the page. One called __proto__ would change every object the app has.
      for (const area of ["local", "storage", "shared", "db"]) for (const key in areas?.[area]) {
        const v = areas[area][key];
        if (key === "__proto__") continue;
        if (v === null) delete all[area]?.[key]; else (all[area] ??= {})[key] = v;
      }
    });
    const seen = new Set();
    // Counted without the ones that have ids, so a field keeps its place when a list above it grows.
    let loose = 0;
    n.kids.forEach((k, i) => {
      let key = String(k.props.id ?? loose++);
      if (seen.has(key)) key += "#" + i;
      seen.add(key);
      out.kids.push(flatten(k, path + "/" + key));
    });
    return out;
  }
  const asScreen = (n) => {
    if (!isNode(n)) throw new Error("Expected a Screen, got " + (n === null ? "null" : typeof n));
    return n.kind === "Screen" || n.kind === "Tabs" ? n : node("Screen", [n]);
  };

  function load(text) {
    if (!def) throw new Error("The code never called app({...})");
    saved = text || "";
    state = bring(text);
  }
  // The data in `text` the way this code has it.
  function bring(text) {
    const fresh = JSON.parse(JSON.stringify(def.state ?? {}));
    if (!text) return fresh;
    const data = { ...fresh, ...JSON.parse(text) };
    if (!def.migrate) return data;
    const first = Math.max(0, ...[...text.matchAll(/"m(\d{1,9})"/g)].map(([, n]) => Number(n) + 1)), again = JSON.stringify(data);
    const move = (x) => { moving = first; return def.migrate(x) ?? x; };
    try {
      const next = move(data), given = new Set(Array.from({ length: moving - first }, (_, i) => "m" + (first + i)));
      return given.size ? settled(next, anywhere(() => move(JSON.parse(again))), given) : next;
    } finally { moving = null; }
  }
  // Runs `fn` as if it were always the same moment, on nobody's phone in particular. Nothing if that doesn't work.
  function anywhere(fn) {
    const { Date, me } = g, { random } = Math, at = 17e11;
    g.Date = new Proxy(Date, { construct: (_, args) => new Date(...(args.length ? args : [at])), apply: () => String(new Date(at)), get: (_, k) => (k === "now" ? () => at : Date[k]) });
    g.me = () => "me"; Math.random = () => 0.5;
    try { return fn(); } catch { return null; } finally { g.Date = Date; g.me = me; Math.random = random; }
  }
  // Phones that use an app together each move the data to its new shape for themselves. So the ids that were given out
  // meanwhile are made from what the things are: the same thing gets the same one everywhere, and another thing another one.
  // What they are is read from `twin`, which was moved the same way without the time and the phone in it.
  function settled(data, twin, given) {
    const found = new Map(), alike = new Map(), names = new Map(), times = new Map(), shape = (x) => JSON.stringify(Object.keys(x).sort());
    const look = (x) => {
      if (!plain(x)) return;
      if (!Array.isArray(x) && given.has(x.id) && !found.has(x.id)) { found.set(x.id, x); alike.set(shape(x), (alike.get(shape(x)) ?? 0) + 1); }
      Object.values(x).forEach(look);
    };
    look(twin); look(data);
    for (const [id, x] of found) {
      // The one thing that all the rest was put in is the same one, whatever it's called by now.
      const isWhole = alike.get(shape(x)) === 1 && Object.values(x).some(plain);
      const what = digest(isWhole ? shape(x) : JSON.stringify(Object.keys(x).sort().filter((k) => !plain(x[k]) && !given.has(x[k])).map((k) => [k, x[k]]))), n = times.get(what) ?? 0;
      times.set(what, n + 1);
      names.set(id, "w" + what + (n ? "-" + n : ""));
    }
    const name = (x) => typeof x === "string" ? names.get(x) ?? x : !plain(x) ? x : Array.isArray(x) ? x.map(name) : Object.fromEntries(Object.entries(x).map(([k, v]) => [names.get(k) ?? k, name(v)]));
    return name(data);
  }
  function digest(text) {
    let a = 5381, b = 52711;
    for (let i = 0; i < text.length; i++) { const c = text.charCodeAt(i); a = Math.imul(a, 33) ^ c; b = (Math.imul(b, 31) + c) | 0; }
    return (a >>> 0).toString(36) + (b >>> 0).toString(36);
  }

  // MARK: Going back

  const plain = (x) => x !== null && typeof x === "object" && (Array.isArray(x) || Object.getPrototypeOf(x) === Object.prototype);
  // Every list and object in `x`, with what's in it. Putting that back leaves each one the same thing. A handler that's
  // still waiting can be holding on to it, and `ui` can point at something in the data.
  function snap(x, found = new Map()) {
    if (plain(x) && !found.has(x)) { found.set(x, Array.isArray(x) ? [...x] : { ...x }); Object.values(x).forEach((v) => snap(v, found)); }
    return found;
  }
  function restore(found) {
    for (const [now, then] of found) {
      if (Object.isFrozen(now)) continue;
      if (Array.isArray(now)) { now.length = 0; then.forEach((v) => now.push(v)); } else { Object.keys(now).forEach((k) => delete now[k]); Object.assign(now, then); }
    }
  }
  // Puts the data back to how it was last drawn, and draws that again. `whole` puts the rest back too.
  function undo(e, whole) {
    try {
      restore(drawn.state);
      if (whole) restore(drawn.ui);
      for (const id in timers) if (!drawn.timers[id]) stop(Number(id));
      if (whole) for (const id in drawn.timers) if (!timers[id]) { timers[id] = drawn.timers[id]; host.timer(Number(id), timers[id].seconds, timers[id].repeats); }
      return commit({ message: String(e), line: (e && e.line) || 0, undone: whole });
    } catch { throw e; }
  }
  // Runs what a tap or a timer set off. If it breaks, the app goes back to how it was before that, and stays open.
  function run(fn, whole = true) {
    try { settle(fn()); return commit(); } catch (e) { return undo(e, whole); }
  }

  // MARK: Several phones

  const named = (x) => plain(x) && !Array.isArray(x) && (typeof x.id === "string" || typeof x.id === "number");
  // Makes `now` the same as `next`, and keeps as many of the things in it as it can, because a handler that is still waiting
  // holds on to them. Something in a list is the same thing if it has the same id, wherever it is by then. One that was in
  // two places is two things from here on, as it would be after opening the app again.
  function fill(now, next, used = new Set()) {
    const was = { ...now };
    if (Array.isArray(now) && [...now, ...next].every(named)) {
      const old = new Map(now.map((x) => [x.id, x]));
      next.forEach((x, i) => { was[i] = old.get(x.id); old.delete(x.id); });
    }
    for (const k of Object.keys(now)) delete now[k];
    if (Array.isArray(now)) now.length = next.length;
    for (const k of Object.keys(next)) {
      const same = plain(was[k]) && plain(next[k]) && Array.isArray(was[k]) === Array.isArray(next[k]) && !used.has(was[k]);
      if (same) { used.add(was[k]); fill(was[k], next[k], used); }
      now[k] = same ? was[k] : next[k];
    }
  }

  const own = (o, k) => (Object.hasOwn(o, k) ? o[k] : undefined);
  const same = (a, b) => a === b || (plain(a) && plain(b) && Array.isArray(a) === Array.isArray(b) && Object.keys(a).length === Object.keys(b).length
    && Object.keys(a).every((k) => Object.hasOwn(b, k) && same(a[k], b[k])));
  // What two people did to `base`, together. Where they changed the same thing, `a` counts.
  function blend(a, b, base) {
    if (same(a, b) || same(a, base)) return b;
    if (same(b, base) || !plain(a) || !plain(b) || Array.isArray(a) !== Array.isArray(b)) return a;
    if (Array.isArray(a)) return blendLists(a, b, Array.isArray(base) ? base : []);
    const was = plain(base) && !Array.isArray(base) ? base : {}, out = {};
    for (const k of new Set([...Object.keys(b), ...Object.keys(a)])) {
      const v = k === "__proto__" ? undefined : blend(own(a, k), own(b, k), own(was, k));
      if (v !== undefined) out[k] = v;
    }
    return out;
  }
  function blendLists(a, b, base) {
    const index = (list) => new Map(list.map((x) => [x.id, x]));
    if ([...a, ...b, ...base].every(named)) {
      const mine = index(a), theirs = index(b), was = index(base);
      if (mine.size === a.length && theirs.size === b.length) {
        // What either took out is gone. The order is `a`'s if it moved things, and `b`'s if not.
        const stays = (id) => !was.has(id) || (mine.has(id) && theirs.has(id)), kept = (list) => list.map((x) => x.id).filter((id) => was.has(id) && stays(id));
        const [first, second] = same(kept(a), kept(base)) ? [b, a] : [a, b];
        const order = first.map((x) => x.id).filter(stays), placed = new Set(order);
        second.forEach((x, i) => {
          if (placed.has(x.id) || !stays(x.id)) return;
          // Something new goes after whatever it was put after.
          let j = i - 1;
          while (j >= 0 && !placed.has(second[j].id)) j--;
          order.splice(j < 0 ? 0 : order.indexOf(second[j].id) + 1, 0, x.id);
          placed.add(x.id);
        });
        return order.map((id) => blend(mine.get(id) ?? theirs.get(id), theirs.get(id) ?? mine.get(id), was.get(id)));
      }
    }
    // Places that stay where they are, such as the squares of a board. In a list where each thing is there once, one that
    // has turned up somewhere else means the places don't.
    const key = (x) => JSON.stringify(x), were = base.map(key), moved = (list) => list.some((x, i) => { const j = were.indexOf(key(x)); return j >= 0 && j !== i; });
    if (a.length === b.length && a.length === base.length && !(new Set(were).size === were.length && (moved(a) || moved(b)))) return a.map((x, i) => blend(x, b[i], base[i]));
    // Without ids, all there is to go by is what each put in and took out.
    const count = (list) => list.reduce((all, k) => all.set(k, (all.get(k) ?? 0) + 1), new Map()), take = (all, k) => { const n = all.get(k) ?? 0; if (n) all.set(k, n - 1); return n > 0; };
    const change = (list) => { const left = count(were), fresh = list.map((x, i) => [i, x]).filter(([, x]) => !take(left, key(x))); return { fresh, gone: [...left].flatMap(([k, n]) => Array(n).fill(k)) }; };
    const mine = change(a), theirs = change(b), gone = count(mine.gone), out = b.filter((x) => !take(gone, key(x)));
    // If both took out the same thing and put the same in for it, that's one change.
    const both = count(theirs.gone), put = count(theirs.fresh.map(([, x]) => key(x)));
    let shared = mine.gone.filter((k) => take(both, k)).length;
    for (const [i, x] of mine.fresh) if (shared && take(put, key(x))) shared--; else out.splice(Math.min(i, out.length), 0, x);
    return out;
  }

  const glance = () => (def.glance ? String(def.glance(state) ?? "") : null);

  // The notifications the app wants sent, from its data. One that makes no sense is left out, except while
  // checking, when the agent should hear about it.
  function reminders() {
    const list = def.reminders ? def.reminders(state) : [];
    if (!Array.isArray(list)) throw new Error("reminders(state) must return a list");
    return list.flat().filter(Boolean).flatMap((r) => {
      const at = typeof r.at === "string" ? new Date(/^\d{4}-\d\d-\d\d$/.test(r.at) ? r.at + "T09:00" : r.at.replace(" ", "T")).getTime() : Number(r.at);
      const missing = !r.title ? "a title" : !(at > 1e11) ? `a time it can use: \`at\` is ${JSON.stringify(r.at)}, not milliseconds or "2026-12-24 09:00"`
        : r.every && !["day", "week", "month", "year"].includes(r.every) ? "`every` to be day, week, month or year" : null;
      if (missing && nextId !== null) throw new Error(`The reminder ${JSON.stringify(r.title ?? r.id ?? "")} needs ${missing}`);
      return missing ? [] : [{ id: String(r.id ?? r.title), at, title: String(r.title), body: r.body ? String(r.body) : null, every: r.every || null }];
    });
  }

  function commit(problem = null) {
    handlers = {}; screens = {};
    const tree = flatten(asScreen(def.view(state, ui)), "");
    const text = JSON.stringify(state), wanted = reminders(), list = JSON.stringify(wanted), line = glance();
    const changed = text !== saved, moved = list !== reminded;
    saved = text; reminded = list;
    // Nothing has failed by now, so this is what a failure goes back to.
    drawn = { state: snap(state), ui: snap(ui), timers: { ...timers } };
    return JSON.stringify({ tree, screens, state: changed ? text : null, glance: line, reminders: moved ? wanted : null, problem });
  }

  // For what goes wrong after a wait, when nothing is there to catch it. The next drawing tells.
  const report = (e) => { fault = { e, whole: false }; host.fail(String((e && e.message) || e), (e && e.line) || 0); };
  const settle = (r) => { if (r && typeof r.then === "function") r.then(null, report); };

  // MARK: What an app calls

  g.app = (d) => {
    if (typeof d.view !== "function") throw new Error("app({...}) needs a view(state, ui) function");
    def = d;
  };
  g.haptic = (kind = "light") => host.haptic(String(kind));
  g.copy = (text) => host.copy(String(text));
  g.share = (text) => host.share(String(text));
  g.back = () => host.back();
  g.notice = (title, message = "") => host.ask(String(title), String(message), "", false, null);
  g.confirm = (o, fn) => host.ask(String(o.title ?? ""), String(o.message ?? ""), String(o.action ?? "OK"), !!o.destructive, () => {
    try { settle(fn()); } catch (e) { report(e); fault.whole = true; }
  });
  const wait = (start) => new Promise((resolve, reject) => start((text) => {
    try { resolve(JSON.parse(text)); } catch { resolve(text); }
  }, (message) => reject(new Error(message))));
  g.get = (url) => wait((yes, no) => host.get(String(url), yes, no));
  g.tool = (connector, name, args) => wait((yes, no) => host.tool(String(connector), String(name), JSON.stringify(args ?? {}), yes, no));
  const me = String(host.me ?? "me");
  g.me = () => me;
  g.other = (id) => wait((yes, no) => host.other(String(id), yes, no));
  g.open = (url) => host.open(String(url));
  const stop = (id) => { delete timers[id]; host.cancel(id); };
  const timer = (seconds, repeats, fn) => {
    const id = nextTimer++;
    seconds = Math.max(0.05, Number(seconds) || 0);
    timers[id] = { fn, repeats, seconds };
    host.timer(id, seconds, repeats);
    return () => stop(id);
  };
  g.every = (seconds, fn) => timer(seconds, true, fn);
  g.after = (seconds, fn) => timer(seconds, false, fn);
  Object.assign(g, common);
  // The rehearsal repeats the same taps many times, and the things they make need the same ids every time.
  g.uid = () => moving !== null ? "m" + moving++ : nextId === null ? Math.random().toString(36).slice(2, 10) : "new" + nextId++;

  // MARK: What Swift calls

  const wheel = (g.__wheel = {
    start(text) {
      load(text);
      ui = { ...(def.ui ?? {}) };
      const first = commit();
      if (!def.appear) return first;
      settle(def.appear(state, ui));
      // The first drawing isn't shown, so whatever was new in it is still new.
      reminded = null; saved = text || "";
      return commit();
    },
    // Just the line for the library and the reminders, without opening the app.
    glance(text) { load(text); return JSON.stringify({ line: glance() ?? "", reminders: reminders() }); },
    // Works in what another phone did since `base`.
    merge(text, base, winning) {
      const there = JSON.parse(text), here = JSON.parse(JSON.stringify(state)), was = JSON.parse(base);
      const next = winning ? blend(there, here, was) : blend(here, there, was);
      if (!plain(next) || Array.isArray(next)) throw new Error("That isn't this app's data");
      fill(state, next);
      try { return commit(); } catch (e) { return undo(e, true); }
    },
    mix: (first, second, base) => JSON.stringify(blend(JSON.parse(first), JSON.parse(second), JSON.parse(base))),
    // Data as this code has it, for another app to read or from another phone. What's open stays as it is.
    data(text) {
      if (!def) throw new Error("The code never called app({...})");
      const data = text ? JSON.parse(text) : {};
      if (!plain(data) || Array.isArray(data)) throw new Error("That isn't this app's data");
      return JSON.stringify(bring(text));
    },
    // Made-up data for pictures of the app in use. The person's own app never sees it.
    sample() {
      if (!def?.sample) return null;
      const data = def.sample();
      if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("sample() must return data in the shape of state");
      return JSON.stringify({ ...def.state, ...data });
    },
    saved: (name) => JSON.stringify(state[name] ?? {}),
    info: () => JSON.stringify({ name: String(def?.name ?? ""), symbol: String(def?.icon?.symbol ?? ""), color: String(def?.icon?.color ?? ""), theme: def?.theme ?? {} }),
    call(id, arg) {
      const fn = handlers[id];
      return run(() => fn && fn(arg === undefined ? undefined : JSON.parse(arg)));
    },
    fire(id) {
      const t = timers[id];
      if (!t) return commit();
      if (!t.repeats) delete timers[id];
      return run(() => {
        // One that breaks would only break again the next time.
        try { return t.fn(); } catch (e) { stop(id); throw e; }
      }, false);
    },
    navigate(ids) {
      const was = open;
      open = new Set(JSON.parse(ids));
      try { return commit(); } catch (e) { open = was; return undo(e, true); }
    },
    render() {
      const f = fault;
      fault = null;
      return f ? undo(f.e, f.whole) : commit();
    },
    // One frame of a Canvas. Drawing is recorded as a flat list and replayed natively.
    frame(id, width, height, time) {
      const draw = handlers[id + ":draw"];
      if (!draw) return "[]";
      const ops = [];
      const o = (x) => ({ fill: x?.fill ?? (x?.stroke ? null : "primary"), stroke: x?.stroke ?? null, width: x?.width ?? 1, opacity: x?.opacity ?? 1 });
      draw({
        width, height, time,
        rect: (x, y, w, h, s) => ops.push({ op: "rect", at: [x, y, w, h, s?.radius ?? 0], ...o(s) }),
        circle: (x, y, r, s) => ops.push({ op: "circle", at: [x, y, r], ...o(s) }),
        line: (points, s) => ops.push({ op: "line", at: points.flat(), closed: !!s?.closed, ...o({ stroke: "primary", ...s }) }),
        text: (text, x, y, s) => ops.push({ op: "text", at: [x, y, s?.size ?? 17], text: String(text), weight: s?.weight ?? "regular", ...o({ fill: s?.color ?? "primary" }) }),
        symbol: (name, x, y, s) => ops.push({ op: "symbol", at: [x, y, s?.size ?? 24], text: String(name), ...o({ fill: s?.color ?? "primary" }) }),
      });
      return JSON.stringify(ops);
    },
    // Opens every link and sheet and works every control once, nearest first, each from the same starting
    // point. Running out of time then only costs the controls that are furthest in.
    // Returns the errors, so the agent hears about a broken button before the user does, and every page it
    // came across, so those can be tried too, with a way back to one of each kind of screen that opens.
    rehearse() {
      const start = JSON.stringify(state), look = JSON.stringify(ui), problems = new Set(), end = Date.now() + 2000, pages = new Map(), opened = new Map();
      const reset = () => { state = JSON.parse(start); ui = JSON.parse(look); open = new Set(); timers = {}; };
      // Draws before the first step, because a button works on the data it was drawn with.
      const replay = (trail) => { reset(); nextId = 0; commit(); trail.forEach((step) => step()); };
      const attempt = (what, fn) => { try { fn(); } catch (e) { problems.add(`${what}: ${e.message}${e.line ? ` (line ${e.line})` : ""}`); return false; } return true; };
      const SAMPLE = { change: { TextField: "Test", TextArea: "Test", Toggle: true, Slider: 1, Stepper: 1 }, drag: { x: 10, y: 10, phase: "move" }, move: { from: 0, to: 0 } };
      const visited = new Set(), queue = [[]];
      const explore = (trail) => {
        if (!attempt("Drawing the screen", () => replay(trail))) return;
        const all = [];
        const walk = (n) => { all.push(n); n.kids.forEach(walk); Object.values(n.slots).forEach((s) => s.forEach(walk)); };
        const page = JSON.parse(commit());
        if (page.tree.kind === "Tabs" && !page.tree.kids.length) problems.add("Tabs has no Tab in it, so there's nothing on the screen. Its tabs have to be there whatever the data is.");
        walk(page.tree); Object.values(page.screens).forEach(walk);
        for (const n of all) {
          const screen = page.screens[n.id];
          if (!screen) continue;
          // Every row of a list opens the same kind of screen, so one of them will do. Links without an id are usually different places.
          const list = n.id.replace(/\/[^/]*$/, ""), key = n.kind === "Link" && !/\/\d+$/.test(n.id) ? list : n.id;
          if (!opened.has(key) && [...opened.keys()].filter((k) => k.startsWith(list + "/")).length < 2) opened.set(key, { title: String(screen.props.text || n.props.text || ""), trail });
        }
        const work = (key, what, step) => {
          if (visited.has(key) || visited.size > 400 || Date.now() > end) return;
          visited.add(key);
          if (attempt(what, () => { replay(trail); step(); }) && trail.length < 4) queue.push([...trail, step]);
        };
        for (const n of all) {
          if (n.kind === "Page") {
            // The first of its kind, then a few with other data in them.
            const key = JSON.stringify([n.props.text, n.props.data]);
            if (!pages.has(key) && [...pages.values()].filter((p) => p.name === n.props.text).length < 3) pages.set(key, { id: n.id, name: n.props.text ?? "", trail });
            continue;
          }
          if (n.kind === "Button" && n.props.disabled) continue;
          const name = `${n.kind}${n.props.text ? ` "${n.props.text}"` : ""}`;
          for (const event of n.on) {
            const id = n.id + ":" + event;
            if (event === "draw") { work(id, name, () => wheel.frame(n.id, 300, 300, 0)); continue; }
            if (event === "move" && n.kids.length < 2) continue; // There is nothing to reorder.
            const arg = event === "change" ? (n.props.value === "" ? null : n.props.value) ?? SAMPLE.change[n.kind] : event === "tap" && n.kind === "Canvas" ? { x: 10, y: 10 } : SAMPLE[event];
            // The name is part of the key because a different button can turn up in the same place.
            work(name + id, `${name} ${event}`, () => { const fn = handlers[id]; if (fn) settle(fn(arg)); commit(); });
          }
          if (n.kind === "Link") work(n.id, `Opening ${name}`, () => { open.add(n.id); commit(); });
        }
      };
      while (queue.length && Date.now() < end) explore(queue.shift());
      reset();
      nextId = null;
      const found = [...pages.values()];
      const back = (p) => () => { replay(p.trail); return commit(); };
      visits = found.map(back);
      views = [{ trail: [] }, ...opened.values()].map(back);
      return JSON.stringify({ problems: [...problems].slice(0, 12), pages: found.map(({ id, name }) => ({ id, name })), screens: [...opened.values()].map((s) => s.title) });
    },
    // Goes back to where the rehearsal found a page, ready to be used from there.
    visit: (i) => visits[i](),
    // Goes back to one of the screens it opened, or with 0 to how the app looked before any of it.
    reopen: (i) => views[i](),
  });
})(globalThis);
