import { Ink, type Mark, type Tool } from "./ink";
import { FAIL, MOMENTS, frame, type Layout, type Shop } from "./shop";
import { Tile, mix, still, type Box, type Phase } from "./tile";

const one = <T extends Element = HTMLElement>(query: string, from: ParentNode = document) => from.querySelector<T>(query)!;
const all = <T extends Element = HTMLElement>(query: string, from: ParentNode = document) => [...from.querySelectorAll<T>(query)];
const wait = (ms: number) => new Promise((done) => setTimeout(done, still.matches ? Math.min(ms, 60) : ms));

// Every still picture of the shop.
const shops = new Map<Element, Shop>();
for (const box of all("[data-shop]")) {
  const { shop, t, broken, night } = box.dataset;
  shops.set(box, frame(box, shop as Layout, Number(t), broken !== undefined, night !== undefined));
}

/** Of several choices, one; the arrows go from one to the next. */
function choice(buttons: HTMLElement[], chosen: (button: HTMLElement) => void) {
  const pick = (button: HTMLElement, focus = false) => {
    for (const other of buttons) {
      other.setAttribute("aria-checked", String(other === button));
      other.tabIndex = other === button ? 0 : -1;
    }
    if (focus) button.focus();
    chosen(button);
  };
  buttons.forEach((button, i) => {
    button.addEventListener("click", () => pick(button));
    button.addEventListener("keydown", (e) => {
      const by = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
      if (!by) return;
      e.preventDefault();
      pick(buttons[(i + by + buttons.length) % buttons.length], true);
    });
  });
  return pick;
}

// ---- Peek, and where it is in each section

const tile = new Tile(one("#peek"));
const slot = (name: string, radius?: number) => {
  const el = one(`[data-slot="${name}"]`);
  return (): Box | undefined => {
    // As large as there is room for, whatever it shows.
    const b = el.getBoundingClientRect(), [w0, h0] = [b.width, b.height];
    if (!w0) return;
    if (tile.isFace) {
      const side = Math.min(w0, h0);
      return { x: b.right - side, y: b.bottom - side, w: side, h: side, r: side * 0.3 };
    }
    const a = { desk: 1.5, web: 1.5, phone: 390 / 844, droid: 412 / 892 }[tile.layout], w = Math.min(w0, h0 * a), h = w / a;
    return { x: b.left + (w0 - w) / 2, y: b.top + (h0 - h) / 2, w, h, r: radius ?? (a > 1 ? 16 : w * 0.13) };
  };
};

const come = one(".come"), smooth = (x: number) => { const k = Math.min(Math.max(x, 0), 1); return k * k * k * (k * (k * 6 - 15) + 10); };
const comes = () => {
  const r = come.getBoundingClientRect();
  return -r.top / (r.height - innerHeight);
};

const whens = all(".when li");
let story: "waits" | "drawn" | "sent" | "mended" = "waits";

/** `aside`: there is something to read where its corner is; "small": on a phone. */
const scenes: Record<string, { place?: () => Box | undefined; aside?: true | "small"; enter?: () => void }> = {
  hero: { place: slot("hero"), enter: () => tile.show("desk") },
  come: {
    enter: () => tile.show("desk"),
    // Out of its corner, to the front, and back again, as far as one has read.
    place: () => mix(tile.rest, tile.front(), smooth((comes() - 0.04) / 0.36) * (1 - smooth((comes() - 0.58) / 0.36))),
  },
  any: { place: slot("any"), enter: () => tile.show(kind) },
  hold: { place: slot("hold"), enter: () => (tile.show("desk"), tile.run()) },
  failed: { place: slot("failed", 14), aside: true, enter: () => (tile.show("desk"), tile.run(true, FAIL)) },
  mark: {
    place: slot("mark", 14),
    aside: true,
    enter: () => {
      tile.show("desk");
      if (story === "mended") return tile.run();
      tile.run(true, FAIL);
      [tile.phase, tile.caption] = ["asks", "总价这样对吗？"];
    },
  },
  reads: { aside: true, enter: () => (tile.show("desk"), tile.run()) },
  all: { aside: true, enter: () => tile.show("desk") },
  when: { enter: () => {
    tile.show("desk");
    shown(whens[on]);
  } },
  facts: { aside: "small", enter: () => tile.show("desk") },
  install: { place: slot("install") },
};

const sections = all("[data-scene]");
let scene = "", begun = false;

function look() {
  const middle = innerHeight * 0.52;
  const now = sections.find((s) => { const r = s.getBoundingClientRect(); return r.top <= middle && r.bottom > middle; })?.dataset.scene ?? scene;
  one(".one").style.opacity = comes() < 0.5 ? "1" : "0";
  one(".two").style.opacity = comes() < 0.5 ? "0" : "1";
  document.documentElement.classList.toggle("past", scrollY > innerHeight * 0.7);
  if (now === scene || !begun) return;
  const from = scene;
  scene = now;
  tile.go(() => {
    tile.isFace = now === "install";
    tile.place = scenes[now].place?.() ? scenes[now].place : undefined;
    tile.aside = scenes[now].aside === true || (scenes[now].aside === "small" && innerWidth < 760);
  });
  if (tile.isFront) tile.toggle();
  if (["failed", "mark", "when"].includes(from) || tile.held) tile.run();
  scenes[now].enter?.();
  if (now === "hold") void holds();
  if (now === "any") cycle();
}
addEventListener("scroll", look, { passive: true });
addEventListener("resize", look, { passive: true });

