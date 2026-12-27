// The app under test on this page: a tea shop, whose whole run is a function
// of time. `set(t)` shows it as it is at that second, forwards or back, so a
// live picture, a key moment and a skimmed card are all the same thing.

export type Layout = "desk" | "web" | "phone" | "droid";

export const SIZE: Record<Layout, [number, number]> = { desk: [960, 640], web: [960, 640], phone: [390, 844], droid: [412, 892] };

/** When a run ends: the good one with its order placed, the other at the wrong total. */
export const PASS = 9.4;
export const FAIL = 7.7;
/** Where something changed. */
export const MOMENTS = [0.4, 1.7, 2.6, 3.7, 5.5, 6.9, FAIL];

const teas = [
  ["龙井", "明前", 68, "#5f9b6b", "#3f7750"],
  ["正山小种", "桐木关", 46, "#c4603f", "#97412a"],
  ["茉莉", "七窨", 38, "#e9b949", "#c4922a"],
] as const;

const tin = (light: string, dark: string, id: string) => `
<svg viewBox="0 0 64 80" aria-hidden="true"><defs><linearGradient id="${id}" x1="0" x2="1"><stop stop-color="${dark}"/><stop offset=".28" stop-color="${light}"/><stop offset=".62" stop-color="${light}"/><stop offset="1" stop-color="${dark}"/></linearGradient></defs>
<path d="M6 22h52v46c0 5-11.600 9-26 9S6 73 6 68z" fill="url(#${id})"/><ellipse cx="32" cy="22" rx="26" ry="8" fill="${dark}"/>
<path d="M9 11h46v10c0 4-10.300 7-23 7S9 25 9 21z" fill="url(#${id})"/><ellipse cx="32" cy="11" rx="23" ry="6.500" fill="${light}"/><ellipse cx="32" cy="10.500" rx="16" ry="4" fill="#fff" opacity=".22"/>
<path d="M17 40c4 1.600 9 2.500 15 2.500S43 41.600 47 40v22c-4 1.600-9 2.500-15 2.500S21 63.600 17 62z" fill="#fbf6ea"/><path d="M32 47c5 3 5 9 0 12-5-3-5-9 0-12z" fill="${dark}"/></svg>`;

let made = 0;

const markup = (layout: Layout) => `
<div class="chrome">${
  layout === "desk"
    ? "<i></i><i></i><i></i><b>山间茶铺</b>"
    : layout === "web"
      ? "<i></i><i></i><i></i><span>shanjian.tea/cart</span>"
      : `<time>9:41</time>${layout === "phone" ? "<em></em>" : "<u></u>"}<svg viewBox="0 0 28 13" aria-hidden="true"><rect x=".5" y=".5" width="23" height="12" rx="3.800" fill="none" stroke="currentColor" opacity=".4"/><rect x="2" y="2" width="18" height="9" rx="2.400" fill="currentColor"/><path d="M25 4.500v4c1-.3 1.600-1.100 1.600-2S26 4.800 25 4.500z" fill="currentColor" opacity=".5"/></svg>`
}</div>
<div class="teas"><h4>今日的茶</h4>${teas
  .map(
    ([name, from, price, light, dark], i) =>
      `<div class="tea"><div class="tin">${tin(light, dark, `tin${made}-${i}`)}</div><div class="is"><b>${name}</b><span>${from}</span></div><strong>¥${price}</strong><div class="count"><span>−</span><output>0</output><span data-at="plus${i}">+</span></div></div>`,
  )
  .join("")}</div>
<div class="sum"><h4>购物车</h4>
<p><span>小计</span><output class="part">¥0</output></p>
<div class="code"><span class="field" data-at="field"><output></output></span><span class="use" data-at="use">使用</span></div>
<p class="off"><span>优惠</span><output class="less"></output></p>
<p class="total" data-at="total"><span>合计</span><output>¥0</output></p>
<div class="pay" data-at="pay"><b>支付</b><s></s></div></div>
<div class="done"><svg viewBox="0 0 80 80" aria-hidden="true"><circle cx="40" cy="40" r="38"/><path d="M24 41.500 35.500 53 57 29.500" pathLength="1"/></svg><b>已下单</b><span>水开了，就到</span></div>
<div class="hand"></div>`;

const steps: [number, string][] = [[0, "rest"], [1.4, "plus0"], [2.3, "plus0"], [3.4, "plus1"], [4.4, "field"], [6.5, "use"], [7.6, "total"], [8.2, "pay"], [9.6, "pay"]];
const presses = [1.4, 2.3, 3.4, 4.4, 6.5, 8.2];
const glide = (x: number) => (x <= 0 ? 0 : x >= 1 ? 1 : x < 0.5 ? 4 * x ** 3 : 1 - (-2 * x + 2) ** 3 / 2);

