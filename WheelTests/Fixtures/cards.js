const STARTER = `la casa|the house|Mi casa es pequeña.
el agua|the water|Quiero un vaso de agua.
comer|to eat|Vamos a comer a las dos.
el pan|the bread|Compro pan cada mañana.
grande|big|Es una ciudad muy grande.
la calle|the street|La calle está vacía.
hablar|to speak|¿Puedes hablar más despacio?
hoy|today|Hoy no trabajo.
el amigo|the friend (male)|Luis es mi mejor amigo.
la mesa|the table|El libro está en la mesa.
beber|to drink|¿Qué quieres beber?
siempre|always|Siempre llega tarde.
la ventana|the window|Abre la ventana, por favor.
el perro|the dog|El perro duerme en el sofá.
pequeño|small|Tengo un coche pequeño.
ir|to go|Quiero ir a la playa.
mañana|tomorrow|Nos vemos mañana.
la cuenta|the bill|La cuenta, por favor.
el tiempo|the time, the weather|No tengo tiempo.
querer|to want, to love|¿Qué quieres hacer?
nunca|never|Nunca como carne.
la puerta|the door|Cierra la puerta.
el gato|the cat|El gato está en la cocina.
vivir|to live|Vivo cerca del mar.
barato|cheap|Este hotel es barato.
la noche|the night|Anoche fue una noche larga.
el trabajo|the work, the job|Me gusta mi trabajo.
poder|to be able to|No puedo dormir.
ayer|yesterday|Ayer fui al cine.
la comida|the food|La comida está fría.
el coche|the car (Spain)|El coche es rojo.
saber|to know (a fact)|No sé la respuesta.
caro|expensive|El vino es muy caro.
la lluvia|the rain|Me gusta la lluvia.
el dinero|the money|No llevo dinero.
conocer|to know (a person or place)|¿Conoces a mi hermana?
cerca|near|El banco está cerca.
la playa|the beach|Pasamos el día en la playa.
el libro|the book|Estoy leyendo un libro.
comprar|to buy|Tengo que comprar leche.
lejos|far|La estación está lejos.
la cocina|the kitchen|Mi padre está en la cocina.
el hermano|the brother|Mi hermano vive en Lima.
dormir|to sleep|Necesito dormir más.
feliz|happy|Estoy muy feliz hoy.
la llave|the key|He perdido la llave.
el tren|the train|El tren sale a las ocho.
buscar|to look for|Busco una farmacia.
cansado|tired|Estoy cansado.
la semana|the week|Trabajo toda la semana.
el desayuno|the breakfast|El desayuno está listo.
esperar|to wait, to hope|Espera un momento.
todavía|still, yet|Todavía no he comido.
la cabeza|the head|Me duele la cabeza.
el pueblo|the village, the town|Mi abuela vive en un pueblo.
aprender|to learn|Quiero aprender español.
demasiado|too much|Hablas demasiado.
la ropa|the clothes|La ropa está limpia.
el cielo|the sky|El cielo está azul.
olvidar|to forget|No quiero olvidar tu nombre.`;

const GAPS = [0, 1, 2, 4, 8, 16, 35];
const startWords = STARTER.split("\n").map((line, i) => {
  const [es, en, ex] = line.split("|");
  return { id: "w" + i, es, en, ex, box: 0, due: null };
});

const plain = (t) => t.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim();
const inDays = (n) => day(now() + n * 86400000);
const byId = (s, id) => s.words.find((w) => w.id === id);

// Bring today's stack up to date: due words first, then the day's new ones.
function fill(s) {
  const today = day();
  if (s.q.day !== today) s.q = { day: today, ids: [], fresh: 0, extra: 0, turn: s.q.turn + 1 };
  const q = s.q;
  let ids = q.ids.filter((id) => byId(s, id));
  const have = new Set(ids);
  s.words.forEach((w) => { if (w.due && w.due <= today && !have.has(w.id)) ids.push(w.id); });
  const waiting = ids.filter((id) => !byId(s, id).due);
  const room = Math.max(0, s.perDay + q.extra - q.fresh);
  if (waiting.length > room) {
    const drop = new Set(waiting.slice(room));
    ids = ids.filter((id) => !drop.has(id));
  } else {
    s.words.filter((w) => !w.due && !have.has(w.id)).slice(0, room - waiting.length).forEach((w) => ids.push(w.id));
  }
  if (ids.join() !== q.ids.join()) q.ids = ids;
}

