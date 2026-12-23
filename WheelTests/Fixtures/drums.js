app({
  name: "Drums",
  icon: { symbol: "square.grid.4x3.fill", color: "#E2401B" },
  theme: { background: "#DADBD6", card: "#EDEEEA", text: "#1D1E1C", mode: "light" },
  state: {
    tempo: 108,
    current: "A",
    patterns: {
      A: {
        kick: "1000001000100000",
        snare: "0000100000001000",
        clap: "0000000000000000",
        hat: "1010101010101000",
        open: "0000000000000010",
        bell: "0000000000000000",
      },
      B: {},
      C: {},
      D: {},
    },
  },
  glance: (s) => `Pattern ${s.current}, ${s.tempo} bpm`,
  view(s) {
    return Screen("Drums", { full: true }, [
      Page("Machine", {
        part: "Drum machine",
        data: { tempo: s.tempo, current: s.current, patterns: s.patterns },
        beat(d) { s.patterns[d.name] = d.beat; },
        tempo(n) { s.tempo = n; },
        pattern(name) { s.current = name; },
      }),
    ]);
  },
});

```html Machine
<style>
  :root { --ink: #1d1e1c; --hot: #e2401b; --key: #f1f2ee; --well: #c5c7c0; --quiet: #565852 }
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent }
  body { margin: 0; background: #dadbd6; color: var(--ink) }
  main {
    position: fixed; inset: 0; display: flex; flex-direction: column; gap: 10px;
    padding: calc(env(safe-area-inset-top) + 4px) 16px calc(env(safe-area-inset-bottom) + 10px);
    font-family: "Helvetica Neue", system-ui; user-select: none; -webkit-user-select: none;
    max-width: 560px; margin: 0 auto;
  }
  button { font: inherit; color: inherit; background: none; border: 0; padding: 0; margin: 0; touch-action: manipulation }
  button:focus-visible { outline: 3px solid var(--ink); outline-offset: 2px }

  .patterns { display: flex; justify-content: flex-end; height: 44px; flex: none }
  .patterns button { width: 44px; height: 44px; font-size: 17px; font-weight: 500; color: var(--quiet); position: relative }
  .patterns button[aria-pressed=true] { color: var(--ink); font-weight: 700 }
  .patterns button[aria-pressed=true]::after {
    content: ""; position: absolute; left: 12px; right: 12px; bottom: 6px; height: 3px; background: var(--hot)
  }

  .rows { flex: 6 1 0; min-height: 0; max-height: 270px; display: flex; flex-direction: column }
  .rows button { flex: 1 1 0; min-height: 0; display: flex; align-items: center; width: 100%; text-align: left }
  .rows .name { width: 78px; flex: none; font-size: 15px; color: var(--quiet) }
  .rows [aria-pressed=true] .name { color: var(--ink); font-weight: 700 }
  .cells { flex: 1; display: grid; grid-template-columns: repeat(16, 1fr); gap: 3px; height: 62% }
  .cells i { background: var(--well); border-radius: 2px }
  .cells i:nth-child(4n+1):not(:first-child) { margin-left: 3px }
  .cells i.on { background: var(--ink) }
  [aria-pressed=true] .cells i.on { background: var(--hot) }
  .cells i.now { background: #a3a59d }
  .cells i.on.now { background: #fff }
  [aria-pressed=true] .cells i.on.now { background: #fff }

  .head { display: flex; align-items: center; justify-content: space-between; height: 44px; flex: none }
  .head h1 { margin: 0; font-size: 30px; font-weight: 700; letter-spacing: -.02em }
  .head button { height: 44px; min-width: 60px; text-align: right; font-size: 16px; font-weight: 500 }
  .head button:disabled { color: #85877f }

  .pads { flex: 7 1 0; min-height: 200px; max-height: 360px; display: grid; grid-template: repeat(4, 1fr) / repeat(4, 1fr); gap: 8px; touch-action: none }
  .pads button {
    position: relative; border-radius: 7px; background: var(--key); touch-action: none;
    box-shadow: 0 2px 0 #b1b3ab; transition: background-color .15s ease-out
  }
  .pads button span { position: absolute; left: 9px; top: 7px; font-size: 13px; font-weight: 500; color: var(--quiet); font-variant-numeric: tabular-nums }
  .pads button[aria-pressed=true] { background: var(--hot); box-shadow: 0 2px 0 #a52a0e }
  .pads button[aria-pressed=true] span { color: #fff }
  .pads button.now { background: #b9bbb3; transition: none }
  .pads button.now[aria-pressed=true] { background: var(--ink); box-shadow: 0 2px 0 #000 }

  .deck { display: flex; align-items: center; justify-content: space-between; gap: 14px; height: 68px; flex: none; margin-top: auto; padding-top: 8px }
  .tempo { display: flex; align-items: center }
  .tempo button { width: 44px; height: 52px; font-size: 19px; touch-action: none }
  .tempo div { width: 62px; text-align: center; line-height: 1 }
  .tempo b { display: block; font-size: 28px; font-weight: 700; letter-spacing: -.02em; font-variant-numeric: tabular-nums }
  .tempo small { display: block; font-size: 12px; margin-top: 3px; color: var(--quiet) }
  #play {
    flex: 1; height: 58px; border-radius: 7px; background: var(--ink); color: #fff;
    font-size: 18px; font-weight: 700; display: flex; align-items: center; justify-content: center; gap: 9px
  }
  #play:active { background: #3a3c38 }
  @media (prefers-reduced-motion: reduce) { .pads button { transition: none } }
</style>
<main>
  <div class="patterns" id="patterns" role="group" aria-label="Pattern"></div>
  <div class="rows" id="rows" role="group" aria-label="Sounds"></div>
  <div class="head"><h1 id="title">Kick</h1><button id="clear">Clear</button></div>
  <div class="pads" id="pads" role="group" aria-label="Steps"></div>
  <div class="deck">
    <div class="tempo">
      <button id="slower" aria-label="Slower"><sf-symbol name="minus" weight="semibold"></sf-symbol></button>
      <div><b id="bpm">108</b><small>bpm</small></div>
      <button id="faster" aria-label="Faster"><sf-symbol name="plus" weight="semibold"></sf-symbol></button>
    </div>
    <button id="play"><sf-symbol id="playIcon" name="play.fill"></sf-symbol><span id="playText">Play</span></button>
  </div>
</main>
<script>
  const VOICES = [["kick", "Kick"], ["snare", "Snare"], ["clap", "Clap"], ["hat", "Hat"], ["open", "Open hat"], ["bell", "Cowbell"]];
  const EMPTY = "0".repeat(16);
  const $ = (id) => document.getElementById(id);
  let patterns = { A: {}, B: {}, C: {}, D: {} }, current = "A", tempo = 108, voice = "kick";
  let loaded = false, undo = null, shown = -1;

  // ---- Sound ----
  let ctx = null, out, noise, openGain = null;
  function wake() {
    if (!ctx) {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return false;
      try { if (navigator.audioSession) navigator.audioSession.type = "playback"; } catch (e) {}
      ctx = new AC();
      const squash = ctx.createDynamicsCompressor();
      squash.threshold.value = -10; squash.ratio.value = 4;
      out = ctx.createGain(); out.gain.value = 0.8;
      out.connect(squash); squash.connect(ctx.destination);
      noise = ctx.createBuffer(1, ctx.sampleRate, ctx.sampleRate);
      const d = noise.getChannelData(0);
      for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
    }
    if (ctx.state !== "running") { const p = ctx.resume(); if (p && p.catch) p.catch(() => {}); }
    return true;
  }
  function env(t, level, length) {
    const g = ctx.createGain();
    g.gain.setValueAtTime(level, t);
    g.gain.exponentialRampToValueAtTime(0.0008, t + length);
    g.connect(out);
    return g;
  }
  function tone(t, type, from, to, sweep, length, dest) {
    const o = ctx.createOscillator();
    o.type = type;
    o.frequency.setValueAtTime(from, t);
    if (to !== from) o.frequency.exponentialRampToValueAtTime(to, t + sweep);
    o.connect(dest); o.start(t); o.stop(t + length + 0.02);
  }
  function hiss(t, kind, freq, q, length, dest) {
    const n = ctx.createBufferSource(), f = ctx.createBiquadFilter();
    n.buffer = noise; f.type = kind; f.frequency.value = freq; f.Q.value = q;
    n.connect(f); f.connect(dest);
    n.start(t, Math.random() * 0.4); n.stop(t + length + 0.02);
  }
  function choke(t) {
    if (!openGain) return;
    openGain.gain.cancelScheduledValues(t);
    openGain.gain.setTargetAtTime(0.0001, t, 0.008);
    openGain = null;
  }
  const SOUND = {
    kick(t) {
      tone(t, "sine", 165, 46, 0.11, 0.5, env(t, 1, 0.5));
      hiss(t, "lowpass", 2400, 0.5, 0.015, env(t, 0.25, 0.015));
    },
    snare(t) {
      tone(t, "triangle", 230, 170, 0.05, 0.13, env(t, 0.55, 0.13));
      hiss(t, "highpass", 1500, 0.6, 0.2, env(t, 0.5, 0.2));
    },
    clap(t) {
      [0, 0.011, 0.023].forEach((d) => hiss(t + d, "bandpass", 1300, 1.3, 0.02, env(t + d, 0.8, 0.02)));
      hiss(t + 0.033, "bandpass", 1300, 1.1, 0.2, env(t + 0.033, 0.75, 0.2));
    },
    hat(t) { choke(t); hiss(t, "highpass", 7800, 0.8, 0.055, env(t, 0.38, 0.055)); },
    open(t) { choke(t); openGain = env(t, 0.34, 0.38); hiss(t, "highpass", 7200, 0.8, 0.38, openGain); },
    bell(t) {
      const f = ctx.createBiquadFilter();
      f.type = "bandpass"; f.frequency.value = 1100; f.Q.value = 0.9;
      f.connect(env(t, 0.42, 0.32));
      tone(t, "square", 562, 562, 0, 0.32, f);
      tone(t, "square", 845, 845, 0, 0.32, f);
    },
  };
  function hit(v) { if (wake()) SOUND[v](ctx.currentTime + 0.005); }

  // ---- Playing ----
  let playing = false, timer = 0, frame = 0, step = 0, next = 0, queue = [];
  function schedule() {
    if (next < ctx.currentTime - 0.05) next = ctx.currentTime + 0.03;
    while (next < ctx.currentTime + 0.12) {
      for (const [v] of VOICES) if (line(v)[step] === "1") SOUND[v](next);
      queue.push([step, next]);
      next += 15 / tempo;
      step = (step + 1) % 16;
    }
  }
  function follow() {
    if (!playing) return;
    let at = shown;
    while (queue.length && queue[0][1] <= ctx.currentTime) at = queue.shift()[0];
    if (at !== shown) playhead(at);
    frame = requestAnimationFrame(follow);
  }
  function start() {
    if (playing || !wake()) return;
    playing = true; step = 0; queue = []; next = ctx.currentTime + 0.06;
    schedule();
    timer = setInterval(schedule, 25);
    frame = requestAnimationFrame(follow);
    drawPlay();
  }
  function stop() {
    if (!playing) return;
    playing = false;
    clearInterval(timer); cancelAnimationFrame(frame);
    playhead(-1); drawPlay();
  }
  document.addEventListener("visibilitychange", () => { if (document.hidden) stop(); });

  // ---- Building ----
  const patternButtons = {}, rows = {}, pads = [];
  for (const name of ["A", "B", "C", "D"]) {
    const b = document.createElement("button");
    b.textContent = name; b.setAttribute("aria-label", "Pattern " + name);
    b.addEventListener("click", () => {
      if (name === current) return;
      current = name; undo = null;
      wheel.haptic("select"); wheel.send("pattern", name); draw();
    });
    $("patterns").append(b); patternButtons[name] = b;
  }
  for (const [v, label] of VOICES) {
    const b = document.createElement("button"), n = document.createElement("span"), c = document.createElement("span");
    n.className = "name"; n.textContent = label; c.className = "cells";
    const cells = [];
    for (let i = 0; i < 16; i++) { const e = document.createElement("i"); c.append(e); cells.push(e); }
    b.append(n, c);
    b.addEventListener("click", () => {
      if (voice !== v) undo = null;
      voice = v; hit(v); wheel.haptic("light"); draw();
    });
    $("rows").append(b); rows[v] = { b, cells, label };
  }
  for (let i = 0; i < 16; i++) {
    const b = document.createElement("button"), n = document.createElement("span");
    n.textContent = i + 1; b.append(n); b.setAttribute("aria-label", "Step " + (i + 1));
    b.dataset.i = i;
    $("pads").append(b); pads.push(b);
  }

  // ---- Drawing ----
  function line(v) { return (patterns[current] && patterns[current][v]) || EMPTY; }
  function draw() {
    for (const k in patternButtons) patternButtons[k].setAttribute("aria-pressed", k === current);
    for (const [v, label] of VOICES) {
      const l = line(v), r = rows[v], count = l.split("1").length - 1;
      r.b.setAttribute("aria-pressed", v === voice);
      r.b.setAttribute("aria-label", label + ", " + count + (count === 1 ? " hit" : " hits"));
      r.cells.forEach((e, i) => e.classList.toggle("on", l[i] === "1"));
    }
    const l = line(voice);
    pads.forEach((p, i) => p.setAttribute("aria-pressed", l[i] === "1"));
    $("title").textContent = rows[voice].label;
    $("clear").textContent = undo ? "Undo" : "Clear";
    $("clear").disabled = !undo && l === EMPTY;
    $("bpm").textContent = tempo;
  }
  function playhead(i) {
    for (const [at, on] of [[shown, false], [i, true]]) {
      if (at < 0) continue;
      pads[at].classList.toggle("now", on);
      for (const v in rows) rows[v].cells[at].classList.toggle("now", on);
    }
    shown = i;
  }
  function drawPlay() {
    $("playIcon").setAttribute("name", playing ? "stop.fill" : "play.fill");
    $("playText").textContent = playing ? "Stop" : "Play";
  }

  // ---- Editing ----
  function setLine(l) { patterns[current] = { ...patterns[current], [voice]: l }; }
  function save() { wheel.send("beat", { name: current, beat: { ...patterns[current] } }); }
  function put(i, on) {
    const l = line(voice);
    if ((l[i] === "1") === on) return;
    setLine(l.slice(0, i) + (on ? "1" : "0") + l.slice(i + 1));
    undo = null;
    if (on && !playing) hit(voice);
    wheel.haptic("light"); draw();
  }
  const fingers = new Map();
  let lifted = -1000;
  $("pads").addEventListener("pointerdown", (e) => {
    const p = e.target.closest("[data-i]");
    if (!p) return;
    wake();
    const i = +p.dataset.i, on = line(voice)[i] !== "1";
    try { $("pads").setPointerCapture(e.pointerId); } catch (x) {}
    fingers.set(e.pointerId, on);
    put(i, on);
  });
  $("pads").addEventListener("pointermove", (e) => {
    if (!fingers.has(e.pointerId)) return;
    const t = document.elementFromPoint(e.clientX, e.clientY), p = t && t.closest("[data-i]");
    if (p) put(+p.dataset.i, fingers.get(e.pointerId));
  });
  function lift(e) {
    if (!fingers.delete(e.pointerId)) return;
    lifted = performance.now(); wake(); save();
  }
  $("pads").addEventListener("pointerup", lift);
  $("pads").addEventListener("pointercancel", lift);
  $("pads").addEventListener("click", (e) => {
    const p = e.target.closest("[data-i]");
    if (!p || performance.now() - lifted < 400) return;
    const i = +p.dataset.i;
    put(i, line(voice)[i] !== "1"); save();
  });

  $("clear").addEventListener("click", () => {
    if (undo) { setLine(undo); undo = null; }
    else { undo = line(voice); setLine(EMPTY); }
    wheel.haptic("medium"); draw(); save();
  });

  function nudge(n) {
    const t = Math.max(50, Math.min(200, tempo + n));
    if (t === tempo) return;
    tempo = t; $("bpm").textContent = t; wheel.haptic("select");
  }
  for (const [id, n] of [["slower", -1], ["faster", 1]]) {
    let wait = 0, held = false, ended = -1000;
    const b = $(id);
    b.addEventListener("pointerdown", () => {
      clearTimeout(wait); held = true; nudge(n);
      const again = () => { nudge(n); wait = setTimeout(again, 70); };
      wait = setTimeout(again, 400);
    });
    const end = () => {
      if (!held) return;
      held = false; clearTimeout(wait); ended = performance.now(); wheel.send("tempo", tempo);
    };
    for (const k of ["pointerup", "pointercancel", "pointerleave"]) b.addEventListener(k, end);
    b.addEventListener("click", () => {
      if (performance.now() - ended < 400) return;
      nudge(n); wheel.send("tempo", tempo);
    });
  }

  $("play").addEventListener("click", () => { wheel.haptic("medium"); playing ? stop() : start(); });

  wheel.show((d) => {
    if (loaded || !d) return;   // after opening, this screen holds the newest version
    loaded = true;
    patterns = JSON.parse(JSON.stringify(d.patterns));
    current = d.current; tempo = d.tempo;
    draw();
  });
  draw();
</script>
```