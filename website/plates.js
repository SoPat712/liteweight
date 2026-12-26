// The bar on the start page: the same plates, order and colors as the plate calculator in the app.
const rig = document.getElementById("rig");
const units = {
  lb: { bar: 45, max: 405, step: 5, start: 215, names: ["pounds", "lb"], plates: { 45: "p45", 35: "p35", 25: "p25", 10: "p10", 5: "p5", 2.5: "p2-5" }, marks: [45, 135, 225, 315, 405] },
  kg: { bar: 20, max: 220, step: 2.5, start: 100, names: ["kilograms", "kg"], plates: { 25: "p25k", 20: "p20", 15: "p15", 10: "p10k", 5: "p5k", 2.5: "p2-5k", 1.25: "p1-25" }, marks: [20, 70, 120, 170, 220] },
};
const slider = document.getElementById("weight");
const [left, right] = rig.querySelectorAll(".side");
const still = matchMedia("(prefers-reduced-motion: reduce)");
let unit = units.lb;
let shown = [];

function platesFor(total) {
  let rest = (total - unit.bar) / 2;
  const plates = [];
  for (const weight of Object.keys(unit.plates).map(Number).sort((a, b) => b - a)) {
    while (rest >= weight) { plates.push(weight); rest -= weight; }
  }
  return plates;
}

// Plates that were already on the bar stay; new ones slide on from the outside.
function load(side, plates, keep, from, delay) {
  while (side.children.length > keep) side.lastElementChild.remove();
  plates.slice(keep).forEach((weight, index) => {
    const plate = document.createElement("i");
    plate.className = "plate " + unit.plates[weight];
    side.append(plate);
    if (!still.matches) {
      plate.animate([{ transform: `translateX(${from}px)`, opacity: 0 }, { transform: "none", opacity: 1 }],
        { duration: delay ? 520 : 220, delay: index * delay, easing: "cubic-bezier(.2,.8,.2,1)", fill: "backwards" });
    }
  });
}

function show(delay = 0, distance = 60) {
  const total = Number(slider.value);
  const plates = platesFor(total);
  let keep = 0;
  while (keep < plates.length && keep < shown.length && plates[keep] === shown[keep]) keep++;
  load(left, plates, keep, -distance, delay);
  load(right, plates, keep, distance, delay);
  shown = plates;
  const each = (total - unit.bar) / 2;
  const [long, short] = unit.names;
  rig.querySelector(".load b").textContent = total;
  rig.querySelector(".load span").textContent = short;
  rig.querySelector(".each").textContent = each ? `${each} ${short} on each side` : "Just the bar";
  slider.setAttribute("aria-valuetext", `${total} ${long}, ${each ? "on each side " + plates.join(", ") : "just the bar"}`);
  slider.parentElement.style.setProperty("--at", `${(total - unit.bar) / (unit.max - unit.bar) * 100}%`);
}

function use(name) {
  unit = units[name];
  Object.assign(slider, { min: unit.bar, max: unit.max, step: unit.step });
  slider.value = unit.start;
  rig.querySelectorAll(".marks span").forEach((mark, index) => { mark.textContent = unit.marks[index]; });
  rig.querySelectorAll(".units button").forEach(button => button.setAttribute("aria-pressed", button.dataset.unit === name));
  shown = [];
}

rig.querySelector(".ruler").hidden = false;
slider.addEventListener("input", () => show());
rig.querySelectorAll(".units button").forEach(button => button.addEventListener("click", () => { use(button.dataset.unit); show(70, 160); }));
use("lb");
show(140, innerWidth / 3);
