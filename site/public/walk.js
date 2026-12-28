// The walk on the front page: a real trail as a folded ribbon, as in walk.svg, and what happens on it while you scroll.
// scripts/make-site-trails.py makes both files, and turns and tilts the trail in the same way.

const scene = document.querySelector('.scene');
const canvas = scene.querySelector('canvas');
const steps = [...document.querySelectorAll('.step')];
const [far, high] = ['far', 'high'].map((id) => document.getElementById(id));
const pen = canvas.getContext('2d');
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const dark = matchMedia('(prefers-color-scheme: dark)');
const wide = matchMedia('(min-width: 56rem)');

const [TURN, TILT, TALL] = [0.5, 0.62, 8];
const FOOT = 3.28084;
const MILE = 1609.344;
// Where the closed part of the example is, and where the walk turns around, in parts of the whole.
const CLOSED = [0.42, 0.47];

/**
 * What the walk is at each step. at: how far along, off: meters beside the trail, close: how near we look, turn: from where,
 * back: whether the way back shows, shut: the closed part.
 */
let stops;
let line; // Of points {x, y, z}, and how far they are along
let colors;
let size = [0, 0, 1];
let waiting = false;

function hex(color) {
  return [1, 3, 5].map((i) => parseInt(color.slice(i, i + 2), 16));
}

const mix = (a, b, t) => a + (b - a) * t;
const blend = (a, b, t) => `rgb(${a.map((v, i) => Math.round(mix(v, b[i], t))).join(' ')})`;
const DUNE = ['#e3a96b', '#ffe3bd'].map(hex);
const LAKE = ['#0c5a61', '#35a6a7'].map(hex);

function look() {
  const style = getComputedStyle(document.documentElement);
  const read = (name) => style.getPropertyValue(name).trim();
  colors = { air: read('--air'), you: read('--you'), stop: read('--stop'), edge: read('--edge'), sign: read('--sign'), ink: read('--ink') };
}

/** The point this far along, in parts of the whole, and the way it goes there. */
function point(at) {
  const place = Math.max(0, Math.min(1, at)) * (line.length - 1);
  const i = Math.min(Math.floor(place), line.length - 2);
  const [a, b] = [line[i], line[i + 1]];
  const length = Math.hypot(b.x - a.x, b.y - a.y) || 1;
  return {
    x: mix(a.x, b.x, place - i),
    y: mix(a.y, b.y, place - i),
    z: mix(a.z, b.z, place - i),
    ahead: [(b.x - a.x) / length, (b.y - a.y) / length],
  };
}

/** Where we are in the story, from what is in the middle of the screen. */
function now() {
  const middle = innerHeight * (wide.matches ? 0.5 : 0.72);
  const places = steps.map((step) => {
    const box = step.getBoundingClientRect();
    return wide.matches ? box.top + box.height / 2 : box.top + Math.min(box.height / 2, 140);
  });
  let i = places.findLastIndex((y) => y <= middle);
  if (i < 0) return { ...stops[0] };
  if (i === stops.length - 1) return { ...stops[i] };
  const share = (middle - places[i]) / (places[i + 1] - places[i]);
  // One rests at each step for a while. Who wants no movement gets only the steps.
  const t = calm.matches ? Math.round(share) : Math.max(0, Math.min(1, (share - 0.2) / 0.6));
  const soft = t * t * (3 - 2 * t);
  const [a, b] = [stops[i], stops[i + 1]];
  const out = { back: soft > 0.5 ? b.back : a.back };
  for (const key of ['at', 'close', 'turn', 'shut', 'whole', 'reached']) out[key] = mix(a[key], b[key], soft);
  if (!a.reached) out.reached = 0;
  // Off the trail only near the step that tells of it.
  out.off = mix(a.off, b.off, a.off ? Math.min(1, t * 3) : Math.max(0, t * 3 - 2));
  return out;
}

