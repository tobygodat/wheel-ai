This is a lift log: add each set with its weight and reps, then open a lift to see its best set and a chart of your best set from each day. Best means the heaviest weight, with more reps breaking a tie, and you can switch between lb and kg whenever you log.

```sketch
app({
  name: "Lifts",
  icon: { symbol: "dumbbell.fill", color: "orange" },
  view: () => Screen("Lifts", { bottom: Button("Log a set", { style: "main", wide: true, symbol: "plus" }) }, [
    Section("Today", { part: "Today" }, [
      Row("Bench press", { detail: "Best set so far", value: "165 lb × 5", symbol: "trophy.fill" }),
      Row("Bench press", { value: "155 lb × 8" }),
    ]),
    Section("Best sets", { part: "Best sets" }, [
      Link("Bench press", { value: "165 lb × 5" }, () => Screen("Bench press", [
        Section({ part: "Best set" }, [
          VStack({ align: "leading", gap: 4, padding: [8, 0] }, [
            Text("Best set", { style: "subheadline", color: "secondary" }),
            Text("165 lb × 5", { size: 40, weight: "semibold", design: "rounded" }),
            Text("Dec 22", { style: "subheadline", color: "secondary" }),
          ]),
        ]),
        Section("Best set each day, lb", { part: "Progress" }, [
          Chart({ type: "line", height: 220, dates: true, data: [
            { x: 1764590400000, y: 145 }, { x: 1765195200000, y: 150 },
            { x: 1765800000000, y: 155 }, { x: 1766404800000, y: 165 },
          ] }),
        ]),
        Section("History", { part: "History" }, [
          Row("165 lb × 5", { detail: "Dec 22" }),
          Row("155 lb × 8", { detail: "Dec 22" }),
        ]),
      ])),
      Link("Squat", { value: "225 lb × 5" }, () => Screen("Squat", [])),
      Link("Deadlift", { value: "275 lb × 3" }, () => Screen("Deadlift", [])),
    ]),
  ]),
});
```

