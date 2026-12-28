// The map of Michigan and the search on the front page. It gets one file with all trails, whatever someone looks for, and
// everything after that happens here in the browser. docs/site.md says how the file is made.

const $ = (id) => document.getElementById(id);
const figure = $('map');
const sheet = figure.querySelector('.sheet');
const canvas = sheet.querySelector('canvas');
const whole = sheet.querySelector('.whole');
const bar = sheet.querySelector('.bar');
const [input, list, card, state] = ['trail', 'found', 'card', 'state'].map($);
const field = input.closest('.field');
const clear = field.querySelector('.clear');
const pen = canvas.getContext('2d');
const [now, hint] = ['.now', '.hint'].map((name) => figure.querySelector(name));
const atFirst = [now.textContent, hint.textContent];
const calm = matchMedia('(prefers-reduced-motion: reduce)');

const LAND = '#0f5a62';
const LAND_NEAR = '#176f77';
const BORDER = '#2b7f86';
const DUNE = '#ffdcae';
const WATER = '#073c45';
const MOST = 60;
// Everything on the map is in steps of about 6 m. The shortest trails are drawn as if they were this long.
const LEAST = 45;
// The shores are simple, for all of Michigan at once. While this much is to see they go, and then there is only ground.
const [SHORES, GROUND] = [12000, 5000];
// While more than so much is to see, every line does with a point each so many steps.
const COARSE = [[40000, 90], [6000, 12]];
// What the bar may stand for, in feet.
const LENGTHS = [
  [100, '100 ft'], [200, '200 ft'], [500, '500 ft'], [1000, '1,000 ft'], [2640, '½ mile'],
  ...[1, 2, 5, 10, 20, 50].map((miles) => [miles * 5280, miles === 1 ? '1 mile' : `${miles} miles`]),
];

let data; // Once it is here: regions, trails, the size of the whole map
let regions = [];
let trails = [];
let coarse = []; // The lines of all trails, one path for each of COARSE
let full; // The part of the map to see: middle and width
let view;
let flight = 0;
let region = null;
let trail = null;
let pointed = null; // What the mouse is over
let found = [];
let finger = false; // The last press was by touch or pen
let active = -1;

// Reading the file

/** The lines of a text that scripts/make-site-trails.py has packed, times `step`. */
function unpack(text, step = 1) {
  let [startX, startY] = [0, 0];
  return text.split(' ').map((part) => {
    const line = [];
    let [x, y, value, shift, isY] = [startX, startY, 0, 0, false];
    for (let i = 0; i < part.length; i++) {
      const code = part.charCodeAt(i) - 63;
      value |= (code & 31) << shift;
      shift += 5;
      if (code >= 32) continue;
      const number = value & 1 ? ~(value >> 1) : value >> 1;
      if (isY) line.push(x * step, (y += number) * step);
      else x += number;
      isY = !isY;
      value = shift = 0;
    }
    [startX, startY] = [line[0] / step, line[1] / step];
    return line;
  });
}

function trace(path, line) {
  path.moveTo(line[0], line[1]);
  for (let i = 2; i < line.length; i += 2) path.lineTo(line[i], line[i + 1]);
}

/** Only the points that are this far from the one before, and the last. */
function sketch(path, line, apart) {
  let [x, y] = line;
  path.moveTo(x, y);
  for (let i = 2; i < line.length; i += 2) {
    if (i < line.length - 2 && Math.abs(line[i] - x) < apart && Math.abs(line[i + 1] - y) < apart) continue;
    path.lineTo((x = line[i]), (y = line[i + 1]));
  }
}

function boxOf(lines) {
  const box = [Infinity, Infinity, -Infinity, -Infinity];
  for (const line of lines)
    for (let i = 0; i < line.length; i += 2) {
      box[0] = Math.min(box[0], line[i]);
      box[1] = Math.min(box[1], line[i + 1]);
      box[2] = Math.max(box[2], line[i]);
      box[3] = Math.max(box[3], line[i + 1]);
    }
  return box;
}

