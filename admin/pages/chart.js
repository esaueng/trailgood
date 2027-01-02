// Columns over days: one row of numbers, in one color. Each column says its number when it is pointed at, touched or reached with the keyboard.
import { element } from "../../share/review/page/parts.js";

const [WIDTH, HEIGHT] = [640, 240];
const [LEFT, TOP, BOTTOM] = [56, 12, 28];

function shape(name, attributes, ...children) {
  const made = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const [key, value] of Object.entries(attributes)) made.setAttribute(key, value);
  made.append(...children);
  return made;
}

/** The smallest of 1, 2, 2.5 and 5 with zeros that two or three steps of bring over `most`. */
export function step(most) {
  const ten = 10 ** Math.floor(Math.log10(Math.max(most, 1)));
  return [0.2, 0.25, 0.5, 1, 2, 2.5, 5].map((part) => part * ten).find((one) => one >= 1 && Number.isInteger(one) && one * 4 >= most) ?? Math.max(1, ten);
}

const short = (value) => value.toLocaleString("en-US", value >= 10_000 ? { notation: "compact" } : {});

/** @param {{ label: string, value: number, words: string }[]} all */
export function columns(all, name) {
  const by = step(Math.max(...all.map(({ value }) => value)));
  const steps = Math.max(1, Math.ceil(Math.max(...all.map(({ value }) => value)) / by));
  const wide = () => Math.max(280, chart.clientWidth || WIDTH);
  const tip = element("div", { className: "tip", hidden: true, role: "status" });
  const chart = element("div", { className: "chart", role: "group", ariaLabel: name });
  const draw = () => {
    const width = wide();
    const y = (value) => TOP + (HEIGHT - TOP - BOTTOM) * (1 - value / (by * steps));
    const slot = (width - LEFT) / all.length;
    const thick = Math.min(24, slot * 0.7);
    const svg = shape("svg", { viewBox: `0 0 ${width} ${HEIGHT}`, preserveAspectRatio: "none" });
    for (let index = 0; index <= steps; index += 1) {
      svg.append(shape("line", { class: "grid", x1: LEFT, x2: width, y1: y(index * by), y2: y(index * by) }));
      svg.append(shape("text", { x: LEFT - 10, y: y(index * by) + 5, "text-anchor": "end" }, short(index * by)));
    }
    all.forEach(({ label, value, words }, index) => {
      const x = LEFT + slot * index;
      const [left, top, bottom] = [x + (slot - thick) / 2, y(value), y(0)];
      const round = Math.min(4, bottom - top);
      const say = () => {
        tip.textContent = `${label}: ${words}`;
        tip.hidden = false;
        tip.style.left = `${Math.max(0, Math.min(width - tip.offsetWidth, x + slot / 2 - tip.offsetWidth / 2))}px`;
      };
      const hide = () => (tip.hidden = true);
      const hit = shape("rect", { class: "hit", x, y: TOP, width: slot, height: bottom - TOP, tabindex: 0, role: "img", "aria-label": `${label}: ${words}` });
      hit.addEventListener("pointerenter", say);
      hit.addEventListener("pointerleave", hide);
      hit.addEventListener("focus", say);
      hit.addEventListener("blur", hide);
      const mark = value > 0 && shape("path", {
        class: "mark",
        d: `M${left} ${bottom}V${top + round}q0 ${-round} ${round} ${-round}h${thick - 2 * round}q${round} 0 ${round} ${round}V${bottom}z`,
      });
      svg.append(hit, ...(mark ? [mark] : []));
      const isNamed = index === 0 || index === all.length - 1 || (width > 560 && index === Math.floor(all.length / 2));
      if (isNamed) svg.append(shape("text", { x: index === 0 ? LEFT : index === all.length - 1 ? width : x + slot / 2, y: HEIGHT - 6, "text-anchor": index === 0 ? "start" : index === all.length - 1 ? "end" : "middle" }, label));
    });
    chart.replaceChildren(svg, tip);
  };
  // Its real width is known once it is on the page, and changes with the window.
  let before = 0;
  new ResizeObserver(() => {
    if (chart.clientWidth !== before) {
      before = chart.clientWidth;
      draw();
    }
  }).observe(chart);
  return chart;
}
