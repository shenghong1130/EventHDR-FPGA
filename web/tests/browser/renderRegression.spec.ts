import {test,expect,chromium} from '@playwright/test';
import type {Locator,Page} from '@playwright/test';
import fs from 'node:fs';
import path from 'node:path';
import {auditEdges} from './edgeGeometry';
import {hierarchy,projectHierarchy} from '../../src/data/hierarchicalGraphs';
const folder='docs/screenshots/tracing/regression';
fs.mkdirSync(folder,{recursive:true});
async function complete(root:Locator){
 await expect.poll(async()=>{const r=await root.evaluate(auditEdges);return r.expected&&r.paths===r.expected?r.issues:['Missing graph paths'];}).toEqual([]);
 await expect.poll(async()=>{const a=JSON.parse((await root.getAttribute('data-routing-audit'))!);return a.precise===a.boundLinks;}).toBe(true);
 return root.evaluate(auditEdges);
}
async function systemComplete(page:Page,native:boolean){
 await expect(page.locator('.hierarchy-viewer[data-hierarchy="system-'+native+'"]')).toBeAttached();
 const results=[];
 for(const level of [1,2] as const){
  const root=page.locator('[data-graph-level="'+level+'"] .engineering-diagram'),model=projectHierarchy(hierarchy('system',native),level,false);
  const manifest=JSON.parse((await root.getAttribute('data-expected-edges'))!);
  expect(manifest.map((e:{source:string;target:string;sourceHandle:string;targetHandle:string})=>[e.source,e.target,e.sourceHandle,e.targetHandle])).toEqual(model.links.map(e=>[e.source,e.target,e.sourceHandle,e.targetHandle]));
  const result=await complete(root);expect(result.expected).toBe(model.links.length);results.push({...result,level});
 }
 return results;
}
test('PS/PL 每条预期连线在单双 DDR、全部筛选、刷新及返回页面后完整',async({page})=>{
 test.setTimeout(180000);const results=[];
 await page.goto('/system');await page.locator('.hardware-node').first().waitFor();
 for(const native of [true,false]){
  await page.getByRole('button',{name:native?'双 DDR · SCRATCH_NATIVE=1':'单 DDR · SCRATCH_NATIVE=0',exact:true}).click();
  for(const mode of ['all','control','dvs','aps','scratch','axi','clock']){
   await page.getByLabel('系统通路筛选').selectOption(mode);results.push({native,mode,graphs:await systemComplete(page,native)});
  }
 }
 await page.reload();await systemComplete(page,true);
 await page.getByRole('link',{name:'项目总览',exact:true}).click();await page.getByRole('link',{name:'PS / PL 系统架构',exact:true}).click();await systemComplete(page,true);
 for(const name of ['调整导航宽度','调整详情宽度']){
  const separator=page.getByRole('separator',{name}),r=(await separator.boundingBox())!;await page.mouse.move(r.x+2,r.y+100);await page.mouse.down();await page.mouse.move(r.x+(name==='调整导航宽度'?35:-50),r.y+100,{steps:6});await page.mouse.up();await systemComplete(page,true);
 }
 for(const level of [1,2]){
  const graph=page.locator('[data-graph-level="'+level+'"]'),root=graph.locator('.engineering-diagram');await graph.getByLabel('全屏框图').click();
  await graph.getByLabel('适应视图').click();await complete(root);await page.screenshot({path:folder+'/system-complete-l'+level+'.png'});
  for(const zoom of [50,75,100,125,150,200]){await graph.getByLabel('缩放比例').selectOption(String(zoom));await expect(graph.getByLabel('缩放比例')).toHaveValue(String(zoom));await complete(root);}
  await root.focus();const r=(await graph.locator('.flow-canvas').boundingBox())!;await page.mouse.move(r.x+r.width/2,r.y+r.height/2);await page.keyboard.down('Space');await page.mouse.wheel(140,90);await page.keyboard.up('Space');await complete(root);
  await graph.getByLabel('全屏框图').click();await complete(root);
 }
 fs.writeFileSync('docs/tracing-regression-system-modes.json',JSON.stringify(results,null,2));
});

