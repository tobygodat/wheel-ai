const COLS = 7;
const COLORS = ["red", "orange", "yellow", "green", "teal", "blue", "indigo", "purple"];
const GAP = 5;
const BRICK_H = 20;
const TOP = 12;
const R = 7;
const PADDLE_H = 12;

let G = newGame();
let lastFrame = 0;
let fingerX = null;
let syncPending = false;

function makeBricks(level) {
  const rows = Math.min(4 + level, 8);
  const pattern = (level - 1) % 3;
  const list = [];
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < COLS; c++) {
      if (pattern === 1 && (r + c) % 4 === 3) continue;
      if (pattern === 2 && c === 3) continue;
      const strong = level > 1 && r < Math.min(level - 1, 3);
      list.push({ r, c, hits: strong ? 2 : 1, points: (rows - r) * 10 });
    }
  }
  return list;
}

function newGame() {
  return {
    phase: "ready", before: "ready",
    score: 0, lives: 3, level: 1,
    bricks: makeBricks(1),
    px: null, x: 0, y: 0, vx: 0, vy: 0,
    w: 0, h: 0,
  };
}

function paddleWidth() { return Math.max(60, G.w * 0.23 - (G.level - 1) * 3); }
function paddleY() { return G.h - 70; }

function clampPaddle() {
  const half = paddleWidth() / 2;
  G.px = Math.max(half, Math.min(G.w - half, G.px));
}

function brickRect(b) {
  const bw = (G.w - GAP * (COLS + 1)) / COLS;
  return { x: GAP + b.c * (bw + GAP), y: TOP + b.r * (BRICK_H + GAP), w: bw, h: BRICK_H };
}

function touches(q) {
  const dx = G.x - Math.max(q.x, Math.min(G.x, q.x + q.w));
  const dy = G.y - Math.max(q.y, Math.min(G.y, q.y + q.h));
  return dx * dx + dy * dy < R * R;
}

function speed() {
  return G.h * Math.min(0.55 + (G.level - 1) * 0.05, 0.95);
}

function launch() {
  if (G.phase !== "ready" || !G.w) return;
  const angle = (Math.random() < 0.5 ? -1 : 1) * (0.25 + Math.random() * 0.3);
  G.vx = Math.sin(angle) * speed();
  G.vy = -Math.cos(angle) * speed();
  G.phase = "play";
}

// Copies the game's numbers to the screen and keeps the high score saved.
function sync(s, ui) {
  ui.score = G.score;
  ui.lives = G.lives;
  ui.level = G.level;
  ui.phase = G.phase;
  if (G.score > s.best) {
    s.best = G.score;
    ui.record = true;
  }
}

function queueSync(s, ui) {
  if (syncPending) return;
  syncPending = true;
  after(0, () => {
    syncPending = false;
    sync(s, ui);
  });
}

// Returns true if a brick was hit.
function hitBrick() {
  const i = G.bricks.findIndex((b) => touches(brickRect(b)));
  if (i < 0) return false;
  const b = G.bricks[i];
  b.hits -= 1;
  if (b.hits <= 0) {
    G.bricks.splice(i, 1);
    G.score += b.points;
  }
  haptic("light");
  return true;
}

function step(dt) {
  let changed = false;
  const parts = Math.max(1, Math.ceil((speed() * dt) / 4));
  const t = dt / parts;
  for (let i = 0; i < parts; i++) {
    const oldX = G.x;
    G.x += G.vx * t;
    if (G.x < R) { G.x = R; G.vx = Math.abs(G.vx); }
    if (G.x > G.w - R) { G.x = G.w - R; G.vx = -Math.abs(G.vx); }
    if (hitBrick()) { G.x = oldX; G.vx = -G.vx; changed = true; }

    const oldY = G.y;
    G.y += G.vy * t;
    if (G.y < R) { G.y = R; G.vy = Math.abs(G.vy); }
    if (hitBrick()) { G.y = oldY; G.vy = -G.vy; changed = true; }

    const pw = paddleWidth();
    const py = paddleY();
    if (G.vy > 0 && G.y < py + PADDLE_H && touches({ x: G.px - pw / 2, y: py, w: pw, h: PADDLE_H })) {
      const off = Math.max(-1, Math.min(1, (G.x - G.px) / (pw / 2)));
      const angle = off * 1.05;
      G.vx = Math.sin(angle) * speed();
      G.vy = -Math.cos(angle) * speed();
      G.y = py - R;
      haptic("select");
    }

    if (G.bricks.length === 0) {
      G.level += 1;
      G.bricks = makeBricks(G.level);
      G.phase = "ready";
      haptic("success");
      return true;
    }

    if (G.y > G.h + R) {
      G.lives -= 1;
      G.phase = G.lives > 0 ? "ready" : "over";
      haptic(G.lives > 0 ? "warning" : "error");
      return true;
    }
  }
  return changed;
}

