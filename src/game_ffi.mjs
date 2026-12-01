// Rocket Run's browser side: the keyboard, the frame loop, and painting. The
// game's rules live in game.gleam; each frame this calls back into Gleam with the
// time that passed and the keys held, and Gleam answers by calling drawGame with
// a Frame (a Gleam record, whose fields arrive here by name).

import { setPaused } from "./canvas.mjs";

// ── Keyboard and frame loop ───────────────────────────────────────────────────

const held = new Set(); // "up", "down", "left", "right"
let restartPressed = false;
let quitPressed = false;
let onTick = null;
let rafId = null;
let lastTs = 0;

// The game's keys. Both W/A/S/D and the arrow keys fly the rocket.
function action(e) {
  const key = e.key.length === 1 ? e.key.toLowerCase() : e.key;
  switch (key) {
    case "w":
    case "ArrowUp":
      return "up";
    case "s":
    case "ArrowDown":
      return "down";
    case "a":
    case "ArrowLeft":
      return "left";
    case "d":
    case "ArrowRight":
      return "right";
    case " ":
    case "r":
      return "restart";
    case "Escape":
      return "quit";
    default:
      return null;
  }
}

// Listening in the capture phase, before the code editor sees the key, keeps W
// and S from being typed into the code while the game runs. Shortcuts with a
// modifier (such as Cmd-R to reload) are left alone.
function keyDown(e) {
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const a = action(e);
  if (a === null) return;
  e.preventDefault();
  e.stopPropagation();
  if (MOVES.has(a)) held.add(a);
  else if (e.repeat) return;
  else if (a === "restart") restartPressed = true;
  else if (a === "quit") quitPressed = true;
}

const MOVES = new Set(["up", "down", "left", "right"]);

function keyUp(e) {
  const a = action(e);
  if (MOVES.has(a)) held.delete(a);
}

function releaseAll() {
  held.clear();
}

// Start the game loop. tick(dt, up, down, left, right, restart, quit) is called once per
// animation frame, with dt in tenths of a second (at most one tenth, so a
// backgrounded tab can't jump the game ahead).
export function startGame(tick) {
  stopGame();
  onTick = tick;
  setPaused(true);
  // A focused editor or slider would otherwise keep the keyboard.
  document.activeElement?.blur?.();
  window.addEventListener("keydown", keyDown, true);
  window.addEventListener("keyup", keyUp, true);
  window.addEventListener("blur", releaseAll);
  lastTs = performance.now();
  rafId = requestAnimationFrame(loop);
}

// Stop the game loop and give the canvas back to the drawing's animation.
export function stopGame() {
  if (rafId !== null) cancelAnimationFrame(rafId);
  rafId = null;
  onTick = null;
  window.removeEventListener("keydown", keyDown, true);
  window.removeEventListener("keyup", keyUp, true);
  window.removeEventListener("blur", releaseAll);
  held.clear();
  restartPressed = false;
  quitPressed = false;
  setPaused(false);
}

function loop(ts) {
  const dt = Math.min((ts - lastTs) / 100, 1);
  lastTs = ts;
  rafId = requestAnimationFrame(loop);
  const restart = restartPressed;
  const quit = quitPressed;
  restartPressed = false;
  quitPressed = false;
  onTick?.(dt, held.has("up"), held.has("down"), held.has("left"), held.has("right"), restart, quit);
}

// ── Painting ──────────────────────────────────────────────────────────────────

const OUTLINE = "#22192e";
const RED = "#e8434f";
const RED_DARK = "#b52a3a";
const CREAM = "#f6f1e4";

let canvas = null;
let ctx = null;

// Paint one Frame from game.gleam onto the page's canvas.
export function drawGame(frame) {
  const el = document.getElementById("animation-canvas");
  if (!el) return;
  if (el !== canvas) {
    canvas = el;
    ctx = canvas.getContext("2d");
  }
  const dpr = window.devicePixelRatio || 1;
  const w = Math.round(canvas.clientWidth * dpr);
  const h = Math.round(canvas.clientHeight * dpr);
  if (w > 0 && h > 0 && (canvas.width !== w || canvas.height !== h)) {
    canvas.width = w;
    canvas.height = h;
  }
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  // The same 1000-wide world, centred on the origin, as the drawing uses.
  ctx.setTransform(canvas.width / 1000, 0, 0, canvas.height / 1000, canvas.width / 2, canvas.height / 2);

  drawStars(frame.travel);
  drawObstacles(frame.obstacles);
  if (frame.crashed) {
    const fade = Math.max(0, 1 - frame.since_crash / 3);
    if (fade > 0) {
      ctx.globalAlpha = fade;
      drawRocket(frame.rocket_x, frame.rocket_y, frame.tilt, frame.travel, false);
      ctx.globalAlpha = 1;
    }
    drawExplosion(frame.rocket_x, frame.rocket_y, frame.since_crash);
  } else {
    drawRocket(frame.rocket_x, frame.rocket_y, frame.tilt, frame.travel, frame.thrust);
  }
}

// Three layers of stars drift left at different speeds, so the scene feels deep.
function drawStars(travel) {
  ctx.fillStyle = "#ffffff";
  for (let i = 0; i < 90; i++) {
    const layer = i % 3; // 0 is farthest
    const speed = 0.08 + layer * 0.12;
    const x0 = (i * 397) % 1000;
    const y = ((i * 571) % 1000) - 500;
    const x = (((x0 - travel * speed) % 1000) + 1000) % 1000 - 500;
    const size = 1.5 + layer * 1.2;
    ctx.globalAlpha = 0.25 + layer * 0.25;
    ctx.fillRect(x, y, size, size);
  }
  ctx.globalAlpha = 1;
}

