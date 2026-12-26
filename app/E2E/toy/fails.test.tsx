import { expect, open, test } from "nsh/test";

test("fails", async () => {
  const app = await open("./App.tsx");
  await app.press("text:+1");
  await new Promise((done) => setTimeout(done, 1500));
  expect(app.shows("2")).toBe(true);
});
