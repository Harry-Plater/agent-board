"use strict";
/* The worlds behind each session, and the camp where idle ones rest. Pure drawing and movement: no page,
   no files, no network. The app runs this with macOS's built-in JavaScriptCore and replays what Pen records;
   scripts/check-scenes.mjs runs the same file in Node. Units are points: a world is 300 x 58, the camp 300 x 56. */
const { sin, cos, abs, max, min, PI, exp, floor, sqrt } = Math, TAU = PI * 2;
const clamp = (v, a = 0, b = 1) => max(a, min(b, v)), lerp = (a, b, k) => a + (b - a) * k, ease = u => u * u * (3 - 2 * u);
const turn = (a, b, k) => a + (((b - a + PI) % TAU + TAU) % TAU - PI) * k;      // the short way round
const W = 300, H = 58, G = 52;
const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));
const mix = (a, b, k) => { const A = rgb(a), B = rgb(b); return "#" + A.map((v, i) => Math.round(lerp(v, B[i], clamp(k))).toString(16).padStart(2, "0")).join(""); };
const MINT = "#5DCAA5", ORANGE = "#EF9F27", GREY = "#8F8D85", DARK = "#1F1E1D", PANEL = "#2C2C2A", CREAM = "#F1EFE8";
const hash = n => { const x = sin(n * 127.1) * 43758.5; return x - floor(x); };

/* ---------- the pen ----------
   Takes the usual canvas calls and writes them down as plain numbers, which SceneView.swift draws.
   Each entry is an operation number and its values; colours are four numbers from 0 to 1. */
const OP = { begin: 1, move: 2, line: 3, quad: 4, cubic: 5, arc: 6, ellipse: 7, round: 8, close: 9, fill: 10, stroke: 11, linear: 12, radial: 13, clip: 14, save: 15, restore: 16, shift: 17, turn: 18, scale: 19, text: 20, rect: 21 };
const colours = new Map();
function colour(s) {
  let v = colours.get(s);
  if (!v) {
    v = s[0] === "#" ? [1, 3, 5, 7].map(i => i < s.length ? parseInt(s.length < 7 ? s[(i + 1) / 2].repeat(2) : s.slice(i, i + 2), 16) / 255 : 1) : s.match(/[\d.]+/g).map((x, i) => i < 3 ? x / 255 : +x);
    if (s.length === 4) v[3] = 1;
    if (colours.size > 2000) colours.clear();
    colours.set(s, v);
  }
  return v;
}
class Pen {
  constructor() { this.out = new Float32Array(32768); this.reset(); }
  reset() { this.n = 0; this.texts = []; this.stack = []; this.fade = 1; this.look = { fillStyle: "#000000", strokeStyle: "#000000", globalAlpha: 1, lineWidth: 1, lineCap: "butt", font: "" }; }
  put(op, ...v) { if (this.n + v.length + 2 > this.out.length) return; this.out[this.n++] = op; for (const x of v) this.out[this.n++] = x; }
  ink(s) { const [r, g, b, a] = colour(s); return [r, g, b, a * this.look.globalAlpha * this.fade]; }
  save() { this.stack.push({ ...this.look }); this.put(OP.save); }
  restore() { this.look = this.stack.pop(); this.put(OP.restore); }
  translate(x, y) { this.put(OP.shift, x, y); }
  rotate(a) { this.put(OP.turn, a); }
  scale(x, y) { this.put(OP.scale, x, y); }
  beginPath() { this.put(OP.begin); }
  closePath() { this.put(OP.close); }
  moveTo(x, y) { this.put(OP.move, x, y); }
  lineTo(x, y) { this.put(OP.line, x, y); }
  quadraticCurveTo(a, b, x, y) { this.put(OP.quad, a, b, x, y); }
  bezierCurveTo(a, b, c, d, x, y) { this.put(OP.cubic, a, b, c, d, x, y); }
  arc(x, y, r, a, b) { this.put(OP.arc, x, y, r, a, b); }
  ellipse(x, y, rx, ry, rot, a, b) { this.put(OP.ellipse, x, y, rx, ry, rot, a, b); }
  roundRect(x, y, w, h, r) { this.put(OP.round, x, y, w, h, r); }
  fillRect(x, y, w, h) { this.put(OP.begin); this.put(OP.rect, x, y, w, h); this.fill(); }
  clip() { this.put(OP.clip); }
  fill() { const f = this.look.fillStyle; if (typeof f === "string") this.put(OP.fill, ...this.ink(f)); else this.put(f.op, ...f.at, ...this.ink(f.stops[0]), ...this.ink(f.stops[1])); }
  stroke() { this.put(OP.stroke, ...this.ink(this.look.strokeStyle), this.look.lineWidth, this.look.lineCap === "round" ? 1 : 0); }
  blend(op, at) { const g = { op, at, stops: [], addColorStop: (_, s) => g.stops.push(s) }; return g; }   // always two colours, end to end
  createLinearGradient(x, y, x2, y2) { return this.blend(OP.linear, [x, y, x2, y2]); }
  createRadialGradient(x, y, r, x2, y2, r2) { return this.blend(OP.radial, [x, y, r, r2]); }
  get fontSize() { return parseFloat(this.look.font.match(/([\d.]+)px/)[1]); }
  measureText(s) { return { width: typeof textWidth === "function" ? textWidth(s, this.fontSize) : s.length * this.fontSize * .6 }; }
  fillText(s, x, y) { this.texts.push(s); this.put(OP.text, this.texts.length - 1, x, y, this.fontSize, ...this.ink(this.look.fillStyle)); }
}
["fillStyle", "strokeStyle", "globalAlpha", "lineWidth", "lineCap", "lineJoin", "font"].forEach(k => Object.defineProperty(Pen.prototype, k, { get() { return this.look[k]; }, set(v) { this.look[k] = v; } }));

/* A long task list is shown a stretch at a time, 3 to 6 steps each, so every obstacle has room. */
function stretch(done, total) {
  const count = Math.ceil(total / 6), size = floor(total / count), extra = total % count;
  for (let i = 0, start = 0; ; i++) { const n = size + (i < extra ? 1 : 0); if (done < start + n || i === count - 1) return { start, n }; start += n; }
}

/* ---------- drawing helpers ---------- */
const seg = (c, pts, col, w) => { c.beginPath(); pts.forEach((p, i) => i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1])); c.strokeStyle = col; c.lineWidth = w; c.lineCap = c.lineJoin = "round"; c.stroke(); };
const poly = (c, pts, col) => { c.beginPath(); pts.forEach((p, i) => i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1])); c.closePath(); c.fillStyle = col; c.fill(); };
const dot = (c, x, y, r, col) => { c.beginPath(); c.arc(x, y, r, 0, TAU); c.fillStyle = col; c.fill(); };
const oval = (c, x, y, a, b, col, rot = 0) => { c.beginPath(); c.ellipse(x, y, a, b, rot, 0, TAU); c.fillStyle = col; c.fill(); };
function flag(c, x, y, pop, t, h = 10) {       // a planted flag for each finished step, a bare pole before that
  seg(c, [[x, y], [x, y - h]], pop > .05 ? "#B4B2A9" : "#5F5E5A", .9);
  if (pop < .05) return;
  const w = 6.5 * pop, f = sin(t * 5 + x) * .9;
  poly(c, [[x, y - h], [x + w, y - h + 2 + f], [x, y - h + 4.6]], MINT);
}

/* ---------- the explorer: one rig, posed by ten angles ----------
   Angles: 0 points down, positive swings forward, PI points up.
   [lean, near arm, forearm, far arm, forearm, near leg, shin, far leg, shin, head] */
