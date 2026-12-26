import { expect, open, test } from "nsh/test";

test("counts down", async () => {
  const app = await open("./App.tsx", { width: 900, height: 600 });
  for (let i = 0; i < 40; i++) {
    await app.press("text:−1");
    await new Promise((done) => setTimeout(done, 250));
  }
  expect(app.shows("-40")).toBe(true);
});
