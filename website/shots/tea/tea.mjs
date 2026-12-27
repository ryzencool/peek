// The tea shop, as a test sees it: the page plays its part by the clock, and
// this keeps time with it.
import { spawn } from "node:child_process";
import { createReadStream, existsSync, mkdtempSync, rmSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { extname, join } from "node:path";

const { TEA_BROWSER: browser, TEA_PAGE: page, TEA_BROKEN: broken } = process.env;
const kinds = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".woff2": "font/woff2" };
const wait = (ms) => new Promise((done) => setTimeout(done, ms));

export async function open(on, { night = false, until = 9.4 } = {}) {
  const server = createServer((q, a) => {
    const file = join(page, q.url.split("?")[0].replace(/\/$/, "/index.html"));
    if (!existsSync(file)) return a.writeHead(404).end();
    a.setHeader("content-type", kinds[extname(file)] ?? "application/octet-stream");
    createReadStream(file).pipe(a);
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  const [w, h] = { desk: [960, 640], web: [960, 640], phone: [390, 844], droid: [412, 892] }[on], profile = mkdtempSync(join(tmpdir(), "tea-"));
  const url = `http://127.0.0.1:${server.address().port}/?on=${on}&until=${broken ? 7.7 : until}${night ? "&night" : ""}${broken ? "&broken" : ""}`;
  const child = spawn(browser, ["--headless", "--no-first-run", `--window-size=${w},${h}`, "--force-device-scale-factor=2", "--hide-scrollbars", `--user-data-dir=${profile}`, "--remote-debugging-pipe", url], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
  const close = (code) => {
    child.once("exit", () => {
      rmSync(profile, { recursive: true, force: true });
      process.exit(code);
    });
    child.kill("SIGKILL");
  };
  process.on("SIGTERM", () => close(143));
  process.on("uncaughtException", (e) => {
    const line = e.stack.split("\n").find((l) => l.includes(".test.mjs"))?.match(/([^/]+\.test\.mjs:\d+)/)?.[1];
    console.log(`✗ 结账\n  ${e.message}\n    at ${line}`);
    close(1);
  });
  return {
    until: () => wait((broken ? 8.6 : until + 1.2) * 1000),
    expect: (what) => { if (broken) throw new Error(`expected "¥-18" to be "${what}"`); },
    close: () => close(0),
  };
}