const P = {
  stand: t => [0, -.15, .1, .15, .3, .12, .05, -.12, -.15, sin(t * 1.3) * .08],
  walk: f => { const a = sin(f) * .7; return [.14, -a, .6 - a, a, .6 + a, a, a - .15 - .8 * max(0, cos(f)), -a, -a - .15 - .8 * max(0, -cos(f)), 0]; },
  climb: f => { const a = sin(f) * .5; return [.12, 2.45 + a, 2.95 + a * .4, 2.45 - a, 2.95 - a * .4, 1.05 - a, -.25 - a * .3, 1.05 + a, -.25 + a * .3, -.2]; },
  slide: t => [-.5, 2.2 + sin(t * 9) * .2, 2.6, -2.2, -2.6, 1.5, 1.2, 1.2, 1.1, .3],
  hang: t => [0, PI - .35, PI + .2, PI + .35, PI - .2, .25 + sin(t * 2.4) * .3, -.2 + sin(t * 2.4) * .3, -.1 + sin(t * 2.4 + .5) * .3, -.5, 0],
  tuck: () => [.3, 1.4, 2, 1.3, 1.9, 1.9, -.2, 1.8, -.3, .3],
  fly: () => [.2, 2.4, 2.2, 2.1, 1.9, -.7, -1.1, -.4, -.9, -.1],
  swim: f => [0, f, f + .35, f + PI, f + PI + .35, sin(f * 2) * .35, sin(f * 2 - .5) * .45, -sin(f * 2) * .35, -sin(f * 2 - .5) * .45, 0],
  ride: t => [.28, 1.5 + sin(t * 5) * .2, 1.9, -1.4, -1.8 + sin(t * 5) * .2, 1.15, .05, .25, -1.15, -.1],
  wave: (t, k = 1) => [sin(t * 9) * .1 * k, PI - 1.5 + .3 * k * sin(t * 17 * k), PI - .5 + .85 * k * sin(t * 17 * k), PI + 1.5 + .3 * k * sin(t * 17 * k + 1.7), PI + .5 + .85 * k * sin(t * 17 * k + 1.7), .3 + sin(t * 12) * .25 * k, -.1, -.3 - sin(t * 12) * .25 * k, .1, sin(t * 13) * .1 * k],
  cheer: t => [0, PI - 1.4 + sin(t * 14) * .25, PI - .45, PI + 1.4 - sin(t * 14) * .25, PI + .45, .35, -.2, -.35, .1, -.1],
  oneHand: (t, k = 1) => [-.06, PI - .35, PI + .2, PI + 1.5 + .3 * k * sin(t * 17 * k), PI + .4 + .9 * k * sin(t * 17 * k), .7 + .7 * sin(t * 13) * k, -.3, .2 - .7 * sin(t * 13) * k, -.6, 0],
};
const L = { torso: 5, arm: 4, leg: 3, head: 4.1 };
class Explorer {
  constructor(gear) { this.gear = gear; this.s = 1; this.dir = 1; this.col = MINT; this.face = "focus"; this.blink = hash(gear.length) * 4; }
  to(o, dt) {
    if (!this.p) Object.assign(this, { x: o.x, y: o.y, rot: o.rot || 0, p: o.pose.slice(), s: o.s || 1 });
    const k = 1 - exp(-dt * (o.rate || 14)), j = 1 - exp(-dt * (o.stiff || 20));
    this.x = lerp(this.x, o.x, k); this.y = lerp(this.y, o.y, k); this.rot = turn(this.rot, o.rot || 0, k); this.s = lerp(this.s, o.s || 1, k); this.reach = lerp(this.reach || 1, o.reach || 1, k);
    this.p = this.p.map((v, i) => turn(v, o.pose[i], j)); this.dir = o.dir || 1; this.upright = o.upright || 0; this.blink += dt;
  }
  get headY() { return this.y - 9 * this.s * cos(this.rot); }
  get headX() { return this.x + 9 * this.s * sin(this.rot); }
  draw(c, t, extra) {
    if (!this.p) return;                                       // not placed until the first tick
    const p = this.p, col = this.col, far = mix(col, "#1A1A19", .34);
    const limb = (a, b, l, from, w, k) => { const m = [from[0] + sin(a) * l, from[1] + cos(a) * l], e = [m[0] + sin(b) * l, m[1] + cos(b) * l]; seg(c, [from, m, e], k, w); return e; };
    c.save(); c.translate(this.x, this.y); c.rotate(this.rot); c.scale(this.dir * this.s, this.s);
    const sh = [sin(p[0]) * L.torso, -cos(p[0]) * L.torso], hd = [sh[0] + sin(p[0] + p[9]) * L.head, sh[1] - cos(p[0] + p[9]) * L.head];
    const arm = L.arm * (this.reach || 1); limb(p[3], p[4], arm, sh, 1.9, far); limb(p[7], p[8], L.leg, [0, 0], 2.1, far);
    if (this.gear === "space") { c.save(); c.translate(sh[0] * .5, sh[1] * .5); c.rotate(p[0]); c.fillStyle = "#B4B2A9"; c.beginPath(); c.roundRect(-4.6, -2.8, 3, 5.6, 1.2); c.fill(); c.restore(); }
    seg(c, [[0, 0], sh], col, 3.6);
    limb(p[5], p[6], L.leg, [0, 0], 2.1, col);
    const hand = limb(p[1], p[2], arm, sh, 1.9, col);
    c.save(); c.translate(...hd); c.rotate(p[0] + p[9] - this.upright * this.rot * this.dir); this.head(c, t); c.restore();
    if (extra) extra(c, hand, sh);
    c.restore();
  }
  head(c, t) {
    const g = this.gear, f = this.face, r = 4.1;
    dot(c, 0, 0, r, this.col);
    const closed = f === "sleep" || (f !== "panic" && this.blink % 3.4 < .13);
    const eye = x => {
      if (f === "happy") { c.beginPath(); c.arc(x, .5, 1.05, PI, 0); c.strokeStyle = DARK; c.lineWidth = .8; c.stroke(); }
      else if (closed) seg(c, [[x - .8, .3], [x + .8, .3]], DARK, .7);
      else if (f === "panic") { dot(c, x, -.3, 1.45, "#FFF"); dot(c, x + .25 + sin(t * 11) * .25, -.2, .75, DARK); }
      else if (f === "tired") { dot(c, x, .4, .75, DARK); seg(c, [[x - 1, -.2], [x + 1, -.2]], DARK, .7); }
      else if (f === "sad") { dot(c, x, .5, .75, DARK); }
      else dot(c, x, .1, .8, DARK);
    };
    eye(-.3); eye(2.4);
    if (f === "sad") { seg(c, [[-1.4, -.6], [.3, -1.4]], DARK, .6); seg(c, [[3.4, -.6], [1.9, -1.4]], DARK, .6); }
    if (f === "panic") oval(c, 1.1, 2.4, .95, 1.15 + sin(t * 15) * .25, DARK);
    else if (f === "shout") oval(c, 1.1, 2.2, .9, .8 + abs(sin(t * 7)) * .35, DARK);
    else if (f === "happy") { c.beginPath(); c.arc(1.1, 1.5, 1.3, 0, PI); c.fillStyle = DARK; c.fill(); }
    else if (f === "tired") { oval(c, 1.2, 2.2, .8, .6 + abs(sin(t * 3)) * .5, DARK); }
    else if (f === "sad") { c.beginPath(); c.arc(1.1, 3.1, 1, PI * 1.15, PI * 1.85); c.strokeStyle = DARK; c.lineWidth = .7; c.stroke(); }
    else if (f === "sleep") oval(c, 1.2, 2.1, .6, .5, DARK);
    else { c.beginPath(); c.arc(1.1, 1.4, 1.1, .35, PI - .35); c.strokeStyle = DARK; c.lineWidth = .7; c.lineCap = "round"; c.stroke(); }
    // gear, so you can tell who's who, at work and back at camp
    if (g === "climb") { c.beginPath(); c.arc(0, -.9, 4.5, PI, 0); c.closePath(); c.fillStyle = "#D3D1C7"; c.fill(); dot(c, 3.6, -2.2, 1.1, "#FAC775"); }
    if (g === "jungle") { oval(c, 0, -1.7, 6.4, 1.1, "#C9B48C"); c.beginPath(); c.arc(0, -1.8, 3.6, PI, 0); c.closePath(); c.fillStyle = "#C9B48C"; c.fill(); seg(c, [[-3.4, -2.3], [3.4, -2.3]], "#7A6848", .9); }
    if (g === "sea") { c.beginPath(); c.arc(0, -.8, 4.35, PI, 0); c.closePath(); c.fillStyle = "#85B7EB"; c.fill(); seg(c, [[-4, -.6], [4, -.6]], "#D8E7F8", .8); }
    if (g === "snow") { c.beginPath(); c.arc(0, -1.2, 4.3, PI, 0); c.closePath(); c.fillStyle = "#D98C8C"; c.fill(); seg(c, [[-4.2, -1.2], [4.2, -1.2]], CREAM, 1.5); dot(c, 0, -5.8, 1.4, CREAM); }
    if (g === "space") { dot(c, 0, 0, 5.6, "rgba(216,231,248,.16)"); c.beginPath(); c.arc(0, 0, 5.6, 0, TAU); c.strokeStyle = "rgba(241,239,232,.75)"; c.lineWidth = .7; c.stroke(); c.beginPath(); c.arc(0, 0, 4.3, -2.5, -1.8); c.lineWidth = .9; c.stroke(); }
  }
}

/* ---------- worlds ----------
   Each has: creep (how far into the next step he gets while working), askF (where trouble finds him),
   at(s,t) = where he is and how he's posed, fin(s) = the finish, back / front = the scenery. */