/** Without accents, signs and capital letters, so that "miners castle" finds "Miners' Castle". */
const plain = (text) =>
  text.normalize('NFD').replace(/[\u0300-\u036f'’.]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();

let coming;
function load() {
  coming ??= fetch('/data/trails.json')
    .then((answer) => {
      if (!answer.ok) throw new Error(`${answer.status}`);
      return answer.json();
    })
    .then(ready)
    .catch(() => {
      coming = undefined;
      if (input.value) say('The trails didn’t load. Are you connected? Type again to try once more.');
    });
  return coming;
}

function ready(file) {
  data = file;
  regions = file.regions.map(([name, count, megabytes, text], i) => {
    const lines = unpack(text, file.steps);
    const path = new Path2D();
    for (const line of lines) {
      trace(path, line);
      path.closePath();
    }
    return { i, name, count, megabytes, path, box: boxOf(lines) };
  });
  coarse = COARSE.map(([, apart]) => [new Path2D(), apart]);
  trails = file.trails.map(([name, place, i, known, length, finer, text]) => {
    const lines = unpack(text, 2 ** -finer);
    for (const [path, apart] of coarse) for (const line of lines) sketch(path, line, apart);
    const at = file.places[place];
    const words = plain(name);
    return { name, place: at, region: regions[i], known, length, lines, box: boxOf(lines), words, more: `${words} ${plain(at)} ${plain(regions[i].name)}` };
  });
  const [width, height] = file.size.map((n) => n * file.steps);
  full = { x: width / 2, y: height / 2, width };
  view = { ...full };
  sheet.classList.add('drawn');
  fit();
  tell();
  if (input.value) search();
}

// Drawing

const scale = () => canvas.clientWidth / view.width;

function fit() {
  const dots = Math.min(devicePixelRatio || 1, 2);
  canvas.width = Math.round(canvas.clientWidth * dots);
  canvas.height = Math.round(canvas.clientHeight * dots);
  if (data) draw();
}

/** How far the width of the view is on its way between two others: 0 to 1, evenly to the eye. */
const part = (from, to) => Math.min(1, Math.max(0, Math.log(from / view.width) / Math.log(from / to)));

/** The lines of the trails, as fine as they can be seen. */
function lines() {
  const i = COARSE.findIndex(([width]) => view.width > width);
  if (i >= 0) return coarse[i][0];
  const path = new Path2D();
  const [x, y] = [view.width / 2, (view.width * canvas.clientHeight) / canvas.clientWidth / 2];
  for (const { box: [west, north, east, south], lines } of trails)
    if (east > view.x - x && west < view.x + x && south > view.y - y && north < view.y + y)
      for (const line of lines) trace(path, line);
  return path;
}

function draw() {
  const dots = canvas.width / canvas.clientWidth;
  const k = scale();
  const closeness = part(full.width, full.width / 8);
  pen.setTransform(1, 0, 0, 1, 0, 0);
  pen.clearRect(0, 0, canvas.width, canvas.height);
  const map = [k * dots, 0, 0, k * dots, canvas.width / 2 - view.x * k * dots, canvas.height / 2 - view.y * k * dots];
  pen.setTransform(...map);
  pen.lineJoin = pen.lineCap = 'round';
  for (const one of regions) {
    pen.fillStyle = one === region || (!region && !trail && one === pointed) ? LAND_NEAR : LAND;
    pen.fill(one.path);
    pen.lineWidth = 0.8 / k;
    pen.strokeStyle = BORDER;
    pen.stroke(one.path);
  }
  pen.globalAlpha = part(SHORES, GROUND);
  if (pen.globalAlpha > 0) {
    pen.fillStyle = LAND_NEAR;
    pen.fillRect(view.x - view.width, view.y - view.width * 2, view.width * 2, view.width * 4);
  }
  pen.strokeStyle = DUNE;
  pen.globalAlpha = trail ? 0.45 : 1;
  pen.lineWidth = (1 + closeness * 0.9) / k;
  pen.stroke(lines());
  pen.globalAlpha = 1;
  const loud = trail ?? (region && pointed?.lines ? pointed : null);
  if (loud) {
    const path = new Path2D();
    for (const line of loud.lines) trace(path, line);
    for (const [color, width] of [[WATER, 10], ['#ffffff', 5]]) {
      pen.strokeStyle = color;
      pen.lineWidth = width / k;
      pen.stroke(path);
    }
  }
  const isNear = view.width < full.width * 0.7;
  if (isNear) {
    soften();
    small(dots);
  }
  bar.hidden = !isNear;
  if (isNear) measure();
}

/** Lets the map end softly on all sides, the more the closer it is. */
function soften() {
  const away = 1 - part(full.width * 0.7, full.width * 0.35);
  pen.setTransform(1, 0, 0, 1, 0, 0);
  pen.globalCompositeOperation = 'destination-in';
  for (const [x, y] of [[canvas.width, 0], [0, canvas.height]]) {
    const edge = pen.createLinearGradient(0, 0, x, y);
    for (const [at, alpha] of [[0, away], [0.08, 1], [0.92, 1], [1, away]]) edge.addColorStop(at, `rgb(0 0 0 / ${alpha})`);
    pen.fillStyle = edge;
    pen.fillRect(0, 0, canvas.width, canvas.height);
  }
  pen.globalCompositeOperation = 'source-over';
}

/** How large the small map is on the screen. */
function smallSize() {
  const width = Math.min(100, canvas.clientWidth * 0.22);
  return [width, (width * full.y * 2) / full.width];
}

/** All of Michigan in a corner, with where we are in it. */
function small(dots) {
  const [width, height] = smallSize().map((size) => size * dots);
  const k = width / full.width;
  const [left, top] = [view.isRight ? canvas.width - width - 4 * dots : 0, canvas.height - height - 2];
  pen.setTransform(k, 0, 0, k, left, top);
  pen.fillStyle = '#8fc9c9';
  for (const one of regions) pen.fill(one.path);
  pen.setTransform(1, 0, 0, 1, 0, 0);
  pen.beginPath();
  pen.arc(left + view.x * k, top + view.y * k, 5 * dots, 0, 7);
  pen.fillStyle = '#ffffff';
  pen.fill();
  pen.lineWidth = 2.5 * dots;
  pen.strokeStyle = WATER;
  pen.stroke();
}

/** The bar in the other corner says how long a part of the map is. */
function measure() {
  // From the map back to a latitude: a step is shorter in the north.
  const down = (degrees) => Math.log(Math.tan(Math.PI / 4 + (degrees * Math.PI) / 360));
  const latitude = 2 * Math.atan(Math.exp(down(data.north) - (view.y / data.degree) * (Math.PI / 180))) - Math.PI / 2;
  const feet = ((111320 * Math.cos(latitude)) / data.degree / 0.3048) * (1 / scale());
  const [long, name] = LENGTHS.findLast(([one]) => one / feet < canvas.clientWidth * 0.3) ?? LENGTHS[0];
  bar.style.width = `${long / feet}px`;
  if (bar.textContent !== name) bar.textContent = name;
  bar.classList.toggle('left', Boolean(view.isRight));
}

/** Glides to a part of the map, longer when it is a long way. */
function go(to) {
  cancelAnimationFrame(flight);
  whole.hidden = to === full;
  view.isRight = to.isRight;
  const from = { ...view };
  const long = 600 + 100 * Math.abs(Math.log(from.width / to.width));
  const start = performance.now();
  const frame = (now) => {
    const t = calm.matches ? 1 : Math.min(1, Math.max(0, (now - start) / long));
    const soft = 1 - (1 - t) ** 3;
    // The width changes evenly to the eye, and the middle along with it.
    view.width = from.width * (to.width / from.width) ** soft;
    const way = Math.abs(from.width / to.width - 1) < 0.01 ? soft : (from.width - view.width) / (from.width - to.width);
    view.x = from.x + (to.x - from.x) * way;
    view.y = from.y + (to.y - from.y) * way;
    draw();
    if (t < 1) flight = requestAnimationFrame(frame);
  };
  frame(start);
}

/** A box with room around it. */
function around([west, north, east, south], room, least = 0) {
  const shape = canvas.clientWidth / canvas.clientHeight;
  const width = Math.max(east - west, (south - north) * shape, least) * room;
  return { x: (west + east) / 2, y: (north + south) / 2, width: Math.min(width, full.width) };
}

/** So close that the trail fills the map, with a corner at the bottom left free for the small map of Michigan. */
function closeUp(one) {
  let to;
  for (const room of [1.25, 1.45, 1.75]) {
    to = around(one.box, room, LEAST);
    const k = canvas.clientWidth / to.width;
    const [width, height] = smallSize().map((size) => (size + 8) / k);
    const [left, bottom] = [to.x - to.width / 2, to.y + canvas.clientHeight / k / 2];
    for (const isRight of [false, true]) {
      const x = isRight ? left + to.width - width : left;
      const isIn = (px, py) => px > x && px < x + width && py > bottom - height && py < bottom;
      if (!one.lines.some((line) => passes(line, width / 4, isIn))) return { ...to, isRight };
    }
  }
  return to;
}

/** Whether a line has a place like this, looked at every so often. */
function passes(line, often, isIn) {
  for (let i = 0; i < line.length; i += 2) {
    const [ax, ay] = [line[Math.max(0, i - 2)], line[Math.max(1, i - 1)]];
    const count = Math.ceil(Math.hypot(line[i] - ax, line[i + 1] - ay) / often) || 1;
    for (let n = 1; n <= count; n++) if (isIn(ax + ((line[i] - ax) * n) / count, ay + ((line[i + 1] - ay) * n) / count)) return true;
  }
  return false;
}

// Picking

function add(kind, text, name) {
  const part = document.createElement(kind);
  part.textContent = text;
  if (name) part.className = name;
  card.append(part);
}

function say(text) {
  card.replaceChildren();
  add('p', text);
}

/** Under the map, as the card can be above the screen. */
function caption(name, more) {
  now.textContent = name;
  hint.textContent = more;
}

function write(text) {
  input.value = text;
  clear.hidden = !text;
}

function pickTrail(one) {
  [trail, region, pointed] = [one, one.region, null];
  write(one.name);
  isFresh = true; // The field can still have the focus
  close();
  card.replaceChildren();
  add('h2', one.name);
  add('p', one.length, 'long');
  add('p', `${one.place}. The map of its region, ${one.region.name}, is ${one.region.megabytes} MB.`);
  add('p', [
    'None of our sources reports closures for it, and the app says so.',
    'The app shows what the Michigan DNR lists as closed here.',
    `On ${data.day}, a closure or a reroute was listed here. The app says what is known about it.`,
  ][one.known]);
  caption(one.name, `. ${one.length}.`);
  go(closeUp(one));
}

function pickRegion(one) {
  [trail, region, pointed] = [null, one, null];
  write('');
  close();
  card.replaceChildren();
  add('h2', one.name);
  add('p', `${one.count} trails and trail systems`, 'long');
  add('p', `One tap in the app gets the map of all of it: ${one.megabytes} MB.`);
  add('p', 'Pick a line on the map, or type a name.');
  caption(one.name, '. Tap a line to see which trail it is.');
  go(around(one.box, 1.12));
}

function pickNone() {
  [trail, region, pointed] = [null, null, null];
  card.replaceChildren();
  caption(...atFirst);
  go(full);
}

/** Back to where it all began. */
function restart() {
  write('');
  close();
  if (view && data) pickNone();
  else card.replaceChildren();
}

for (const button of [whole, clear])
  button.addEventListener('click', () => {
    restart();
    input.focus({ preventScroll: true });
  });

/** What is at a place of the canvas: a trail once a region is picked, else a region. */
function under(event) {
  const k = scale();
  const x = view.x + (event.offsetX - canvas.clientWidth / 2) / k;
  const y = view.y + (event.offsetY - canvas.clientHeight / 2) / k;
  const near = (event.pointerType === 'mouse' ? 10 : 22) / k;
  if (region) {
    let [best, least] = [null, near];
    for (const one of trails) {
      const [west, north, east, south] = one.box;
      if (x < west - near || x > east + near || y < north - near || y > south + near) continue;
      for (const line of one.lines) {
        const away = distance(line, x, y);
        // Of two that run along each other, the shorter one is harder to find.
        if (away < least) [best, least] = [one, away];
      }
    }
    if (best) return best;
  }
  pen.setTransform(1, 0, 0, 1, 0, 0);
  return regions.find((one) => pen.isPointInPath(one.path, x, y)) ?? null;
}

function distance(line, x, y) {
  let least = Infinity;
  for (let i = 0; i < line.length - 2; i += 2) {
    const [ax, ay] = [line[i], line[i + 1]];
    const [dx, dy] = [line[i + 2] - ax, line[i + 3] - ay];
    const t = Math.max(0, Math.min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy || 1)));
    least = Math.min(least, Math.hypot(x - ax - t * dx, y - ay - t * dy));
  }
  return least;
}