function answer(s, ui, knew) {
  const id = s.q.ids[0];
  const w = id && byId(s, id);
  if (!w) return;
  ui.last = { id, box: w.box, due: w.due, q: JSON.parse(JSON.stringify(s.q)) };
  const isNew = !w.due;
  if (isNew) s.q.fresh += 1;
  s.q.ids.shift();
  if (knew) {
    w.box = isNew ? 2 : Math.min(6, w.box + 1);
    w.due = inDays(GAPS[w.box]);
  } else {
    w.box = 0;
    w.due = day();
    s.q.ids.splice(Math.min(3, s.q.ids.length), 0, id);
  }
  s.q.turn += 1;
  haptic(knew ? "success" : "light");
}

function undo(s, ui) {
  const l = ui.last;
  if (!l) return;
  const w = byId(s, l.id);
  const turn = s.q.turn + 1;
  if (w) { w.box = l.box; w.due = l.due; }
  if (l.q.day === day()) s.q = { ...l.q, turn };
  ui.last = null;
  fill(s);
  haptic();
}

function saveWord(s, ui) {
  const e = ui.edit;
  const es = e.es.trim(), en = e.en.trim(), ex = e.ex.trim();
  if (!es || !en) return;
  if (s.words.some((w) => w.id !== e.id && w.es.toLowerCase() === es.toLowerCase())) {
    notice("Already in your words", `You already have a card for “${es}”.`);
    return;
  }
  if (e.id) {
    const w = byId(s, e.id);
    if (w) { w.es = es; w.en = en; w.ex = ex; }
    ui.edit = null;
  } else {
    // Your own words come before the starter words still waiting.
    const at = s.words.findIndex((w) => !w.due && !w.mine);
    const w = { id: uid(), es, en, ex, box: 0, due: null, mine: true };
    if (at < 0) s.words.push(w); else s.words.splice(at, 0, w);
    ui.edit = { id: null, es: "", en: "", ex: "", added: es };
  }
  fill(s);
  haptic("success");
}

function dueText(w) {
  if (!w.due) return "";
  if (w.due <= day()) return "Today";
  if (w.due === inDays(1)) return "Tomorrow";
  return fmt.date(w.due, "short");
}

function practice(s, ui) {
  const w = byId(s, s.q.ids[0]);
  const unseen = s.words.filter((x) => !x.due).length;
  const tomorrow = s.words.filter((x) => x.due && x.due <= inDays(1)).length + Math.min(unseen, s.perDay);
  const toolbar = [
    Button("Undo", { symbol: "arrow.uturn.backward", iconOnly: true, disabled: !ui.last }, () => undo(s, ui)),
    Button("Settings", { symbol: "slider.horizontal.3", iconOnly: true }, () => { ui.settings = true; }),
  ];
  const settings = Sheet({ open: ui.settings, height: "medium", close: () => { ui.settings = false; fill(s); } }, () =>
    Screen("Settings", { toolbar: [Button("Done", () => { ui.settings = false; fill(s); })] }, [
      Section("Show first", { part: "Show first" }, [
        Picker("Show first", { bind: [s, "first"], style: "segments", options: [{ value: "es", text: "Spanish" }, { value: "en", text: "English" }] }),
      ]),
      Section({ part: "New words", footer: "Words you've already started come back on their own days, on top of these." }, [
        Stepper("New words a day", { bind: [s, "perDay"], min: 0, max: 50 }),
      ]),
    ]));

  if (w) {
    const es = s.first === "es";
    return Screen("Practice", { compact: true, toolbar }, [
      Page("Card", {
        part: "Card",
        height: 452,
        data: {
          turn: s.q.turn, left: s.q.ids.length, box: w.box, isNew: !w.due,
          front: es ? w.es : w.en, back: es ? w.en : w.es, ex: w.ex || "", spanishFirst: es,
        },
        answer(knew) { answer(s, ui, knew); },
      }),
      settings,
    ]);
  }

  if (!s.words.length) {
    return Screen("Practice", { compact: true, toolbar }, [
      VStack({ part: "No words", gap: 8, padding: [80, 20] }, [
        Text("No cards yet", { style: "title", weight: "bold" }),
        Text("Add your first word in Words.", { color: "secondary" }),
      ]),
      settings,
    ]);
  }

  return Screen("Practice", { compact: true, toolbar }, [
    VStack({ part: "Finished", gap: 6, align: "leading", grow: true, padding: [12, 0] }, [
      Text("Done for today", { style: "largeTitle", weight: "bold" }),
      Text(tomorrow ? `${tomorrow} ${tomorrow === 1 ? "card" : "cards"} tomorrow. Every tile is a word, and it fills in as you learn it.` : "Nothing due tomorrow. Add more words in Words.", { color: "secondary" }),
    ]),
    unseen > 0 && Button(`Learn ${Math.min(5, unseen)} more now`, { part: "Learn more", style: "main", wide: true }, () => {
      const left = Math.max(0, s.perDay + s.q.extra - s.q.fresh);
      s.q.extra += 5 - Math.min(5, left);
      ui.last = null;
      fill(s);
      haptic();
    }),
    Page("Wall", { part: "Word wall", data: { boxes: s.words.map((x) => (x.due ? x.box : -1)) } }),
    settings,
  ]);
}

