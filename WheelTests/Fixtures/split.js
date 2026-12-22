const num = (v) => {
  const n = parseFloat(String(v ?? "").replace(",", "."));
  return isFinite(n) && n > 0 ? n : 0;
};
const cents = (v) => Math.round(num(v) * 100);

// An item with nobody picked is shared by everyone.
const eaters = (s, item) => {
  const picked = s.people.filter((p) => item.who.includes(p.id));
  return picked.length ? picked : s.people;
};

function split(s) {
  const food = {};
  s.people.forEach((p) => { food[p.id] = 0; });
  let subtotal = 0;
  s.items.forEach((item) => {
    const c = cents(item.price);
    subtotal += c;
    const list = eaters(s, item);
    list.forEach((p) => { food[p.id] += c / list.length; });
  });
  const tip = Math.round((subtotal * s.tip) / 100);
  const tax = cents(s.tax);
  const total = subtotal + tip + tax;

  // Round to whole cents so the shares add up exactly to the total.
  const shares = s.people.map((p) => {
    const part = subtotal > 0 ? food[p.id] / subtotal : 1 / s.people.length;
    const exact = total * part;
    const base = Math.floor(exact + 1e-7);
    return { id: p.id, base, rest: exact - base };
  });
  let left = total - shares.reduce((a, x) => a + x.base, 0);
  const owed = {};
  shares.slice().sort((a, b) => b.rest - a.rest).forEach((x) => {
    owed[x.id] = x.base + (left > 0 ? 1 : 0);
    if (left > 0) left -= 1;
  });
  return { food, subtotal, tip, tax, total, owed };
}

const cash = (s, c) => fmt.money(c / 100, s.currency);

function whoText(s, item) {
  const list = eaters(s, item);
  if (list.length === s.people.length && list.length > 1) return "Everyone";
  return list.map((p) => p.name).join(", ");
}

function addPerson(s, ui) {
  const name = ui.newName.trim();
  if (!name) return;
  s.people.push({ id: uid(), name });
  ui.newName = "";
  haptic("light");
}

function dropPerson(s, person) {
  const remove = () => {
    s.people = s.people.filter((p) => p.id !== person.id);
    s.items.forEach((i) => { i.who = i.who.filter((id) => id !== person.id); });
  };
  if (s.items.some((i) => i.who.includes(person.id))) {
    confirm({
      title: `Remove ${person.name}?`,
      message: "Anything only they had will be shared by everyone else.",
      action: "Remove",
      destructive: true,
    }, remove);
  } else {
    remove();
  }
}

function saveItem(s, ui) {
  const d = ui.draft;
  if (!d || !cents(d.price)) return;
  const item = {
    id: d.id || uid(),
    name: d.name.trim() || "Item",
    price: cents(d.price) / 100,
    who: d.who.slice(),
  };
  const at = s.items.findIndex((i) => i.id === item.id);
  if (at >= 0) s.items[at] = item;
  else s.items.push(item);
  ui.draft = null;
  haptic("success");
}

function personScreen(s, person) {
  const b = split(s);
  const theirs = s.items.filter((i) => eaters(s, i).some((p) => p.id === person.id));
  const owed = b.owed[person.id] ?? 0;
  const food = Math.round(b.food[person.id] ?? 0);
  return Screen(person.name, { compact: true }, [
    Section([
      VStack({ gap: 4, align: "center", grow: true, padding: [12, 0] }, [
        Text(cash(s, owed), { size: 48, weight: "semibold", design: "rounded" }),
        Text("to pay", { color: "secondary" }),
      ]),
    ]),
    Section("What they had", theirs.length
      ? theirs.map((i) => {
          const n = eaters(s, i).length;
          return Row(i.name, {
            id: i.id,
            detail: n > 1 ? `Shared by ${n}` : null,
            value: cash(s, cents(i.price) / n),
          });
        })
      : [Text("Nothing yet", { color: "secondary" })]),
    Section([
      Row("Food and drink", { value: cash(s, food) }),
      Row("Tip and tax", { value: cash(s, Math.max(0, owed - food)) }),
    ]),
  ]);
}