canvas.addEventListener('click', (event) => {
  if (!data || dismissed) return;
  const one = under(event);
  const before = canvas.getBoundingClientRect().top;
  if (one?.lines) pickTrail(one);
  else if (one && one !== region) pickRegion(one);
  // On a small screen the card is above the map. The map stays under the finger when that grows.
  scrollBy({ top: canvas.getBoundingClientRect().top - before, behavior: 'instant' });
});
canvas.addEventListener('pointermove', (event) => {
  if (!data || event.pointerType !== 'mouse') return;
  const one = under(event);
  canvas.classList.toggle('can', Boolean(one) && one !== region);
  if (one === pointed) return;
  pointed = one;
  canvas.title = one && one !== region ? one.name : '';
  draw();
});
canvas.addEventListener('pointerleave', () => {
  if (!pointed) return;
  pointed = null;
  draw();
});

// Searching

/** What a row says of the length: only the miles, and of a trail system that it is all of its trails. */
const miles = (length) => (length.startsWith('All') ? `${length.match(/[\d.,]+ mi\b/)[0]} of trails` : length.match(/[\d.,]+ mi\b[^,]*/)[0]);

/** The name, with what was typed in bold. */
function marked(name, words) {
  const parts = name.split(/([\s\-/()]+)/).map((part) => {
    const start = plain(part);
    const word = start && words.find((one) => start.startsWith(one));
    // A name with signs in it can be longer than what was typed for it, so the whole word is marked then.
    const count = !word ? 0 : start.length === part.length ? word.length : part.length;
    const mark = document.createElement('b');
    mark.textContent = part.slice(0, count);
    return count ? [mark, part.slice(count)] : [part];
  });
  const whole = document.createElement('span');
  whole.className = 'name';
  whole.append(...parts.flat());
  return whole;
}

