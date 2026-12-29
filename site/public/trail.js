// The page of a shared trail. Which one it is stands in the address after the #, which a browser never sends. This reads it,
// always gets the same file with all trails, and finds the trail in it here in the browser. Nothing of what stands after
// the # goes into the page: only names from that file do, as text. docs/site.md says more.

const words = document.querySelector('.shared');
const again = document.querySelector('.again');
const sheet = document.querySelector('.sheet');
const canvas = sheet.querySelector('canvas');
const day = document.querySelector('.day');
const main = document.querySelector('main');
const pen = canvas.getContext('2d');
const title = document.title;

const WATER = '#073c45';

let data; // Once it is here
let trails; // Each trail by its id
let lines = []; // Of the trail that is shown

/** The lines of a text that scripts/make-site-trails.py has packed, times `step`. The same as in map.js. */
function unpack(text, step) {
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

/** The id of most trails follows from the name. The file has only the others. The same as `usual_id` in make-site-trails.py. */
const usual = (name) =>
  name.normalize('NFD').replace(/[\u0300-\u036f'’.]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');

let coming;
function load() {
  coming ??= fetch('/data/trails.json')
    .then((answer) => {
      if (!answer.ok) throw new Error(`${answer.status}`);
      return answer.json();
    })
    .then((file) => {
      trails = new Map(file.trails.map((trail) => [trail[7] || usual(trail[0]), trail]));
      data = file;
    })
    .finally(() => (coming = undefined));
  return coming;
}

/** The heading and what stands under it: pairs of a text and its class. */
function say(heading, ...texts) {
  const parts = [['h1', heading, ''], ...texts.map(([text, name]) => ['p', text, name])].map(([kind, text, name]) => {
    const part = document.createElement(kind);
    part.textContent = text;
    part.className = name;
    return part;
  });
  words.replaceChildren(...parts);
}

async function show() {
  const id = location.hash.slice(1);
  lines = [];
  day.textContent = '';
  document.title = title;
  again.hidden = true;
  draw();
  if (!id) return say('Which trail?', ['This link doesn’t say which trail it is for. Its end may have got lost on the way.', 'lead']);
  if (!data) {
    say('A trail in TrailGood', ['One moment, the trail is on its way.', 'lead']);
    try {
      await load();
    } catch {
      again.hidden = false;
      return say('The trail didn’t load', ['Are you connected? Then try once more.', 'lead']);
    }
    // The address can have changed in the meantime.
    return show();
  }
  const trail = trails.get(id);
  if (!trail)
    return say('We don’t know this trail', [
      `The link may not be complete, or the trail isn’t in our list of ${data.day}.`,
      'lead',
    ]);
  const [name, place, region, known, length, finer, text] = trail;
  document.title = `${name} · TrailGood`;
  say(
    name,
    [length, 'long'],
    [`${data.places[place]}. Region: ${data.regions[region][0]}.`, ''],
    [
      [
        'Closures unknown. None of our sources says whether something is closed on this trail. Look at the sign at the start.',
        'This page can’t tell you whether something is closed there today.',
        `On ${data.day}, a closure or a reroute was listed here.`,
      ][known],
      known === 2 ? 'listed' : '',
    ],
    ['The app has the newest closures we know of. Posted signs always come first.', ''],
  );
  day.textContent = ` As of ${data.day}.`;
  lines = unpack(text, 2 ** -finer);
  draw();
}

/** The trail on the picture of Michigan, in white. One that is too small to see there is a dot in a ring. */
function draw() {
  const dots = Math.min(devicePixelRatio || 1, 2);
  canvas.width = Math.round(canvas.clientWidth * dots);
  canvas.height = Math.round(canvas.clientHeight * dots);
  if (!lines.length) return;
  const k = canvas.width / (data.size[0] * data.steps);
  const path = new Path2D();
  let [west, north, east, south] = [Infinity, Infinity, -Infinity, -Infinity];
  for (const line of lines)
    for (let i = 0; i < line.length; i += 2) {
      const [x, y] = [line[i] * k, line[i + 1] * k];
      if (i) path.lineTo(x, y);
      else path.moveTo(x, y);
      [west, north, east, south] = [Math.min(west, x), Math.min(north, y), Math.max(east, x), Math.max(south, y)];
    }
  pen.lineJoin = pen.lineCap = 'round';
  const stroke = (shape, color, width) => {
    pen.strokeStyle = color;
    pen.lineWidth = width * dots;
    pen.stroke(shape);
  };
  if (Math.max(east - west, south - north) > 28 * dots) {
    stroke(path, WATER, 8);
    stroke(path, '#ffffff', 4);
    return;
  }
  const circle = (radius) => {
    const shape = new Path2D();
    shape.arc((west + east) / 2, (north + south) / 2, radius * dots, 0, 7);
    return shape;
  };
  stroke(circle(15), WATER, 8);
  stroke(circle(15), '#ffffff', 3.5);
  pen.fillStyle = '#ffffff';
  pen.fill(circle(5.5));
  stroke(circle(6.5), WATER, 2);
}

addEventListener('hashchange', show);
again.addEventListener('click', () => {
  // The button goes away, so the focus goes to where the answer will be.
  main.focus({ preventScroll: true });
  show();
});
// Following this link would put its own word after the #, in place of the trail.
document.querySelector('.skip').addEventListener('click', (event) => {
  event.preventDefault();
  main.focus();
});
new ResizeObserver(draw).observe(canvas);
show();
