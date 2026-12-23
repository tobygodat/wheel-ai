// Runs inside a page while it's being checked: measures it, then works its controls one at a time.
(() => {
  let el = null;
  const CONTROLS = "button,a[href],input,select,textarea,summary,canvas,[role=button],[onclick]";
  const name = (el) => (el.getAttribute("aria-label") || el.textContent || el.getAttribute("placeholder") || el.id || el.tagName.toLowerCase()).trim().replace(/\s+/g, " ").slice(0, 40);
  const seen = (el) => { const r = el.getBoundingClientRect(), s = getComputedStyle(el); return r.width > 0 && r.height > 0 && s.visibility !== "hidden" && s.pointerEvents !== "none" && !el.disabled; };
  const describe = (el) => `<${el.tagName.toLowerCase()}${el.id ? ` id="${el.id}"` : el.classList.length ? ` class="${[...el.classList].join(" ")}"` : ""}>`;
  // Made-up touches have no real finger to hold on to.
  Element.prototype.setPointerCapture = Element.prototype.releasePointerCapture = () => {};

  return {
    measure(top, bottom) {
      const problems = [], wide = innerWidth, all = [...document.body.querySelectorAll("*")];
      const clipped = (el) => { for (let p = el.parentElement; p && p !== document.body; p = p.parentElement) if (getComputedStyle(p).overflowX !== "visible") return true; return false; };
      const over = document.documentElement.scrollWidth;
      if (over > wide + 1) {
        const out = all.filter((el) => el.getBoundingClientRect().right > wide + 1 && !clipped(el)).at(-1);
        problems.push(`It is ${over} points wide on a screen of ${wide}, so it slides sideways.${out ? ` ${describe(out)} sticks out.` : ""}`);
      }
      const small = all.filter((el) => el.matches("button,[role=button]") && seen(el)).find((el) => { const r = el.getBoundingClientRect(); return Math.min(r.width, r.height) < 28; });
      if (small) { const r = small.getBoundingClientRect(); problems.push(`The button "${name(small)}" is ${Math.round(r.width)} by ${Math.round(r.height)} points. Fingers need about 44.`); }
      if (top) {
        const words = all.filter((el) => seen(el) && (el.matches(CONTROLS) && el.tagName !== "CANVAS" || [...el.childNodes].some((n) => n.nodeType === 3 && n.data.trim())));
        const high = words.find((el) => { const r = el.getBoundingClientRect(); return r.top + scrollY < top - 2 && r.bottom > 0; });
        if (high) problems.push(`"${name(high)}" is under the clock or the screen's buttons. Keep words and controls below env(safe-area-inset-top).`);
        const low = document.documentElement.scrollHeight <= innerHeight + 1 && words.find((el) => el.getBoundingClientRect().bottom > innerHeight - bottom + 2 && !clipped(el));
        if (low) problems.push(`"${name(low)}" is too low to reach. Keep words and controls above env(safe-area-inset-bottom).`);
      }
      return problems;
    },
    // Finds the next control that isn't in the list and says what it is, or null when they're all done.
    next(tried) {
      el = [...document.querySelectorAll(CONTROLS)].find((el) => seen(el) && !tried.includes(describe(el) + name(el)));
      return el ? [describe(el) + name(el), name(el)] : null;
    },
    // Works it.
    use() {
      const r = el.getBoundingClientRect();
      const touch = (type, x, y) => el.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, isPrimary: true, pointerId: 1, pointerType: "touch", clientX: x, clientY: y, buttons: type === "pointerup" ? 0 : 1 }));
      const x = r.left + r.width / 2, y = r.top + r.height / 2;
      touch("pointerdown", x, y);
      if (el.tagName === "CANVAS") touch("pointermove", x + 12, y + 12);
      touch("pointerup", x, y);
      if (el.matches("input:not([type=checkbox],[type=radio],[type=button],[type=submit]),textarea")) {
        el.value = el.type === "range" || el.type === "number" ? String((Number(el.min) || 0) + (Number(el.step) || 1)) : el.type === "color" ? "#336699" : el.type === "date" ? "2026-12-22" : el.type === "time" ? "09:30" : "Test";
        el.dispatchEvent(new Event("input", { bubbles: true }));
        el.dispatchEvent(new Event("change", { bubbles: true }));
      } else if (el.tagName === "SELECT") { el.selectedIndex = el.options.length - 1; el.dispatchEvent(new Event("change", { bubbles: true })); }
      else if (el.tagName !== "A") el.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, clientX: x, clientY: y }));
    },
  };
})()