/** The trail by itself, as small as a stamp. */
function stamp({ lines, box: [west, north, east, south] }) {
  const tile = document.createElement('canvas');
  const [size, edge] = [88, 16];
  tile.width = tile.height = size;
  const brush = tile.getContext('2d');
  const k = (size - 2 * edge) / Math.max(east - west, south - north, 1);
  brush.setTransform(k, 0, 0, k, size / 2 - ((west + east) / 2) * k, size / 2 - ((north + south) / 2) * k);
  brush.lineWidth = 4.5 / k;
  brush.lineJoin = brush.lineCap = 'round';
  brush.strokeStyle = LAND;
  const path = new Path2D();
  for (const line of lines) sketch(path, line, 1.5 / k);
  brush.stroke(path);
  return tile;
}

function search() {
  const words = plain(input.value).split(' ').filter(Boolean);
  isFresh = false;
  clear.hidden = !input.value;
  active = -1;
  if (!words.length) return close();
  if (!data) return load();
  const start = words.join(' ');
  found = trails
    .filter((one) => words.every((word) => ` ${one.more}`.includes(` ${word}`)))
    .map((one) => [one.words === start ? 0 : one.words.startsWith(start) ? 1 : words.every((word) => ` ${one.words}`.includes(` ${word}`)) ? 2 : 3, one])
    .sort((a, b) => a[0] - b[0])
    .map(([, one]) => one);
  list.replaceChildren(
    ...found.slice(0, MOST).map((one, i) => {
      const row = document.createElement('li');
      row.id = `found-${i}`;
      row.setAttribute('role', 'option');
      const more = document.createElement('span');
      more.textContent = `${one.place} · ${miles(one.length)}`;
      row.append(stamp(one), marked(one.name, words), more);
      return row;
    }),
  );
  const isOpen = found.length > 0;
  list.hidden = !isOpen;
  field.classList.toggle('full', isOpen);
  list.scrollTop = 0;
  makeRoom();
  input.setAttribute('aria-expanded', isOpen);
  input.removeAttribute('aria-activedescendant');
  const typed = input.value.trim();
  if (!isOpen) say(`We have no trail by the name “${typed}”. Try the park or the county it is in.`);
  else say(found.length === 1 ? 'One trail found.' : `${found.length.toLocaleString('en')} trails found.`);
}

