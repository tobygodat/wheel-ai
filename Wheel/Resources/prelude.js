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

  let def = null, state = {}, ui = {}, saved = "", open = new Set(), handlers = {}, screens = {}, timers = {}, nextTimer = 1, nextId = null, visits = [], views = [], reminded = null, drawn = null, fault = null;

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
    const old = text ? JSON.parse(text) : null;
    saved = text || "";
    const fresh = JSON.parse(JSON.stringify(def.state ?? {}));
    state = old ? { ...fresh, ...old } : fresh;
    if (old && def.migrate) state = def.migrate(state) ?? state;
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
  g.uid = () => nextId === null ? Math.random().toString(36).slice(2, 10) : "new" + nextId++;

  // MARK: What Swift calls

  const wheel = (g.__wheel = {
    start(text) {
      load(text);
      ui = { ...(def.ui ?? {}) };
      const first = commit();
      if (def.appear) { settle(def.appear(state, ui)); reminded = null; return commit(); }
      return first;
    },
    // Just the line for the library and the reminders, without opening the app.
    glance(text) { load(text); return JSON.stringify({ line: glance() ?? "", reminders: reminders() }); },
    // The data as this code has it, for another app to read.
    data(text) { load(text); return JSON.stringify(state); },
    // Made-up data for pictures of the app in use. The person's own app never sees it.
    sample() {
      if (!def?.sample) return null;
      const data = def.sample();
      if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("sample() must return data in the shape of state");
      return JSON.stringify({ ...def.state, ...data });
    },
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