function itemSheet(s, ui) {
  const d = ui.draft || { id: null, name: "", price: "", who: [] };
  return Screen(d.id ? "Edit item" : "New item", {
    toolbar: [Button("Save", { disabled: !cents(d.price) }, () => saveItem(s, ui))],
  }, [
    Section([
      TextField("Price", { bind: [d, "price"], keyboard: "decimal", focus: !d.id }),
      TextField("Name (optional)", { bind: [d, "name"] }),
    ]),
    Section("Who had it?", { footer: "Pick more than one to share it equally. Pick nobody to share it between everyone." },
      s.people.map((p) => {
        const on = d.who.includes(p.id);
        return Row(p.name, {
          id: p.id,
          symbol: on ? "checkmark.circle.fill" : "circle",
          color: on ? "tint" : "secondary",
        }, () => {
          d.who = on ? d.who.filter((id) => id !== p.id) : [...d.who, p.id];
          haptic("select");
        });
      })),
  ]);
}

app({
  name: "Split",
  icon: { symbol: "fork.knife", color: "green" },
  state: { people: [], items: [], tip: 18, tax: "", currency: "USD" },
  ui: { newName: "", draft: null },
  glance: (s) => s.items.length && s.people.length
    ? `${cash(s, split(s).total)} between ${s.people.length}`
    : "No bill yet",
  view(s, ui) {
    const b = split(s);
    const hasPeople = s.people.length > 0;
    return Screen("Split the bill", {
      toolbar: [
        Menu({ symbol: "ellipsis" }, [
          Button("Share totals", { symbol: "square.and.arrow.up", disabled: !hasPeople || !b.total }, () => {
            share([
              ...s.people.map((p) => `${p.name}: ${cash(s, b.owed[p.id])}`),
              `Total: ${cash(s, b.total)}, including ${s.tip}% tip`,
            ].join("\n"));
          }),
          Button("New bill", { symbol: "arrow.counterclockwise", destructive: true, disabled: !s.items.length && !cents(s.tax) }, () => {
            confirm({
              title: "Start a new bill?",
              message: "This clears the items and tax. The people stay.",
              action: "Start new bill",
              destructive: true,
            }, () => { s.items = []; s.tax = ""; });
          }),
        ]),
      ],
      bottom: Button("Add an item", { style: "main", wide: true, symbol: "plus", disabled: !hasPeople }, () => {
        ui.draft = { id: null, name: "", price: "", who: [] };
      }),
    }, [
      Section([
        VStack({ gap: 4, align: "center", grow: true, padding: [12, 0] }, [
          Text(cash(s, b.total), { size: 52, weight: "semibold", design: "rounded" }),
          Text(b.total ? "total with tip and tax" : "Add people, then what they had", { color: "secondary" }),
        ]),
      ]),

      Section("Who pays what", { footer: hasPeople ? null : "Start by adding everyone at the table, including you." }, [
        ...s.people.map((p) => Link(p.name, {
          id: p.id,
          value: cash(s, b.owed[p.id]),
          remove: () => dropPerson(s, p),
        }, () => personScreen(s, p))),
        TextField("Add a person", {
          id: "new-person",
          bind: [ui, "newName"],
          keepFocus: true,
          submit: () => addPerson(s, ui),
        }),
        ui.newName.trim() ? Button("Add", { symbol: "plus" }, () => addPerson(s, ui)) : null,
      ]),

      Section("Items", s.items.length
        ? s.items.map((i) => Row(i.name, {
            id: i.id,
            detail: hasPeople ? whoText(s, i) : null,
            value: cash(s, cents(i.price)),
            remove: () => { s.items = s.items.filter((x) => x.id !== i.id); },
          }, hasPeople ? () => {
            ui.draft = { id: i.id, name: i.name, price: i.price, who: i.who.slice() };
          } : null))
        : [Row("Nothing on the bill yet", { symbol: "fork.knife", color: "secondary" })]),

      Section("Tip and tax", { footer: "Split in proportion to what each person had. Leave tax empty if prices already include it." }, [
        Stepper("Tip percent", { bind: [s, "tip"], min: 0, max: 50, step: 1, detail: cash(s, b.tip) }),
        TextField("Tax amount (optional)", { bind: [s, "tax"], keyboard: "decimal" }),
        Picker("Currency", {
          bind: [s, "currency"],
          style: "menu",
          options: ["USD", "EUR", "GBP", "CAD", "AUD", "NZD", "CHF", "SEK", "NOK", "DKK", "PLN", "INR", "MXN", "BRL"],
        }),
      ]),

      Sheet({ open: !!ui.draft, close: () => { ui.draft = null; } }, () => itemSheet(s, ui)),
    ]);
  },
});