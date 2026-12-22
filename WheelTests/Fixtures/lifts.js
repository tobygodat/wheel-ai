const COMMON = ["Squat", "Bench press", "Deadlift", "Overhead press", "Barbell row", "Pull-up", "Incline bench press", "Dumbbell press", "Romanian deadlift", "Front squat", "Leg press", "Leg curl", "Leg extension", "Hip thrust", "Lunge", "Lat pulldown", "Cable row", "Dumbbell curl", "Triceps pushdown", "Lateral raise", "Calf raise", "Dip", "Push-up"];
const LB_PER_KG = 2.20462;

const num = (v) => {
  const n = parseFloat(String(v ?? "").replace(",", "."));
  return Number.isFinite(n) && n > 0 ? n : 0;
};
const tidy = (n) => String(Math.round(n * 10) / 10);
const convert = (w, from, to) => from === to ? w : to === "kg" ? w / LB_PER_KG : w * LB_PER_KG;
const weightOf = (set, unit) => convert(set.w, set.u, unit);
const repsText = (n) => `${tidy(n)} ${Math.round(n * 10) / 10 === 1 ? "rep" : "reps"}`;
const setText = (set, unit) => set.w > 0 ? `${tidy(weightOf(set, unit))} ${unit} × ${set.r}` : repsText(set.r);
const dayText = (d) => d === day() ? "Today" : fmt.date(d, "medium");

// Estimated one-rep max for weighted lifts, plain reps for bodyweight ones
function score(set, unit, weighted) {
  if (!weighted) return set.r;
  if (!(set.w > 0)) return 0;
  const w = weightOf(set, unit);
  return set.r === 1 ? w : w * (1 + set.r / 30);
}

function summarize(s, exId) {
  const sets = s.sets.filter((x) => x.ex === exId).sort((a, b) => a.t - b.t);
  const weighted = sets.some((x) => x.w > 0);
  const byDay = {};
  const sessions = [];
  let best = null;
  let bestScore = 0;
  for (const set of sets) {
    const d = day(set.t);
    if (!byDay[d]) {
      byDay[d] = { day: d, t: set.t, sets: [], best: 0 };
      sessions.push(byDay[d]);
    }
    const v = score(set, s.unit, weighted);
    byDay[d].sets.push(set);
    byDay[d].best = Math.max(byDay[d].best, v);
    if (v > bestScore + 0.001) { bestScore = v; best = set.id; }
  }
  const scored = sessions.filter((x) => x.best > 0);
  const latest = scored[scored.length - 1] ?? null;
  const base = latest ? scored.find((x) => x.t >= latest.t - 90 * 86400000) : null;
  const change = latest && base && base !== latest
    ? Math.round((latest.best - base.best) * 10) / 10
    : null;
  return { sessions, scored, weighted, best, latest, base, change };
}

const amount = (n, info, unit) => info.weighted ? `${tidy(n)} ${unit}` : repsText(n);

function trend(info, unit) {
  if (info.change === null) return { text: "Log another day to see your progress", symbol: "chart.line.uptrend.xyaxis", color: "secondary" };
  const since = fmt.date(info.base.day, "medium");
  if (info.change > 0) return { text: `Up ${amount(info.change, info, unit)} since ${since}`, symbol: "arrow.up.right", color: "green" };
  if (info.change < 0) return { text: `Down ${amount(-info.change, info, unit)} since ${since}`, symbol: "arrow.down.right", color: "orange" };
  return { text: `Same as ${since}`, symbol: "arrow.right", color: "secondary" };
}

function setRows(s, session, info) {
  return session.sets.map((set, i) =>
    Row(setText(set, s.unit), {
      id: set.id,
      detail: set.id === info.best ? "Your best set" : null,
      value: `Set ${i + 1}`,
      remove: () => { s.sets = s.sets.filter((x) => x.id !== set.id); },
    }));
}

function addExercise(s, ui, name) {
  const clean = String(name ?? "").trim();
  if (!clean) return;
  if (s.exercises.some((e) => e.name.toLowerCase() === clean.toLowerCase())) {
    notice("Already on your list", `${clean} is already one of your exercises.`);
    return;
  }
  s.exercises.push({ id: uid(), name: clean, w: "", r: 5 });
  ui.name = "";
  ui.adding = false;
  haptic("success");
}

function logSet(s, ex) {
  const before = summarize(s, ex.id);
  const set = { id: uid(), ex: ex.id, w: num(ex.w), u: s.unit, r: ex.r, t: now() };
  s.sets.push(set);
  const after = summarize(s, ex.id);
  haptic(before.sessions.length > 0 && after.best === set.id ? "success" : "medium");
}

function switchUnit(s) {
  const next = s.unit === "lb" ? "kg" : "lb";
  for (const ex of s.exercises) {
    const w = num(ex.w);
    ex.w = w > 0 ? tidy(convert(w, s.unit, next)) : "";
  }
  s.unit = next;
}