function wordList(s, ui) {
  const find = plain(ui.find);
  const shown = find ? s.words.filter((w) => plain(w.es).includes(find) || plain(w.en).includes(find)) : s.words;
  const row = (w) => Row(w.es, {
    id: w.id, detail: w.en, value: dueText(w),
    remove: () => confirm({ title: `Delete “${w.es}”?`, message: "Its progress goes too.", action: "Delete", destructive: true }, () => {
      s.words = s.words.filter((x) => x.id !== w.id);
      ui.last = null;
      s.q.turn += 1;
      fill(s);
    }),
  }, () => { ui.edit = { id: w.id, es: w.es, en: w.en, ex: w.ex || "", added: "" }; });

  const learning = shown.filter((w) => w.due && w.box < 5).sort((a, b) => (a.due < b.due ? -1 : a.due > b.due ? 1 : 0));
  const known = shown.filter((w) => w.due && w.box >= 5);
  const fresh = shown.filter((w) => !w.due);
  const e = ui.edit || { id: null, es: "", en: "", ex: "", added: "" };

  return Screen("Words", {
    search: TextField("Spanish or English", { bind: [ui, "find"] }),
    toolbar: [Button("Add a word", { symbol: "plus", iconOnly: true }, () => { ui.edit = { id: null, es: "", en: "", ex: "", added: "" }; })],
  }, [
    learning.length > 0 && Section("Learning", { part: "Learning" }, learning.map(row)),
    fresh.length > 0 && Section("Not started", { part: "Not started" }, fresh.map(row)),
    known.length > 0 && Section("Known well", { part: "Known well" }, known.map(row)),
    !shown.length && Section({ part: "Nothing found" }, [
      Text(find ? "No words match that." : "Tap + to add your first word.", { color: "secondary" }),
    ]),
    Sheet({ open: !!ui.edit, close: () => { ui.edit = null; } }, () =>
      Screen(e.id ? "Edit word" : "Add a word", {
        toolbar: [Button(e.id ? "Save" : "Add", { disabled: !e.es.trim() || !e.en.trim() }, () => saveWord(s, ui))],
      }, [
        Section({ part: "Word fields", footer: e.added ? `Added “${e.added}”. Add another, or close when you're done.` : "Include el or la with nouns, so you learn them together." }, [
          TextField("Spanish", { bind: [e, "es"], focus: !e.id }),
          TextField("English", { bind: [e, "en"] }),
        ]),
        Section("Example", { part: "Example field" }, [
          TextArea("A short sentence, if you like", { bind: [e, "ex"], lines: 3 }),
        ]),
      ])),
  ]);
}