function draw() {
  waiting = false;
  const box = scene.getBoundingClientRect();
  if (!line || box.bottom < 0 || box.top > innerHeight) return;
  const { at, off, close, turn, back, shut, whole, reached } = now();
  const [width, height, dots] = size;
  const you = point(at);
  // To the right of the way one goes.
  const beside = { x: you.x + you.ahead[1] * off, y: you.y - you.ahead[0] * off, z: you.z };
  const [cos, sin] = [Math.cos(TURN + turn), Math.sin(TURN + turn)];
  const base = line.low - 12;
  const flat = (p) => {
    const deep = p.x * sin + p.y * cos;
    return [p.x * cos - p.y * sin, -deep * Math.sin(TILT), -(p.z - base) * TALL * Math.cos(TILT), deep];
  };
  // What to look at: all of it, or where you are.
  const [youX, youY, youUp] = flat(beside);
  const part = Math.max(0, Math.min(1, close - 1));
  const middle = [mix(line.middle[0] * cos - line.middle[1] * sin, youX, part), mix(-(line.middle[0] * sin + line.middle[1] * cos) * Math.sin(TILT) - 150, youY + youUp / 2, part)];
  const [centerX, centerY, room] = wide.matches ? [width * 0.725, height * 0.52, width * 0.47] : [width / 2, height * 0.56, width * 0.86];
  const k = Math.min(room / line.span, (height * (wide.matches ? 0.8 : 0.78)) / (line.span * 0.72)) * close;
  const onto = ([x, y, up]) => [centerX + (x - middle[0]) * k, centerY + (y + up - middle[1]) * k];

  pen.setTransform(dots, 0, 0, dots, 0, 0);
  pen.clearRect(0, 0, width, height);
  pen.lineJoin = pen.lineCap = 'round';

  // The ribbon, from the back to the front. What is still to come is only a breath of it.
  const points = line.map((p) => {
    const [x, y, up, deep] = flat(p);
    return { top: onto([x, y, up]), low: onto([x, y, 0]), deep, x, y };
  });
  const faces = [];
  for (let i = 0; i < points.length - 1; i++) faces.push(i);
  faces.sort((a, b) => points[b].deep + points[b + 1].deep - points[a].deep - points[a + 1].deep);
  const done = Math.max(at, reached) * (line.length - 1);
  for (const i of faces) {
    const [a, b] = [points[i], points[i + 1]];
    const run = b.x - a.x;
    const front = Math.abs(run) / (Math.hypot(run, b.deep - a.deep) || 1);
    pen.globalAlpha = i <= done ? 1 : mix(0.2, 1, whole);
    pen.fillStyle = pen.strokeStyle = blend(...(run < 0 ? DUNE : LAKE), front);
    pen.beginPath();
    pen.moveTo(...a.top);
    pen.lineTo(...b.top);
    pen.lineTo(...b.low);
    pen.lineTo(...a.low);
    pen.closePath();
    pen.fill();
    // Two faces beside each other would leave a thin gap. See-through ones would show a seam instead.
    if (pen.globalAlpha > 0.9) {
      pen.lineWidth = 0.7;
      pen.stroke();
    }
  }
  pen.globalAlpha = 1;

  const along = (from, to, color, thick, edge, dash = []) => {
    const [first, last] = [from * (line.length - 1), to * (line.length - 1)];
    const path = new Path2D();
    path.moveTo(...onto(flat(point(from))));
    for (let i = Math.ceil(first); i <= last; i++) path.lineTo(...points[i].top);
    path.lineTo(...onto(flat(point(to))));
    pen.setLineDash(dash);
    pen.lineCap = dash.length ? 'butt' : 'round';
    for (const [ink, wideness] of [[edge, thick + 3.5], [color, thick]]) {
      pen.strokeStyle = ink;
      pen.lineWidth = wideness;
      pen.stroke(path);
      if (dash.length) pen.setLineDash(dash);
    }
    pen.setLineDash([]);
    pen.lineCap = 'round';
  };
  if (back) {
    along(0, CLOSED[0] - 73 / line.length_m, '#ffc12e', 6, '#0f2226');
  } else if (Math.max(at, reached) > 0) along(0, Math.max(at, reached), colors.you, 4, colors.edge);
  if (shut > 0.02) {
    pen.globalAlpha = shut;
    along(...CLOSED, colors.stop, 5.5, colors.edge, [9, 6]);
    sign(...onto(flat(point((CLOSED[0] + CLOSED[1]) / 2))));
    pen.globalAlpha = 1;
  }

  const spot = onto([youX, youY, youUp]);
  if (Math.abs(off) > 4) {
    // From the trail to where you strayed.
    pen.beginPath();
    pen.moveTo(...onto(flat(you)));
    pen.lineTo(...spot);
    pen.strokeStyle = colors.ink;
    pen.lineWidth = 2.5;
    pen.setLineDash([1, 7]);
    pen.stroke();
    pen.setLineDash([]);
  }
  pen.beginPath();
  pen.arc(...spot, 10, 0, 7);
  pen.fillStyle = '#ffffff';
  pen.fill();
  pen.beginPath();
  pen.arc(...spot, 7, 0, 7);
  pen.fillStyle = '#0a47a9';
  pen.fill();

  far.textContent = ((at * line.length_m) / MILE).toFixed(1);
  high.textContent = (Math.round((you.z * FOOT) / 10) * 10).toLocaleString('en');
}

