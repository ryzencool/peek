// Drawing on a picture, as in Peek: red with a white edge, words on red.
export type Tool = "pen" | "arrow" | "box" | "words";
export interface Mark { tool: Tool; points: [number, number][]; words?: string }

const NS = "http://www.w3.org/2000/svg";
const make = (name: string, set: Record<string, string | number>) => {
  const el = document.createElementNS(NS, name);
  for (const [key, value] of Object.entries(set)) el.setAttribute(key, String(value));
  return el;
};
/** The picture's own size: all is drawn in that. */
const [W, H] = [960, 640];

function path({ tool, points }: Mark) {
  const [a, b] = [points[0], points[points.length - 1]];
  if (tool === "box") {
    const [x, y, w, h] = [Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(a[0] - b[0]), Math.abs(a[1] - b[1])], r = Math.min(12, w / 2, h / 2);
    return `M${x + r} ${y}h${w - 2 * r}a${r} ${r} 0 0 1 ${r} ${r}v${h - 2 * r}a${r} ${r} 0 0 1 ${-r} ${r}h${2 * r - w}a${r} ${r} 0 0 1 ${-r} ${-r}v${2 * r - h}a${r} ${r} 0 0 1 ${r} ${-r}z`;
  }
  if (tool === "arrow") {
    const angle = Math.atan2(b[1] - a[1], b[0] - a[0]), side = Math.min(28, Math.hypot(b[0] - a[0], b[1] - a[1]) * 0.6);
    const end = (turn: number) => `${b[0] - side * Math.cos(angle + turn)} ${b[1] - side * Math.sin(angle + turn)}`;
    return `M${a}L${b}M${end(-0.6)}L${b}L${end(0.6)}`;
  }
  let d = `M${a}`;
  for (let i = 1; i < points.length - 1; i++) d += `Q${points[i]} ${(points[i][0] + points[i + 1][0]) / 2} ${(points[i][1] + points[i + 1][1]) / 2}`;
  return d + `L${b}`;
}

function draw(mark: Mark) {
  const g = make("g", {});
  if (mark.tool === "words") {
    const [x, y] = mark.points[0], label = make("text", { x: x + 14, y: y + 7, fill: "#fff", "font-size": 24, "font-weight": 600 });
    label.textContent = mark.words ?? "";
    const wide = [...(mark.words || " ")].reduce((w, c) => w + (/[\u2e80-\uffef]/.test(c) ? 24 : 13.5), 0) + 28;
    g.append(make("rect", { x, y: y - 22, width: wide, height: 42, rx: 11, fill: "var(--red)" }), label);
    return g;
  }
  const d = path(mark);
  for (const [stroke, width] of [["rgb(255 255 255 / .92)", 10], ["var(--red)", 6]] as const)
    g.append(make("path", { d, fill: "none", stroke, "stroke-width": width, "stroke-linecap": "round", "stroke-linejoin": "round" }));
  return g;
}

export class Ink {
  marks: Mark[] = [];
  tool: Tool = "pen";
  /** The person has begun to draw. */
  begun: () => void = () => {};
  changed: () => void = () => {};
  private field?: HTMLInputElement;

  constructor(readonly svg: SVGSVGElement) {
    svg.setAttribute("viewBox", `0 0 ${W} ${H}`);
    let now: Mark | undefined;
    const at = (e: PointerEvent): [number, number] => {
      const r = svg.getBoundingClientRect();
      return [Math.round(((e.clientX - r.left) / r.width) * W), Math.round(((e.clientY - r.top) / r.height) * H)];
    };
    svg.addEventListener("pointerdown", (e) => {
      if (e.button) return;
      e.preventDefault();
      const wrote = this.written();
      this.begun();
      if (this.tool === "words") return wrote ? undefined : this.write(at(e));
      svg.setPointerCapture(e.pointerId);
      now = { tool: this.tool, points: [at(e)] };
      this.marks.push(now);
    });
    svg.addEventListener("pointermove", (e) => {
      if (!now) return;
      if (now.tool === "pen") now.points.push(at(e));
      else now.points[1] = at(e);
      this.show();
    });
    const end = () => {
      if (!now) return;
      const xs = now.points.map((p) => p[0]), ys = now.points.map((p) => p[1]);
      if (Math.max(Math.max(...xs) - Math.min(...xs), Math.max(...ys) - Math.min(...ys)) < 8) this.marks = this.marks.filter((m) => m !== now);
      now = undefined;
      this.show();
    };
    svg.addEventListener("pointerup", end);
    svg.addEventListener("pointercancel", end);
  }

  show() {
    this.svg.replaceChildren(...this.marks.filter((m) => m.points.length > 1 || m.tool === "words").map(draw));
    this.changed();
  }

  private write(at: [number, number]) {
    const mark: Mark = { tool: "words", points: [[Math.min(at[0], W - 200), at[1]]], words: "" }, field = document.createElement("input");
    this.marks.push(mark);
    this.field = field;
    field.className = "writing";
    field.setAttribute("aria-label", "写在画面上");
    field.maxLength = 24;
    field.addEventListener("input", () => {
      mark.words = field.value;
      this.show();
    });
    field.addEventListener("keydown", (e) => e.key === "Enter" && !e.isComposing && this.written());
    field.addEventListener("blur", () => this.written());
    field.style.left = `${(mark.points[0][0] / W) * 100}%`;
    field.style.top = `${(mark.points[0][1] / H) * 100}%`;
    this.svg.after(field);
    this.show();
    field.focus({ preventScroll: true });
  }

  /** True: words were being written. */
  written() {
    const field = this.field;
    if (!field) return false;
    this.field = undefined;
    field.remove();
    this.marks = this.marks.filter((m) => m.tool !== "words" || m.words?.trim());
    this.show();
    return true;
  }

  undo() {
    this.written();
    this.marks.pop();
    this.show();
  }

  clear() {
    this.written();
    this.marks = [];
    this.show();
  }
}
