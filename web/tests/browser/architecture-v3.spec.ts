import {test,expect} from '@playwright/test';
import fs from 'node:fs';
const upper='[data-graph-level="1"]',lower='[data-graph-level="2"]';
test('主要页面上下两层保留所有主要对象，选择定位且不跳页',async({page})=>{
 for(const route of ['/','/flow','/system','/ip','/memory','/algorithms?lab=q12']){
  await page.goto(route);const viewer=page.locator('.hierarchy-viewer').first();await expect(viewer).toBeVisible();
  const a=await viewer.locator(upper+' .react-flow__node').evaluateAll(ns=>ns.map(n=>n.getAttribute('data-id'))),b=await viewer.locator(lower+' .react-flow__node').evaluateAll(ns=>ns.map(n=>n.getAttribute('data-id')));
  expect(a.length).toBeGreaterThan(2);for(const id of a)expect(b).toContain(id);
 }
 await page.goto('/');await page.locator(upper+' [data-id="dvs"]').click();await expect(page).toHaveURL(/5175\/$/);await expect(page.locator(lower+' [data-id="dvs"] .hardware-node')).toHaveClass(/selected/);await expect(page.locator('.details')).toContainText('Event2D');
});
test('焦点滚轮、缩放上限反向恢复、独立视口及全屏恢复',async({page})=>{
 await page.goto('/');const top=page.locator(upper).first(),bottom=page.locator(lower).first();await page.waitForTimeout(450);
 const other=await bottom.locator('.react-flow__viewport').getAttribute('style');
 const pane=top.locator('.react-flow__pane');await pane.click({position:{x:10,y:10}});await pane.hover({position:{x:12,y:12}});
 const z=top.getByLabel('缩放比例');const before=Number(await z.inputValue());await page.mouse.wheel(0,-300);await expect.poll(async()=>Number(await z.inputValue())).toBeGreaterThan(before);
 await z.selectOption('200');await expect(z).toHaveValue('200');await pane.hover({position:{x:12,y:12}});await page.mouse.wheel(0,-800);await page.waitForTimeout(180);await page.mouse.wheel(0,400);await expect.poll(async()=>Number(await z.inputValue())).toBeLessThan(200);
 await expect(bottom.locator('.react-flow__viewport')).toHaveAttribute('style',other!);
 await z.selectOption('125');await page.waitForTimeout(120);const saved=await top.locator('.react-flow__viewport').getAttribute('style');await top.getByLabel('全屏框图').click();await expect.poll(()=>page.evaluate(()=>!!document.fullscreenElement)).toBe(true);await z.selectOption('50');await top.getByLabel('全屏框图').click();await expect.poll(()=>page.evaluate(()=>!!document.fullscreenElement)).toBe(false);await expect(top.locator('.react-flow__viewport')).toHaveAttribute('style',saved!);await expect(bottom.locator('.react-flow__viewport')).toHaveAttribute('style',other!);
 await page.locator('main h1').hover();const old=await page.locator('main').evaluate(n=>n.scrollTop);await page.mouse.wheel(0,350);await expect.poll(()=>page.locator('main').evaluate(n=>n.scrollTop)).toBeGreaterThan(old);
});
test('关联图悬浮、进入保持、固定、键盘和 Esc',async({page})=>{
 fs.mkdirSync('docs/screenshots/tracing/regression/v3-compat',{recursive:true});
 for(const [id,node] of [['dvs','q12_weight'],['aps','resize']]){
  await page.goto('/flow');const item=page.locator(upper+' [data-id="'+id+'"] .hardware-node');await item.hover();const dialog=page.getByRole('dialog',{name:'模块关联预览'});await expect(dialog).toBeVisible();await expect(dialog.locator('[data-preview-node="'+node+'"]')).toBeAttached();
  await dialog.hover();await page.waitForTimeout(450);await expect(dialog).toBeVisible();const r=(await dialog.boundingBox())!,v=page.viewportSize()!;expect(r.x).toBeGreaterThanOrEqual(0);expect(r.x+r.width).toBeLessThanOrEqual(v.width);expect(r.y+r.height).toBeLessThanOrEqual(v.height);
  await dialog.getByLabel('固定预览',{exact:true}).click();await page.locator('h1').first().hover();await expect(dialog).toBeVisible();await page.screenshot({path:'docs/screenshots/tracing/regression/v3-compat/preview-'+id+'.png'});await page.keyboard.press('Escape');await expect(dialog).toHaveCount(0);
 }
 await page.goto('/');await page.locator(upper+' [data-id="eventpath"] .hardware-node').focus();await page.keyboard.press('p');await expect(page.getByRole('dialog',{name:'模块关联预览'})).toHaveClass(/is-pinned/);await page.keyboard.press('Escape');
});
for(const [width,height] of [[1920,1080],[1600,900],[1366,768]])test('窗口 '+width+'×'+height+' 双主题与外框完整',async({page})=>{
 await page.setViewportSize({width,height});await page.goto('/');await expect(page.locator('.sidebar-footer')).toHaveCount(0);
 for(const theme of ['light','dark']){
  if(await page.locator('html').getAttribute('data-theme')!==theme)await page.getByRole('button',{name:'切换主题',exact:true}).click();
  const audit=await page.locator('.hardware-node').evaluateAll(nodes=>nodes.map(n=>{const c=getComputedStyle(n);return {clip:c.clipPath,borders:[c.borderTopWidth,c.borderRightWidth,c.borderBottomWidth,c.borderLeftWidth]};}));for(const n of audit){expect(n.clip).toBe('none');expect(new Set(n.borders).size).toBe(1);expect(parseFloat(n.borders[0])).toBeGreaterThan(0);}
  expect(await page.evaluate(()=>document.documentElement.scrollWidth-document.documentElement.clientWidth)).toBeLessThanOrEqual(1);await page.screenshot({path:'docs/screenshots/tracing/regression/v3-compat/overview-'+width+'-'+theme+'.png'});
 }
});
