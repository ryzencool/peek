import { expect, open, test } from "nsh/test";

test("counts", async () => {
  const app = await open("./App.tsx");
  for (let i = 0; i < 24; i++) {
    await app.press("text:+1");
    await new Promise((done) => setTimeout(done, 250));
  }
  expect(app.shows("24")).toBe(true);
});