app({
  name: "Palabras",
  icon: { symbol: "rectangle.on.rectangle.angled", color: "#2F66C8" },
  theme: {
    background: { light: "#F2F5FA", dark: "#0E1522" },
    card: { light: "#FFFFFF", dark: "#1B2538" },
    text: { light: "#14213A", dark: "#EDF2FB" },
  },
  state: {
    words: startWords,
    perDay: 10,
    first: "es",
    q: { day: "", ids: [], fresh: 0, extra: 0, turn: 0 },
  },
  ui: { settings: false, edit: null, find: "", last: null },
  glance(s) {
    const n = s.q.day === day()
      ? s.q.ids.length
      : s.words.filter((w) => w.due && w.due <= day()).length + Math.min(s.perDay, s.words.filter((w) => !w.due).length);
    return n ? `${n} ${n === 1 ? "card" : "cards"} to go` : "Done for today";
  },
  appear(s) {
    fill(s);
    every(60, () => { if (s.q.day !== day()) fill(s); });
  },
  view(s, ui) {
    return Tabs([
      Tab("Practice", { symbol: "rectangle.on.rectangle.angled" }, practice(s, ui)),
      Tab("Words", { symbol: "list.bullet" }, wordList(s, ui)),
    ]);
  },
});

```html Card
<style>
  * { box-sizing: border-box }
  body { margin: 0; overflow: hidden }
  main { height: 452px; padding: 0 2px; display: flex; flex-direction: column; -webkit-user-select: none; user-select: none }
  .left { margin: 0; height: 30px; font-size: 15px; opacity: .65; font-variant-numeric: tabular-nums }
  .stage { position: relative; height: 346px; perspective: 1200px }
  .under { position: absolute; left: 12px; right: 12px; top: 12px; bottom: 0; border-radius: 22px; background: light-dark(#D8E1F0, #2A374F) }
  .card { position: absolute; inset: 0 0 10px; touch-action: pan-y; cursor: pointer }
  .inner { position: absolute; inset: 0; transform-style: preserve-3d; -webkit-transform-style: preserve-3d }
  .face {
    position: absolute; inset: 0; border-radius: 22px; padding: 22px 24px;
    display: flex; flex-direction: column;
    backface-visibility: hidden; -webkit-backface-visibility: hidden;
  }
  .front { background: var(--card); color: var(--text); box-shadow: 0 1px 3px rgba(20,33,58,.14) }
  .back { background: #2456AE; color: #fff; transform: rotateY(180deg) }
  .tag { font-size: 15px; height: 20px; opacity: .7 }
  .mid { flex: 1; min-height: 0; display: flex; flex-direction: column; justify-content: center; gap: 14px; overflow: hidden }
  .word { margin: 0; font-family: "Avenir Next", system-ui; font-weight: 700; line-height: 1.12; letter-spacing: -.015em; overflow-wrap: anywhere }
  .ex { margin: 0; font-size: 18px; line-height: 1.4; opacity: .88 }
  .tiles { display: flex; gap: 5px; height: 30px }
  .tiles svg { width: 30px; height: 30px; color: #2F66C8; --petal: #fff }
  .tiles svg.off { color: light-dark(#E4EAF4, #2A374F); --petal: light-dark(#F4F7FB, #344362); --dot: transparent }
  .actions { margin-top: 16px; display: flex; gap: 10px }
  button {
    flex: 1; height: 54px; border: 0; border-radius: 16px; font: 600 17px var(--font, system-ui);
    background: #2F66C8; color: #fff; transition: transform .15s ease-out; touch-action: manipulation;
  }
  button.no { background: light-dark(#F6D48A, #F2B134); color: #3A2900 }
  button.hot { transform: scale(1.04) }
  button:active { transform: scale(.97) }
  [hidden] { display: none !important }
</style>
<svg width="0" height="0" style="position:absolute" aria-hidden="true">
  <symbol id="tile" viewBox="0 0 40 40">
    <rect width="40" height="40" rx="4" fill="currentColor"/>
    <g style="fill:var(--petal)">
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z"/>
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z" transform="rotate(90 20 20)"/>
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z" transform="rotate(180 20 20)"/>
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z" transform="rotate(270 20 20)"/>
    </g>
    <circle cx="20" cy="20" r="4.5" style="fill:var(--dot, #F2B134)"/>
  </symbol>
</svg>
<main>
  <p class="left" id="left"></p>
  <div class="stage">
    <div class="under" id="under"></div>
    <div class="card" id="card">
      <div class="inner" id="inner">
        <div class="face front" id="front">
          <div class="tag" id="tag"></div>
          <div class="mid"><p class="word" id="q"></p></div>
          <div class="tiles" id="tiles" role="img"></div>
        </div>
        <div class="face back" id="back" aria-hidden="true">
          <div class="tag" id="echo"></div>
          <div class="mid"><p class="word" id="a"></p><p class="ex" id="ex" lang="es"></p></div>
        </div>
      </div>
    </div>
  </div>
  <div class="actions">
    <button id="show">Show answer</button>
    <button id="no" class="no" hidden>Not yet</button>
    <button id="yes" hidden>Knew it</button>
  </div>
</main>
<script>
  const $ = (id) => document.getElementById(id);
  const card = $("card"), inner = $("inner");
  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  let turn = null, flipped = false, busy = false, drag = null;

  const NS = "http://www.w3.org/2000/svg";
  const tiles = Array.from({ length: 6 }, () => {
    const svg = document.createElementNS(NS, "svg");
    const use = document.createElementNS(NS, "use");
    use.setAttribute("href", "#tile");
    svg.appendChild(use);
    $("tiles").appendChild(svg);
    return svg;
  });

  function word(el, text, spanish) {
    el.textContent = text;
    el.lang = spanish ? "es" : "en";
    const longest = Math.max(...text.split(/\s+/).map((p) => p.length));
    el.style.fontSize = (text.length > 60 ? 24 : text.length > 28 || longest > 13 ? 32 : text.length > 16 || longest > 10 ? 40 : 52) + "px";
  }

  function flip(to, animate) {
    flipped = to;
    inner.style.transition = animate && !calm ? "transform .32s cubic-bezier(.2,.7,.2,1)" : "none";
    inner.style.transform = to ? "rotateY(180deg)" : "rotateY(0deg)";
    $("front").setAttribute("aria-hidden", to);
    $("back").setAttribute("aria-hidden", !to);
    $("show").hidden = to;
    $("no").hidden = $("yes").hidden = !to;
  }

  function hot(dx) {
    $("yes").classList.toggle("hot", dx > 80);
    $("no").classList.toggle("hot", dx < -80);
  }

  function reset() {
    busy = false;
    hot(0);
    flip(false, false);
    card.style.transition = "none";
    card.style.opacity = 1;
    card.style.transform = calm ? "none" : "translateY(10px) scale(.96)";
    card.getBoundingClientRect();
    card.style.transition = "transform .2s ease-out";
    card.style.transform = "none";
  }

  function grade(knew) {
    if (busy || !flipped) return;
    busy = true;
    const way = knew ? 1 : -1;
    card.style.transition = calm ? "opacity .15s" : "transform .22s ease-out, opacity .22s ease-out";
    if (!calm) card.style.transform = `translateX(${way * 115}%) rotate(${way * 9}deg)`;
    card.style.opacity = 0;
    setTimeout(() => {
      wheel.send("answer", knew);
      setTimeout(() => { if (busy) reset(); }, 600);
    }, calm ? 150 : 210);
  }

  wheel.show((d) => {
    if (!d) return;
    const changed = turn !== d.turn;
    const first = turn === null;
    turn = d.turn;
    if (changed && !first) reset();
    if (first) flip(false, false);
    $("left").textContent = d.left === 1 ? "Last card" : d.left + " cards left";
    $("under").hidden = d.left < 2;
    $("tag").textContent = d.isNew ? "New word" : "";
    $("echo").textContent = d.front;
    word($("q"), d.front, d.spanishFirst);
    word($("a"), d.back, !d.spanishFirst);
    $("ex").textContent = d.ex;
    $("ex").hidden = !d.ex;
    tiles.forEach((t, i) => t.setAttribute("class", i < d.box ? "" : "off"));
    $("tiles").setAttribute("aria-label", `Learned ${d.box} of 6`);
  });

  card.addEventListener("pointerdown", (e) => {
    if (busy || drag) return;
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY, dx: 0, moved: false };
    card.setPointerCapture(e.pointerId);
    card.style.transition = "none";
  });
  card.addEventListener("pointermove", (e) => {
    if (!drag || e.pointerId !== drag.id) return;
    drag.dx = e.clientX - drag.x;
    if (Math.hypot(drag.dx, e.clientY - drag.y) > 8) drag.moved = true;
    if (!flipped || !drag.moved) return;
    card.style.transform = `translateX(${drag.dx}px) rotate(${drag.dx / 28}deg)`;
    hot(drag.dx);
  });
  function settle() {
    card.style.transition = "transform .22s ease-out";
    card.style.transform = "none";
    hot(0);
  }
  card.addEventListener("pointerup", (e) => {
    if (!drag || e.pointerId !== drag.id) return;
    const { dx, moved } = drag;
    drag = null;
    if (!moved) { wheel.haptic("light"); flip(!flipped, true); }
    else if (flipped && Math.abs(dx) > 80) grade(dx > 0);
    else settle();
  });
  card.addEventListener("pointercancel", () => { drag = null; settle(); });

  $("show").addEventListener("click", () => { if (!busy) { wheel.haptic("light"); flip(true, true); } });
  $("no").addEventListener("click", () => grade(false));
  $("yes").addEventListener("click", () => grade(true));
</script>
```

