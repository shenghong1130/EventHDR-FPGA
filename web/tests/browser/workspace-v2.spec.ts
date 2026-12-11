import { test, expect } from "@playwright/test";
import fs from "node:fs";

async function drag(
  page: import("@playwright/test").Page,
  label: string,
  dx: number,
) {
  const handle = page.getByRole("separator", { name: label });
  const r = (await handle.boundingBox())!;
  await page.mouse.move(r.x + r.width / 2, r.y + r.height / 2);
  await page.mouse.down();
  await page.mouse.move(r.x + r.width / 2 + dx, r.y + r.height / 2, {
    steps: 12,
  });
  await page.mouse.up();
}
test("左右分隔线真实拖动、键盘调整、刷新持久化且不重置画布缩放", async ({
  page,
}) => {
  await page.goto("/");
  await expect(page.locator(".hardware-container").first()).toBeVisible();
  await page.waitForTimeout(500);
  const nav = page.locator(".navigation-pane"),
    details = page.locator(".inspector-pane");
  const original = (await nav.boundingBox())!.width;
  const transform = await page
    .locator(".react-flow__viewport").first()
    .getAttribute("style");
  await drag(page, "调整导航宽度", 65);
  await expect
    .poll(async () => (await nav.boundingBox())!.width)
    .toBeGreaterThan(original + 50);
  await expect(page.locator(".react-flow__viewport").first()).toHaveAttribute(
    "style",
    transform!,
  );
  const right = (await details.boundingBox())!.width;
  await drag(page, "调整详情宽度", -100);
  await expect
    .poll(async () => (await details.boundingBox())!.width)
    .toBeGreaterThan(right + 85);
  const leftSaved = (await nav.boundingBox())!.width,
    rightSaved = (await details.boundingBox())!.width;
  await page.reload();
  await expect(nav).toBeVisible();
  expect((await nav.boundingBox())!.width).toBeCloseTo(leftSaved, 0);
  expect((await details.boundingBox())!.width).toBeCloseTo(rightSaved, 0);
  await page.getByRole("separator", { name: "调整导航宽度" }).focus();
  await page.keyboard.press("ArrowLeft");
  await expect
    .poll(async () => (await nav.boundingBox())!.width)
    .toBeCloseTo(leftSaved - 10, 0);
});
test("纯文字导航隐藏恢复、独立折叠、专注恢复、源码阅读和重置", async ({ page }) => {
  await page.goto("/");
  await page.getByLabel("切换导航面板", { exact: true }).click();
  await expect(page.locator(".navigation-pane")).toBeHidden();
  await page.getByLabel("切换导航面板", { exact: true }).click();
  await expect(
    page.getByRole("link", { name: "项目总览", exact: true }),
  ).toHaveAttribute("title", "项目总览");
  expect((await page.locator(".navigation-pane").boundingBox())!.width).toBe(
    240,
  );
  await page.getByLabel("切换详情面板", { exact: true }).click();
  await expect(page.locator(".inspector-pane")).toHaveCount(0);
  await page.getByLabel("切换详情面板", { exact: true }).click();
  await expect(page.locator(".inspector-pane")).toBeVisible();
  await page.getByLabel("切换架构专注模式").click();
  await expect(page.locator(".inspector-pane")).toHaveCount(0);
  await expect(page.locator(".navigation-pane")).toBeHidden();
  expect((await page.locator(".content-pane").boundingBox())!.width).toBe(1600);
  await page.getByLabel("切换架构专注模式").click();
  await expect(page.locator(".navigation-pane")).toBeVisible();
  await page.getByLabel("工作区模式").selectOption("source");
  await expect(page.locator(".navigation-pane")).toBeHidden();
  expect(
    (await page.locator(".inspector-pane").boundingBox())!.width,
  ).toBeGreaterThan(500);
  await page.getByLabel("重置布局", { exact: true }).click();
  expect((await page.locator(".navigation-pane").boundingBox())!.width).toBe(
    240,
  );
  await page.goto("/algorithms?lab=q12");
  await page
    .getByRole("spinbutton", { name: "dt / µs", exact: true })
    .fill("1234");
  await page.getByLabel("最大化详情", { exact: true }).click();
  await page.getByLabel("最大化详情", { exact: true }).click();
  await expect(
    page.getByRole("spinbutton", { name: "dt / µs", exact: true }),
  ).toHaveValue("1234");
});
test("节点、边、页面切换和锁定的 Inspector 语义正确", async ({ page }) => {
  test.setTimeout(120000);
  await page.goto("/flow");
  await page.locator('.react-flow__node[data-id="stage1"]').click();
  await expect(page.locator(".inspector-title h3")).toHaveText("evt_reader");
  await page
    .getByRole("link", { name: "PS / PL 系统架构", exact: true })
    .click();
  await expect(page.locator(".empty-inspector")).toBeVisible();
  await page.goto("/flow");
  await page.locator('.react-flow__node[data-id="stage1"]').click();
  await page.getByLabel("锁定详情", { exact: true }).click();
  await page
    .getByRole("link", { name: "PS / PL 系统架构", exact: true })
    .click();
  await expect(page.locator(".inspector-title h3")).toHaveText("evt_reader");
  await page.getByLabel("解锁详情", { exact: true }).click();
  await page.goto("/");
  await page.locator('[data-graph-level="1"] .react-flow__node[data-id="aps"]').first().click();
  await expect(page.locator(".details h3")).toContainText("APS");
  await expect(page.locator(".details .port-row")).toHaveCount(0);
  await page
    .getByRole("button", { name: "查看连线：BGR888 · 24.8832 MB", exact: true }).first()
    .click();
  await expect(page.locator(".details")).toContainText("接口 / 数据格式");
  await page.goto("/flow");
  await page.locator('.react-flow__node[data-id="stage1"]').click();
  await page.getByLabel("最大化详情", { exact: true }).click();
  await expect(page.locator(".workspace-body")).toHaveClass(
    /inspector-maximized/,
  );
  await page.getByLabel("最大化详情", { exact: true }).click();
  await page.getByRole("link", { name: "独立详情页面", exact: true }).click();
  await expect(page.locator("main .details-standalone")).toContainText(
    "evt_reader",
  );
});
test("嵌套归属、外部 DDR 和两遍 Scratch 关系", async ({ page }) => {
  await page.goto("/system");
  await expect(
    page.locator('[data-graph-level="2"] .react-flow__node[data-id="plddr"]').first(),
  ).toBeAttached();
  expect(await page.locator('[data-graph-level="2"] .hardware-container').count()).toBe(5);
  const ownership = await page
    .locator('[data-graph-level="2"] .react-flow__node')
    .evaluateAll((nodes) => {
      const rect = (id: string) =>
        nodes
          .find((n) => n.getAttribute("data-id") === id)!
          .getBoundingClientRect();
      const a = rect("soc"),
        p = rect("ps-region"),
        pl = rect("pl-region"),
        ddr = rect("ddr"),
        pd = rect("plddr");
      return {
        ps:
          p.left > a.left &&
          p.right < a.right &&
          p.top > a.top &&
          p.bottom < a.bottom,
        pl:
          pl.left > a.left &&
          pl.right < a.right &&
          pl.top > a.top &&
          pl.bottom < a.bottom,
        ddr: ddr.right < a.left,
        plddr: pd.left > a.right,
      };
    });
  expect(ownership).toEqual({ ps: true, pl: true, ddr: true, plddr: true });
  await page
    .getByRole("button", { name: "单 DDR · SCRATCH_NATIVE=0", exact: true })
    .click();
  await expect(page.locator('.react-flow__node[data-id="plddr"]')).toHaveCount(
    0,
  );
  await expect(
    page.locator('.react-flow__node[data-id="ui_async_bridge"]'),
  ).toHaveCount(0);
  await expect(page.locator('[data-id="ddr"]').first()).toContainText("Scratch A");
  await page.goto("/flow");
  await expect(
    page.locator('.react-flow__edge[aria-label="Edge from stage4 to stage6"]'),
  ).toBeAttached();
  await expect(
    page.locator('.react-flow__edge[aria-label="Edge from stage4 to stage3"]'),
  ).toBeAttached();
  await expect(
    page.locator('[data-id="stage4"] .visual-memory'),
  ).toBeAttached();
  await page.getByLabel("数据流方向").selectOption("vertical");
  await expect(
    page.locator('.react-flow__node[data-id="stage0"]'),
  ).toBeAttached();
});
test("十个模块都有专属原理图和真实结构切换；数学没有解析错误", async ({
  page,
}) => {
  // This case visits sixteen pages; keep each assertion's normal timeout while
  // allowing the complete sweep to finish alongside another browser worker.
  test.setTimeout(120000);
  for (const id of [
    "evt_reader",
    "q12_weight",
    "accum_engine",
    "absmax_quant",
    "quant_core",
    "ldr_path",
    "axi_master_mux_multi",
    "scratch_channel",
    "ui_async_bridge",
    "mig_ui_master",
  ]) {
    await page.goto("/ip?module=" + id);
    await expect(
      page.getByRole("button", { name: "教学原理图", exact: true }),
    ).toHaveClass(/active/);
    await expect(page.locator(".hierarchy-viewer").first()).toContainText(
      "完整精简架构",
    );
    expect(
      await page
        .locator(".diagram-shell")
        .first()
        .locator(".react-flow__node")
        .count(),
    ).toBeGreaterThanOrEqual(3);
    await page
      .getByRole("button", { name: "真实 RTL 子实例 / 源码状态", exact: true })
      .click();
    await expect(page.locator(".diagram-shell").first()).not.toContainText(
      "非展开网表",
    );
  }
  for (const route of [
    "/",
    "/flow",
    "/algorithms?lab=q12",
    "/algorithms?lab=quant",
    "/memory",
    "/performance",
  ]) {
    await page.goto(route);
    await expect(page.locator(".katex").first()).toBeAttached();
    await expect(page.locator(".katex-error")).toHaveCount(0);
  }
});
async function geometry(page: import("@playwright/test").Page) {
  return page
    .locator(".diagram-shell")
    .first()
    .evaluate((shell) => {
      const nodes = Array.from(
        shell.querySelectorAll<HTMLElement>(".react-flow__node"),
      ).map((n) => ({
        id: n.dataset.id!,
        parent:
          n.querySelector<HTMLElement>(".hardware-node")?.dataset.parent || "",
        rect: n.getBoundingClientRect(),
        group: !!n.querySelector(".hardware-container"),
      }));
      const ancestors = (id: string): string[] => {
        const p = nodes.find((n) => n.id === id)?.parent;
        return p ? [p, ...ancestors(p)] : [];
      };
      const overlaps: string[] = [],
        crossings: string[] = [];
      nodes.forEach((a, i) =>
        nodes.slice(i + 1).forEach((b) => {
          if (ancestors(a.id).includes(b.id) || ancestors(b.id).includes(a.id))
            return;
          if (
            a.rect.left < b.rect.right - 2 &&
            a.rect.right > b.rect.left + 2 &&
            a.rect.top < b.rect.bottom - 2 &&
            a.rect.bottom > b.rect.top + 2
          )
            overlaps.push(a.id + " / " + b.id);
        }),
      );
      for (const edge of shell.querySelectorAll(".react-flow__edge")) {
        const endpoints = edge
            .getAttribute("aria-label")
            ?.match(/Edge from (.+) to (.+)/),
          path = edge.querySelector<SVGPathElement>(".react-flow__edge-path");
        if (!path || !endpoints) continue;
        const matrix = path.getScreenCTM();
        if (!matrix) continue;
        const length = path.getTotalLength();
        for (let d = 0; d < length; d += Math.max(2, length / 200)) {
          const p = path.getPointAtLength(d),
            v = new DOMPoint(p.x, p.y).matrixTransform(matrix);
          for (const n of nodes) {
            if (n.group || endpoints.includes(n.id)) continue;
            if (
              v.x > n.rect.left + 4 &&
              v.x < n.rect.right - 4 &&
              v.y > n.rect.top + 4 &&
              v.y < n.rect.bottom - 4
            )
              crossings.push(
                endpoints[1] + " → " + endpoints[2] + " crosses " + n.id,
              );
          }
        }
      }
      return {
        overlaps: [...new Set(overlaps)],
        crossings: [...new Set(crossings)],
      };
    });
}
test("四个核心架构图、六种数据流模式和纵向布局无无关节点交叠或穿线", async ({
  page,
}) => {
  test.setTimeout(120000);
  for (const route of ["/", "/flow", "/system", "/ip"]) {
    await page.goto(route);
    await expect(page.locator(".hardware-node").first()).toBeAttached();
    expect(await geometry(page), route).toEqual({
      overlaps: [],
      crossings: [],
    });
  }
  await page.goto("/flow");
  for (const view of ["all", "dvs", "aps", "formats", "rtl", "ddr"]) {
    await page.getByLabel("数据流查看模式").selectOption(view);
    await page.waitForTimeout(200);
    expect(await geometry(page), view).toEqual({ overlaps: [], crossings: [] });
  }
  await page.getByLabel("数据流查看模式").selectOption("all");
  await page.getByLabel("数据流方向").selectOption("vertical");
  await page.waitForTimeout(200);
  expect(await geometry(page)).toEqual({ overlaps: [], crossings: [] });
  await page.getByLabel("数据流查看模式").selectOption("ddr");
  await expect(page.locator('[data-id="dvs-mm2s"]')).toBeAttached();
  await page.waitForTimeout(250);
  expect(await geometry(page)).toEqual({ overlaps: [], crossings: [] });
});
test("模块原理图无交叠或穿线", async ({ page }) => {
  test.setTimeout(120000);
  for (const id of [
    "evt_reader",
    "q12_weight",
    "accum_engine",
    "absmax_quant",
    "quant_core",
    "ldr_path",
    "axi_master_mux_multi",
    "scratch_channel",
    "ui_async_bridge",
    "mig_ui_master",
  ]) {
    await page.goto("/ip?module=" + id);
    await expect(page.locator(".hardware-node").first()).toBeAttached();
    expect(await geometry(page), id).toEqual({ overlaps: [], crossings: [] });
  }
});
test("小窗口主动打开详情、关闭后恢复正文", async ({ page }) => {
  await page.setViewportSize({ width: 820, height: 700 });
  await page.goto("/algorithms?lab=q12");
  await expect(page.locator("main h1")).toBeVisible();
  await page.getByLabel("切换详情面板", { exact: true }).click();
  await expect(page.locator(".workspace-body")).toHaveClass(
    /inspector-maximized/,
  );
  await expect(page.locator(".details")).toContainText("q12_weight");
  await page.getByLabel("关闭详情", { exact: true }).click();
  await expect(page.locator("main h1")).toBeVisible();
});
for (const [width, height] of [
  [1920, 1080],
  [1600, 900],
  [1366, 768],
  [820, 700],
]) {
  test(`窗口 ${width}×${height} 与双主题无页面溢出`, async ({ page }) => {
    await page.setViewportSize({ width, height });
    const errors: string[] = [];
    page.on("pageerror", (e) => errors.push(e.message));
    for (const route of [
      "/",
      "/flow",
      "/system",
      "/ip",
      "/rtl",
      "/algorithms",
      "/data",
      "/memory",
      "/verification",
      "/performance",
      "/project",
    ]) {
      await page.goto(route);
      await expect(page.locator("main h1").first()).toBeVisible();
      expect(
        await page.evaluate(
          () => document.documentElement.scrollWidth <= innerWidth + 1,
        ),
        route,
      ).toBe(true);
      const overflow = await page
        .locator(".main-content")
        .evaluate((el) => el.scrollWidth > el.clientWidth + 3);
      expect(overflow, route).toBe(false);
    }
    await page.getByLabel("切换主题", { exact: true }).click();
    await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
    await page.goto("/system");
    await expect(page.locator(".hardware-container").first()).toBeAttached();
    fs.mkdirSync("docs/screenshots/tracing/regression/workspace-compat", { recursive: true });
    await page.screenshot({
      path: `docs/screenshots/tracing/regression/workspace-compat/system-dark-${width}.png`,
    });
    expect(errors).toEqual([]);
  });
}