```js
const LB = 0.45359237;
const inKg = (x) => (x.unit === "lb" ? x.weight * LB : x.weight);
const shown = (x, unit) => {
  const w = x.unit === unit ? x.weight : unit === "lb" ? x.weight / LB : x.weight * LB;
  return Math.round(w * 10) / 10;
};
const label = (x, unit) =>
  x.weight > 0 ? `${shown(x, unit)} ${unit} × ${x.reps}` : `${x.reps} ${x.reps === 1 ? "rep" : "reps"}`;
const beats = (a, b) => inKg(a) > inKg(b) || (inKg(a) === inKg(b) && a.reps > b.reps);

// Newest first
const setsOf = (s, liftId) => s.sets.filter((x) => x.lift === liftId).sort((a, b) => b.at - a.at);
// On a tie, the earliest set keeps the title
const bestOf = (sets) =>
  [...sets].sort((a, b) => a.at - b.at).reduce((best, x) => (!best || beats(x, best) ? x : best), null);

const parseWeight = (v) => {
  const text = String(v ?? "").trim().replace(",", ".");
  return text === "" ? 0 : Number(text);
};

function startLog(s, ui, from, liftId) {
  const latest = [...s.sets].sort((a, b) => b.at - a.at)[0];
  const lift = liftId ?? latest?.lift ?? s.lifts[0]?.id ?? "new";
  const last = setsOf(s, lift)[0];
  ui.draft = {
    lift,
    name: "",
    weight: last && last.weight > 0 ? String(shown(last, s.unit)) : "",
    reps: last ? last.reps : 5,
    at: now(),
  };
  ui.logging = from;
}

function saveLog(s, ui) {
  const d = ui.draft;
  let liftId = d.lift;
  if (liftId === "new") {
    const name = d.name.trim();
    const match = s.lifts.find((l) => l.name.toLowerCase() === name.toLowerCase());
    if (match) {
      liftId = match.id;
    } else {
      liftId = uid();
      s.lifts.push({ id: liftId, name });
    }
  }
  const before = bestOf(setsOf(s, liftId));
  const set = { id: uid(), lift: liftId, weight: parseWeight(d.weight), unit: s.unit, reps: d.reps, at: d.at };
  s.sets.push(set);
  ui.logging = null;
  haptic(before && beats(set, before) ? "success" : "light");
}

function removeSet(s, id) {
  s.sets = s.sets.filter((x) => x.id !== id);
}

function logSheet(s, ui, from) {
  return Sheet({ open: ui.logging === from, close: () => { ui.logging = null; } }, () => {
    const d = ui.draft;
    const isNew = d.lift === "new";
    const weight = parseWeight(d.weight);
    const ready = Number.isFinite(weight) && weight >= 0 && d.reps >= 1 && (!isNew || d.name.trim() !== "");
    const last = isNew ? null : setsOf(s, d.lift)[0];
    return Screen("Log a set", {
      toolbar: [Button("Save", { disabled: !ready }, () => saveLog(s, ui))],
    }, [
      Section({ part: "Lift" }, [
        s.lifts.length > 0 && Picker("Lift", {
          bind: [d, "lift"],
          options: [...s.lifts.map((l) => ({ value: l.id, text: l.name })), { value: "new", text: "New lift" }],
        }),
        isNew && TextField("Name, like Bench press", { bind: [d, "name"], focus: true }),
      ]),
      Section({
        part: "Weight and reps",
        footer: last
          ? `Last time: ${label(last, s.unit)}, ${fmt.date(last.at, "medium")}`
          : "Leave the weight empty for bodyweight lifts.",
      }, [
        TextField(`Weight in ${s.unit}`, { bind: [d, "weight"], keyboard: "decimal" }),
        Picker("Unit", { bind: [s, "unit"], options: ["lb", "kg"], style: "segments" }),
        Stepper("Reps", { bind: [d, "reps"], min: 1, max: 100 }),
      ]),
      Section({ part: "When" }, [
        DatePicker("When", { bind: [d, "at"], show: "both" }),
      ]),
    ]);
  });
}

function liftScreen(s, ui, lift) {
  const sets = setsOf(s, lift.id);
  const best = bestOf(sets);
  const logButton = Button("Log a set", { style: "main", wide: true, symbol: "plus" }, () => startLog(s, ui, lift.id, lift.id));

  if (!best) {
    return Screen(lift.name, { bottom: logButton }, [
      VStack({ part: "No sets yet", gap: 12, padding: [80, 24], grow: true }, [
        Icon("chart.line.uptrend.xyaxis", { size: 44, color: "secondary" }),
        Text("Log a set to start your chart.", { color: "secondary" }),
      ]),
      logSheet(s, ui, lift.id),
    ]);
  }

  const byDay = {};
  for (const x of sets) (byDay[day(x.at)] ??= []).push(x);
  const usesWeight = best.weight > 0;
  const points = Object.keys(byDay).sort().map((k) => {
    const top = bestOf(byDay[k]);
    return { x: top.at, y: usesWeight ? shown(top, s.unit) : top.reps };
  });

  return Screen(lift.name, { bottom: logButton }, [
    Section({ part: "Best set" }, [
      VStack({ align: "leading", gap: 4, padding: [8, 0] }, [
        Text("Best set", { style: "subheadline", color: "secondary" }),
        Text(label(best, s.unit), { size: 40, weight: "semibold", design: "rounded" }),
        Text(fmt.date(best.at, "medium"), { style: "subheadline", color: "secondary" }),
      ]),
    ]),
    Section(usesWeight ? `Best set each day, ${s.unit}` : "Best set each day, reps", {
      part: "Progress",
      footer: points.length === 1 ? "Log this lift on another day to see a line." : undefined,
    }, [
      Chart({ type: points.length === 1 ? "point" : "line", data: points, height: 220, dates: true }),
    ]),
    Section("History", { part: "History" }, sets.map((x) =>
      Row(label(x, s.unit), {
        id: x.id,
        detail: fmt.date(x.at, "medium"),
        symbol: x.id === best.id ? "trophy.fill" : undefined,
        remove: () => removeSet(s, x.id),
      }))),
    logSheet(s, ui, lift.id),
  ]);
}

app({
  name: "Lifts",
  icon: { symbol: "dumbbell.fill", color: "orange" },
  state: { unit: "lb", lifts: [], sets: [] },
  ui: { logging: null, draft: { lift: "new", name: "", weight: "", reps: 5, at: 0 } },
  glance: (s) => {
    const n = s.sets.filter((x) => day(x.at) === day()).length;
    return n === 0 ? "No sets today" : `${n} ${n === 1 ? "set" : "sets"} today`;
  },
  view(s, ui) {
    const logButton = Button("Log a set", { style: "main", wide: true, symbol: "plus" }, () => startLog(s, ui, "home"));

    if (s.lifts.length === 0) {
      return Screen("Lifts", { bottom: logButton }, [
        VStack({ part: "Getting started", gap: 12, padding: [80, 24], grow: true }, [
          Icon("dumbbell.fill", { size: 44, color: "secondary" }),
          Text("Log your first set to start tracking your bests.", { color: "secondary" }),
        ]),
        logSheet(s, ui, "home"),
      ]);
    }

    const names = {};
    const bests = {};
    for (const l of s.lifts) {
      names[l.id] = l.name;
      bests[l.id] = bestOf(setsOf(s, l.id));
    }
    const today = s.sets.filter((x) => day(x.at) === day()).sort((a, b) => b.at - a.at);

    return Screen("Lifts", { bottom: logButton }, [
      Section("Today", { part: "Today" }, today.length === 0
        ? [Text("No sets yet today", { color: "secondary" })]
        : today.map((x) => {
            const isBest = bests[x.lift]?.id === x.id;
            return Row(names[x.lift] ?? "Lift", {
              id: x.id,
              value: label(x, s.unit),
              detail: isBest ? "Best set so far" : undefined,
              symbol: isBest ? "trophy.fill" : undefined,
              remove: () => removeSet(s, x.id),
            });
          })),
      Section("Best sets", {
        part: "Best sets",
        move: ({ from, to }) => {
          const [l] = s.lifts.splice(from, 1);
          s.lifts.splice(to, 0, l);
        },
      }, s.lifts.map((l) =>
        Link(l.name, {
          id: l.id,
          value: bests[l.id] ? label(bests[l.id], s.unit) : "No sets",
          remove: () => confirm({
            title: `Delete ${l.name}?`,
            message: "All of its sets will be deleted too.",
            action: "Delete",
            destructive: true,
          }, () => {
            s.lifts = s.lifts.filter((x) => x.id !== l.id);
            s.sets = s.sets.filter((x) => x.lift !== l.id);
          }),
        }, () => liftScreen(s, ui, l)))),
      logSheet(s, ui, "home"),
    ]);
  },
});
```