const X = (s, i) => 24 + i / s.n * 250;
const worlds = {
  /* Sawtooth peaks: slide down one, haul yourself up the next. Trouble: hanging by one hand, watched by a goat. */
  climb: {
    creep: .66, askF: .82, cry: "Slipping!",
    top: (s, i) => G - 20 - 10 * i / s.n - (i % 2 ? 0 : 3),
    foot: (s, i) => X(s, i) - min(13, 190 / s.n * .3),
    fin: s => ({ x: X(s, s.n), y: worlds.climb.top(s, s.n) }),
    way(s, q) {
      const i = min(s.n - 1, floor(q + 1e-6)), f = q - i, bx = this.foot(s, i + 1), ty = this.top(s, i + 1), tx = X(s, i + 1);
      if (f < .3) { const k = f / .3; return i ? { x: lerp(X(s, i) + 3, bx - 5, k), y: lerp(this.top(s, i), G, k * k * .4 + k * .6), how: "slide", k } : { x: lerp(14, bx - 5, k), y: G, how: "walk", k }; }
      const g = (f - .3) / .7;
      if (g > .9) return { x: lerp(tx - 6, tx, (g - .9) / .1), y: lerp(ty + 6, ty, (g - .9) / .1), how: "top" };
      return { x: lerp(bx, tx - 4, g / .9), y: lerp(G, ty, g / .9), how: "wall", g };
    },
    at(s, t) {
      const w = this.way(s, s.q), y = w.y - 6;
      if (s.trouble) return { x: w.x - 4.5 + sin(t * 5) * .8, y: w.y + 8 + s.urg * 2.5, rot: sin(t * 5) * .16, reach: 1.25, pose: P.oneHand(t, s.calm), stiff: 34 };
      if (s.mode === "cheer") return { x: w.x - 4, y: w.y - 1, pose: [.1, 2.8, 3, PI + .3 + sin(t * 16) * .4, PI + .2, .9, -.2, .4, -.4, -.2] };
      if (w.how === "slide") return w.k < .06 ? { x: w.x, y, pose: P.stand(t) } : { x: w.x, y: y + 2.5, rot: .25, pose: P.slide(t) };
      if (w.how === "walk") return { x: w.x, y, pose: P.walk(t * 8) };
      if (w.how === "top") return { x: w.x, y, pose: P.stand(t) };
      return { x: w.x - 4, y: w.y - 2 + abs(sin(t * 3.2)) * 1.4, pose: P.climb(t * 3.2) };
    },
    back(c, s, t) {
      for (let k = 0; k < 7; k++) poly(c, [[k * 52 - 40, G], [k * 52 + 2, 20 + hash(k) * 12], [k * 52 + 44, G]], "#31312F");
      for (let k = 0; k < 3; k++) { const x = (k * 120 + t * 2.2) % 360 - 30, y = 8 + k * 5; c.globalAlpha = .5; oval(c, x, y, 11, 2.2, "#3C3C39"); oval(c, x + 4, y - 1.6, 6, 2.2, "#3C3C39"); c.globalAlpha = 1; }
      for (let i = s.n; i >= 1; i--) {
        const x = X(s, i), y = this.top(s, i), b = this.foot(s, i), e = i < s.n ? this.foot(s, i + 1) : W + 20, g = e - x;
        poly(c, [[b, G + 1], [b + 1, lerp(G, y, .3)], [b + 3.5, lerp(G, y, .36)], [x - 5, y + 4], [x - 4, y], [x + 4, y], [x + g * .3, lerp(y, G, .42)], [x + g * .42, lerp(y, G, .4)], [e, G + 1]], "#4C4A45");
        poly(c, [[x + 1, y], [x + 4, y], [x + g * .3, lerp(y, G, .42)], [x + g * .42, lerp(y, G, .4)], [e, G + 1], [x + 6, G + 1], [x + 3, lerp(y, G, .5)]], "#3E3C39");
        poly(c, [[x - 4.8, y + 4.4], [x - 4, y - .4], [x + 4, y - .4], [x + 7, y + 4], [x + 4, y + 3], [x + 1.5, y + 5.4], [x - 1.5, y + 3]], "#BDBAB0");
        flag(c, x + 2.5, y, s.pop[i] || 0, t, i === s.n ? 13 : 9);
      }
      c.fillStyle = "#4C4A45"; c.fillRect(0, G, W, H - G);
      const w = this.way(s, min(s.q, s.n - .001));
      if (w.how === "wall") { const i = floor(s.q) + 1; seg(c, [[X(s, i) - 4, this.top(s, i)], [s.ex.x + 1, s.ex.y - 1]], "#FAC77599", .7); }
      if (s.d > .02 && s.done < s.n) this.goat(c, X(s, s.done + 1) - 2, this.top(s, s.done + 1) + 9 * (1 - s.d), t, s.d);
    },
    goat(c, x, y, t, a) {
      c.save(); c.globalAlpha = clamp(a * 2); c.translate(x, y); const k = "#D3D1C7", ch = sin(t * 8) * .5;
      [-2, 0, 3, 4.6].forEach(l => seg(c, [[l, -3], [l, 0]], "#A8A59C", 1)); oval(c, 1.5, -4.6, 4.2, 2.4, k); seg(c, [[5.6, -5.4], [6.8, -6.6 + sin(t * 9)]], k, 1.2);
      seg(c, [[-2, -5.5], [-3.6, -7.2]], k, 2.2); oval(c, -5, -7, 2.5, 1.5, k, .5); oval(c, -5.8, -5.6 + ch * .5, 1.5, .7, "#A8A59C", .4);
      seg(c, [[-6, -4.8], [-6.2, -2.8 + ch]], CREAM, .9); c.beginPath(); c.arc(-2.6, -8.4, 2, PI * .95, PI * 1.9); c.strokeStyle = "#8F7C5C"; c.lineWidth = 1.1; c.stroke(); dot(c, -4.8, -7.5, .55, DARK); c.restore();
    },
    front(c, s, t, dt) { if (s.trouble && s.roll(dt, 9)) s.bit(s.ex.x + 4, s.ex.y - 10, -4 + 8 * hash(t), -4, 70, .9, 1, "#8F8D85"); },
  },

  /* Vines over a river. Trouble: the vine drops him towards a crocodile. */
  jungle: {
    creep: 0, askF: 0, cry: "Croc!", len: 14,
    fin: s => ({ x: X(s, s.n), y: 37 }),
    hold(s, t, i) { const a = s.trouble ? .12 * sin(t * 6) : .5 * sin(t * 2.5), l = this.len + (s.trouble ? 2 + s.urg * 3 : 0); return { a, x: X(s, i) + sin(a) * l, y: 1 + cos(a) * l }; },
    at(s, t) {
      if (s.mode === "move") {
        const u = s.u, i = s.done, last = i + 1 === s.n, l = this.len, a0 = .75, from = [X(s, i) + sin(a0) * l, 1 + cos(a0) * l], to = last ? [X(s, s.n), 17] : [X(s, i + 1) - sin(a0) * l, 1 + cos(a0) * l];
        if (u < .3) { const a = lerp(s.vineA, a0, ease(u / .3)); s.vineNow = a; return this.grip(X(s, i) + sin(a) * l, 1 + cos(a) * l, -a, P.hang(t)); }
        if (u < .75) { const k = (u - .3) / .45; s.vineNow = null; return { x: lerp(from[0], to[0], k), y: lerp(from[1], to[1], k) + 14 - 9 * sin(k * PI), rot: k * TAU, pose: k < .75 ? P.tuck() : P.fly(), rate: 40 }; }
        if (last) return { x: X(s, s.n), y: 31, pose: P.cheer(t) };
        const a = lerp(-a0, .45, ease((u - .75) / .25)); s.vineNext = a; return this.grip(X(s, i + 1) + sin(a) * l, 1 + cos(a) * l, -a, P.hang(t));
      }
      const h = this.hold(s, t, s.done); s.vineA = h.a; s.vineNow = h.a; s.vineNext = null;
      if (s.trouble) return { ...this.grip(h.x, h.y, sin(t * 7) * .12, P.oneHand(t, s.calm)), stiff: 34 };
      return this.grip(h.x, h.y, -h.a, s.mode === "cheer" ? [0, PI - .35, PI + .2, PI + 1.4 + sin(t * 16) * .4, PI + .5, .9, -.2, .5, -.4, -.1] : P.hang(t));
    },
    grip: (x, y, rot, pose) => ({ x: x - sin(rot) * 14.4, y: y + cos(rot) * 14.4, rot, pose, rate: 30, reach: 1.25 }),
    back(c, s, t) {
      [[12, 3], [58, 4], [104, 2.5], [171, 4], [226, 3], [283, 5]].forEach(([x, w]) => { seg(c, [[x, 4], [x + 2, 30], [x - 1, G]], "#34362F", w); });
      for (let k = 0; k < 13; k++) { const x = k * 25 + 4, b = sin(t * .9 + k) * 1.2; [-.8, -.25, .3, .85].forEach(a => seg(c, [[x, 49], [x + sin(a) * 8 + b, 49 - cos(a) * (7 + 4 * hash(k))]], "#3D4637", 1.4)); }
      c.beginPath(); c.moveTo(0, 47); for (let x = 0; x <= W; x += 6) c.lineTo(x, 47 + sin(x * .12 + t * 1.4) * .8); c.lineTo(W, H); c.lineTo(0, H); c.closePath(); c.fillStyle = "#33443F"; c.fill();
      for (let k = 0; k < 4; k++) { const x = (k * 83 + t * 5) % 330 - 15; oval(c, x, 51 + k % 2 * 3, 5, .6, "#4A625A"); }
      // the crocodile cruises past with only its eyes up, until somebody dangles
      const far = abs((t * 9) % 620 - 310) - 5, dir = (t * 9) % 620 < 310 ? -1 : 1, x = lerp(far, s.ex.x, s.d), g = "#7E9A68", j = s.d * (abs(sin(t * 7)) * .5 + .18), up = s.d * (5 + s.urg * 4 + abs(sin(t * 3.5)) * 3);
      c.save(); c.translate(x, 48 - up); c.scale(s.d > .5 ? 1 : dir, 1);
      if (s.d > .05) { c.globalAlpha = clamp(s.d * 1.6);
        [[-1, -1], [1, 1]].forEach(([m]) => { c.save(); c.translate(m * 2, 8); c.rotate(m * (j + .04)); poly(c, [[-2.4, 3], [-1.7, -9], [0, -11], [1.7, -9], [2.4, 3]], m < 0 ? g : "#6A8357"); for (let k = 0; k < 4; k++) poly(c, [[-m * 1.6, -8 + k * 2.6], [-m * 3.1, -7.2 + k * 2.6], [-m * 1.7, -6.2 + k * 2.6]], CREAM); c.restore(); }); dot(c, -4.6, 6, 1.5, g); dot(c, -4.7, 5.8, .7, "#FAC775"); c.globalAlpha = 1; }
      if (s.d < .6) { c.globalAlpha = 1 - s.d * 1.6; oval(c, 0, 1, 9, 1.5, g); dot(c, 1, -.8, 1.6, g); dot(c, 1.2, -1.1, .7, "#FAC775"); oval(c, 9, .4, 2, 1.2, g); for (let k = 0; k < 4; k++) poly(c, [[-9 + k * 2.4, .4], [-8 + k * 2.4, -1.4], [-7 + k * 2.4, .4]], g); }
      c.restore(); c.globalAlpha = .75; c.fillStyle = "#33443F"; c.fillRect(0, 50, W, H - 50); c.globalAlpha = 1;
      // the finish: a lookout on a stump
      const fx = X(s, s.n); poly(c, [[fx - 6, H], [fx - 4.5, 38], [fx + 4.5, 38], [fx + 7, H]], "#5A4B3A"); c.fillStyle = "#7A6548"; c.beginPath(); c.roundRect(fx - 13, 36.5, 27, 2.6, 1); c.fill(); flag(c, fx + 10, 37, s.pop[s.n] || 0, t, 14);
      for (let i = 0; i < s.n; i++) {
        const me = i === s.done && s.mode !== "party" && s.vineNow != null, nx = s.mode === "move" && i === s.done + 1 && s.vineNext != null, a = me ? s.vineNow : nx ? s.vineNext : sin(t * 1.1 + i * 2) * .07, l = this.len + 3 + (me && s.trouble ? 2 + s.urg * 3 : 0), x0 = X(s, i), x1 = x0 + sin(a) * l, y1 = 1 + cos(a) * l;
        c.beginPath(); c.moveTo(x0, 0); c.quadraticCurveTo(x0 + sin(a) * l * .35, l * .55, x1, y1); c.strokeStyle = "#6E8460"; c.lineWidth = 1.4; c.lineCap = "round"; c.stroke();
        oval(c, lerp(x0, x1, .3) + 2, l * .3, 2, 1, "#6E8460", .5); oval(c, lerp(x0, x1, .55) - 2, l * .55, 2, 1, "#6E8460", -.5);
        if (i && s.pop[i]) { const k = s.pop[i], yy = 7, xx = lerp(x0, x1, .4); poly(c, [[xx, yy], [xx + 6.5 * k, yy + 2 + sin(t * 5 + i)], [xx, yy + 4.6]], MINT); }
      }
      for (let k = 0; k < 21; k++) oval(c, k * 15 + 2, sin(t * .8 + k) * .5, 10 + hash(k) * 3, 4 + hash(k + 9) * 2.4, k % 2 ? "#414C3A" : "#39432F");
    },
    front(c, s, t, dt) { if (s.trouble && s.roll(dt, 8)) s.bit(s.ex.x - 6 + 12 * hash(t * 3), 48, 14 * (hash(t) - .5), -24, 90, .7, .8, "#8FB3A6"); },
  },

  /* Open water: crawl, then dive under each buoy. Trouble: a fin. */
  sea: {
    creep: .6, askF: .5, cry: "Shark!",
    sea: (x, t) => 25 + 1.3 * sin(x * .08 + t * 1.7) + .7 * sin(x * .19 - t * 1.2),
    fin: s => ({ x: X(s, s.n) + 4, y: 23 }),
    at(s, t) {
      const x = lerp(20, X(s, s.n), s.q / s.n), y = this.sea(x, t);
      if (s.trouble) return { x, y: y + 2.5 + sin(t * 6), pose: P.wave(t, s.calm), stiff: 34 };
      if (s.mode === "cheer") return { x, y: y + 4 - 9 * abs(sin(s.mt * 5)), pose: P.cheer(t), rate: 22 };
      if (s.mode === "move") { const k = sin(clamp(s.u) * PI); return { x, y: y + 3 + k * 15, rot: 1.45 + cos(s.u * PI) * .75, upright: .85, pose: P.swim(t * 8), rate: 22, stiff: 26 }; }
      return { x, y: y + 3, rot: 1.36 + sin(t * 2) * .07, upright: .95, pose: P.swim(t * 6.2), stiff: 30 };
    },
    back(c, s, t) {
      for (let k = 0; k < 2; k++) { const x = 300 - (t * (7 + k * 3) + k * 190) % 360, y = 7 + k * 5 + sin(t + k), f = sin(t * 6 + k) * 2; c.beginPath(); c.moveTo(x - 4, y - f); c.quadraticCurveTo(x - 1, y - 2, x, y); c.quadraticCurveTo(x + 1, y - 2, x + 4, y - f); c.strokeStyle = "#6B6A65"; c.lineWidth = .9; c.stroke(); }
      const fx = X(s, s.n); oval(c, fx + 6, 27, 25, 5, "#A08B62");
      seg(c, [[fx + 13, 24], [fx + 11, 15], [fx + 13, 8]], "#7A6548", 1.8); [-2.5, -1.7, -.9, -.1, .5].forEach((a, k) => { const b = sin(t * 1.5 + k) * .1; c.beginPath(); c.moveTo(fx + 13, 8); c.quadraticCurveTo(fx + 13 + cos(a + b) * 6, 5 + sin(a) * 5, fx + 13 + cos(a + b) * 10, 10 + sin(a) * 6); c.strokeStyle = "#6E8460"; c.lineWidth = 1.7; c.stroke(); });
      flag(c, fx - 7, 23, s.pop[s.n] || 0, t, 13);
      if (s.d > .02) this.shark(c, s, t, true);
    },
    shark(c, s, t, behind) {
      const w = t * (1.7 + s.urg), r = lerp(90, 40 - s.urg * 14, s.d), z = sin(w); if ((z < 0) !== behind) return;
      const x = s.ex.x + cos(w) * r, dir = -Math.sign(sin(w)) || 1, y = this.sea(x, t) + (behind ? -.5 : 2.2), k = behind ? .85 : 1.15;
      c.save(); c.globalAlpha = clamp(s.d * 1.5); c.translate(x, y); c.scale(dir * k, k);
      c.globalAlpha *= .5; oval(c, 1, 6, 13, 3, "#55636F"); poly(c, [[-11, 6], [-18, 2], [-16, 6.5], [-18, 10]], "#55636F"); c.globalAlpha = clamp(s.d * 1.5);
      c.beginPath(); c.moveTo(-4, 1); c.quadraticCurveTo(-1, -8, 5 - 6, -9); c.quadraticCurveTo(0, -4, 4, 1); c.closePath(); c.fillStyle = "#98A7B5"; c.fill();
      seg(c, [[-9, 1.4], [-5, 1]], "#C5D6E6", .8); seg(c, [[4.5, 1], [7, 1.6]], "#C5D6E6", .8); c.restore();
    },
    front(c, s, t, dt) {
      for (let i = 1; i < s.n; i++) { const x = X(s, i) , y = this.sea(x, t), a = sin(t * 1.6 + i) * .12; c.save(); c.translate(x, y + 1); c.rotate(a); flag(c, 0, -2, s.pop[i] || 0, t, 10); dot(c, 0, 0, 3.2, "#8F8D85"); c.fillStyle = CREAM; c.fillRect(-3.1, -.8, 6.2, 1.6); c.restore(); }
      c.beginPath(); c.moveTo(0, this.sea(0, t)); for (let x = 4; x <= W; x += 4) c.lineTo(x, this.sea(x, t)); c.lineTo(W, H); c.lineTo(0, H); c.closePath();
      const g = c.createLinearGradient(0, 24, 0, H); g.addColorStop(0, "rgba(66,96,124,.55)"); g.addColorStop(1, "rgba(38,54,70,.95)"); c.fillStyle = g; c.fill();
      c.beginPath(); for (let x = 0; x <= W; x += 4) x ? c.lineTo(x, this.sea(x, t)) : c.moveTo(x, this.sea(x, t)); c.strokeStyle = "#86A6C4"; c.lineWidth = 1; c.stroke();
      for (let k = 0; k < 9; k++) { const x = 12 + k * 33 + hash(k) * 9; c.beginPath(); c.moveTo(x, H); c.quadraticCurveTo(x + sin(t * 1.2 + k) * 3, 52, x + sin(t * 1.2 + k) * 5, 46 + hash(k) * 4); c.strokeStyle = "#3F6660"; c.lineWidth = 1.5; c.stroke(); }
      for (let k = 0; k < 5; k++) { const x = (t * 11 + k * 9 + (k % 2) * 4) % 350 - 25, y = 44 + (k % 3) * 3 + sin(t * 2 + k); oval(c, x, y, 2.4, 1.1, "#7FA3B8"); poly(c, [[x - 2, y], [x - 4, y - 1.3], [x - 4, y + 1.3]], "#7FA3B8"); }
      const j = X(s, 2.45), jy = 42 + sin(t * 1.5) * 2; c.globalAlpha = .7; c.beginPath(); c.arc(j, jy, 3.6, PI, 0); c.closePath(); c.fillStyle = "#B9A3C9"; c.fill(); [-2.2, 0, 2.2].forEach(o => seg(c, [[j + o, jy], [j + o + sin(t * 3 + o) * 1.2, jy + 3], [j + o - sin(t * 3 + o), jy + 6]], "#B9A3C9", .7)); c.globalAlpha = 1;
      if (s.d > .02) this.shark(c, s, t, false);
      if (s.trouble && s.roll(dt, 16)) s.bit(s.ex.x + 14 * (hash(t * 7) - .5), 23, 34 * (hash(t) - .5), -26, 110, .55, 1, "#C5D6E6");
      if (s.mode === "work" && s.roll(dt, 9)) s.bit(s.ex.x - 8, 24, -8, -9, 60, .4, .8, "#C5D6E6");
      if (s.mode === "move" && s.roll(dt, 14)) s.bit(s.ex.x, s.ex.y, 0, -12, -8, .7, .9, "#A9C4DC");
    },
  },

  /* A snowy run with a kicker at every gate. Trouble: waist deep in a drift, and something large behind him. */
  snow: {
    creep: .55, askF: .5, cry: "Yeti!",
    hill(s, x) { let y = 23 + x * .092; for (let i = 1; i < s.n; i++) { const d = x - X(s, i); if (d > -15 && d < 0) y -= (1 + d / 15) ** 2 * 6; else if (d >= 0 && d < 5) y -= 6 * (1 - d / 5); } return y; },
    fin: s => ({ x: X(s, s.n), y: worlds.snow.hill(s, X(s, s.n)) }),
    at(s, t) {
      const carve = s.mode === "work" ? sin(t * 2.6) : 0, x = lerp(20, X(s, s.n), s.q / s.n) + carve * 5, y = this.hill(s, x);
      s.board = { rot: .1, show: 1 };
      if (s.trouble) { s.board.show = 0; return { x, y: y - 1.5 + sin(t * 8) * .6, pose: P.wave(t, s.calm), stiff: 34 }; }
      if (s.mode === "cheer") return { x, y: y - 5 - 9 * abs(sin(s.mt * 5)), pose: P.cheer(t), rate: 22 };
      if (s.mode === "move") { const gx = X(s, s.done + 1), near = clamp(1 - abs(x - gx) / 26), k = clamp((x - (gx - 18)) / 36), air = k > 0 && k < 1 && s.done + 1 < s.n ? sin(k * PI) * 13 : 0; s.board.rot = .1; return { x, y: min(y, air ? this.hill(s, gx + 8) : y) - 4.6 - air, rot: .1 + (air ? -k * TAU : 0), pose: air ? P.tuck() : P.ride(t), rate: 34 }; }
      const dir = cos(t * 2.6) >= 0 ? 1 : -1; if (s.roll(s.dt, 24)) s.bit(x - dir * 5, y, -dir * 16 - 8 * hash(t), -10 - 8 * hash(t * 3), 60, .5, 1, "#DDE3E8");
      return { x, y: y - 4.6, rot: .1 + carve * .16, dir, pose: P.ride(t), rate: 26 };
    },
    back(c, s, t) {
      poly(c, [[0, 34], [40, 12], [70, 26], [112, 8], [160, 34], [210, 18], [262, 40], [300, 32], [300, H], [0, H]], "#333436");
      for (let k = 0; k < 14; k++) { const x = k * 23 + hash(k) * 12, y = 24 + x * .092, h = 9 + hash(k + 4) * 7; if (s.pop && abs(x - X(s, s.n)) < 12) continue; [0, 1, 2].forEach(j => poly(c, [[x - 4.4 + j, y - h * j * .27], [x, y - h * (j * .27 + .5)], [x + 4.4 - j, y - h * j * .27]], j === 2 ? "#6E7A78" : "#43504C")); }
      if (s.d > .02) this.yeti(c, s.ex.x + (s.ex.x > 190 ? -19 : 19), this.hill(s, s.ex.x) + 20 * (1 - s.d) + 2, t, s.urg, s.ex.x > 190 ? 1 : -1);
      c.beginPath(); c.moveTo(0, this.hill(s, 0)); for (let x = 1; x <= W; x += 1) c.lineTo(x, this.hill(s, x)); c.lineTo(W, H); c.lineTo(0, H); c.closePath(); const g = c.createLinearGradient(0, 22, 0, H); g.addColorStop(0, "#7C858C"); g.addColorStop(1, "#4B5157"); c.fillStyle = g; c.fill();
      c.beginPath(); for (let x = 0; x <= W; x += 1) x ? c.lineTo(x, this.hill(s, x)) : c.moveTo(x, this.hill(s, x)); c.strokeStyle = "#DDE3E8"; c.lineWidth = 1.2; c.stroke();
      for (let i = 1; i <= s.n; i++) flag(c, X(s, i) + (i < s.n ? 2 : 9), this.hill(s, X(s, i) + 1), s.pop[i] || 0, t, i === s.n ? 14 : 11);
    },
    yeti(c, x, y, t, u, face) {
      c.save(); c.translate(x, y); c.scale(face, 1); const k = "#C3CAD0", a = sin(t * 4) * .15;
      [[-1, 8], [1, 8]].forEach(([m]) => seg(c, [[m * 6, -14], [m * 10, -19 - u * 3], [m * 8.5, -25 - u * 3 + sin(t * 8) * 1.2]], k, 4));
      oval(c, 0, -9, 8.5, 12, k); oval(c, 0, -18, 6.5, 6.5, k); oval(c, 1, -17.5, 4.6, 4, "#8E9AA4");
      dot(c, -.8, -18.6, 1.3, "#FFF"); dot(c, 3, -18.6, 1.3, "#FFF"); dot(c, -.4, -18.5, .65, DARK); dot(c, 3.4, -18.5, .65, DARK);
      c.save(); c.translate(1.2, -15.4); c.rotate(a); c.fillStyle = DARK; c.beginPath(); c.roundRect(-2.2, -.9, 4.4, 2.1, .8); c.fill(); poly(c, [[-1.6, -.9], [-.8, .4], [0, -.9]], "#FFF"); poly(c, [[.6, -.9], [1.2, .4], [1.9, -.9]], "#FFF"); c.restore(); c.restore();
    },
    under(c, s) { const b = s.board || {}, e = s.ex; if (!b.show) return; c.save(); c.translate(e.x, e.y); c.rotate(e.rot); c.scale(e.dir, 1); c.beginPath(); c.moveTo(-8, 3.6); c.quadraticCurveTo(-6.5, 5.2, -4.5, 5.2); c.lineTo(5, 5.2); c.quadraticCurveTo(7, 5.2, 8.4, 3.4); c.strokeStyle = "#85B7EB"; c.lineWidth = 1.9; c.lineCap = "round"; c.stroke(); c.restore(); },
    front(c, s, t) {
      if (s.trouble || s.d > .3) { const x = s.ex.x, y = this.hill(s, x); seg(c, [[x - 12, y + 2], [x - 16, y - 11]], "#85B7EB", 2.2); c.beginPath(); c.moveTo(x - 20, y + 1); c.quadraticCurveTo(x - 9, y - 5, x, y - 2.4); c.quadraticCurveTo(x + 9, y - 5, x + 17, y + 3); c.lineTo(x + 17, y + 8); c.lineTo(x - 20, y + 6); c.closePath(); const g = c.createLinearGradient(0, 22, 0, H); g.addColorStop(0, "#7C858C"); g.addColorStop(1, "#4B5157"); c.fillStyle = g; c.fill(); seg(c, [[x - 18, y], [x - 9, y - 3.2], [x, y - 2.2], [x + 8, y - 3], [x + 15, y + 2]], "#DDE3E8", 1.2); }
      for (let k = 0; k < 16; k++) { const y = (t * (7 + k % 4 * 2) + k * 13) % 62 - 2, x = (k * 41 + sin(t + k) * 5 - t * 4 % 300 + 600) % 300; dot(c, x, y, .5 + (k % 3) * .2, "rgba(241,239,232,.55)"); }
    },
  },

  /* Little planets: jog laps of one, then jet to the next. Trouble: a flying saucer takes an interest. */
  space: {
    creep: 0, askF: 0, cry: "Put me down!",
    ball: (s, i) => ({ x: X(s, i), y: i % 2 ? 31 : 28, r: i === s.n ? 10 : 6 + hash(i + 2) * 2.4 }),
    fin(s) { const b = this.ball(s, s.n); return { x: b.x, y: b.y - b.r, s: .84 }; },
    at(s, t) {
      const k = .84, b = this.ball(s, s.done), on = a => ({ x: b.x + sin(a) * (b.r + 5 * k), y: b.y - cos(a) * (b.r + 5 * k), rot: a });
      if (s.trouble) return { x: b.x + sin(t * 2) * 1.5, y: 36 - s.urg * 5 + sin(t * 3) * 1.5, rot: sin(t * 2.3) * .35, s: k, pose: P.wave(t, s.calm), stiff: 34 };
      if (s.mode === "cheer") return { x: b.x, y: b.y - b.r - 5 - 6 * abs(sin(s.mt * 5)), s: k, pose: P.cheer(t) };
      if (s.mode === "move") { const n = this.ball(s, s.done + 1), u = ease(s.u), y0 = b.y - b.r - 5, y1 = n.y - n.r - 5; s.jet = s.u < .86; if (s.u > .86) return { x: n.x, y: y1, s: k, pose: P.stand(t) }; return { x: lerp(b.x, n.x, u), y: lerp(y0, y1, u) - 5 * sin(u * PI), rot: 1.1 * sin(s.u * PI), s: k, pose: P.fly(), rate: 24 }; }
      s.jet = false; return { ...on(t * 1.25 + s.seed), s: k, pose: P.walk(t * 9), rate: 24 };
    },
    back(c, s, t) {
      for (let k = 0; k < 42; k++) { c.globalAlpha = .25 + .45 * abs(sin(t * (.5 + hash(k)) + k)); dot(c, hash(k) * W, hash(k + 50) * H, .4 + hash(k + 9) * .5, CREAM); } c.globalAlpha = 1;
      const z = t % 9; if (z < .7) { const x = 60 + z * 190, y = 4 + z * 26; c.globalAlpha = 1 - z / .7; seg(c, [[x - 18, y - 2.6], [x, y]], CREAM, .9); c.globalAlpha = 1; }
      const tint = ["#7D6B86", "#5F7C86", "#8C7258", "#6F7D63", "#86636A", "#667096"];
      for (let i = 0; i <= s.n; i++) {
        const b = this.ball(s, i), col = i === s.n ? "#A8A59C" : tint[i % 6];
        c.save(); c.beginPath(); c.arc(b.x, b.y, b.r, 0, TAU); c.fillStyle = col; c.fill(); c.clip(); dot(c, b.x - b.r * .55, b.y + b.r * .5, b.r * 1.05, mix(col, PANEL, .28)); dot(c, b.x + b.r * .3, b.y - b.r * .2, b.r * .24, mix(col, PANEL, .4)); dot(c, b.x - b.r * .35, b.y + b.r * .35, b.r * .18, mix(col, PANEL, .5)); if (i % 6 === 2) { c.fillStyle = mix(col, CREAM, .2); c.fillRect(b.x - 12, b.y - 2.4, 24, 1.5); c.fillRect(b.x - 12, b.y + 1.6, 24, 1); } c.restore();
        if (i % 3 === 1 && i < s.n) { c.beginPath(); c.ellipse(b.x, b.y, b.r * 1.75, b.r * .42, -.3, -.35, PI + .35); c.strokeStyle = mix(col, CREAM, .4); c.lineWidth = 1.1; c.stroke(); }
        if (i) { const a = i === s.n ? .5 : .55; c.save(); c.translate(b.x + sin(a) * b.r, b.y - cos(a) * b.r); c.rotate(a); flag(c, 0, 0, s.pop[i] || 0, t, i === s.n ? 12 : 8); c.restore(); }
      }
      if (s.d > .02) { const b = this.ball(s, s.done), x = b.x + (1 - s.d) * 130, y = 7 - (1 - s.d) * 22 + sin(t * 2.4) * .8;
        c.globalAlpha = s.d * (.24 + .07 * sin(t * 13)); poly(c, [[x - 6, y + 2], [x + 6, y + 2], [x + 17, H], [x - 17, H]], "#CFE6A8"); for (let k = 0; k < 3; k++) { const v = 1 - (t * .8 + k / 3) % 1; c.globalAlpha = s.d * .35 * (1 - abs(v - .5) * 2); c.beginPath(); c.ellipse(x, lerp(y + 4, 54, v), lerp(6, 16, v), 1.6, 0, 0, TAU); c.strokeStyle = "#CFE6A8"; c.lineWidth = .8; c.stroke(); } c.globalAlpha = 1;
        c.beginPath(); c.arc(x, y - 1, 5.4, PI, 0); c.closePath(); c.fillStyle = "#6F8796"; c.fill(); oval(c, x, y - 2.6, 2.2, 2.5, "#B7D58A"); dot(c, x - .9, y - 2.8, .7, DARK); dot(c, x + .9, y - 2.8, .7, DARK); oval(c, x, y + .6, 13, 2.7, "#A8A59C"); [-8, -3, 3, 8].forEach((o, k) => dot(c, x + o, y + 1, .9, floor(t * 6) % 4 === k ? "#FAC775" : "#5F5E5A")); }
    },
    front(c, s, t, dt) { if (s.jet && s.roll(dt, 40)) s.bit(s.ex.x - 3, s.ex.y - 1, -22 + 10 * hash(t), 10 + 14 * hash(t * 5), 0, .45, 1.5, hash(t * 9) > .5 ? "#FAC775" : "#EF9F27"); },
  },
};