for(const [width,height,dpr,zoom] of [[1366,768,1,.9],[1600,900,1,1.1],[1920,1080,1,1.25],[1366,768,1.25,1.1],[1600,900,1.5,1.25],[1920,1080,2,.9]]){
 test('PS/PL 显示环境 '+width+'×'+height+' DPR '+dpr+' CSS zoom '+zoom,async({browser})=>{
  test.setTimeout(90000);const context=await browser.newContext({viewport:{width,height},deviceScaleFactor:dpr}),page=await context.newPage();
  try{
   await page.goto('/system');await page.locator('.hardware-node').first().waitFor();await page.evaluate(z=>document.documentElement.style.zoom=String(z),zoom);
   for(const native of [true,false]){
    await page.getByRole('button',{name:native?'双 DDR · SCRATCH_NATIVE=1':'单 DDR · SCRATCH_NATIVE=0',exact:true}).click();await systemComplete(page,native);
    await page.getByRole('button',{name:'切换主题',exact:true}).click();await systemComplete(page,native);
   }
   const cdp=await context.newCDPSession(page);await cdp.send('Emulation.setPageScaleFactor',{pageScaleFactor:1.25});await systemComplete(page,false);await cdp.send('Emulation.setPageScaleFactor',{pageScaleFactor:1});
   await page.screenshot({path:folder+'/environment-'+width+'-dpr'+dpr+'-zoom'+zoom+'.png'});
  }finally{await context.close();}
 });
}
test('一个节点测量暂缺保留当前布局，切换布局时改用真实端口临时路径并自动恢复',async({page})=>{
 await page.goto('/system');await systemComplete(page,true);
 const root=page.locator('[data-graph-level="1"] .engineering-diagram'),node=root.locator('[data-id=ddr] .hardware-node'),key=await node.getAttribute('data-node-layout');
 await node.evaluate(n=>n.removeAttribute('data-node-layout'));
 await expect.poll(async()=>JSON.parse((await root.getAttribute('data-routing-audit'))!).retained).toBeGreaterThan(0);
 const retained=await root.evaluate(auditEdges);expect(retained.paths).toBe(retained.expected);expect(retained.issues).toEqual([]);
 await node.evaluate((n,key)=>n.setAttribute('data-node-layout',key!),key);await systemComplete(page,true);
 await page.evaluate(()=>{
  const original=SVGGraphicsElement.prototype.getScreenCTM;
  (window as typeof window&{restoreFrame:()=>void}).restoreFrame=()=>{SVGGraphicsElement.prototype.getScreenCTM=original;};
  SVGGraphicsElement.prototype.getScreenCTM=function(this:SVGGraphicsElement){return this.matches('.diagram-coordinate-frame g')?null:original.call(this);};
 });
 await page.getByRole('button',{name:'单 DDR · SCRATCH_NATIVE=0',exact:true}).click();
 await expect.poll(async()=>JSON.parse((await root.getAttribute('data-routing-audit'))!).temporary).toBeGreaterThan(0);
 for(const graph of await page.locator('.engineering-diagram').all()){
  const manifest=JSON.parse((await graph.getAttribute('data-expected-edges'))!);await expect(graph.locator('.react-flow__edge-path')).toHaveCount(manifest.length);await expect(graph.locator('.port-routed-edge[data-route-state=retained]')).toHaveCount(0);
  await expect.poll(async()=>(await graph.evaluate(auditEdges)).issues.filter(i=>i.includes('endpoint misses')||i.includes('missing typed Handle'))).toEqual([]);
 }
 await page.evaluate(()=>{(window as typeof window&{restoreFrame:()=>void}).restoreFrame();document.querySelectorAll<HTMLElement>('.engineering-diagram').forEach(e=>e.style.setProperty('--measurement-retry','1'));});
 await systemComplete(page,false);
});
test('字体仍在加载及加载结束后，所有预期路径均可见',async({page})=>{
 let release!:()=>void;const gate=new Promise<void>(r=>release=r);
 await page.route('**/delayed-diagram-font.woff2',async route=>{await gate;await route.fulfill({path:path.resolve('node_modules/katex/dist/fonts/KaTeX_Main-Regular.woff2'),contentType:'font/woff2'});});
 await page.addInitScript(()=>{
  document.addEventListener('DOMContentLoaded',()=>{
   document.documentElement.style.setProperty('--font-ui','EventHDRDelayed, "Microsoft YaHei", sans-serif');
   const font=new FontFace('EventHDRDelayed','url("/delayed-diagram-font.woff2")');document.fonts.add(font);void font.load();
  });
 });
 try{
  await page.goto('/system',{waitUntil:'domcontentloaded'});await page.locator('.hardware-node').first().waitFor();
  expect(await page.evaluate(()=>document.fonts.status)).toBe('loading');await systemComplete(page,true);
 }finally{release();}
 await page.evaluate(()=>document.fonts.ready);await systemComplete(page,true);
});
test('完整性检查能发现只缺失一条 SVG 路径的回归',async({page})=>{
 await page.goto('/system');await systemComplete(page,true);const root=page.locator('[data-graph-level="1"] .engineering-diagram');
 await root.locator('.react-flow__edge-path').first().evaluate(p=>p.remove());
 const result=await root.evaluate(auditEdges);expect(result.edges).toBeGreaterThan(0);expect(result.paths).toBe(result.expected-1);expect(result.issues.some(i=>i.includes('expected visible SVG path missing'))).toBe(true);
 await root.locator('.react-flow__edge').nth(1).evaluate(e=>(e as SVGGElement).style.opacity='0');
 expect((await root.evaluate(auditEdges)).issues.some(i=>i.includes('path is not renderable'))).toBe(true);
});
test('纯文字导航、两态恢复、底部精简和随模式更新的框图讲解',async({page})=>{
 await page.goto('/');await expect(page.locator('.sidebar nav a')).toHaveCount(11);await expect(page.locator('.sidebar svg')).toHaveCount(0);
 await expect(page.locator('.brand')).toContainText('EventHDR-FPGA');await expect(page.locator('.brand')).toContainText('Engineering Explorer');
 await expect(page.locator('.workspace-label,.brand-mark,.learning-path,.page-footer')).toHaveCount(0);
 await expect(page.locator('main')).not.toContainText('从这里继续');await expect(page.locator('main')).not.toContainText('当前工程口径');await expect(page.locator('main .footnote')).toHaveCount(0);
 await page.getByLabel('切换导航面板',{exact:true}).click();await expect(page.locator('.navigation-pane')).toBeHidden();await page.getByLabel('切换导航面板',{exact:true}).click();await expect(page.locator('.navigation-pane')).toBeVisible();await expect(page.locator('.nav-icons')).toHaveCount(0);
 for(const route of ['/','/flow','/system','/ip','/memory']){
  await page.goto(route);const explanation=page.locator('.diagram-explanation').first();await expect(explanation).toBeAttached();await expect(explanation.locator('button,a')).toHaveCount(0);await expect(explanation.locator('li')).not.toHaveCount(0);
  await expect(page.locator('.katex-error')).toHaveCount(0);await explanation.locator('h2').evaluate(e=>e.scrollIntoView({block:'start'}));await page.screenshot({path:folder+'/explanation-'+(route==='/'?'overview':route.slice(1))+'.png'});
 }
 await page.goto('/system');await expect(page.locator('[data-memory-mode=dual]')).toContainText('Scratch');await page.getByRole('button',{name:'单 DDR · SCRATCH_NATIVE=0',exact:true}).click();await expect(page.locator('[data-memory-mode=single]')).toContainText('PS DDR');
 await page.getByRole('button',{name:'切换主题',exact:true}).click();await expect(page.locator('.sidebar')).toHaveCSS('background-color','rgb(246, 248, 250)');
 await page.screenshot({path:folder+'/navigation-dark.png'});
});
test('历史图标折叠偏好迁移为隐藏，恢复后保留导航宽度',async({page})=>{
 await page.addInitScript(()=>localStorage.setItem('eventhdr-workspace-v2',JSON.stringify({nav:'icons',left:280,details:true})));
 await page.goto('/');await expect(page.locator('.navigation-pane')).toBeHidden();await expect(page.locator('.nav-icons')).toHaveCount(0);
 await page.getByLabel('切换导航面板',{exact:true}).click();await expect(page.locator('.navigation-pane')).toBeVisible();expect((await page.locator('.navigation-pane').boundingBox())!.width).toBe(280);
});
test.describe('Google Chrome 交叉浏览器检查',()=>{
 test('Chrome 在页面布局缩放后保持完整端口、路径和箭头',async()=>{
  const browser=await chromium.launch({channel:'chrome',headless:true}),context=await browser.newContext({baseURL:'http://127.0.0.1:5175',viewport:{width:1600,height:900},deviceScaleFactor:1.25}),page=await context.newPage();
  try{
  await page.goto('/system');await page.evaluate(()=>document.documentElement.style.zoom='1.1');await systemComplete(page,true);
  await page.getByRole('button',{name:'单 DDR · SCRATCH_NATIVE=0',exact:true}).click();await systemComplete(page,false);
  await page.screenshot({path:folder+'/chrome-system.png'});
  }finally{await browser.close();}
 });
});
test('Chrome 原生页面缩放六档均保留 PS/PL 两层全部路径',async()=>{
 test.setTimeout(180000);fs.mkdirSync('.cache',{recursive:true});const profile=fs.mkdtempSync(path.resolve('.cache/chrome-native-zoom-'));
 const context=await chromium.launchPersistentContext(profile,{channel:'chrome',headless:true,viewport:{width:1600,height:900}}),page=await context.newPage(),results=[];
 try{
  for(const zoom of [.5,.75,1,1.25,1.5,2]){
   await page.goto('chrome://settings/appearance');await page.locator('#zoomLevel').selectOption(String(zoom));
   await page.goto('http://127.0.0.1:5175/system');const graphs=await systemComplete(page,true);
   const metrics=await page.evaluate(()=>({dpr:devicePixelRatio,width:innerWidth,cssZoom:getComputedStyle(document.documentElement).zoom}));
   expect(metrics.dpr).toBeCloseTo(zoom,2);expect(metrics.cssZoom).toBe('1');results.push({nativePageZoom:zoom,metrics,graphs});
   await page.screenshot({path:folder+'/native-chrome-zoom-'+Math.round(zoom*100)+'.png'});
  }
 }finally{await context.close();}
 fs.writeFileSync('docs/tracing-regression-native-zoom.json',JSON.stringify(results,null,2));
});