/** The sign for closed, as in Design/signs/closed.svg. */
const CLOSED_SIGN = new Path2D('M15 4h18l11 11v18L33 44H15L4 33V15zM12 20.5v7h24v-7z');
function sign(x, y) {
  pen.save();
  pen.translate(x, y - 30);
  pen.scale(0.72, 0.72);
  pen.translate(-24, -24);
  pen.fillStyle = colors.sign;
  pen.fillRect(10, 18, 28, 12);
  pen.lineWidth = 5;
  pen.strokeStyle = colors.edge;
  pen.stroke(CLOSED_SIGN);
  pen.fillStyle = colors.stop;
  pen.fill(CLOSED_SIGN, 'evenodd');
  pen.restore();
}

function ask() {
  if (waiting) return;
  waiting = true;
  requestAnimationFrame(draw);
}

function fit() {
  const dots = Math.min(devicePixelRatio || 1, 2);
  size = [canvas.clientWidth, canvas.clientHeight, dots];
  canvas.width = Math.round(size[0] * dots);
  canvas.height = Math.round(size[1] * dots);
  draw();
}

/** Further down the page says that it goes on without a signal. So its pictures come well before one gets there. */
new IntersectionObserver(
  (seen, watch) => {
    if (!seen.some((one) => one.isIntersecting)) return;
    watch.disconnect();
    for (const picture of document.querySelectorAll('img[loading]')) picture.loading = 'eager';
  },
  { rootMargin: '100% 0px' },
).observe(scene);

let isComing = false;
async function start() {
  if (line || isComing) return;
  isComing = true;
  const file = await fetch('/data/walk.json')
    .then((answer) => (answer.ok ? answer.json() : null))
    .catch(() => null);
  isComing = false;
  // walk.svg stays then, until there is a signal again.
  if (!file) return;
  line = file.line.map(([x, y, z]) => ({ x, y, z }));
  const [xs, ys, zs] = ['x', 'y', 'z'].map((key) => line.map((p) => p[key]));
  line.low = Math.min(...zs);
  line.middle = [(Math.min(...xs) + Math.max(...xs)) / 2, (Math.min(...ys) + Math.max(...ys)) / 2];
  const across = line.map((p) => p.x * Math.cos(TURN) - p.y * Math.sin(TURN));
  line.span = Math.max(...across) - Math.min(...across);
  // It is looked at from the middle of what one sees, not of the map.
  const deep = line.middle[0] * Math.sin(TURN) + line.middle[1] * Math.cos(TURN);
  const middle = (Math.max(...across) + Math.min(...across)) / 2;
  line.middle = [middle * Math.cos(TURN) + deep * Math.sin(TURN), -middle * Math.sin(TURN) + deep * Math.cos(TURN)];
  line.length_m = file.miles * MILE;
  const turning = CLOSED[0] - 73 / line.length_m;
  stops = [
    { at: 0, off: 0, close: 1, turn: 0, back: false, shut: 0, whole: 1, reached: 0 },
    { at: 0.13, off: 0, close: 1.7, turn: 0.15, back: false, shut: 0, whole: 0, reached: 0 },
    { at: 0.26, off: 61, close: 2.6, turn: 0.3, back: false, shut: 0, whole: 0, reached: 0 },
    { at: turning, off: 0, close: 2.4, turn: 0.5, back: false, shut: 1, whole: 0, reached: turning },
    { at: turning * 0.45, off: 0, close: 1.25, turn: 0.35, back: true, shut: 1, whole: 0, reached: turning },
    { at: 0, off: 0, close: 1, turn: 0, back: false, shut: 0, whole: 0, reached: turning },
  ];
  look();
  scene.classList.add('drawn');
  document.dispatchEvent(new Event('walk'));
  fit();
  new ResizeObserver(fit).observe(canvas);
  addEventListener('scroll', ask, { passive: true });
  dark.addEventListener('change', () => {
    look();
    ask();
  });
}

addEventListener('online', start);
if (document.readyState === 'complete') start();
else addEventListener('load', start);