/* ---------- one session on its expedition ---------- */
class Trip {
  constructor(gear, seed) { Object.assign(this, { gear, seed, world: worlds[gear], mode: "work", mt: 2 + seed, t: seed * 3, u: 0, d: 0, urg: 0, calm: 1, needs: 0, grey: 0, fade: 0, start: 0, n: 0, done: 0, next: 8 + seed, board: null }); }
  /* Straight to a spot, with a short fade: a new task list, the next stretch of a long one, or steps that jumped. */
  jump(start, n, done) { Object.assign(this, { start, n, done, q: done, fade: 0, bits: [], pop: [], mood: null, vineA: 0, vineNow: null, vineNext: null, jet: false }); this.ex = new Explorer(this.gear); this.ex.x = X(this, done); this.ex.y = 20; for (let k = 1; k <= done; k++) this.pop[k] = 1; this.set(done >= n ? "party" : "work"); this.mt = 2; }
  /* Catches up with what the session is really doing. Called about once a second, so it may take a few calls. */
  follow({ done, total, state }) {
    this.still = state === "still"; this.free = !total;
    if (state === "ask") {
      if (this.mode === "move") return;                        // let him land first
      if (!this.n) this.place(done, total);
      if (!this.trouble) { if (this.done >= this.n) this.done = this.n - 1; this.mood = this.answer = null; this.set("ask"); }
      return;
    }
    if (this.trouble) { this.set(this.answer === "deny" ? "sulk" : "cheer"); this.mood = null; }
    this.place(done, total);
  }
  place(done, total) {
    if (this.free) { if (this.n !== 5 || this.start !== -1) this.jump(-1, 5, floor(hash(this.seed + 1) * 4)); return; }
    const p = stretch(done, total), at = done - p.start, celebrating = this.mode === "party" && this.mt < 1.5;
    if (this.mode === "move" || celebrating) return;
    if (p.start === this.start && p.n === this.n) { if (at === this.done + 1) this.finish(); else if (at !== this.done) this.jump(p.start, p.n, at); }
    else if (p.start === this.start + this.n && this.done === this.n - 1) this.finish();
    else this.jump(p.start, p.n, at);
  }
  get trouble() { return this.mode === "ask" || this.mode === "wait"; }
  set(m) { this.mode = m; this.mt = 0; if (m === "move") { this.from = this.q; this.u = 0; } }
  roll(dt, rate) { this.acc = (this.acc || 0) + dt * rate; if (this.acc < 1) return false; this.acc -= 1; return true; }
  bit(x, y, vx, vy, g, life, r, col) { if (this.bits.length < 90) this.bits.push({ x, y, vx, vy, g, life, max: life, r, col }); }
  finish() { if (this.mode !== "move" && this.done < this.n) this.set("move"); }
  step(dt) {
    this.fade = min(1, this.fade + dt * 2.5); this.grey += ((this.still ? 1 : 0) - this.grey) * (1 - exp(-dt * 4));
    if (this.still && this.ex.p && this.grey > .98) return;       // resting on the spot until it picks up again
    this.t += dt; const t = this.t;
    if (this.mode === "ask") { this.urg = clamp(this.mt / 30); if (this.mt > 120) this.set("wait"); }
    if (this.free && this.mode === "work" && this.next <= 0) this.finish();
    if (this.free && this.mode === "party" && this.mt > 2.5) this.jump(-1, 5, 0);
    this.dt = dt; this.mt += dt; const w = this.world, tr = this.trouble;
    this.d += ((this.mode === "ask" ? 1 : this.mode === "wait" ? .0 : 0) - this.d) * (1 - exp(-dt * (tr ? 5 : 7)));
    this.needs += ((tr ? 1 : 0) - this.needs) * (1 - exp(-dt * 9)); this.calm = this.mode === "wait" ? .35 : 1;
    if (this.mode === "work") { const aim = this.done + w.creep * (1 - exp(-this.mt / 3.2)); this.q += (aim - this.q) * (1 - exp(-dt * 3)); this.next -= dt; }
    if (tr) this.q += (this.done + w.askF - this.q) * (1 - exp(-dt * 5));
    if (this.mode === "move") { this.u = min(1, this.u + dt / 1.5); this.q = lerp(this.from, this.done + 1, ease(this.u)); if (this.u >= 1) { this.done++; this.q = this.done; this.next = 9 + hash(t) * 8; this.set(this.done >= this.n ? "party" : "work"); } }
    if (this.mode === "cheer" && this.mt > 1.2) { this.set("work"); this.mt = 2; this.next = 2; }
    if (this.mode === "sulk" && this.mt > 1.8) { this.set("work"); this.mt = 2; }
    for (let k = 1; k <= this.n; k++) { const on = k <= this.done && !this.free ? 1 : 0; this.pop[k] = lerp(this.pop[k] || 0, on, 1 - exp(-dt * 8)); }
    let o;
    if (this.mode === "party") { const f = w.fin(this); const z = min(f.s || 1, (f.y - 3) / 22), up = clamp(f.y - 22 * z, 2.5, 7); o = { x: f.x, y: f.y - 5.6 * z - (this.mt < 4 ? up * abs(sin(this.mt * 6)) : 0), s: z, pose: this.mt < 4 ? P.cheer(t) : P.stand(t), rate: 18 }; if (this.mt < 1.6 && this.roll(dt, 34)) this.bit(f.x, f.y - 16, 80 * (hash(t) - .5), -34 * hash(t * 3) - 12, 70, 1.3, 1.1, [MINT, "#FAC775", "#85B7EB", "#D98C8C"][floor(hash(t * 7) * 4)]); if (this.board) this.board.show = 0; }
    else { const m = this.mode; if (m === "sulk") this.mode = "work"; o = w.at(this, t); this.mode = m; if (m === "sulk") { o.pose = o.pose.slice(); o.pose[9] = .5; } }
    const e = this.ex; e.to(o, dt); e.col = mix(mix(MINT, ORANGE, this.needs), GREY, this.grey);
    e.face = this.still ? "tired" : this.mode === "ask" ? (this.mood === "deny" ? "sad" : this.mood ? "happy" : "panic") : this.mode === "wait" ? "sad" : this.mode === "cheer" || this.mode === "party" ? "happy" : this.mode === "sulk" ? "sad" : this.mode === "move" ? "happy" : "focus";
    this.bits = this.bits.filter(b => { b.life -= dt; b.vy += b.g * dt; b.x += b.vx * dt; b.y += b.vy * dt; return b.life > 0; });
  }
  draw(c) {
    const w = this.world, t = this.t; c.fade = this.fade; w.back(c, this, t); if (w.under) w.under(c, this); this.ex.draw(c, t); w.front(c, this, t, this.dt || 0);
    this.bits.forEach(b => { c.globalAlpha = clamp(b.life / b.max * 1.5); dot(c, b.x, b.y, b.r, b.col); }); c.globalAlpha = 1;
    if (this.needs > .5) { // what he's shouting
      const k = min(1, (this.needs - .5) * 2.4), text = this.mode === "wait" ? "Hello?" : w.cry, e = this.ex; c.font = "600 9px -apple-system, system-ui, sans-serif"; const tw = c.measureText(text).width + 9, right = this.gear === "snow" ? e.x > 190 : e.x < 150, x = e.headX + (right ? 12 : -12), y = clamp(e.headY - 1, 8, 44);
      c.save(); c.translate(x, y); c.rotate(sin(t * 9) * .035); c.scale(k, k); c.fillStyle = ORANGE; c.beginPath(); c.roundRect(right ? 0 : -tw, -6.5, tw, 13, 4.5); c.fill(); poly(c, right ? [[1, -2.5], [-4, .5], [1, 3]] : [[-1, -2.5], [4, .5], [-1, 3]], ORANGE); c.fillStyle = "#412402"; c.textBaseline = "middle"; c.fillText(text, (right ? 0 : -tw) + 4.5, .4); c.restore();
    }
  }
}

