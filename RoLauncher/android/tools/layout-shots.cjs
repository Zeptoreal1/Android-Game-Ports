// Renders the built frontend with demo-api.js at a desktop and a phone size.
// usage: node layout-shots.cjs <dist-frontend dir> <out dir> [prefix]
const { chromium, devices } = require("playwright");
const path = require("path");
const [dist, out, prefix = ""] = process.argv.slice(2);
const url = "file://" + path.resolve(dist, "index.html");
const demo = path.join(__dirname, "..", "app", "src", "debug", "assets", "demo-api.js");
(async () => {
  const browser = await chromium.launch();
  const shots = [
    { name: "desktop", ctx: { viewport: { width: 1919, height: 1003 }, deviceScaleFactor: 1 } },
    { name: "phone", ctx: { ...devices["Pixel 7"] } },
  ];
  for (const s of shots) {
    const ctx = await browser.newContext(s.ctx);
    await ctx.addInitScript({ path: demo });
    const page = await ctx.newPage();
    page.on("pageerror", (e) => console.error(s.name, "pageerror", e.message));
    await page.goto(url);
    await page.waitForTimeout(2500);
    await page.screenshot({ path: path.join(out, `${prefix}${s.name}-home.png`) });
    for (const tab of ["Friends"]) {
      const btn = page.getByRole("button", { name: tab, exact: true });
      if (await btn.count()) { await btn.first().click(); await page.waitForTimeout(1200);
        await page.screenshot({ path: path.join(out, `${prefix}${s.name}-${tab.toLowerCase()}.png`) }); }
    }
    // open a game page
    const home = page.getByRole("button", { name: "Home", exact: true });
    if (await home.count()) { await home.first().click(); await page.waitForTimeout(1200); }
    const card = page.locator("img[alt='Night Shift']").first();
    if (await card.count()) { await card.click({ force: true }); await page.waitForTimeout(1800);
      await page.screenshot({ path: path.join(out, `${prefix}${s.name}-game.png`) }); }
    await ctx.close();
  }
  await browser.close();
})();
