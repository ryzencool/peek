// Peek itself, on the page: one live picture that stays in a corner, comes to
// the front at a click, goes where it is thrown, and takes its place in each
// section as that comes by.
import { FAIL, PASS, Shop, SIZE, type Layout } from "./shop";

export interface Box { x: number; y: number; w: number; h: number; r: number }
export type Phase = "running" | "passed" | "failed" | "asks";
type Corner = "tl" | "tr" | "bl" | "br";
const KEYS = ["x", "y", "w", "h", "r"] as const;

export const still = matchMedia("(prefers-reduced-motion: reduce)");
export const mix = (a: Box, b: Box, k: number) => Object.fromEntries(KEYS.map((key) => [key, a[key] + (b[key] - a[key]) * k])) as unknown as Box;

export class Tile {
  /** Where the section wants it; none: its corner. */
  place: (() => Box | undefined) | undefined;
  /** The section needs the room: only its edge looks in, until it is asked for. */
  aside = false;
  /** It is nothing but a face. */
  isFace = true;
  layout: Layout = "desk";
  phase: Phase = "running";
  held = false;
  broken = false;
  t = 0;
  /** What it says in its phase, and whether it goes round. */
  caption = "";
  loops = true;
  changed: () => void = () => {};
  /** Seconds the test has run; it does not while it is held. */
  clock = 0;

  private shops = new Map<Layout, Shop>();
  private now: Box = { x: 0, y: 0, w: 10, h: 10, r: 10 };
  /** How far it still is from where it belongs, and how fast that shrinks. */
  private off: Box = { x: 0, y: 0, w: 0, h: 0, r: 0 };
  private speed: Box = { x: 0, y: 0, w: 0, h: 0, r: 0 };
  private corner: Corner = "br";
  private tucked: "left" | "right" | undefined;
  isFront = false;
  private get side() { return this.tucked ?? (this.aside && !this.isFace ? "right" : undefined); }
  private last = 0;
  private drag?: { id: number; dx: number; dy: number; from: [number, number]; moved: boolean; path: [number, number, number][] };
  private gaze = { x: 0, y: 0 };
  private pointer: [number, number] | undefined;
  private screen: HTMLElement;
  private parts: { caption: HTMLElement; words: HTMLElement; why: HTMLElement; hold: HTMLElement; front: HTMLElement; face: HTMLElement; eyes: HTMLElement };

  constructor(readonly el: HTMLElement) {
    const one = (query: string) => el.querySelector<HTMLElement>(query)!;
    this.screen = one(".screen");
    this.parts = { caption: one(".caption"), words: one(".caption b"), why: one(".caption span"), hold: one(".hold"), front: one(".front"), face: one(".face"), eyes: one(".eyes") };
    this.now = { ...this.home() };
    el.addEventListener("pointerdown", (e) => this.down(e));
    el.addEventListener("pointermove", (e) => this.move(e));
    el.addEventListener("pointerup", (e) => this.up(e));
    el.addEventListener("pointercancel", () => (this.drag = undefined));
    this.parts.hold.addEventListener("click", () => this.hold(!this.held));
    this.parts.front.addEventListener("click", () => this.toggle());
    addEventListener("pointermove", (e) => (this.pointer = [e.clientX, e.clientY]), { passive: true });
    addEventListener("keydown", (e) => e.key === "Escape" && this.isFront && this.toggle());
    // To read on is to be done with it.
    addEventListener("wheel", () => this.isFront && this.toggle(), { passive: true });
    addEventListener("touchmove", () => this.isFront && !this.drag && this.toggle(), { passive: true });
  }

  start() {
    this.now = this.target();
    this.last = performance.now();
    requestAnimationFrame(this.tick);
  }

  // Where it belongs

  private get aspect() { const [w, h] = SIZE[this.layout]; return w / h; }