/** With the keyboard of a phone up, the results would be under it. Then the field goes to the top. */
function makeRoom() {
  if (!finger || list.hidden) return;
  const room = visualViewport?.height ?? innerHeight;
  const top = field.getBoundingClientRect().top - 16;
  if (top > 0 && list.getBoundingClientRect().bottom > room) scrollBy({ top });
}
visualViewport?.addEventListener('resize', makeRoom);

/** After a pick in the list: on a phone the map is below the screen, and it is what one wants to see, all of it if there is room.
 * The field may go for that. */
function showMap() {
  const { top, bottom, height } = canvas.getBoundingClientRect();
  if (innerHeight - top > height * 0.8) return;
  scrollBy({ top: Math.max(0, Math.min(top - 16, bottom - innerHeight + 16)) });
}

function close() {
  list.hidden = true;
  field.classList.remove('full');
  active = -1;
  input.setAttribute('aria-expanded', 'false');
  input.removeAttribute('aria-activedescendant');
}

function move(to) {
  const rows = list.children;
  rows[active]?.removeAttribute('aria-selected');
  active = (to + rows.length) % rows.length;
  rows[active].setAttribute('aria-selected', 'true');
  rows[active].scrollIntoView({ block: 'nearest' });
  input.setAttribute('aria-activedescendant', rows[active].id);
}