export class Shop {
  readonly el = document.createElement("div");
  readonly size: [number, number];
  private places?: Map<string, [number, number]>;
  private parts: Record<string, HTMLElement>;
  private counts: HTMLElement[];
  private hand: HTMLElement;
  private last = "";

  constructor(readonly layout: Layout, public broken = false, night = false) {
    made += 1;
    this.size = SIZE[layout];
    this.el.className = `shop ${layout} ${layout === "phone" || layout === "droid" ? "tall" : "broad"}${night ? " night" : ""}`;
    this.el.setAttribute("aria-hidden", "true");
    this.el.innerHTML = markup(layout);
    const one = (query: string) => this.el.querySelector<HTMLElement>(query)!;
    this.parts = { part: one(".part"), field: one(".field output"), less: one(".less"), total: one(".total output") };
    this.counts = [...this.el.querySelectorAll<HTMLElement>(".count output")];
    this.hand = one(".hand");
  }

  /** Where the hand goes, in the app's own points. */
  private at(name: string): [number, number] {
    if (!this.places) {
      if (!this.el.offsetWidth) return [0, 0];
      this.places = new Map([["rest", [this.size[0] * 0.62, this.size[1] * 0.8]]]);
      for (const el of this.el.querySelectorAll<HTMLElement>("[data-at]")) {
        let [x, y, up] = [el.offsetWidth / 2, el.offsetHeight / 2, el as HTMLElement | null];
        for (; up && up !== this.el; up = up.offsetParent as HTMLElement | null) (x += up.offsetLeft), (y += up.offsetTop);
        this.places.set(el.dataset.at!, [x, y]);
      }
    }
    return this.places.get(name) ?? [0, 0];
  }

  set(t: number) {
    const counts = [t >= 2.3 ? 2 : t >= 1.4 ? 1 : 0, t >= 3.4 ? 1 : 0, 0];
    const code = "春茶上新".slice(0, Math.max(0, Math.min(4, Math.floor((t - 4.7) / 0.32) + 1)));
    const used = t >= 6.5, part = counts[0] * 68 + counts[1] * 46, less = used ? (this.broken ? 200 : 20) : 0;
    const press = presses.some((p) => t >= p && t < p + 0.16);
    const now = [this.broken, counts, code, used, press, t >= 4.4 && t < 6.5, t >= 8.2, t >= 8.9].join();
    if (now !== this.last) {
      this.last = now;
      counts.forEach((n, i) => {
        this.counts[i].textContent = String(n);
        this.counts[i].parentElement!.classList.toggle("some", n > 0);
      });
      this.parts.part.textContent = `¥${part}`;
      this.parts.field.textContent = code;
      this.parts.less.textContent = used ? `−¥${less}` : "";
      this.parts.total.textContent = `¥${part - less}`;
      this.el.classList.toggle("typing", t >= 4.4 && t < 6.5);
      this.el.classList.toggle("used", used);
      this.el.classList.toggle("wrong", used && this.broken);
      this.el.classList.toggle("paying", t >= 8.2);
      this.el.classList.toggle("ordered", t >= 8.9);
      this.el.classList.toggle("press", press);
    }
    let i = steps.findIndex(([at]) => at > t);
    if (i < 0) i = steps.length - 1;
    const [from, a] = steps[Math.max(i - 1, 0)], [to, b] = steps[i];
    // It waits, then goes: there a little before it clicks.
    const [x0, y0] = this.at(a), [x1, y1] = this.at(b), k = glide((t - Math.max(to - 0.75, from + 0.15)) / Math.min(0.6, to - from - 0.2));
    this.hand.style.transform = `translate(${x0 + (x1 - x0) * k}px, ${y0 + (y1 - y0) * k}px)`;
  }
}

const watch = new ResizeObserver((all) => {
  for (const { target, contentRect } of all) fit(target as HTMLElement, contentRect.width);
});
const fit = (box: HTMLElement, width: number) => {
  const shop = box.firstElementChild as HTMLElement | null;
  if (shop && width) shop.style.transform = `scale(${width / Number(box.dataset.width)})`;
};

/** A picture of the shop that fills its box. */
export function frame(box: HTMLElement, layout: Layout, t: number, broken = false, night = false) {
  const shop = new Shop(layout, broken, night);
  box.dataset.width = String(shop.size[0]);
  box.style.aspectRatio = `${shop.size[0]} / ${shop.size[1]}`;
  box.prepend(shop.el);
  fit(box, box.clientWidth);
  shop.set(t);
  watch.observe(box);
  return shop;
}