  private home(): Box {
    const small = innerWidth < 760, a = this.aspect, edge = small ? 12 : 24;
    const h = a > 1 ? (small ? 168 : Math.min(330, innerWidth * 0.25)) / a : small ? 220 : 340, w = h * a;
    const x = this.side === "left" ? 26 - w : this.side === "right" ? innerWidth - 26 : this.corner.endsWith("l") ? edge : innerWidth - w - edge;
    return { x, y: this.corner.startsWith("t") ? edge + 60 : innerHeight - h - edge, w, h, r: 14 };
  }

  front(): Box {
    const a = this.aspect, w = Math.min(innerWidth * 0.86, (innerHeight - 130) * a, 1160), h = w / a;
    return { x: (innerWidth - w) / 2, y: (innerHeight - h) / 2 + 24, w, h, r: a > 1 ? 14 : w * 0.13 };
  }

  target(): Box { return this.isFront ? this.front() : this.place?.() ?? this.home(); }
  get rest() { return this.home(); }

  /** Something about where it belongs changes: it goes there from here. */
  go(change: () => void) {
    change();
    const to = this.target();
    for (const key of KEYS) this.off[key] = this.now[key] - to[key];
  }

  toggle() {
    this.go(() => {
      this.isFront = !this.isFront;
      this.tucked = undefined;
    });
    this.el.classList.toggle("is-front", this.isFront);
  }

  hold(on: boolean) {
    this.held = on;
    this.changed();
  }

  show(layout: Layout) {
    if (layout === this.layout) return;
    this.go(() => (this.layout = layout));
  }

  run(broken = false, t = 0) {
    [this.broken, this.t, this.phase, this.held, this.clock] = [broken, t, "running", false, t];
  }

  // In the person's hand

  private down(e: PointerEvent) {
    if (e.button || (e.target as Element).closest("button")) return;
    this.drag = { id: e.pointerId, dx: e.clientX - this.now.x, dy: e.clientY - this.now.y, from: [e.clientX, e.clientY], moved: false, path: [[e.timeStamp, e.clientX, e.clientY]] };
    this.el.setPointerCapture(e.pointerId);
  }

  private move(e: PointerEvent) {
    const drag = this.drag;
    if (!drag || drag.id !== e.pointerId) return;
    if (!drag.moved && Math.hypot(e.clientX - drag.from[0], e.clientY - drag.from[1]) < 5) return;
    // In its place in a section it stays; it is pulled out of a corner.
    if (this.place || this.isFront || this.isFace) return;
    if (!drag.moved) this.el.classList.add("dragged");
    drag.moved = true;
    drag.path.push([e.timeStamp, e.clientX, e.clientY]);
    if (drag.path.length > 6) drag.path.shift();
    const to = this.home();
    [this.off.x, this.off.y, this.speed.x, this.speed.y] = [e.clientX - drag.dx - to.x, e.clientY - drag.dy - to.y, 0, 0];
  }

  private up(e: PointerEvent) {
    const drag = this.drag;
    this.drag = undefined;
    this.el.classList.remove("dragged");
    if (!drag || this.isFace) return;
    if (!drag.moved) {
      if (Math.hypot(e.clientX - drag.from[0], e.clientY - drag.from[1]) > 5) return;
      if (this.side && !this.place && !this.isFront) this.go(() => ([this.tucked, this.aside] = [undefined, false]));
      else this.toggle();
      return;
    }
    const [a, b] = [drag.path[0], drag.path[drag.path.length - 1]], dt = Math.max(b[0] - a[0], 1) / 1000, late = e.timeStamp - b[0] > 80;
    const [vx, vy] = late ? [0, 0] : [(b[1] - a[1]) / dt, (b[2] - a[2]) / dt];
    // To where it would come to rest.
    const x = this.now.x + this.now.w / 2 + vx * 0.16, y = this.now.y + this.now.h / 2 + vy * 0.16;
    this.go(() => {
      this.aside = false;
      this.tucked = x < 0 ? "left" : x > innerWidth ? "right" : undefined;
      this.corner = `${y < innerHeight / 2 ? "t" : "b"}${x < innerWidth / 2 ? "l" : "r"}` as Corner;
    });
    [this.speed.x, this.speed.y] = [vx, vy];
  }

