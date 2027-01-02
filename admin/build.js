// Makes the site (build/site) of the pages in pages/, the map of ../share/review, and the style, letters and logo of the app.
// Wrangler runs it before a deploy. Nothing that is needed here goes along: no package but the map runs in the browser.
import { build } from "esbuild";
import { cp, mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { PAGES } from "./answers.js";

const here = (path) => fileURLToPath(new URL(path, import.meta.url));
export const SITE = here("build/site");
const MAPLIBRE = here("../share/review/node_modules/maplibre-gl");

/** In the order of the menu. The first ones are in the bar of a phone, the others behind "More". */
const MENU = [
  ["/", "Today"], ["/trails", "New trails"], ["/data", "Trail data"], ["/servers", "Servers"],
  ["/app", "App"], ["/photos", "Photos"], ["/routes", "Routes"], ["/dates", "Dates"],
];
const IN_BAR = 4;

/** `pages/page.html` with what differs from page to page. The words in the pages come from their scripts. */
export async function page(path) {
  const { file, map, title = MENU.find(([address]) => address === path)[1], under = path } = PAGES[path];
  const sign = (name) => readFile(here(`pages/signs/${name}.svg`), "utf8").then((text) => text.trim().replace("<svg ", '<svg aria-hidden="true" '));
  const link = async ([address, name]) =>
    `<li><a href="${address}"${address === under ? ` aria-current="${under === path ? "page" : "true"}"` : ""}>${await sign(PAGES[address].file)}<span>${name}</span></a></li>`;
  const links = await Promise.all(MENU.map(link));
  const isBehind = MENU.findIndex(([address]) => address === under) >= IN_BAR;
  const parts = {
    TITLE: title,
    NAME: file,
    STYLES: (map ? ["/maplibre/maplibre-gl.css", "/views.css", "/look.css"] : ["/views.css", "/look.css"]).map((href) => `<link rel="stylesheet" href="${href}" />`).join("\n    "),
    LINKS: links.join("\n          "),
    FIRST: links.slice(0, IN_BAR).join("\n        "),
    OTHERS: links.slice(IN_BAR).join("\n        "),
    MORE: `<button type="button" popovertarget="more"${isBehind ? ' class="here"' : ""}>${await sign("more")}<span>More</span></button>`,
  };
  return (await readFile(here("pages/page.html"), "utf8")).replace(/\{([A-Z]+)\}/g, (_, name) => parts[name]);
}

export async function make() {
  await rm(SITE, { recursive: true, force: true });
  await mkdir(`${SITE}/fonts`, { recursive: true });
  const copy = (from, to) => cp(here(from), `${SITE}/${to}`, { recursive: true });
  await Promise.all([
    ...Object.entries(PAGES).map(async ([path, { file }]) => writeFile(`${SITE}/${file}.html`, await page(path))),
    build({
      entryPoints: [...Object.values(PAGES).map(({ file }) => file), "lines-worker"].map((file) => here(`pages/${file}.js`)),
      outdir: SITE,
      bundle: true,
      splitting: true,
      chunkNames: "parts/[name]-[hash]",
      format: "esm",
      target: "es2024",
      minify: true,
      // The map comes as it is, with its license. Its own parts find each other by their names.
      external: ["/maplibre/*"],
      // The packages of the page for looking at lines are in its folder.
      nodePaths: [here("../share/review/node_modules")],
      legalComments: "none",
      logLevel: "warning",
    }),
    copy("pages/look.css", "look.css"),
    copy("pages/robots.txt", "robots.txt"),
    copy("../share/review/page/views.css", "views.css"),
    copy("../App/Resources/MapAssets/style-dark.json", "style-dark.json"),
    copy("../App/Resources/MapAssets/style-light.json", "style-light.json"),
    copy("../App/Resources/MapAssets/fonts", "fonts"),
    copy("../site/public/fonts", "fonts/national-park"),
    copy("../Design/logo/logo.svg", "logo.svg"),
    copy("../Design/logo/logo-on-dark.svg", "logo-on-dark.svg"),
    copy("../site/public/favicon.svg", "favicon.svg"),
    licenses(),
    mkdir(`${SITE}/maplibre`, { recursive: true }).then(async () => {
      const files = ["maplibre-gl.mjs", "maplibre-gl-worker.mjs", "maplibre-gl-shared.mjs", "maplibre-gl.css"];
      const there = await readdir(`${MAPLIBRE}/dist`);
      await Promise.all(files.filter((name) => there.includes(name)).map((name) => cp(`${MAPLIBRE}/dist/${name}`, `${SITE}/maplibre/${name}`)));
      await cp(`${MAPLIBRE}/LICENSE.txt`, `${SITE}/maplibre/LICENSE.txt`);
    }),
  ]);
}

/** What the licenses of the packages in our own files ask for. */
async function licenses() {
  const names = ["@mapbox/vector-tile", "pbf", "pmtiles"];
  const texts = await Promise.all(names.map(async (name) => {
    const folder = here(`../share/review/node_modules/${name}`);
    const file = (await readdir(folder)).find((one) => /^licen[cs]e/i.test(one));
    const { license, version } = JSON.parse(await readFile(`${folder}/package.json`, "utf8"));
    return `${name} ${version} (${license})\n\n${file ? await readFile(`${folder}/${file}`, "utf8") : "The license text is in the repository of the package."}`;
  }));
  await writeFile(`${SITE}/licenses.txt`, texts.join("\n\n---\n\n"));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await make();
