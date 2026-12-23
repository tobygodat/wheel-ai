// Dates and numbers, the same in an app's script and in its pages.
(() => {
  // "2026-12-22" alone would be read as UTC and land on the day before in the Americas.
  const date = (x) => new Date(typeof x === "string" && /^\d{4}-\d\d-\d\d$/.test(x) ? x + "T00:00" : x);
  const STYLES = {
    short: { month: "short", day: "numeric" }, medium: { month: "short", day: "numeric", year: "numeric" },
    long: { weekday: "long", month: "long", day: "numeric" }, weekday: { weekday: "short" }, month: { month: "long", year: "numeric" },
    time: { hour: "numeric", minute: "2-digit" }, full: { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" },
  };
  return {
    now: () => Date.now(),
    day: (when = Date.now()) => {
      const d = new Date(when);
      return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
    },
    fmt: {
      number: (n, digits = 0) => Number(n).toLocaleString(undefined, { minimumFractionDigits: digits, maximumFractionDigits: digits }),
      money: (n, currency = "USD") => Number(n).toLocaleString(undefined, { style: "currency", currency }),
      percent: (n, digits = 0) => Number(n).toLocaleString(undefined, { style: "percent", maximumFractionDigits: digits }),
      date: (x, style = "short") => date(x).toLocaleString(undefined, STYLES[style] ?? STYLES.short),
      duration: (seconds) => {
        const s = Math.max(0, Math.round(seconds)), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
        return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s % 60).padStart(2, "0");
      },
    },
  };
})()