  // Each frame

  private tick = (at: number) => {
    const dt = Math.min((at - this.last) / 1000, 0.05);
    this.last = at;
    const to = this.target();
    for (let left = dt; left > 0; left -= 0.008) {
      const h = Math.min(left, 0.008);
      for (const key of KEYS) {
        if (this.drag?.moved && (key === "x" || key === "y")) continue;
        this.speed[key] += (-150 * this.off[key] - 23.5 * this.speed[key]) * h;
        this.off[key] += this.speed[key] * h;
      }
    }
    if (still.matches) for (const key of KEYS) if (!this.drag?.moved) this.off[key] = this.speed[key] = 0;
    for (const key of KEYS) this.now[key] = to[key] + this.off[key];
    this.play(dt);
    this.draw();
    requestAnimationFrame(this.tick);
  };

  private play(dt: number) {
    if (this.isFace) return;
    if (this.phase === "running" && !this.held) {
      this.t += dt;
      this.clock += dt;
      if (this.broken && this.t >= FAIL) [this.t, this.phase] = [FAIL, "failed"];
      if (!this.broken && this.t >= PASS + 0.5) this.phase = "passed";
    } else if (this.phase === "passed") {
      this.t += dt;
      if (this.t > PASS + 3 && this.loops) this.run();
    }
  }

  private draw() {
    const { x, y, w, h, r } = this.now, { el, parts } = this;
    el.style.transform = `translate3d(${x}px, ${y}px, 0)`;
    el.style.width = `${w}px`;
    el.style.height = `${h}px`;
    el.style.setProperty("--r", `${Math.max(r, 0)}px`);
    el.dataset.phase = this.isFace ? "face" : this.phase;
    el.classList.toggle("held", this.held);
    el.classList.toggle("small", w < 420);
    el.classList.toggle("docked", !!this.place);
    el.classList.toggle("aside", !!this.side && !this.place && !this.isFront);
    parts.hold.setAttribute("aria-label", this.held ? "继续" : "暂停");
    const says = !this.isFace && (this.phase === "failed" || this.phase === "asks");
    if (says) {
      parts.words.textContent = "茶铺 · 结账";
      parts.why.textContent = this.phase === "failed" ? "应为 ¥162，实际是 ¥-18" : this.caption;
    }
    parts.caption.classList.toggle("on", says);
    if (!this.isFace || this.shops.size) {
      let shop = this.shops.get(this.layout);
      if (!shop) {
        this.shops.set(this.layout, (shop = new Shop(this.layout)));
        this.screen.append(shop.el);
        void shop.el.offsetWidth;
      }
      for (const [layout, one] of this.shops) {
        one.el.classList.toggle("on", layout === this.layout);
        const [ow, oh] = one.size, k = Math.max(w / ow, h / oh);
        one.el.style.transform = `translate(${(w - ow * k) / 2}px, 0) scale(${k})`;
      }
      shop.broken = this.broken;
      shop.set(this.t);
    }
    if (this.isFace) this.look(x, y, w, h);
  }

  /** The eyes go after the pointer. */
  private look(x: number, y: number, w: number, h: number) {
    const [px, py] = this.pointer ?? [x - w, y - h * 0.4], dx = px - (x + w * 0.4), dy = py - (y + h * 0.4), far = Math.hypot(dx, dy) || 1;
    const reach = Math.min(far / (w * 1.6), 1) * w * 0.13;
    this.gaze.x += ((dx / far) * reach - this.gaze.x) * 0.12;
    this.gaze.y += ((dy / far) * reach - this.gaze.y) * 0.12;
    this.parts.eyes.style.transform = `translate(${this.gaze.x + w * 0.4}px, ${this.gaze.y + h * 0.4}px)`;
    this.parts.eyes.style.setProperty("--e", `${w}px`);
  }
}