/* ---------- camp: everyone idle, puffed out round the fire ---------- */
const CG = 46, FIRE = 150;
const rest = [
  { x: 98, gear: "jungle", dir: 1, y: 2, face: "tired", puff: 1.5, pose: t => [.5 + sin(t * 3.6) * .09, 1.1, .5, 1, .4, 2.1, .2, 1.9, .1, .25] },                                          // doubled over, panting
  { x: 206, gear: "climb", dir: -1, y: 2, face: "tired", sweat: 1, pose: t => [-.35 + sin(t * 2.6) * .05, 2.1 + sin(t * 8) * .35, 2.6 + sin(t * 8) * .5, -.7, -.5, 1.5, 1.2, 1.25, 1.4, -.15], prop(c, h, sh, t) { c.save(); c.translate(...h); c.rotate(sin(t * 8) * .4 - .5); oval(c, 1.4, -2, 3.4, 2.6, "#B4B2A9"); c.restore(); } },   // fanning himself with a leaf
  { x: 58, gear: "snow", dir: 1, y: 2.3, rot: -PI / 2, face: "tired", puff: 1.1, belly: 1, pose: t => [0, .5, .9, -.5 - PI * .35, -1.9, .25, .1, -.2, -.1, 0] },                       // flat on his back
  { x: 240, gear: "space", dir: -1, y: 2, face: "sleep", zz: 1, pose: t => [-.45 + sin(t * 1.4) * .05, .5, .9, .2, .7, 1.45, 1.35, 1.3, 1.5, .55] },                                     // out cold
  { x: 126, gear: "sea", dir: 1, y: 2, face: "tired", pose: t => [.2 + sin(t * 2.2) * .04, 1.35, 1.5, .6, 1, 2.1, .2, 1.9, .1, .05], prop(c, h, sh, t) { seg(c, [h, [h[0] + 11, h[1] + 1.5]], "#8A7350", .9); c.fillStyle = mix("#F1EFE8", "#D9A066", .4 + .3 * sin(t * .7)); c.beginPath(); c.roundRect(h[0] + 9.6, h[1] - .3, 3.4, 3.2, 1); c.fill(); } },   // toasting a marshmallow
  { x: 178, gear: "climb", dir: -1, y: 2, face: "tired", sweat: 1, pose: t => { const k = clamp(sin(t * .9) * 3); return [-.1 - k * .2, lerp(.8, 2.2, k), lerp(1.5, 3.7, k), .5, .9, 2.1, .2, 1.9, .1, -k * .35]; }, prop(c, h) { c.save(); c.translate(...h); c.fillStyle = "#85B7EB"; c.beginPath(); c.roundRect(-1.4, -2.2, 2.9, 4.4, 1); c.fill(); c.restore(); } },   // a long drink
  { x: 272, gear: "jungle", dir: -1, y: 2.3, rot: PI / 2, face: "tired", puff: 1.3, belly: 1, pose: t => [0, -.6, -.9, 1.6, 2, -.25, -.1, .2, .1, 0] },                                   // just arrived: flops straight down
];
class Camp {
  constructor() { this.bits = []; this.who = []; this.t = 0; this.open = false; }
  /* Everyone idle, by session. Whoever is new walks in; the first lot are already sitting down. */
  follow(list) {
    this.who = this.who.filter(w => list.some(s => s.id === w.id));
    list.forEach(s => { if (this.who.some(w => w.id === s.id)) return; const i = rest.findIndex((_, k) => !this.who.some(w => w.i === k)); if (i >= 0) this.who.push(Object.assign(this.make(rest[i], i, this.open, s.gear), { id: s.id })); });
    this.open = true;
  }
  make(r, i, walkIn, gear) { const e = new Explorer(gear || r.gear); e.col = GREY; e.blink = i * 1.7; return { r, e, i, t: walkIn ? 0 : 99, wx: walkIn ? 312 : r.x }; }
  step(dt) {
    const t = this.t += dt;
    this.who.forEach(w => { const r = w.r, e = w.e; w.t += dt;
      if (w.wx > r.x + .5) { w.wx = max(r.x, w.wx - dt * 17); e.face = "tired"; e.to({ x: w.wx, y: CG - 5.6, dir: -1, pose: P.walk(t * 6).map((v, k) => k === 0 ? .55 : k === 9 ? .3 : k < 5 ? v * .4 : v * .7) }, dt); }
      else { e.face = r.face; e.to({ x: r.x, y: CG - r.y, rot: r.rot || 0, dir: r.dir, pose: r.pose(t + w.i * 1.3), rate: 7, stiff: 9, upright: r.rot ? .35 : 0 }, dt); }
      w.b = (w.b ?? hash(w.i) * 2) + dt; const hx = e.x + (r.rot ? sin(r.rot) * 9 : r.dir * 5), hy = e.y - (r.rot ? 3 : 9);
      if (r.puff && w.b > r.puff) { w.b = 0; this.bits.push({ x: hx, y: hy, vx: r.rot ? 0 : r.dir * 5, vy: -7, r: 1.2, gr: 2, life: 1.4, max: 1.4, col: "#D3D1C7", a: .55 }); }
      if (r.sweat && w.b > 1.2) { w.b = 0; this.bits.push({ x: e.x - r.dir * 3, y: e.y - 12, vx: -r.dir * 7, vy: -9, g: 50, r: .9, gr: 0, life: .6, max: .6, col: "#85B7EB", a: 1 }); }
      if (r.zz && w.b > 1.6) { w.b = 0; this.bits.push({ x: hx, y: hy - 4, vx: r.dir * 3, vy: -7, z: 1, r: 1, gr: 1, life: 2, max: 2, col: "#B4B2A9", a: .9 }); } });
    this.sm = (this.sm || 0) + dt; if (this.sm > .16) { this.sm = 0; this.bits.push({ x: FIRE + 3 * (hash(t) - .5), y: CG - 9, vx: 3 * sin(t), vy: -15, r: .6, gr: 0, life: 1.3, max: 1.3, col: hash(t * 3) > .4 ? "#EF9F27" : "#8F8D85", a: .8 }); }
    this.bits = this.bits.filter(b => { b.life -= dt; b.vy += (b.g || 0) * dt; b.x += b.vx * dt; b.y += b.vy * dt; b.r += b.gr * dt; return b.life > 0; });
  }
  draw(c) {
    const t = this.t; c.fade = 1;
    for (let k = 0; k < 22; k++) { c.globalAlpha = .15 + .35 * abs(sin(t * .6 + k * 2)); dot(c, hash(k + 3) * W, hash(k + 70) * 24, .5, CREAM); } c.globalAlpha = 1;
    dot(c, 276, 10, 4.6, "#8F8D85"); dot(c, 278.4, 8.8, 4.2, PANEL);
    const fl = 1 + .05 * sin(t * 11) + .04 * sin(t * 17), g = c.createRadialGradient(FIRE, CG - 4, 1, FIRE, CG - 4, 78 * fl); g.addColorStop(0, "rgba(239,159,39,.30)"); g.addColorStop(1, "rgba(239,159,39,0)"); c.fillStyle = g; c.fillRect(0, 0, W, 56);
    c.beginPath(); c.moveTo(0, CG + 1); c.quadraticCurveTo(75, CG - 1.5, 150, CG); c.quadraticCurveTo(225, CG + 1.5, 300, CG); c.lineTo(300, 56); c.lineTo(0, 56); c.closePath(); c.fillStyle = "#3A3834"; c.fill();
    poly(c, [[6, CG + 1], [24, 23], [43, CG + 1]], "#575349"); poly(c, [[17, CG + 1], [24, 25], [31, CG + 1]], "#2B2A27"); seg(c, [[24, 23], [25.5, 19.5]], "#8A7350", 1); seg(c, [[24, 23], [22.5, 19.5]], "#8A7350", 1);
    this.who.forEach(w => { const e = w.e, near = clamp(1 - abs(e.x - FIRE) / 95); e.col = mix(GREY, "#E8B878", near * .6); const b = w.r.belly && w.t > 4 ? 1 + .06 * sin(t * 4 + w.i) : 1; e.s = b; e.draw(c, t, w.r.prop && w.wx <= w.r.x + .5 ? (cc, h, sh) => w.r.prop(cc, h, sh, t) : null); });
    seg(c, [[FIRE - 6, CG + .5], [FIRE + 5, CG - 2.4]], "#6B5338", 2.2); seg(c, [[FIRE - 5, CG - 2.4], [FIRE + 6, CG + .5]], "#7A6040", 2.2);
    [[5, 13, "#D8741C"], [3.6, 9.5, "#EF9F27"], [2, 6, "#FAD79A"]].forEach(([w, h, col], k) => { const a = sin(t * (9 + k * 3)) * 1.5, hh = h * (1 + .12 * sin(t * (13 + k * 4))); c.beginPath(); c.moveTo(FIRE - w, CG - 1.5); c.bezierCurveTo(FIRE - w * 1.2, CG - hh * .55, FIRE + a - 1, CG - hh * .6, FIRE + a, CG - hh - 1); c.bezierCurveTo(FIRE + a + 1.4, CG - hh * .6, FIRE + w * 1.2, CG - hh * .5, FIRE + w, CG - 1.5); c.closePath(); c.fillStyle = col; c.fill(); });
    this.bits.forEach(b => { c.globalAlpha = b.a * clamp(b.life / b.max); if (b.z) { c.font = `700 ${5 + b.r * 1.4}px -apple-system,system-ui`; c.fillStyle = b.col; c.fillText("z", b.x, b.y); } else dot(c, b.x, b.y, b.r, b.col); }); c.globalAlpha = 1;
  }
}