function exerciseScreen(s, ex) {
  const info = summarize(s, ex.id);
  const t = trend(info, s.unit);
  const today = info.sessions.find((x) => x.day === day());
  const earlier = info.sessions.filter((x) => x.day !== day());
  const last = earlier[earlier.length - 1];

  return Screen(ex.name, {
    compact: true,
    bottom: Button("Log set", { style: "main", wide: true, symbol: "plus" }, () => logSet(s, ex)),
  }, [
    info.latest && Section({
      footer: info.weighted ? "Estimated from the weight and reps of your best set each day. It's most accurate for sets of 10 reps or fewer." : null,
    }, [
      VStack({ gap: 8, align: "leading", padding: [8, 0] }, [
        Text(info.weighted ? "Estimated one-rep max" : "Best set", { style: "subheadline", color: "secondary" }),
        Text(amount(info.latest.best, info, s.unit), { size: 44, weight: "semibold", design: "rounded" }),
        HStack({ gap: 6 }, [
          Icon(t.symbol, { size: 14, color: t.color }),
          Text(t.text, { style: "subheadline", color: t.color }),
        ]),
        info.scored.length > 1 && Chart({
          type: "line",
          dates: true,
          height: 160,
          data: info.scored.map((x) => ({ x: x.t, y: Math.round(x.best * 10) / 10 })),
        }),
      ]),
    ]),
    Section("Next set", { footer: "Leave the weight empty for bodyweight." }, [
      Row(`Weight (${s.unit})`, [
        TextField("0", { bind: [ex, "w"], keyboard: "decimal", width: 90 }),
      ]),
      Stepper("Reps", { bind: [ex, "r"], min: 1, max: 100 }),
    ]),
    today && Section("Today", setRows(s, today, info)),
    last && Section(`Last time, ${fmt.date(last.day, "medium")}`, setRows(s, last, info)),
    earlier.length > 1 && Section([
      Link("All workouts", { symbol: "calendar", value: String(info.sessions.length) }, () => {
        const all = summarize(s, ex.id);
        return Screen("All workouts", { compact: true },
          all.sessions.slice().reverse().map((x) =>
            Section(dayText(x.day), { id: x.day }, setRows(s, x, all))));
      }),
    ]),
  ]);
}

app({
  name: "Lifts",
  icon: { symbol: "dumbbell.fill", color: "indigo" },
  state: {
    unit: "lb",
    exercises: COMMON.slice(0, 6).map((name, i) => ({ id: `start-${i}`, name, w: "", r: 5 })),
    sets: [],
  },
  ui: { adding: false, name: "" },
  glance: (s) => {
    const last = s.sets.reduce((a, b) => (!a || b.t > a.t ? b : a), null);
    const ex = last && s.exercises.find((e) => e.id === last.ex);
    return ex ? `${ex.name}: ${setText(last, s.unit)}` : "No sets yet";
  },
  view(s, ui) {
    const taken = s.exercises.map((e) => e.name.toLowerCase());
    const ideas = COMMON.filter((n) => !taken.includes(n.toLowerCase()));

    return Screen("Lifts", {
      toolbar: [
        Menu({ symbol: "ellipsis" }, [
          Button(s.unit === "lb" ? "Switch to kilograms" : "Switch to pounds", { symbol: "scalemass" }, () => switchUnit(s)),
        ]),
        Button("Add exercise", { symbol: "plus", iconOnly: true }, () => { ui.name = ""; ui.adding = true; }),
      ],
    }, [
      s.exercises.length === 0
        ? Section([
            VStack({ gap: 12, align: "center", grow: true, padding: [32, 0] }, [
              Icon("dumbbell", { size: 40, color: "secondary" }),
              Text("Add an exercise to start logging", { color: "secondary" }),
              Button("Add exercise", { style: "soft" }, () => { ui.name = ""; ui.adding = true; }),
            ]),
          ])
        : Section({
            footer: s.sets.length === 0 ? "Pick an exercise to log your first set." : null,
            move: ({ from, to }) => {
              const [item] = s.exercises.splice(from, 1);
              s.exercises.splice(to, 0, item);
            },
          }, s.exercises.map((ex) => {
            const info = summarize(s, ex.id);
            const last = info.sessions[info.sessions.length - 1];
            return Link(ex.name, {
              id: ex.id,
              detail: last ? (info.change === null ? dayText(last.day) : trend(info, s.unit).text) : null,
              value: info.latest ? amount(info.latest.best, info, s.unit) : null,
              remove: () => confirm({
                title: `Delete ${ex.name}?`,
                message: "All the sets you logged for it will be deleted too.",
                action: "Delete",
                destructive: true,
              }, () => {
                s.exercises = s.exercises.filter((e) => e.id !== ex.id);
                s.sets = s.sets.filter((x) => x.ex !== ex.id);
              }),
            }, () => exerciseScreen(s, ex));
          })),
      Sheet({ open: ui.adding, close: () => { ui.adding = false; } }, () =>
        Screen("Add exercise", {
          compact: true,
          toolbar: [Button("Add", { disabled: !String(ui.name).trim() }, () => addExercise(s, ui, ui.name))],
        }, [
          Section([
            TextField("Exercise name", { bind: [ui, "name"], focus: true, submit: () => addExercise(s, ui, ui.name) }),
          ]),
          ideas.length > 0 && Section("Common exercises", ideas.map((name) =>
            Row(name, { id: name }, () => addExercise(s, ui, name)))),
        ])),
    ]);
  },
});