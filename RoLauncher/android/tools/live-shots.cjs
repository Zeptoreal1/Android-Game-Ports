// Phone-size screenshots of the built UI running on the real Android Python
// backend against live Roblox endpoints. Start two backends first:
//   python live-backend-server.py 8765                 (no account: login screen)
//   GUEST_PREVIEW=1 python live-backend-server.py 8766  (labelled guest stand-in for the
//      four signed-in-user calls so the UI gets past login; everything else is live)
// then: node live-shots.cjs <out dir>
const { chromium, devices } = require("playwright");
const path = require("path");
const dist = "file://" + path.resolve(__dirname, "../../dist-frontend/index.html");
const bridge = require("fs").readFileSync(path.join(__dirname, "live-backend-bridge.js"), "utf8");
const outDir = process.argv[2] || "live-shots"; require("fs").mkdirSync(outDir, { recursive: true });
const out = (n) => path.join(outDir, n + ".png");
(async () => {
  const b = await chromium.launch({ proxy: { server: process.env.HTTPS_PROXY, bypass: "127.0.0.1,localhost" } });
  async function ctx(port) {
    const c = await b.newContext({ ...devices["Pixel 7"], ignoreHTTPSErrors: true });
    await c.addInitScript(`window.__BRIDGE_PORT=${port};` + bridge);
    const p = await c.newPage();
    p.on("pageerror", (e) => console.log("pageerror", e.message));
    return [c, p];
  }
  // 1. No account: real login screen
  let [c, p] = await ctx(8765);
  await p.goto(dist); await p.waitForTimeout(6000);
  await p.screenshot({ path: out("01-login") }); await c.close();

  // 2. Guest preview: search, game page, servers, ID + link handling
  [c, p] = await ctx(8766);
  await p.goto(dist); await p.waitForTimeout(12000);
  await p.screenshot({ path: out("02-home-guest") });
  const search = async (q) => {
    await p.locator("button:has(svg)").filter({ hasNot: p.locator("img") }).nth(0).click().catch(() => {});
    await p.waitForTimeout(800);
    const input = p.locator("input[placeholder^='Search games']");
    await input.fill(q); await p.waitForTimeout(1500);
    await input.press("Enter");
  };
  await search("tower defense"); await p.waitForTimeout(15000);
  await p.screenshot({ path: out("03-search") });
  await p.evaluate(() => document.getElementById("content-wrapper").scrollTo({ top: 520 })); await p.waitForTimeout(3000);
  await p.screenshot({ path: out("04-search-games") });
  await search("920587237"); await p.waitForTimeout(15000);
  await p.screenshot({ path: out("05-place-id-game") });
  for (let i = 0; i < 25; i++) { if (await p.getByText(/Looking for servers/).count() === 0) break; await p.waitForTimeout(1000); }
  await p.evaluate(() => document.getElementById("content-wrapper").scrollTo({ top: 1250 })); await p.waitForTimeout(4000);
  await p.screenshot({ path: out("06-live-servers") });
  // join the first live public server
  const srv = p.locator("button:has-text('ms')").first();
  if (await srv.count()) { await srv.click(); await p.waitForTimeout(150); await p.screenshot({ path: out("07-join-server") }); }
  await p.waitForTimeout(3000);
  await search("https://www.roblox.com/games/920587237/Adopt-Me?privateServerLinkCode=EXAMPLE"); await p.waitForTimeout(700);
  await p.screenshot({ path: out("08-private-link") });
  await c.close(); await b.close();
})();