// ---- It opens its eyes, and then the test

async function open() {
  const first = sections.find((s) => { const r = s.getBoundingClientRect(); return r.top <= innerHeight / 2 && r.bottom > innerHeight / 2; })?.dataset.scene ?? "hero";
  tile.place = scenes[first].place;
  tile.start();
  document.documentElement.classList.add("ready");
  if (first === "hero") await wait(1750);
  begun = true;
  scene = "";
  look();
}
void open();

// ---- What it is a picture of

let kind: Layout = "desk", own = false, turn = 0;
const kinds = all("[data-kind]"), pickKind = choice(kinds, (button) => {
  kind = button.dataset.kind as Layout;
  if (scene === "any") tile.show(kind);
});
for (const button of kinds) button.addEventListener("click", () => (own = true));
function cycle() {
  clearInterval(turn);
  turn = window.setInterval(() => {
    if (scene !== "any" || own || still.matches) return clearInterval(turn);
    pickKind(kinds[(kinds.findIndex((b) => b.dataset.kind === kind) + 1) % kinds.length]);
  }, 2600);
}

// ---- Held

const digits = all(".clock span");
let ownHold = false;
one("#peek .hold").addEventListener("click", () => (ownHold = true));
(function count() {
  if (scene === "hold") {
    const [whole, part] = tile.clock.toFixed(1).split(".");
    if (digits[0].textContent !== whole) digits[0].textContent = whole;
    if (digits[1].textContent !== part) digits[1].textContent = part;
    one(".clock").classList.toggle("still", tile.held);
  }
  requestAnimationFrame(count);
})();
async function holds() {
  while (scene === "hold" && !ownHold) {
    await wait(3100);
    if (scene !== "hold" || ownHold) return;
    tile.hold(true);
    await wait(2300);
    if (scene !== "hold" || ownHold) return;
    tile.hold(false);
  }
}

// ---- Beside the last one that passed

const versus = one(".versus"), range = one<HTMLInputElement>("input", versus), [nowShop, thenShop] = [shops.get(one("[data-now]"))!, shops.get(one("[data-then]"))!];
range.addEventListener("input", () => versus.style.setProperty("--at", `${range.value}%`));
const strip = one(".strip");
const moments = MOMENTS.map((t, i) => {
  const button = document.createElement("button"), box = document.createElement("span");
  button.type = "button";
  button.setAttribute("aria-label", `第 ${Math.round(t)} 秒`);
  box.className = "frame";
  button.append(box);
  if (i === MOMENTS.length - 1) button.insertAdjacentHTML("beforeend", '<span class="bad" aria-hidden="true"></span>');
  strip.append(button);
  frame(box, "desk", t, true);
  const show = () => {
    nowShop.set(t);
    thenShop.set(t);
    for (const other of moments) other.toggleAttribute("aria-current", other === button);
    versus.classList.toggle("differs", t >= 6.5);
  };
  button.addEventListener("click", show);
  button.addEventListener("pointerenter", (e) => e.pointerType === "mouse" && show());
  return button;
});
moments[moments.length - 1].click();

// ---- Marked, and sent

const ink = new Ink(one<SVGSVGElement>(".ink")), send = one<HTMLButtonElement>(".send"), undo = one<HTMLButtonElement>(".undo"), talk = one(".agent ol");
choice(all("[data-tool]"), (button) => {
  ink.written();
  ink.tool = button.dataset.tool as Tool;
});
const said = (html: string, kind = "") => {
  const li = document.createElement("li");
  li.className = kind;
  li.innerHTML = html;
  talk.append(li);
  return li;
};
const asks = () => {
  talk.replaceChildren();
  said("给结账页加上优惠码，做完给我看看。", "you");
  said("<code>peek review 结账 -m \"总价这样对吗？\"</code>", "does waits");
};
asks();
ink.changed = () => {
  send.disabled = !ink.marks.length || story === "sent" || story === "mended";
  undo.disabled = !ink.marks.length || story === "sent";
};
ink.show();
undo.addEventListener("click", () => {
  if (story !== "mended") return ink.undo();
});

let hands = false;
ink.begun = () => {
  if (!hands && story !== "sent") {
    hands = true;
    // It was shown how; now it is the person's.
    if (story === "waits") ink.marks = [];
  }
  if (story === "mended") again();
};

function again() {
  story = "waits";
  shops.get(one("[data-paper]"))!.broken = true;
  shops.get(one("[data-paper]"))!.set(FAIL);
  ink.clear();
  asks();
  send.textContent = "发送给 Agent";
  if (scene === "mark") scenes.mark.enter!();
}

