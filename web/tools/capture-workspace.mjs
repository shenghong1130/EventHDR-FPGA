import { chromium } from "@playwright/test";
import fs from "node:fs/promises";
import { fileURLToPath } from "node:url";
const phase = process.argv[2] || "after";
const dir = new URL(`../docs/screenshots/${phase}/`, import.meta.url);
await fs.mkdir(dir, { recursive: true });
const browser = await chromium.launch({ channel: "msedge", headless: true });
const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
for (const [name, route] of [
  ["overview", "/"],
  ["data-flow", "/flow"],
  ["system", "/system"],
  ["ip", "/ip"],
  ["math", "/algorithms?lab=q12"],
]) {
  await page.goto("http://127.0.0.1:5175" + route, {
    waitUntil: "domcontentloaded",
    timeout: 60000,
  });
  await page.locator("main h1").first().waitFor();
  await page.waitForTimeout(1000);
  await page.screenshot({
    path: fileURLToPath(new URL(name + ".png", dir)),
    fullPage: true,
  });
  if (phase === "after" && name === "system") {
    await page.getByLabel("切换架构专注模式").click();
    await page.getByLabel("适应视图", { exact: true }).click();
    await page.waitForTimeout(400);
    await page.screenshot({
      path: fileURLToPath(new URL("system-focused.png", dir)),
    });
    await page.getByLabel("重置布局", { exact: true }).click();
  }
}
if (phase === "after") {
  await page.goto("http://127.0.0.1:5175/rtl?module=absmax_quant", {
    waitUntil: "domcontentloaded",
  });
  await page.getByLabel("工作区模式").selectOption("source");
  await page.waitForTimeout(700);
  await page.screenshot({
    path: fileURLToPath(new URL("source-workspace.png", dir)),
  });
  await page.getByLabel("重置布局", { exact: true }).click();
  await page.goto("http://127.0.0.1:5175/ip?module=absmax_quant", {
    waitUntil: "domcontentloaded",
  });
  await page.waitForTimeout(700);
  await page.screenshot({
    path: fileURLToPath(new URL("absmax-principle.png", dir)),
  });
  await page.goto("http://127.0.0.1:5175/", { waitUntil: "domcontentloaded" });
  await page.waitForTimeout(500);
  for (const [label, dx] of [
    ["调整导航宽度", 55],
    ["调整详情宽度", -150],
  ]) {
    const r = await page.getByRole("separator", { name: label }).boundingBox();
    await page.mouse.move(r.x + r.width / 2, r.y + r.height / 2);
    await page.mouse.down();
    await page.mouse.move(r.x + r.width / 2 + dx, r.y + r.height / 2, {
      steps: 10,
    });
    await page.mouse.up();
  }
  await page.screenshot({
    path: fileURLToPath(new URL("workspace-resized.png", dir)),
  });
  await page.getByLabel("重置布局", { exact: true }).click();
  await page.goto("http://127.0.0.1:5175/algorithms?lab=q12", {
    waitUntil: "domcontentloaded",
  });
  await page.getByLabel("切换主题", { exact: true }).click();
  await page.screenshot({ path: fileURLToPath(new URL("math-dark.png", dir)) });
  await page.goto("http://127.0.0.1:5175/rtl?module=absmax_quant", {
    waitUntil: "domcontentloaded",
  });
  await page
    .locator(".details .tabs")
    .getByRole("button", { name: "源码", exact: true })
    .click();
  await page
    .getByRole("button", { name: "打开源码与复制", exact: true })
    .click();
  await page.getByRole("dialog", { name: "只读源码浏览器" }).waitFor();
  await page.screenshot({ path: fileURLToPath(new URL("code-dark.png", dir)) });
  for(const [width,height] of [[1920,1080],[1600,900],[1366,768],[820,700]]) {
    await page.setViewportSize({width,height});
    await page.goto('http://127.0.0.1:5175/system',{waitUntil:'domcontentloaded'});
    await page.locator('main h1').first().waitFor();await page.waitForTimeout(500);
    await page.screenshot({path:fileURLToPath(new URL(`system-dark-${width}.png`,dir))});
  }
}
await browser.close();
console.log(`Saved ${phase} screenshots`);
