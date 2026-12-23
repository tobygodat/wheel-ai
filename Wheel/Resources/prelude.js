// The whole surface a mini app can touch. It runs in a bare JavaScriptCore context: no DOM, no
// network, no files. `__host` is the only way out, and Swift decides what each call may do.
(function (g) {
  "use strict";
  const host = g.__host;
  delete g.__host;

  const CONTAINERS = ["VStack", "HStack", "ZStack", "Grid"];
  const LAZY = ["Link", "Sheet"];
  const KINDS = [
    ...CONTAINERS, ...LAZY,
    "Screen", "Tabs", "Tab", "Section", "Row", "Card", "Spacer", "Divider",
    "Text", "Icon", "Countdown", "Progress", "Ring", "Chart", "Canvas",
    "Button", "Menu", "TextField", "TextArea", "Toggle", "Slider", "Stepper", "Picker", "DatePicker", "ColorPicker",
  ];
  const ALIASES = { onTap: "tap", onPress: "tap", action: "tap", onChange: "change", onSubmit: "submit", onDelete: "remove", onClose: "close", label: "text", title: "text", icon: "symbol" };

  let def = null, state = {}, ui = {}, saved = "", open = new Set(), handlers = {}, screens = {}, timers = {}, nextTimer = 1, nextId = null;

  const isNode = (x) => x !== null && typeof x === "object" && x.__node === true;

  function node(kind, args) {
    const n = { __node: true, kind, props: {}, kids: [] };
    const words = [];
    const add = (a) => {
      if (a === null || a === undefined || a === false || a === true) return;
      if (Array.isArray(a)) return a.forEach(add);
      if (isNode(a)) return n.kids.push(a);
      if (typeof a === "function") { n.props[LAZY.includes(kind) ? "to" : "tap"] = a; return; }
      if (typeof a === "object") { for (const k in a) n.props[ALIASES[k] ?? k] = a[k]; return; }
      if (CONTAINERS.includes(kind)) n.kids.push(node("Text", [a]));
      else words.push(String(a));
    };
    args.forEach(add);
    if (words.length && n.props.text === undefined) n.props.text = words.shift();
    if (words.length && n.props.detail === undefined) n.props.detail = words.shift();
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
  const glance = () => (def.glance ? String(def.glance(state) ?? "") : null);

  function commit() {
    handlers = {}; screens = {};
    const tree = flatten(asScreen(def.view(state, ui)), "");
    const text = JSON.stringify(state);
    const changed = text !== saved;
    saved = text;
    return JSON.stringify({ tree, screens, state: changed ? text : null, glance: glance() });
  }

  const report = (e) => host.fail(String((e && e.message) || e), (e && e.line) || 0);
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
  g.confirm = (o, fn) => host.ask(String(o.title ?? ""), String(o.message ?? ""), String(o.action ?? "OK"), !!o.destructive, fn);
  const wait = (start) => new Promise((resolve, reject) => start((text) => {
    try { resolve(JSON.parse(text)); } catch { resolve(text); }
  }, (message) => reject(new Error(message))));
  g.get = (url) => wait((yes, no) => host.get(String(url), yes, no));
  g.tool = (connector, name, args) => wait((yes, no) => host.tool(String(connector), String(name), JSON.stringify(args ?? {}), yes, no));
  g.open = (url) => host.open(String(url));
  const timer = (seconds, repeats, fn) => {
    const id = nextTimer++;
    timers[id] = { fn, repeats };
    host.timer(id, Math.max(0.05, Number(seconds) || 0), repeats);
    return () => { if (delete timers[id]) host.cancel(id); };
  };
  g.every = (seconds, fn) => timer(seconds, true, fn);
  g.after = (seconds, fn) => timer(seconds, false, fn);
  g.now = () => Date.now();
  // The rehearsal repeats the same taps many times, and the things they make need the same ids every time.
  g.uid = () => nextId === null ? Math.random().toString(36).slice(2, 10) : "new" + nextId++;
  g.day = (when = Date.now()) => {
    const d = new Date(when);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  };
  // "2026-12-22" alone would be read as UTC and land on the day before in the Americas.
  const date = (x) => new Date(typeof x === "string" && /^\d{4}-\d\d-\d\d$/.test(x) ? x + "T00:00" : x);
  const STYLES = {
    short: { month: "short", day: "numeric" }, medium: { month: "short", day: "numeric", year: "numeric" },
    long: { weekday: "long", month: "long", day: "numeric" }, weekday: { weekday: "short" }, month: { month: "long", year: "numeric" },
    time: { hour: "numeric", minute: "2-digit" }, full: { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" },
  };
  g.fmt = {
    number: (n, digits = 0) => Number(n).toLocaleString(undefined, { minimumFractionDigits: digits, maximumFractionDigits: digits }),
    money: (n, currency = "USD") => Number(n).toLocaleString(undefined, { style: "currency", currency }),
    percent: (n, digits = 0) => Number(n).toLocaleString(undefined, { style: "percent", maximumFractionDigits: digits }),
    date: (x, style = "short") => date(x).toLocaleString(undefined, STYLES[style] ?? STYLES.short),
    duration: (seconds) => {
      const s = Math.max(0, Math.round(seconds)), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
      return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s % 60).padStart(2, "0");
    },
  };

  // MARK: What Swift calls

  const wheel = (g.__wheel = {
    start(text) {
      load(text);
      ui = { ...(def.ui ?? {}) };
      const first = commit();
      if (def.appear) { settle(def.appear(state, ui)); return commit(); }
      return first;
    },
    // Just the line for the library, without opening the app.
    glance(text) { load(text); return glance() ?? ""; },
    info: () => JSON.stringify({ name: String(def?.name ?? ""), symbol: String(def?.icon?.symbol ?? ""), color: String(def?.icon?.color ?? "") }),
    call(id, arg) {
      const fn = handlers[id];
      if (fn) settle(fn(arg === undefined ? undefined : JSON.parse(arg)));
      return commit();
    },
    fire(id) {
      const t = timers[id];
      if (!t) return null;
      if (!t.repeats) delete timers[id];
      settle(t.fn());
      return commit();
    },
    navigate(ids) { open = new Set(JSON.parse(ids)); return commit(); },
    render: commit,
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
    // Returns the errors, so the agent hears about a broken button before the user does.
    rehearse() {
      const start = JSON.stringify(state), look = JSON.stringify(ui), problems = new Set(), end = Date.now() + 2000;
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
        walk(page.tree); Object.values(page.screens).forEach(walk);
        const work = (key, what, step) => {
          if (visited.has(key) || visited.size > 400 || Date.now() > end) return;
          visited.add(key);
          if (attempt(what, () => { replay(trail); step(); }) && trail.length < 4) queue.push([...trail, step]);
        };
        for (const n of all) {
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
      return JSON.stringify([...problems].slice(0, 12));
    },
  });
})(globalThis);