send.addEventListener("click", () => void deliver());
async function deliver() {
  if (story === "sent" || story === "mended" || !ink.marks.length) return;
  ink.written();
  story = "sent";
  ink.changed();
  one(".waits", talk).classList.remove("waits");
  const words = ink.marks.map((m) => m.words).filter(Boolean).join("，"), li = said('<div class="shot"><div class="frame"></div></div><p></p>', "you");
  frame(one(".frame", li), "desk", FAIL, true);
  one(".shot", li).append(ink.svg.cloneNode(true));
  if (words) one("p", li).textContent = words;
  else one("p", li).remove();
  await wait(900);
  said("<code>src/cart.ts</code><del>total -= coupon * 10</del><ins>total -= coupon</ins>", "does");
  await wait(900);
  const runs = said("<code>peek pnpm test checkout</code>", "does waits");
  if (scene === "mark") tile.run(false, 5.6);
  await wait(3900);
  runs.classList.remove("waits");
  runs.classList.add("good");
  story = "mended";
  ink.clear();
  const paper = shops.get(one("[data-paper]"))!;
  paper.broken = false;
  paper.set(FAIL);
  ink.changed();
  send.textContent = "已经修好";
}

const circle: [number, number][] = Array.from({ length: 44 }, (_, i) => {
  const a = -2.2 + (i / 43) * 6.7, k = 1 + Math.sin(i / 9) * 0.03 + i * 0.0012;
  return [Math.round(0 + Math.cos(a) * 168 * k), Math.round(0 + Math.sin(a) * 44 * k)];
});
/** Once, for whoever only looks. */
async function shows() {
  await wait(900);
  const total = one("[data-paper] .total"), svg = ink.svg.getBoundingClientRect(), r = total.getBoundingClientRect(), k = 960 / svg.width;
  const [x, y] = [(r.left + r.width / 2 - svg.left) * k, (r.top + r.height / 2 - svg.top) * k];
  const draw = async (mark: Mark, points: [number, number][], ms: number) => {
    if (hands) return;
    ink.marks.push(mark);
    const began = performance.now();
    for (let part = 0; part < 1; ) {
      await new Promise(requestAnimationFrame);
      if (hands) return;
      part = still.matches ? 1 : Math.min((performance.now() - began) / ms, 1);
      const n = Math.max(2, Math.ceil(points.length * (1 - (1 - part) ** 2)));
      mark.points = mark.tool === "arrow" ? [points[0], [points[0][0] + (points[1][0] - points[0][0]) * part, points[0][1] + (points[1][1] - points[0][1]) * part]] : points.slice(0, n);
      ink.show();
    }
    await wait(260);
  };
  await draw({ tool: "pen", points: [] }, circle.map(([dx, dy]) => [x + dx, y + dy]), 800);
  await draw({ tool: "arrow", points: [] }, [[x - 330, y - 96], [x - 186, y - 22]], 420);
  if (hands) return;
  const label: Mark = { tool: "words", points: [[x - 500, y - 122]], words: "" };
  ink.marks.push(label);
  for (const c of "多减了十倍") {
    if (hands) return;
    label.words += c;
    ink.show();
    await wait(130);
  }
  await wait(1100);
  if (!hands && story === "waits") send.click();
}
new IntersectionObserver((seen, eye) => {
  if (!seen.some((s) => s.isIntersecting)) return;
  eye.disconnect();
  void shows();
}, { threshold: 0.7 }).observe(one(".paper"));

// ---- Cards: across one is through its run

for (const card of all(".card")) {
  const shop = shops.get(one(".frame", card))!, cover = one(".cover", card), end = Number(card.dataset.t);
  cover.addEventListener("pointermove", (e) => {
    const r = cover.getBoundingClientRect(), part = Math.min(Math.max((e.clientX - r.left) / r.width, 0), 1);
    cover.style.setProperty("--part", String(part));
    shop.set(part * end);
  });
  cover.addEventListener("pointerleave", () => {
    cover.style.setProperty("--part", "0");
    shop.set(end);
  });
}

// ---- When: what stands in the middle, Peek shows

const shown = (li: HTMLElement) => {
  const phase = li.dataset.phase as Phase;
  tile.run(phase === "failed", phase === "failed" ? 5.4 : phase === "passed" ? 7.4 : 1);
  if (phase === "asks") [tile.t, tile.phase, tile.caption] = [9.3, "asks", "这样好看些了吗？"];
};
let on = -1;
function lines() {
  const far = whens.map((li) => { const r = li.getBoundingClientRect(); return Math.abs((r.top + r.bottom) / 2 - innerHeight * 0.48); });
  const nearest = far.indexOf(Math.min(...far));
  if (nearest === on) return;
  on = nearest;
  whens.forEach((li, i) => li.classList.toggle("on", i === on));
  if (scene === "when") shown(whens[on]);
}
addEventListener("scroll", lines, { passive: true });
lines();

// ---- Copy

one("[data-copy]").addEventListener("click", async (e) => {
  const button = e.currentTarget as HTMLElement;
  await navigator.clipboard.writeText(one(".command code").textContent!);
  button.textContent = "已复制";
  setTimeout(() => (button.textContent = "复制"), 1600);
});