function drawObstacles(obstacles) {
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  for (const o of obstacles) {
    let first = true;
    ctx.beginPath();
    for (const p of o.points) {
      if (first) ctx.moveTo(p.x, p.y);
      else ctx.lineTo(p.x, p.y);
      first = false;
    }
    ctx.lineWidth = o.thickness;
    ctx.strokeStyle = o.color;
    ctx.stroke();
  }
}

// A cartoon rocket pointing right, centred on (x, y): a cream body with a
// red nose cone, red fins, a porthole, and a flickering flame, all with a thick
// dark outline. `tilt` leans it into its climb or dive.
function drawRocket(x, y, tilt, t, thrust) {
  ctx.save();
  ctx.translate(x, y);
  ctx.rotate(tilt);
  ctx.lineJoin = "round";
  ctx.lineCap = "round";

  // Flame: an orange outer tongue and a yellow core, flickering over time.
  const flicker = 1 + 0.18 * Math.sin(t * 0.15) + 0.1 * Math.sin(t * 0.37);
  const boost = thrust ? 1.35 : 1;
  flame(-42, 30 * flicker * boost, 14, "#ff7a1a");
  flame(-42, 17 * flicker * boost, 8, "#ffe14d");

  // Fins, behind the body.
  for (const s of [-1, 1]) {
    ctx.beginPath();
    ctx.moveTo(-36, 12 * s);
    ctx.lineTo(-50, 34 * s);
    ctx.lineTo(-30, 32 * s);
    ctx.lineTo(-14, 14 * s);
    ctx.closePath();
    fillAndOutline(RED);
  }

  // Body.
  bodyPath();
  ctx.fillStyle = CREAM;
  ctx.fill();

  // Inside the body's outline: the red nose and tail band, and a soft shadow
  // along the belly.
  ctx.save();
  bodyPath();
  ctx.clip();
  ctx.fillStyle = RED;
  ctx.fillRect(28, -30, 40, 60);
  ctx.fillRect(-48, -30, 12, 60);
  ctx.fillStyle = "rgba(60, 20, 40, 0.16)";
  ctx.fillRect(-60, 8, 130, 14);
  ctx.restore();

  // A shine along the top.
  ctx.beginPath();
  ctx.moveTo(-28, -11);
  ctx.lineTo(16, -11);
  ctx.strokeStyle = "rgba(255, 255, 255, 0.85)";
  ctx.lineWidth = 3.5;
  ctx.stroke();

  bodyPath();
  ctx.strokeStyle = OUTLINE;
  ctx.lineWidth = 4;
  ctx.stroke();

  // Porthole: a metal rim, blue glass, and a highlight.
  ctx.beginPath();
  ctx.arc(4, 0, 11, 0, Math.PI * 2);
  fillAndOutline("#b9c2d3");
  ctx.beginPath();
  ctx.arc(4, 0, 7, 0, Math.PI * 2);
  ctx.fillStyle = "#5cc8ff";
  ctx.fill();
  ctx.beginPath();
  ctx.arc(4, 0, 4.5, Math.PI * 1.1, Math.PI * 1.6);
  ctx.strokeStyle = "#ffffff";
  ctx.lineWidth = 2;
  ctx.stroke();

  ctx.restore();
}

// The body's outline: flat-ish sides, a rounded tail, and a pointed nose at x = 58.
function bodyPath() {
  ctx.beginPath();
  ctx.moveTo(-42, -18);
  ctx.lineTo(18, -18);
  ctx.quadraticCurveTo(50, -16, 58, 0);
  ctx.quadraticCurveTo(50, 16, 18, 18);
  ctx.lineTo(-42, 18);
  ctx.quadraticCurveTo(-48, 0, -42, -18);
  ctx.closePath();
}

// A teardrop flame pointing left from the tail at x, `length` long and
// `halfHeight` tall on each side.
function flame(x, length, halfHeight, color) {
  ctx.beginPath();
  ctx.moveTo(x, -halfHeight);
  ctx.quadraticCurveTo(x - length * 0.6, -halfHeight * 0.9, x - length, 0);
  ctx.quadraticCurveTo(x - length * 0.6, halfHeight * 0.9, x, halfHeight);
  ctx.closePath();
  ctx.fillStyle = color;
  ctx.fill();
}

function fillAndOutline(color) {
  ctx.fillStyle = color;
  ctx.fill();
  ctx.strokeStyle = OUTLINE;
  ctx.lineWidth = 4;
  ctx.stroke();
}

// A cartoon "boom": a spiky burst that pops out quickly, wobbles, and has a
// yellow centre. `s` is the time since the crash, in tenths of a second.
function drawExplosion(x, y, s) {
  const grow = Math.min(1, s / 2.5);
  const wobble = 1 + 0.06 * Math.sin(s * 1.7);
  star(x, y, 14, 70 * grow * wobble, 42 * grow * wobble, "#ff7a1a", s * 0.05);
  star(x, y, 10, 44 * grow * wobble, 24 * grow * wobble, "#ffe14d", -s * 0.08);
}

function star(x, y, spikes, outer, inner, color, spin) {
  if (outer <= 0) return;
  ctx.beginPath();
  for (let i = 0; i < spikes * 2; i++) {
    const r = i % 2 === 0 ? outer : inner;
    const a = spin + (i * Math.PI) / spikes;
    const px = x + r * Math.cos(a);
    const py = y + r * Math.sin(a);
    if (i === 0) ctx.moveTo(px, py);
    else ctx.lineTo(px, py);
  }
  ctx.closePath();
  ctx.lineJoin = "round";
  fillAndOutline(color);
}
