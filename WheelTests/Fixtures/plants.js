const daysBetween = (a, b) => Math.round((Date.parse(b) - Date.parse(a)) / 86400000);
const since = (p) => daysBetween(day(p.last), day());
const dueIn = (p) => p.every - since(p);

const lastText = (p) => {
  const n = since(p);
  if (n <= 0) return "Watered today";
  if (n === 1) return "Watered yesterday";
  return `Watered ${n} days ago`;
};

const dueText = (p) => {
  const n = dueIn(p);
  if (n < -1) return `${-n} days late`;
  if (n === -1) return "1 day late";
  if (n === 0) return "Due today";
  if (n === 1) return "Tomorrow";
  return `In ${n} days`;
};

const everyText = (n) => (n === 1 ? "Every day" : `Every ${n} days`);

const water = (p) => {
  p.prev = p.last;
  p.last = now();
};

app({
  name: "Plants",
  icon: { symbol: "leaf.fill", color: "green" },
  state: { plants: [] },
  ui: { open: false, draft: { id: null, name: "", every: 7, last: 0 } },
  glance: (s) => {
    if (!s.plants.length) return "No plants yet";
    const n = s.plants.filter((p) => dueIn(p) <= 0).length;
    if (n === 0) return "All watered";
    return n === 1 ? "1 plant needs water" : `${n} plants need water`;
  },
  view(s, ui) {
    const sorted = [...s.plants].sort((a, b) => dueIn(a) - dueIn(b) || a.name.localeCompare(b.name));
    const due = sorted.filter((p) => dueIn(p) <= 0);
    const later = sorted.filter((p) => dueIn(p) > 0);

    const add = () => {
      ui.draft = { id: null, name: "", every: 7, last: now() };
      ui.open = true;
    };
    const edit = (p) => {
      ui.draft = { id: p.id, name: p.name, every: p.every, last: p.last };
      ui.open = true;
    };
    const close = () => { ui.open = false; };
    const save = () => {
      const d = ui.draft;
      const name = d.name.trim();
      if (!name) return;
      const last = Math.min(d.last, now());
      const p = s.plants.find((x) => x.id === d.id);
      if (p) {
        if (p.last !== last) p.prev = null;
        p.name = name;
        p.every = d.every;
        p.last = last;
      } else {
        s.plants.push({ id: uid(), name, every: d.every, last, prev: null });
      }
      haptic("success");
      ui.open = false;
    };
    const askDelete = (id, name) => {
      confirm({
        title: `Delete ${name}?`,
        message: "Its watering record will be removed.",
        action: "Delete",
        destructive: true,
      }, () => {
        s.plants = s.plants.filter((x) => x.id !== id);
        ui.open = false;
      });
    };

    const menuFor = (p) => [
      Button("Water now", { symbol: "drop" }, () => { water(p); haptic("success"); }),
      p.prev && Button("Undo last watering", { symbol: "arrow.uturn.backward" }, () => {
        p.last = p.prev;
        p.prev = null;
        haptic();
      }),
      Button("Edit", { symbol: "pencil" }, () => edit(p)),
      Button("Delete", { symbol: "trash", destructive: true }, () => askDelete(p.id, p.name)),
    ].filter(Boolean);

    const swipeFor = (p) => [
      Button("Delete", { symbol: "trash", destructive: true }, () => askDelete(p.id, p.name)),
    ];

    const sheet = Sheet({ open: ui.open, close }, () => {
      const d = ui.draft;
      return Screen(d.id ? "Edit plant" : "New plant", {
        toolbar: [Button(d.id ? "Save" : "Add", { disabled: !d.name.trim() }, save)],
      }, [
        Section([
          TextField("Name", { bind: [d, "name"], focus: !d.id, submit: save }),
        ]),
        Section([
          Stepper("Water", { bind: [d, "every"], min: 1, max: 90, detail: everyText(d.every) }),
          DatePicker("Last watered", { bind: [d, "last"], show: "date" }),
        ]),
        d.id && Section([
          Button("Delete plant", { destructive: true }, () => askDelete(d.id, d.name.trim() || "this plant")),
        ]),
      ]);
    });

    const toolbar = [Button("Add a plant", { symbol: "plus", iconOnly: true }, add)];

    if (!s.plants.length) {
      return Screen("Plants", { toolbar }, [
        VStack({ gap: 16, align: "center", grow: true, padding: [80, 24] }, [
          Icon("leaf", { size: 52, color: "tint" }),
          Text("Add your first plant to see when it needs water.", { color: "secondary", align: "center" }),
          Button("Add a plant", { style: "main", symbol: "plus" }, add),
        ]),
        sheet,
      ]);
    }

    return Screen("Plants", { toolbar }, [
      Section("Needs water today", due.length
        ? [
            ...due.map((p) =>
              Row(p.name, {
                id: p.id,
                detail: `${lastText(p)} · ${dueText(p)}`,
                menu: menuFor(p),
                swipe: swipeFor(p),
              }, [
                Button("Water", { style: "soft", symbol: "drop.fill" }, () => { water(p); haptic("success"); }),
              ], () => edit(p))),
            due.length > 1 && Button("Mark all as watered", { symbol: "checkmark" }, () => {
              due.forEach(water);
              haptic("success");
            }),
          ]
        : [
            Row("All watered", {
              id: "none",
              symbol: "checkmark.circle.fill",
              color: "green",
              detail: `Next up: ${later[0].name}, ${dueText(later[0]).toLowerCase()}`,
            }),
          ]),
      later.length > 0 && Section("Coming up", { footer: "Touch and hold a plant to water it early or undo a watering." },
        later.map((p) =>
          Row(p.name, {
            id: p.id,
            detail: lastText(p),
            value: dueText(p),
            menu: menuFor(p),
            swipe: swipeFor(p),
          }, () => edit(p)))),
      sheet,
    ]);
  },
});