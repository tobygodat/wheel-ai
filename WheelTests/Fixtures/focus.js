const FOCUS = 25 * 60 * 1000;
const BREAK = 5 * 60 * 1000;

function lengthOf(phase) {
  return phase === "focus" ? FOCUS : BREAK;
}

// Adds focused time to the right day, splitting at midnight.
function credit(days, from, to) {
  let start = from;
  while (start < to) {
    const d = new Date(start);
    const midnight = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime();
    const end = Math.min(to, midnight);
    const key = day(start);
    days[key] = (days[key] ?? 0) + (end - start);
    start = end;
  }
}

// Moves on when a session has ended, even if the app was closed at the time.
function settle(s) {
  if (!s.running || now() < s.endsAt) return false;
  if (s.phase === "focus") {
    credit(s.days, s.startedAt, s.endsAt);
    s.phase = "break";
    s.startedAt = s.endsAt;
    s.endsAt = s.startedAt + BREAK;
    if (now() < s.endsAt) return true;
  }
  s.phase = "focus";
  s.running = false;
  s.left = FOCUS;
  return true;
}

function start(s) {
  s.startedAt = now();
  s.endsAt = s.startedAt + s.left;
  s.running = true;
}

function pause(s) {
  settle(s);
  if (!s.running) return;
  const t = now();
  if (s.phase === "focus") credit(s.days, s.startedAt, t);
  s.left = Math.max(1000, s.endsAt - t);
  s.running = false;
}

function resetToFocus(s) {
  pause(s);
  s.phase = "focus";
  s.running = false;
  s.left = FOCUS;
}

// Saved time plus whatever the current session has added so far.
function totals(s) {
  const days = { ...s.days };
  if (s.running && s.phase === "focus") {
    credit(days, s.startedAt, Math.min(now(), s.endsAt));
  }
  return days;
}

function weekDays() {
  const d = new Date(now());
  const sinceMonday = (d.getDay() + 6) % 7;
  const names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  return names.map((name, i) => ({
    name,
    key: day(new Date(d.getFullYear(), d.getMonth(), d.getDate() - sinceMonday + i, 12).getTime()),
  }));
}

function timeText(ms) {
  const mins = Math.floor(ms / 60000);
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  if (h === 0) return `${m} min`;
  return m === 0 ? `${h} hr` : `${h} hr ${m} min`;
}

function clock(ms) {
  const secs = Math.ceil(ms / 1000);
  return `${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, "0")}`;
}

app({
  name: "Focus",
  icon: { symbol: "timer", color: "indigo" },
  state: { phase: "focus", running: false, startedAt: 0, endsAt: 0, left: FOCUS, days: {} },
  ui: { tick: 0 },
  glance: (s) => `${timeText(totals(s)[day()] ?? 0)} focused today`,
  appear(s, ui) {
    settle(s);
    every(1, () => {
      if (!s.running) return;
      if (settle(s)) haptic("success");
      ui.tick = now();
    });
  },
  view(s, ui) {
    const focusing = s.phase === "focus";
    const full = lengthOf(s.phase);
    const left = s.running ? Math.max(0, s.endsAt - now()) : s.left;
    const started = s.running || s.left < full;
    const color = focusing ? "tint" : "green";

    const days = totals(s);
    const week = weekDays().map((d) => ({ name: d.name, ms: days[d.key] ?? 0 }));
    const weekTotal = week.reduce((sum, d) => sum + d.ms, 0);

    const label = !started
      ? "Ready to focus"
      : !s.running
        ? "Paused"
        : focusing ? "Focus" : "Break";

    return Screen("Focus", { compact: true }, [
      VStack({ gap: 24, align: "center", grow: true, padding: [16, 0] }, [
        Ring({ value: full - left, max: full, size: 250, color }, [
          s.running
            ? Countdown({ until: s.endsAt, size: 58, weight: "semibold", design: "rounded" })
            : Text(clock(s.left), { size: 58, weight: "semibold", design: "rounded" }),
          Text(label, { color: "secondary" }),
        ]),
        VStack({ gap: 12, align: "center", grow: true }, [
          s.running
            ? Button("Pause", { style: "soft", wide: true, symbol: "pause.fill" }, () => {
                pause(s);
                haptic();
              })
            : Button(started ? "Resume" : "Start focusing", { style: "main", wide: true, symbol: "play.fill" }, () => {
                start(s);
                haptic("medium");
              }),
          !focusing
            ? Button("Skip break", { style: "plain" }, () => {
                resetToFocus(s);
                haptic();
              })
            : started && Button("Start over", { style: "plain" }, () => {
                resetToFocus(s);
                haptic();
              }),
        ]),
      ]),
      Card("This week", [
        HStack({ grow: true }, [
          VStack({ gap: 2, align: "leading" }, [
            Text("Today", { style: "subheadline", color: "secondary" }),
            Text(timeText(days[day()] ?? 0), { style: "title3", weight: "semibold" }),
          ]),
          Spacer(),
          VStack({ gap: 2, align: "trailing" }, [
            Text("All week", { style: "subheadline", color: "secondary" }),
            Text(timeText(weekTotal), { style: "title3", weight: "semibold" }),
          ]),
        ]),
        Chart({
          type: "bar",
          data: week.map((d) => ({ x: d.name, y: Math.floor(d.ms / 60000) })),
          height: 170,
        }),
        Text(
          weekTotal === 0 ? "Start a session and your time will show up here." : "Minutes focused each day",
          { style: "footnote", color: "secondary" }
        ),
      ]),
    ]);
  },
});