/* ---------- what the app calls ---------- */
const pen = new Pen(), trips = new Map(), camp = new Camp();
/* Peeps out beside the tab when the panel is tucked away and someone needs an answer. 34 x 46. */
/* Beside the tab while the board is tucked away: a friend of the explorers leans out from behind the
   screen's edge, holding on with one hand and waving you over with the other. 76 x 58, the edge on his
   "right" side; his legs stay hidden past it. */
const lookout = {
  ex: null, t: 0, right: true,
  step(dt) {
    if (!this.ex) return; const t = this.t += dt, d = this.right ? 1 : -1, w = sin(t * 14);
    // Slides out from the edge as he arrives, then sways as he waves.
    const out = 1 - (1 - clamp(t / .5)) ** 3, lean = (.95 + sin(t * 3.5) * .06) * out;
    this.ex.to({ x: this.right ? 84 - 13 * out : -8 + 13 * out, y: 47, rot: -d * lean, dir: -d, s: 1.6, rate: 30, stiff: 34, upright: .6,
      pose: [-.1, PI + .9 + .45 * w, PI + .4 + .9 * w, -.7, -.35, .4, .2, .1, -.1, .2 + sin(t * 7) * .08] }, dt);
  },
  draw(c) {
    const e = this.ex, t = this.t; if (!e) return; e.draw(c, t);
    // "Over here!" pops out once he's arrived (contents after the container), with a little give.
    const u = clamp((t - .25) / .35), k = u <= 0 ? 0 : 1 + 2.4 * (u - 1) ** 3 + 1.4 * (u - 1) ** 2, text = "Over here!";
    if (k <= 0) return;
    // Kept inside the 76-wide picture, growing from the tail, which points down at his head.
    c.font = "600 9px -apple-system, system-ui, sans-serif"; const tw = c.measureText(text).width + 9, x = this.right ? min(e.headX - 2, tw - 6) : max(e.headX + 2, 82 - tw), left = this.right ? 2 - x : 74 - tw - x;
    c.save(); c.translate(x, 17); c.rotate(sin(t * 7) * .04); c.scale(k, k); c.fillStyle = ORANGE;
    c.beginPath(); c.roundRect(left, -19, tw, 13, 4.5); c.fill(); poly(c, [[-4, -7], [3, -7], [0, -1]], ORANGE);
    c.fillStyle = "#412402"; c.textBaseline = "middle"; c.fillText(text, left + 4.5, -12.1); c.restore();
  },
};
var Scenes = {
  gears: Object.keys(worlds),
  ink: pen.out,
  /* sessions: [{ id, gear, done, total, state: "work" | "ask" | "still" }], idle: [{ id, gear }] */
  sync(sessions, idle) {
    const ids = new Set(sessions.map(s => s.id));
    for (const id of trips.keys()) if (!ids.has(id)) trips.delete(id);
    sessions.forEach(s => { if (!trips.has(s.id)) trips.set(s.id, new Trip(s.gear, trips.size * 2 % 12)); trips.get(s.id).follow(s); });
    camp.follow(idle);
  },
  tick(dt) { trips.forEach(s => s.n && s.step(dt)); camp.step(dt); lookout.step(dt); },
  /* The world of whoever needs you most, or null when nobody does. */
  /* The world of whoever needs you most (he dresses for it), or null when nobody does; right: the tab is to his right. */
  lookout(gear, right = true) { lookout.right = right; if (!gear) lookout.ex = null; else if (lookout.ex?.gear !== gear) { lookout.ex = new Explorer(gear); lookout.ex.face = "shout"; lookout.t = 0; } },
  /* The face he pulls while the pointer is on a button: "allow", "deny" or null. */
  mood(id, m) { const s = trips.get(id); if (s) s.mood = m; },
  /* What was clicked, so he knows how to feel about it. */
  answer(id, a) { const s = trips.get(id); if (s) s.answer = s.mood = a; },
  /* Where he is, so a bubble can point at him. */
  x(id) { const s = trips.get(id); return s && s.n ? s.ex.x : W / 2; },
  /* Draws one world (or the camp, with no id) and returns how many numbers were written to ink. */
  draw(id) { pen.reset(); const s = id == null ? camp : id === "lookout" ? lookout : trips.get(id); if (s && (s === camp || s === lookout || s.n && s.ex.p)) s.draw(pen); return pen.n; },
  texts: () => pen.texts,
};
