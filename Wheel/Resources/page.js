// What a page inside an app can touch. It's a real web page, but nothing in it can leave the phone: the app's
// script is the only thing it can talk to, through `wheel`. A page somebody brought in gets `web.js` on top.
(function (g) {
  "use strict";
  const { common, web, saved } = g.__setup;
  delete g.__setup;
  const port = g.webkit.messageHandlers.wheel;
  // Half of an emoji is a fine thing to have in JavaScript, and nothing outside it can read one.
  const post = (kind, more) => port.postMessage({ kind, ...more, ...(more.value && { value: more.value.replace(/(?<!\\)((?:\\\\)*)\\ud[89a-f][0-9a-f]{2}/g, "$1\ufffd") }) });
  // The content policy and rules stop everything else that could reach the network. They have no say over calls.
  for (const name of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel", "WebTransport"]) { try { delete g[name]; } catch {} g[name] = undefined; }
  const extra = g === g.top ? web?.(g, post, saved) : undefined;

  // WebKit greets a link's server as soon as it's clicked, before anyone can say no. So links never act by
  // themselves: the app hears about them and decides. A click has to pass through here to count, which rules out
  // links that aren't on the page or are hidden inside something. The page can replace any function it likes, so
  // this only uses ones it took before the page began. Frames get it too, or the page could borrow theirs.
  {
    const call = Reflect.apply, get = (type, name) => Object.getOwnPropertyDescriptor(type.prototype, name).get;
    const kind = get(Event, "type"), stoppable = get(Event, "cancelable"), bubbles = get(Event, "bubbles"), again = Event.prototype.initEvent, composed = get(Event, "composed"), path = Event.prototype.composedPath, stop = Event.prototype.preventDefault;
    const connected = get(Node, "isConnected"), parent = get(Node, "parentNode"), root = Node.prototype.getRootNode, view = get(Document, "defaultView"), space = get(Element, "namespaceURI"), read = Element.prototype.getAttribute;
    const listen = EventTarget.prototype.addEventListener, click = HTMLElement.prototype.click, dispatch = EventTarget.prototype.dispatchEvent, attach = Element.prototype.attachShadow;
    const addresses = [get(HTMLAnchorElement, "href"), get(HTMLAreaElement, "href"), get(SVGAElement, "href")];
    // These only work on what they're for, whatever it claims to be.
    const works = (fn, x) => { try { call(fn, x, []); return true; } catch { return false; } };
    const isLink = (x) => works(addresses[0], x) || works(addresses[1], x) || works(addresses[2], x) || works(space, x) && call(space, x, []) === "http://www.w3.org/1998/Math/MathML" && call(read, x, ["href"]) !== null;
    const isOn = (x) => call(connected, x, []);
    // Something that was never put on the page, such as a file button a page makes only to use once.
    const isLoose = (x) => !isLink(x) && call(parent, x, []) === null;
    // A page made for a browser saves files by using a link it never put on the page.
    const follow = (link) => { if (extra && isLink(link) && link.hasAttribute("href")) extra.follow(link); };

    HTMLElement.prototype.click = function () { guard(); if (isOn(this) || isLoose(this)) call(click, this, []); else follow(this); };
    EventTarget.prototype.dispatchEvent = function (event) {
      guard();
      const type = works(connected, this) ? call(kind, event, []) : "";
      if (type === "click" || type === "auxclick") {
        if (isOn(this) ? !call(composed, event, []) && !works(view, call(root, this, [])) : !isLoose(this)) { if (!isOn(this)) follow(this); return true; }
        // One that can't be stopped would get past what comes next.
        if (!call(stoppable, event, [])) call(again, event, [type, call(bubbles, event, []), true]);
      }
      return call(dispatch, this, [event]);
    };
    Element.prototype.attachShadow = function (options) { return call(attach, this, [{ ...options, mode: "open" }]); };
    delete Element.prototype.setHTMLUnsafe; delete ShadowRoot.prototype.setHTMLUnsafe; delete Document.parseHTMLUnsafe;

    const onClick = (event) => {
      const all = call(path, event, []);
      let link;
      for (let i = 0; i < all.length && !link; i++) if (isLink(all[i])) link = all[i];
      if (!link) return;
      // Whatever the page does to the link from here on, WebKit won't act on it.
      call(stop, event, []);
      if (call(kind, event, []) !== "click") return;
      const goal = () => link.getAttribute("href") ?? link.getAttribute("xlink:href");
      if (extra) {
        // The page gets the tap first, and may have its own plans for it.
        let taken = false;
        const take = () => { taken = true; };
        // One written in a tag says so by returning false, which is only heard once it's been through `answered`.
        for (const x of all) if (x.onclick) x.onclick = x.onclick;
        Object.defineProperties(event, { preventDefault: { value: take }, defaultPrevented: { get: () => taken }, returnValue: { get: () => !taken, set: (v) => { if (!v) take(); } } });
        // One in a drawing doesn't have an address as text.
        setTimeout(() => { if (!taken && goal() !== null) extra.follow(typeof link.href === "string" ? link : Object.assign(document.createElement("a"), { href: goal() })); });
        return;
      }
      const to = goal();
      if (to?.startsWith("#")) document.getElementById(to.slice(1))?.scrollIntoView({ behavior: "smooth" });
      else if (to !== null) post("link", { name: new URL(to, document.baseURI).href });
    };
    // WebKit follows a link for a mouse's other buttons as well.
    const guard = () => { call(listen, g, ["click", onClick, true]); call(listen, g, ["auxclick", onClick, true]); };
    guard();
    // Starting a page over takes away everything that was listening to it.
    for (const name of ["open", "write", "writeln"]) {
      const real = Document.prototype[name];
      Document.prototype[name] = function (...all) { try { return call(real, this, name === "open" ? all : all.map((x) => String(x).replace(/shadowrootmode/gi, "data-root"))); } finally { guard(); } };
    }
  }
  if (g !== g.top) return;

  if (!extra) {
    const cant = (why) => () => { throw new Error(why); };
    g.alert = g.confirm = g.prompt = cant("Pages can't open alerts. Send a message and use notice() or confirm() in the app's script.");
    for (const name of ["localStorage", "sessionStorage", "indexedDB"]) Object.defineProperty(g, name, { get: cant("Pages can't store anything. Send it to the app's script to keep it.") });
  }

  const drawers = [];
  let data, arrived = false;
  const wheel = {
    ...common,
    uid: () => Math.random().toString(36).slice(2, 10),
    show(fn) { drawers.push(fn); if (arrived) fn(data); },
    send(name, value) { post("send", { name: String(name), value: JSON.stringify(value ?? null) }); },
    haptic(kind = "light") { post("haptic", { name: String(kind) }); },
  };
  // A page that was brought in may have something of its own called that.
  Object.defineProperty(g, "wheel", { value: Object.freeze(wheel), configurable: !!extra, writable: !!extra });
  // What Swift calls.
  Object.defineProperty(g, "__wheel", { value: Object.freeze({
    take(next) { data = next; arrived = true; for (const fn of drawers) { try { fn(data); } catch (e) { g.reportError(e); } } },
    wear(names) { for (const name in names) document.documentElement.style.setProperty(name, names[name]); },
    answer: extra?.answer,
  }) });

  // WebKit won't say what went wrong in something a page's file does later on. So each of those is watched as it runs.
  let thrown;
  if (extra) {
    const watched = new WeakMap(), first = new WeakMap(), call = Reflect.apply;
    const watch = (fn) => {
      if (typeof fn !== "function") return fn;
      if (!watched.has(fn)) {
        const one = function (...all) { try { return call(fn, this, all); } catch (e) { thrown = e; throw e; } };
        watched.set(fn, one); first.set(one, fn);
      }
      return watched.get(fn);
    };
    const answered = (fn) => {
      if (typeof fn !== "function") return fn;
      const run = watch(fn), one = function (...all) { const out = call(run, this, all); if (out === false) all[0]?.preventDefault?.(); return out; };
      first.set(one, fn);
      return one;
    };
    const { addEventListener: add, removeEventListener: remove } = EventTarget.prototype;
    EventTarget.prototype.addEventListener = function (type, fn, options) { return call(add, this ?? g, [type, watch(fn), options]); };
    EventTarget.prototype.removeEventListener = function (type, fn, options) { return call(remove, this ?? g, [type, watched.get(fn) ?? fn, options]); };
    for (const name of ["setTimeout", "setInterval", "requestAnimationFrame", "queueMicrotask"]) { const real = g[name]; g[name] = (fn, ...more) => real(watch(fn), ...more); }
    for (const on of [HTMLElement.prototype, SVGElement.prototype, Document.prototype, g]) for (const name of Object.getOwnPropertyNames(on)) {
      const old = name.startsWith("on") && Object.getOwnPropertyDescriptor(on, name);
      if (old?.set && old.configurable) Object.defineProperty(on, name, { ...old, get() { const now = call(old.get, this ?? g, []); return first.get(now) ?? now; }, set(fn) { call(old.set, this ?? g, [answered(fn)]); } });
    }
  }

  // Addresses the way they were written.
  const plain = (text) => String(text).replaceAll("wheel-page://app/", "").replaceAll("wheel-page://", "https://");
  const place = (from) => extra ? (/~inline/.test(from) ? "" : plain(from ?? "")) : "";
  g.addEventListener("error", (e) => {
    if (e.target !== g) { const from = e.target?.src || e.target?.href; if (from) post("error", { message: `Couldn't load ${plain(from)}`, line: 0 }); return; }
    // The browser's own note that a resize took two passes. Nothing is wrong.
    if (/ResizeObserver loop/.test(e.message)) return;
    if (extra && e.message === "Script error.") {
      const error = thrown;
      thrown = undefined;
      return post("error", error === undefined ? { message: "Something broke, and WebKit won't say what.", line: 0 } : { message: plain(error?.message ?? error), line: error?.line || 0, file: place(error?.sourceURL) });
    }
    // WebKit won't say what went wrong in code written inside a tag.
    if (e.message === "Script error.") return post("error", { message: "Something broke in an attribute such as onclick=\"…\". Use addEventListener in the script instead, then errors say what they are.", line: 0 });
    post("error", { message: plain(e.error?.message ?? e.message), line: extra || e.filename.startsWith("data:") ? e.lineno : 0, file: place(e.filename) });
  }, true);
  g.addEventListener("unhandledrejection", (e) => post("error", { message: plain(e.reason?.message ?? e.reason), line: e.reason?.line || 0 }));
  g.addEventListener("securitypolicyviolation", (e) => post("blocked", { name: plain(e.blockedURI), value: e.effectiveDirective }));

  // SF Symbols, sized and colored like the text around them.
  customElements.define("sf-symbol", class extends HTMLElement {
    static observedAttributes = ["name", "weight"];
    connectedCallback() { if (!this.hasAttribute("aria-label")) this.setAttribute("aria-hidden", "true"); }
    attributeChangedCallback() {
      const url = `wheel-page://app/symbol/${encodeURIComponent(this.getAttribute("name") ?? "")}/${encodeURIComponent(this.getAttribute("weight") ?? "regular")}`;
      this.style.webkitMask = `url("${url}") center / contain no-repeat`;
    }
  });

  g.addEventListener("DOMContentLoaded", () => {
    let last = -1;
    const measure = () => {
      const root = document.documentElement, height = Math.ceil(Math.max(root.getBoundingClientRect().height, document.body.scrollHeight));
      if (height !== last) post("height", { height: (last = height) });
    };
    const watch = new ResizeObserver(measure);
    watch.observe(document.documentElement);
    watch.observe(document.body);
    measure();
    requestAnimationFrame(() => requestAnimationFrame(() => post("ready", {})));
  });
})(globalThis);