function drawGame(c, s, ui) {
  const t = now();
  const dt = Math.min((t - lastFrame) / 1000, 1 / 30);
  lastFrame = t;
  G.w = c.width;
  G.h = c.height;
  if (G.px === null) G.px = G.w / 2;
  clampPaddle();

  if (G.phase === "play" && step(dt)) queueSync(s, ui);
  if (G.phase === "ready" || (G.phase === "paused" && G.before === "ready")) {
    G.x = G.px;
    G.y = paddleY() - R;
  }

  for (const b of G.bricks) {
    const q = brickRect(b);
    c.rect(q.x, q.y, q.w, q.h, {
      fill: b.hits > 1 ? "gray" : COLORS[b.r % COLORS.length],
      radius: 5,
    });
  }

  const pw = paddleWidth();
  c.rect(G.px - pw / 2, paddleY(), pw, PADDLE_H, { fill: "tint", radius: PADDLE_H / 2 });
  if (G.phase !== "over") c.circle(G.x, G.y, R, { fill: "primary" });

  if (G.phase === "ready") {
    c.text("Drag to move, let go to launch", c.width / 2, c.height * 0.62, { size: 16, color: "secondary" });
  }
}

function restart(s, ui) {
  G = newGame();
  fingerX = null;
  ui.record = false;
  sync(s, ui);
}

app({
  name: "Bricks",
  icon: { symbol: "square.grid.3x2.fill", color: "orange" },
  state: { best: 0 },
  ui: { score: 0, lives: 3, level: 1, phase: "ready", record: false },
  glance: (s) => (s.best ? `High score ${fmt.number(s.best)}` : "No high score yet"),

  appear(s, ui) {
    restart(s, ui);
  },

  view(s, ui) {
    const paused = ui.phase === "paused";
    const over = ui.phase === "over";

    return Screen(`Level ${ui.level}`, {
      fixed: true,
      compact: true,
      toolbar: [
        !over && Button(paused ? "Resume" : "Pause", { symbol: paused ? "play.fill" : "pause.fill", iconOnly: true }, () => {
          if (G.phase === "over") return;
          if (G.phase === "paused") {
            G.phase = G.before;
          } else {
            G.before = G.phase;
            G.phase = "paused";
          }
          sync(s, ui);
        }),
      ],
    }, [
      HStack({ padding: [4, 16] }, [
        VStack({ gap: 0, align: "leading" }, [
          Text("Score", { style: "caption", color: "secondary" }),
          Text(fmt.number(ui.score), { style: "title2", weight: "semibold", design: "rounded" }),
        ]),
        Spacer(),
        HStack({ gap: 4 }, [1, 2, 3].map((n) =>
          Icon(n <= ui.lives ? "heart.fill" : "heart", { size: 16, color: n <= ui.lives ? "red" : "tertiary" }))),
        Spacer(),
        VStack({ gap: 0, align: "trailing" }, [
          Text("High score", { style: "caption", color: "secondary" }),
          Text(fmt.number(s.best), { style: "title2", weight: "semibold", design: "rounded" }),
        ]),
      ]),

      ZStack({ grow: true }, [
        Canvas({
          animate: true,
          draw(c) { drawGame(c, s, ui); },
          tap() {
            launch();
            sync(s, ui);
          },
          drag(p) {
            if (p.phase === "start" || fingerX === null) {
              fingerX = p.x;
            } else if (G.px !== null && G.phase !== "paused" && G.phase !== "over") {
              G.px += p.x - fingerX;
              fingerX = p.x;
              clampPaddle();
            }
            if (p.phase === "end") {
              fingerX = null;
              launch();
              sync(s, ui);
            }
          },
        }),

        paused && VStack({ gap: 16, padding: 24, bg: "card", radius: 24, width: 280 }, [
          Text("Paused", { style: "title2", weight: "semibold" }),
          Button("Resume", { style: "main", wide: true, symbol: "play.fill" }, () => {
            G.phase = G.before;
            sync(s, ui);
          }),
          Button("Start over", { style: "soft", wide: true }, () => restart(s, ui)),
        ]),

        over && VStack({ gap: 12, padding: 24, bg: "card", radius: 24, width: 280 }, [
          Text(ui.record ? "New high score" : "Game over", { style: "title3", weight: "semibold" }),
          Text(fmt.number(ui.score), { size: 56, weight: "semibold", design: "rounded" }),
          !ui.record && Text(`High score ${fmt.number(s.best)}`, { color: "secondary" }),
          Button("Play again", { style: "main", wide: true, symbol: "arrow.clockwise" }, () => {
            restart(s, ui);
            haptic();
          }),
        ]),
      ]),
    ]);
  },
});