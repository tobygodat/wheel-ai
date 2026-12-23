app({
  name: "Snake",
  icon: { symbol: "scribble.variable", color: "#1F5A3A" },
  theme: { background: "#EDF2E1", card: "#FFFFFF", text: "#183324", font: "rounded", mode: "light" },
  state: { best: 0 },
  glance: (s) => (s.best ? `Best: ${s.best} ${s.best === 1 ? "apple" : "apples"}` : "No games yet"),
  view(s) {
    return Screen("Snake", { full: true }, [
      Page("Lawn", {
        part: "Lawn",
        data: { best: s.best },
        over(score) {
          if (score > s.best) s.best = score;
        },
      }),
    ]);
  },
});

```html Lawn
<style>
  html, body { margin: 0; height: 100%; overflow: hidden; }
  #game {
    position: fixed; inset: 0; box-sizing: border-box;
    display: flex; flex-direction: column;
    padding: calc(env(safe-area-inset-top) + 4px) 12px calc(env(safe-area-inset-bottom) + 8px);
    background: #EDF2E1; color: #183324;
    font-family: ui-rounded, system-ui;
    touch-action: none; user-select: none; -webkit-user-select: none;
  }
  header { position: relative; height: 88px; flex: none; text-align: center; }
  #score { margin: 0; font-size: 56px; line-height: 60px; font-weight: 700; font-variant-numeric: tabular-nums; }
  #best { margin: 0; font-size: 15px; line-height: 20px; color: #4C6654; font-variant-numeric: tabular-nums; }
  #pause {
    position: absolute; right: 0; top: 6px; width: 48px; height: 48px;
    border: 0; background: none; color: #183324; font-size: 22px; padding: 0;
  }
  #stage { flex: 1; min-height: 0; position: relative; display: flex; align-items: center; justify-content: center; }
  canvas { display: block; border-radius: 10px; }
  #panel {
    position: absolute; left: 0; right: 0; bottom: 28px;
    display: flex; flex-direction: column; align-items: center; gap: 14px;
    text-align: center;
  }
  #message { margin: 0; font-size: 24px; line-height: 30px; font-weight: 700; padding: 0 20px; }
  #action {
    border: 0; border-radius: 28px; min-width: 200px; height: 56px; padding: 0 32px;
    background: #1F5A3A; color: #fff; font: 600 19px ui-rounded, system-ui;
  }
  #action:active { background: #174529; }
  [hidden] { display: none !important; }
</style>
<div id="game">
  <header>
    <p id="score">0</p>
    <p id="best"></p>
    <button id="pause" aria-label="Pause" hidden><sf-symbol name="pause.fill" weight="semibold"></sf-symbol></button>
  </header>
  <div id="stage">
    <canvas id="board" role="img" aria-label="Snake on a lawn"></canvas>
    <div id="panel">
      <p id="message">Swipe to start</p>
      <button id="action" hidden>Play again</button>
    </div>
  </div>
</div>
<script>
  const $ = (id) => document.getElementById(id);
  const canvas = $("board"), ctx = canvas.getContext("2d"), stage = $("stage");
  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const COLS = 15;
  let rows = 20, cell = 24;
  let mode = "ready"; // ready, playing, paused, over
  let snake = [], oldTail = null, dir = { x: 1, y: 0 }, turns = [], bulges = [];
  let food = null, foodAt = 0, score = 0, best = 0, wait = 0, last = 0;

  const same = (a, b) => a.x === b.x && a.y === b.y;
  const pace = () => Math.max(85, 165 - score * 2);

  function showBest() { $("best").textContent = best ? "Best " + best : "Eat the apples"; }

  function panel(text, button) {
    $("panel").hidden = !text;
    $("message").textContent = text || "";
    $("action").hidden = !button;
    $("action").textContent = button || "";
    $("pause").hidden = mode !== "playing";
  }

  function placeFood() {
    const free = [];
    for (let y = 0; y < rows; y++) for (let x = 0; x < COLS; x++) {
      if (!snake.some((p) => p.x === x && p.y === y)) free.push({ x, y });
    }
    food = free.length ? free[Math.floor(Math.random() * free.length)] : null;
    foodAt = performance.now();
  }

  function reset() {
    const w = stage.clientWidth, h = stage.clientHeight;
    if (w && h) rows = Math.max(8, Math.floor(h / (w / COLS)));
    const y = Math.floor(rows / 2);
    snake = [{ x: 5, y }, { x: 4, y }, { x: 3, y }];
    dir = { x: 1, y: 0 };
    turns = []; bulges = []; oldTail = null; score = 0; wait = 0;
    food = { x: 10, y };
    foodAt = performance.now();
    mode = "ready";
    $("score").textContent = "0";
    showBest();
    panel("Swipe to start");
    fit();
  }

  function fit() {
    const w = stage.clientWidth, h = stage.clientHeight;
    if (!w || !h) return;
    cell = Math.min(w / COLS, h / rows);
    const dpr = window.devicePixelRatio || 1;
    canvas.style.width = cell * COLS + "px";
    canvas.style.height = cell * rows + "px";
    canvas.width = Math.round(cell * COLS * dpr);
    canvas.height = Math.round(cell * rows * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  }

  function end(won) {
    mode = "over";
    const record = score > best;
    if (record) best = score;
    showBest();
    wheel.haptic(won ? "success" : "error");
    panel(won ? "You filled the lawn!" : record ? "New best: " + score : "Game over", "Play again");
    wheel.send("over", score);
  }

  function step() {
    if (turns.length) dir = turns.shift();
    const head = { x: snake[0].x + dir.x, y: snake[0].y + dir.y };
    const eating = food && same(head, food);
    const body = eating ? snake : snake.slice(0, -1);
    if (head.x < 0 || head.y < 0 || head.x >= COLS || head.y >= rows || body.some((p) => same(p, head))) {
      end(false);
      return;
    }
    snake.unshift(head);
    if (eating) {
      oldTail = null;
      bulges.push(head);
      score++;
      $("score").textContent = score;
      wheel.haptic("light");
      placeFood();
      if (!food) end(true);
    } else {
      oldTail = snake.pop();
    }
    bulges = bulges.filter((b) => snake.some((p) => same(p, b)));
  }

  function steer(x, y) {
    if (mode === "ready") {
      if (x === -1) { snake.reverse(); dir = { x: -1, y: 0 }; }
      else if (y) turns = [{ x, y }];
      mode = "playing";
      wait = pace();
      panel("");
      return;
    }
    if (mode !== "playing") return;
    const from = turns.length ? turns[turns.length - 1] : dir;
    if ((x !== 0) === (from.x !== 0) || turns.length >= 2) return;
    turns.push({ x, y });
  }

  function pause() {
    if (mode !== "playing") return;
    mode = "paused";
    panel("Paused", "Keep going");
  }

  const mid = (p) => [(p.x + 0.5) * cell, (p.y + 0.5) * cell];
  const lerp = (a, b, t) => ({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });

  function dot(x, y, r, color) {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(x, y, r, 0, Math.PI * 2);
    ctx.fill();
  }

  function drawFood(time) {
    if (!food) return;
    const t = calm ? 1 : Math.max(0, Math.min(1, (time - foodAt) / 220));
    const [x, y] = mid(food);
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(1 - Math.pow(1 - t, 3), 1 - Math.pow(1 - t, 3));
    dot(-cell * 0.1, cell * 0.05, cell * 0.29, "#D33A2C");
    dot(cell * 0.1, cell * 0.05, cell * 0.29, "#D33A2C");
    ctx.strokeStyle = "#5B3A22";
    ctx.lineWidth = cell * 0.08;
    ctx.lineCap = "round";
    ctx.beginPath();
    ctx.moveTo(0, -cell * 0.18);
    ctx.lineTo(cell * 0.05, -cell * 0.4);
    ctx.stroke();
    ctx.fillStyle = "#1F5A3A";
    ctx.beginPath();
    ctx.ellipse(cell * 0.18, -cell * 0.34, cell * 0.14, cell * 0.07, -0.5, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  function drawSnake(t) {
    const dead = mode === "over" && food;
    const skin = dead ? "#6B7A68" : "#1F5A3A";
    const mark = dead ? "#8E9A89" : "#6FA051";
    const head = oldTail || bulges.length ? lerp(snake[1], snake[0], t) : snake[0];
    const path = [head, ...snake.slice(1)];
    if (oldTail) path.push(lerp(oldTail, snake[snake.length - 1], t));
    const trace = () => {
      ctx.beginPath();
      path.forEach((p, i) => { const [x, y] = mid(p); i ? ctx.lineTo(x, y) : ctx.moveTo(x, y); });
      ctx.stroke();
    };
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.strokeStyle = skin;
    ctx.lineWidth = cell * 0.7;
    trace();
    bulges.forEach((b) => {
      if (same(b, snake[0])) return;
      const [x, y] = mid(b);
      dot(x, y, cell * 0.46, skin);
    });
    ctx.strokeStyle = mark;
    ctx.lineWidth = cell * 0.18;
    ctx.setLineDash([cell * 0.22, cell * 0.5]);
    ctx.lineDashOffset = cell * 0.3;
    trace();
    ctx.setLineDash([]);

    const [hx, hy] = mid(head);
    dot(hx, hy, cell * 0.44, skin);
    const sx = -dir.y, sy = dir.x;
    [-1, 1].forEach((side) => {
      const ex = hx + dir.x * cell * 0.12 + sx * side * cell * 0.21;
      const ey = hy + dir.y * cell * 0.12 + sy * side * cell * 0.21;
      dot(ex, ey, cell * 0.14, "#FFFFFF");
      dot(ex + dir.x * cell * 0.05, ey + dir.y * cell * 0.05, cell * 0.075, "#13251A");
    });
  }

  function draw(time) {
    for (let x = 0; x < COLS; x++) {
      ctx.fillStyle = x % 2 ? "#BBD393" : "#C4DA9F";
      ctx.fillRect(x * cell, 0, cell + 1, rows * cell);
    }
    drawFood(time);
    const moving = mode === "playing" || mode === "paused";
    drawSnake(moving && !calm ? Math.min(1, wait / pace()) : 1);
  }

  function frame(time) {
    const dt = Math.min(100, time - last);
    last = time;
    if (mode === "playing") {
      wait += dt;
      while (mode === "playing" && wait >= pace()) { wait -= pace(); step(); }
    }
    draw(time);
    requestAnimationFrame(frame);
  }

  // Each stretch of a swipe can turn the snake, so a finger can stay down.
  let from = null;
  const game = $("game");
  game.addEventListener("pointerdown", (e) => {
    if (e.target.closest("button")) return;
    from = { x: e.clientX, y: e.clientY, id: e.pointerId };
  });
  game.addEventListener("pointermove", (e) => {
    if (!from || e.pointerId !== from.id) return;
    const dx = e.clientX - from.x, dy = e.clientY - from.y;
    if (Math.max(Math.abs(dx), Math.abs(dy)) < 18) return;
    if (Math.abs(dx) > Math.abs(dy)) steer(Math.sign(dx), 0);
    else steer(0, Math.sign(dy));
    from.x = e.clientX;
    from.y = e.clientY;
  });
  ["pointerup", "pointercancel"].forEach((n) => game.addEventListener(n, () => { from = null; }));

  addEventListener("keydown", (e) => {
    const k = { ArrowUp: [0, -1], ArrowDown: [0, 1], ArrowLeft: [-1, 0], ArrowRight: [1, 0] }[e.key];
    if (k) { e.preventDefault(); steer(k[0], k[1]); }
  });

  $("pause").addEventListener("click", pause);
  $("action").addEventListener("click", () => {
    if (mode === "paused") { mode = "playing"; panel(""); }
    else if (mode === "over") reset();
  });
  document.addEventListener("visibilitychange", () => { if (document.hidden) pause(); });

  new ResizeObserver(() => { if (mode === "ready") reset(); else fit(); }).observe(stage);

  wheel.show((d) => { best = Math.max(best, d.best || 0); showBest(); });
  reset();
  requestAnimationFrame((t) => { last = t; frame(t); });
</script>
```