```html Wall
<style>
  body { margin: 0 }
  #wall { display: grid; grid-template-columns: repeat(10, 1fr); gap: 3px; padding: 12px 0 }
  #wall svg { width: 100%; aspect-ratio: 1; display: block; color: #2F66C8; --petal: #fff }
  #wall svg.b-1 { color: light-dark(#E1E8F3, #1D283C); --petal: light-dark(#EDF1F8, #243149); --dot: transparent }
  #wall svg.b0, #wall svg.b1 { color: light-dark(#B9CCEB, #2B4270); --petal: light-dark(#E6EDF9, #3D588F); --dot: transparent }
  #wall svg.b2, #wall svg.b3 { color: light-dark(#7FA3DF, #3558A0); --petal: light-dark(#F2F6FC, #8FB0E8); --dot: transparent }
  #wall svg.b4 { color: light-dark(#4C7DD3, #2F66C8); --petal: light-dark(#fff, #C8D9F6); --dot: transparent }
</style>
<svg width="0" height="0" style="position:absolute" aria-hidden="true">
  <symbol id="tile" viewBox="0 0 40 40">
    <rect width="40" height="40" rx="3" fill="currentColor"/>
    <g style="fill:var(--petal)">
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z"/>
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z" transform="rotate(90 20 20)"/>
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z" transform="rotate(180 20 20)"/>
      <path d="M20 20Q5 18 4 4Q18 5 20 20Z" transform="rotate(270 20 20)"/>
    </g>
    <circle cx="20" cy="20" r="4.5" style="fill:var(--dot, #F2B134)"/>
  </symbol>
</svg>
<div id="wall" role="img"></div>
<script>
  const wall = document.getElementById("wall");
  const NS = "http://www.w3.org/2000/svg";
  wheel.show((d) => {
    const boxes = (d && d.boxes) || [];
    while (wall.children.length > boxes.length) wall.lastChild.remove();
    while (wall.children.length < boxes.length) {
      const svg = document.createElementNS(NS, "svg");
      const use = document.createElementNS(NS, "use");
      use.setAttribute("href", "#tile");
      svg.appendChild(use);
      wall.appendChild(svg);
    }
    const sorted = [...boxes].sort((a, b) => b - a);
    sorted.forEach((b, i) => wall.children[i].setAttribute("class", "b" + b));
    wall.setAttribute("aria-label", `${boxes.filter((b) => b >= 0).length} of ${boxes.length} words started, ${boxes.filter((b) => b >= 5).length} known well`);
  });
</script>
```