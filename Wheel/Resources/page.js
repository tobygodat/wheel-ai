// What a page inside an app can touch. It's a real web page, but nothing in it can leave the phone: the app's
// script is the only thing it can talk to, through `wheel`.
(function (g) {
  "use strict";
  const { common } = g.__setup;
  delete g.__setup;
  const port = g.webkit.messageHandlers.wheel;
  const post = (kind, more) => port.postMessage({ kind, ...more });
  // The content policy and rules stop everything else that could reach the network. They have no say over calls.
  for (const name of ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel", "WebTransport"]) { try { delete g[name]; } catch {} g[name] = undefined; }
  if (g !== g.top) return;

  // WebKit greets a link's server as soon as it's clicked, before anyone can say no. So links never act by
  // themselves: the app hears about them and decides. A click has to pass through here to count, which rules out
  // links that aren't on the page or are hidden inside something.
  {
    const get = (type, name) => Object.getOwnPropertyDescriptor(type.prototype, name).get, call = Reflect.apply;
    const kind = get(Event, "type"), composed = get(Event, "composed"), connected = get(Node, "isConnected"), root = Node.prototype.getRootNode;
    const click = HTMLElement.prototype.click, dispatch = EventTarget.prototype.dispatchEvent, attach = Element.prototype.attachShadow;
    HTMLElement.prototype.click = function () { if (call(connected, this, [])) call(click, this, []); };
    EventTarget.prototype.dispatchEvent = function (event) {
      if (this instanceof Node && call(kind, event, []) === "click" && !(call(connected, this, []) && (call(composed, event, []) || call(root, this, []) === document))) return true;
      return call(dispatch, this, [event]);
    };
    Element.prototype.attachShadow = function (options) { return call(attach, this, [{ ...options, mode: "open" }]); };
    delete Element.prototype.setHTMLUnsafe; delete ShadowRoot.prototype.setHTMLUnsafe; delete Document.parseHTMLUnsafe;
    g.addEventListener("click", (event) => {
      const link = event.composedPath().find((x) => x instanceof HTMLAnchorElement || x instanceof HTMLAreaElement);
      if (!link || !link.hasAttribute("href")) return;
      event.preventDefault();
      const to = link.getAttribute("href");
      if (to.startsWith("#")) document.getElementById(to.slice(1))?.scrollIntoView({ behavior: "smooth" }); else post("link", { name: link.href });
    }, true);
  }

  const cant = (why) => () => { throw new Error(why); };
  g.alert = g.confirm = g.prompt = cant("Pages can't open alerts. Send a message and use notice() or confirm() in the app's script.");
  for (const name of ["localStorage", "sessionStorage", "indexedDB"]) Object.defineProperty(g, name, { get: cant("Pages can't store anything. Send it to the app's script to keep it.") });

  const drawers = [];
  let data, arrived = false;
  const wheel = {
    ...common,
    uid: () => Math.random().toString(36).slice(2, 10),
    show(fn) { drawers.push(fn); if (arrived) fn(data); },
    send(name, value) { post("send", { name: String(name), value: JSON.stringify(value ?? null) }); },
    haptic(kind = "light") { post("haptic", { name: String(kind) }); },
    // Swift calls these two.
    __take(next) { data = next; arrived = true; for (const fn of drawers) { try { fn(data); } catch (e) { g.reportError(e); } } },
    __wear(names) { for (const name in names) document.documentElement.style.setProperty(name, names[name]); },
  };
  Object.defineProperty(g, "wheel", { value: Object.freeze(wheel) });

  g.addEventListener("error", (e) => {
    if (e.target !== g) { const from = e.target?.src || e.target?.href; if (from) post("error", { message: `Couldn't load ${from}`, line: 0 }); return; }
    // The browser's own note that a resize took two passes. Nothing is wrong.
    if (/ResizeObserver loop/.test(e.message)) return;
    // WebKit won't say what went wrong in code written inside a tag.
    if (e.message === "Script error.") return post("error", { message: "Something broke in an attribute such as onclick=\"…\". Use addEventListener in the script instead, then errors say what they are.", line: 0 });
    post("error", { message: String(e.error?.message ?? e.message), line: e.filename.startsWith("data:") ? e.lineno : 0 });
  }, true);
  g.addEventListener("unhandledrejection", (e) => post("error", { message: String(e.reason?.message ?? e.reason), line: e.reason?.line || 0 }));
  g.addEventListener("securitypolicyviolation", (e) => post("blocked", { name: e.blockedURI, value: e.effectiveDirective }));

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
