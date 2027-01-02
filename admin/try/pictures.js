// Invented photos, drawn here in code: no real place, and nobody in them. They are made into JPEGs by the picture tools that come with miniflare,
// and are as light and as plain as what the check lets through.
import { createRequire } from "node:module";

const sharp = createRequire(createRequire(import.meta.url).resolve("miniflare"))("sharp");

const tree = (x, y, size, color) => `<path d="M${x} ${y - size}l${size * 0.32} ${size}h${-size * 0.64}z" fill="${color}"/><rect x="${x - size * 0.03}" y="${y}" width="${size * 0.06}" height="${size * 0.12}" fill="#4b3621"/>`;
const wood = (width, y, size, color, step) => Array.from({ length: Math.ceil(width / step) + 1 }, (_, index) => tree(index * step + ((index * 37) % 23), y + ((index * 53) % 31), size * (0.8 + ((index * 29) % 40) / 100), color)).join("");

/** What stands in the middle of each. */
const THINGS = {
  path: () => "",
  sign: (w, h) => `<g transform="translate(${w * 0.62} ${h * 0.4})"><rect x="-10" y="0" width="20" height="${h * 0.38}" fill="#5b4327"/><path d="M-170 -60h300l50 50l-50 50h-300z" fill="#7a5a34"/><text x="-20" y="8" font-size="48" font-family="sans-serif" fill="#fff3d6" text-anchor="middle">LAKE 1.2</text></g>`,
  bridge: (w, h) => `<path d="M0 ${h * 0.84}q${w / 2} -60 ${w} 0v110q${-w / 2} -60 ${-w} 0z" fill="#3f7fa6"/><path d="M${w * 0.3} ${h * 0.95}l${w * 0.12} ${-h * 0.25}h${w * 0.16}l${w * 0.12} ${h * 0.25}z" fill="#94703f" stroke="#5f4523" stroke-width="8"/>`,
  tree: (w, h) => `<rect x="${w * 0.08}" y="${h * 0.72}" width="${w * 0.84}" height="64" rx="32" fill="#5f4629" transform="rotate(-7 ${w / 2} ${h * 0.75})"/><circle cx="${w * 0.9}" cy="${h * 0.67}" r="34" fill="#c29a62"/>`,
  // Somebody, as a shape without a face.
  hiker: (w, h) => `<g transform="translate(${w * 0.5} ${h * 0.55})"><circle cx="0" cy="-95" r="36" fill="#27343a"/><rect x="-48" y="-56" width="96" height="140" rx="36" fill="#b4472f"/><rect x="-38" y="74" width="30" height="130" rx="14" fill="#27343a"/><rect x="8" y="74" width="30" height="130" rx="14" fill="#27343a"/></g>`,
  car: (w, h) => `<g transform="translate(${w * 0.45} ${h * 0.72})"><rect x="-210" y="-70" width="420" height="120" rx="34" fill="#4d6b8a"/><path d="M-130 -66l50 -80h160l60 80z" fill="#9fb9cc"/><circle cx="-120" cy="54" r="40" fill="#1d2427"/><circle cx="120" cy="54" r="40" fill="#1d2427"/><rect x="-50" y="-6" width="100" height="34" fill="#f4f4ee"/><text x="0" y="20" font-size="26" font-family="sans-serif" text-anchor="middle" fill="#223">TEST</text></g>`,
};

/** For an alert: a gray square with the word "Test", and nothing else. */
export async function square() {
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600"><rect width="600" height="600" fill="#8a8a8a"/><text x="300" y="330" font-size="110" font-family="sans-serif" text-anchor="middle" fill="#fff">Test</text></svg>';
  return new Uint8Array(await sharp(Buffer.from(svg)).jpeg({ quality: 75 }).toBuffer());
}

/** @returns {Promise<{ bytes: Uint8Array, width: number, height: number }>} */
export async function draw(thing, { width = 1280, height = 960, sky = "#9cc7e0", leaves = "#2f6b43" } = {}) {
  const [w, h] = [width, height];
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><defs><linearGradient id="s" x2="0" y2="1"><stop stop-color="${sky}"/><stop offset="1" stop-color="#f3efe0"/></linearGradient></defs>
<rect width="${w}" height="${h}" fill="url(#s)"/><path d="M0 ${h * 0.5}q${w * 0.25} ${-h * 0.2} ${w * 0.5} ${-h * 0.05}t${w * 0.5} ${-h * 0.06}v${h}h${-w}z" fill="#7fa58c"/>
${wood(w, h * 0.58, 190, leaves, 74)}<rect y="${h * 0.6}" width="${w}" height="${h * 0.4}" fill="#6f8f4e"/>
<path d="M${w * 0.34} ${h}c${w * 0.05} ${-h * 0.2} ${w * 0.22} ${-h * 0.2} ${w * 0.17} ${-h * 0.4}h${w * 0.03}c${w * 0.1} ${h * 0.2} ${w * 0.1} ${h * 0.2} ${w * 0.16} ${h * 0.4}z" fill="#c8a777"/>${THINGS[thing](w, h)}</svg>`;
  return { bytes: new Uint8Array(await sharp(Buffer.from(svg)).jpeg({ quality: 75 }).toBuffer()), width, height };
}