// The next word typed takes the place of the trail that was picked: the first press on its name selects all of it, as the Tab
// key does by itself. Not with the focus already, as Safari then puts the cursor back into the name.
let isFresh = false;
input.addEventListener('focus', () => {
  load();
  isFresh = Boolean(trail);
});
input.addEventListener('click', () => {
  if (isFresh) input.select();
  isFresh = false;
});
input.addEventListener('input', search);
input.addEventListener('keydown', (event) => {
  if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
    if (list.hidden) search();
    if (list.hidden) return;
    event.preventDefault();
    move(event.key === 'ArrowDown' ? active + 1 : active < 0 ? -1 : active - 1);
  } else if (event.key === 'Enter' && !list.hidden) {
    pickTrail(found[Math.max(0, active)]);
    showMap();
  } else if (event.key === 'Escape') {
    if (!list.hidden) close();
    else restart();
  }
});

// The list closes when one goes elsewhere, never because the field lost the focus: a tap on a result does that first.
let dismissed = false; // It only closed the list
document.addEventListener('pointerdown', (event) => {
  finger = event.pointerType !== 'mouse';
  dismissed = !list.hidden && !field.contains(event.target);
});
// A finger that scrolls the page never gets here.
document.addEventListener('pointerup', (event) => !field.contains(event.target) && close());
document.addEventListener('focusin', (event) => !field.contains(event.target) && close());
input.addEventListener('keydown', (event) => event.key === 'Tab' && close());
// The field keeps the focus while one picks.
list.addEventListener('mousedown', (event) => event.preventDefault());
list.addEventListener('click', (event) => {
  const row = event.target.closest('li');
  if (!row) return;
  pickTrail(found[[...list.children].indexOf(row)]);
  // Takes the keyboard of the phone away, which would hide the trail.
  if (finger) input.blur();
  showMap();
});
for (const button of document.querySelectorAll('.tries button'))
  button.addEventListener('click', async () => {
    write(button.textContent);
    input.focus();
    await load();
    search();
  });

// With no signal

/** Whether all that this page shows is here: the trails, the walk and every picture. */
const isAllHere = () =>
  Boolean(data) &&
  document.querySelector('.scene').classList.contains('drawn') &&
  [...document.images].every((one) => one.complete && one.naturalWidth > 0);

let wasWhole = false; // At the time the signal went
function tell(event) {
  const isWhole = isAllHere();
  // Only what changes later is read out, not what is there from the start.
  if (event) state.setAttribute('aria-live', 'polite');
  if (event?.type === 'offline') wasWhole = isWhole;
  if (event?.type === 'online') again();
  if (!navigator.onLine)
    state.textContent = isWhole
      ? 'No signal. And everything here still works.'
      : data
        ? 'No signal. You can still search, but not all of this page had come yet.'
        : 'No signal. This page had not finished loading.';
  else if (event?.type === 'online')
    state.textContent = wasWhole ? 'You’re connected again. Did you notice a difference?' : 'You’re connected again.';
  else if (!event && !state.hasAttribute('aria-live'))
    state.textContent = isWhole ? 'Everything is here. Go ahead.' : 'One moment, the rest of this page is still on its way.';
}

/** Gets what didn't come while there was no signal. walk.js does the same for the walk. */
function again() {
  if (!data) load();
  for (const one of document.images) if (one.complete && !one.naturalWidth) one.replaceWith(one.cloneNode());
}

addEventListener('online', tell);
addEventListener('offline', tell);
// A picture that has come, and the walk. Neither goes up through the page, so they are caught on the way down.
document.addEventListener('load', () => tell(), true);
document.addEventListener('walk', () => tell());
tell();

new ResizeObserver(fit).observe(canvas);
// After what is on the screen first.
if (document.readyState === 'complete') load();
else addEventListener('load', load);
