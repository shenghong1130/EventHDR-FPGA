import {test,expect} from '@playwright/test';
import type {Locator} from '@playwright/test';
import fs from 'node:fs';
import {auditEdges} from './edgeGeometry';
const shots='docs/screenshots/tracing';
const lower='[data-graph-level="2"] .engineering-diagram';
async function seek(graph:Locator,step:number){await graph.getByLabel('演示进度',{exact:true}).fill(String(step));}
async function start(graph:Locator,scenario?:string){await graph.getByRole('button',{name:'动态演示',exact:true}).click();if(scenario)await graph.getByLabel('演示通路',{exact:true}).selectOption(scenario);}
async function paths(graph:Locator){return graph.locator('.react-flow__edge-path').evaluateAll(es=>es.map(e=>e.getAttribute('d')));}
test('DVS 单步区分 RMW 方向、双输入、两层联动并完整恢复静态路径',async({page})=>{
  fs.mkdirSync(shots,{recursive:true});await page.goto('/flow');const g=page.locator(lower).first(),top=page.locator('[data-graph-level="1"] .engineering-diagram').first();
  await expect(g.locator('[data-route-state="precise"]')).toHaveCount(19);await page.waitForTimeout(650);const before=await paths(g);
  await expect(page.locator('.trace-step-details')).toHaveCount(0);await page.waitForTimeout(1600);expect(await paths(g)).toEqual(before);
  await start(g,'dvs');await g.getByLabel('自动跟随',{exact:true}).uncheck();await top.getByLabel('自动跟随',{exact:true}).uncheck();
  await seek(g,6);await expect(g.locator('.trace-step-details')).toHaveAttribute('data-trace-step','rmw-request');
  const wire=g.locator('.port-routed-edge[data-trace-state="current"]');await expect(wire).toHaveCount(1);const id=await wire.getAttribute('data-edge-id');await expect(wire).toHaveAttribute('data-trace-direction','forward');
  await g.getByLabel('下一步',{exact:true}).click();await expect(g.locator('.trace-step-details')).toHaveAttribute('data-trace-step','rmw-response');await expect(wire).toHaveAttribute('data-edge-id',id!);await expect(wire).toHaveAttribute('data-trace-direction','reverse');
  await expect(g.locator('[data-id="scratch"] .hardware-node')).toHaveAttribute('data-trace-role','source');await expect(g.locator('[data-id="accum_engine"] .hardware-node')).toHaveAttribute('data-trace-role','target');
  await expect(top.locator('[data-id="voxel"] .hardware-node')).toHaveAttribute('data-trace-role','compute');
  expect(await paths(g)).toEqual(before);await g.getByLabel('全屏框图',{exact:true}).click();await g.getByLabel('适应视图',{exact:true}).click();await page.waitForTimeout(350);await page.screenshot({path:shots+'/dvs-rmw-return.png'});
  await seek(g,11);await expect(g.locator('.trace-step-details')).toContainText('Pass 1');await seek(g,14);await expect(g.locator('.trace-step-details')).toContainText('Pass 2');await expect(top.locator('.engineering-edge-label[data-trace-state="current"]')).toContainText('Pass 2');
  await seek(g,15);await expect(g.locator('.port-routed-edge[data-trace-state="current"]')).toHaveCount(2);await expect(g.locator('.trace-step-details .katex-error')).toHaveCount(0);await page.screenshot({path:shots+'/quant-two-inputs.png'});
  await g.getByRole('button',{name:'退出演示',exact:true}).click();await expect(g.locator('[data-trace-state="current"]')).toHaveCount(0);await expect(page.locator('.trace-step-details')).toHaveCount(0);await expect.poll(async()=>(await g.evaluate(auditEdges)).issues).toEqual([]);await expect(g.locator('.port-routed-edge')).toHaveCount(19);await g.getByLabel('全屏框图').click();
});
test('播放暂停、速度、末步停止、进度、键盘与自动跟随视角',async({page})=>{
  await page.goto('/flow');const g=page.locator(lower).first();await start(g,'dvs');await g.getByLabel('演示速度').selectOption('4');await g.getByLabel('播放演示').click();
  await expect.poll(()=>g.getByLabel('演示进度').inputValue()).not.toBe('1');await g.getByLabel('暂停演示').click();const paused=await g.getByLabel('演示进度').inputValue();await page.waitForTimeout(600);await expect(g.getByLabel('演示进度')).toHaveValue(paused);
  await seek(g,7);const particle=g.locator('.trace-data-particle');await expect(particle).toHaveCSS('animation-play-state','paused');expect(await particle.evaluate(e=>getComputedStyle(e).offsetPath)).toContain('path(');
  await g.getByRole('button',{name:'重置',exact:true}).click();await g.focus();await page.keyboard.press('ArrowRight');await expect(g.getByLabel('演示进度')).toHaveValue('2');await page.keyboard.press('ArrowLeft');await expect(g.getByLabel('演示进度')).toHaveValue('1');
  const slider=g.getByLabel('演示进度');await slider.focus();await page.keyboard.press('ArrowRight');await expect(slider).toHaveValue('2'); // native range, not a second trace jump
  await g.getByLabel('自动跟随').uncheck();await g.getByLabel('缩放比例').selectOption('75');await page.waitForTimeout(350);const view=await g.locator('.react-flow__viewport').getAttribute('style');await seek(g,18);await page.waitForTimeout(350);await expect(g.locator('.react-flow__viewport')).toHaveAttribute('style',view!);await expect(g.getByLabel('缩放比例')).toHaveValue('75');
  await g.getByLabel('自动跟随').check();await page.waitForTimeout(350);await expect(g.getByLabel('缩放比例')).toHaveValue('75');expect(await g.locator('.react-flow__viewport').getAttribute('style')).not.toBe(view);
  await seek(g,17);await g.getByLabel('播放演示').click();await expect(g.getByLabel('演示进度')).toHaveValue('18');await expect(g.getByLabel('播放演示')).toBeDisabled();await page.waitForTimeout(600);await expect(g.getByLabel('演示进度')).toHaveValue('18');
});
test('DVS 和 APS 悬浮预览共享步骤、自动固定、跟随及关闭清理',async({page})=>{
  for(const [node,lane,last] of [['dvs','dvs',18],['aps','aps',10]] as const){
    await page.goto('/flow');await page.locator('[data-graph-level="1"] [data-id="'+node+'"] .hardware-node').hover();const dialog=page.getByRole('dialog',{name:'模块关联预览'});await expect(dialog).toBeVisible();await start(dialog,lane);await expect(dialog).toHaveClass(/is-pinned/);
    await dialog.getByLabel('演示速度').selectOption('4');await dialog.getByLabel('播放演示').click();await page.locator('h1').hover();await page.waitForTimeout(450);await expect(dialog).toBeVisible();await dialog.getByLabel('暂停演示').click();await seek(dialog,last);await expect.poll(()=>dialog.locator('.preview-graph-scroll').evaluate(e=>e.scrollLeft)).toBeGreaterThan(0);
    await expect.poll(async()=>{const a=(await dialog.locator('[data-preview-node="'+(lane==='dvs'?'event':'ldr')+'"]').boundingBox())!,b=(await dialog.locator('.preview-graph-scroll').boundingBox())!;return a.x>=b.x&&a.x+a.width<=b.x+b.width+2;}).toBe(true);await page.waitForTimeout(250);await dialog.screenshot({path:shots+'/preview-'+lane+'.png'});await dialog.getByLabel('关闭预览',{exact:true}).click();await expect(dialog).toHaveCount(0);await page.waitForTimeout(450);await expect(page.locator('.trace-data-particle')).toHaveCount(0);
  }
});
test('PS/PL 请求与返回、DDR 模式切换及 FSM 条件场景',async({page})=>{
  await page.goto('/system');let g=page.locator(lower).first();await start(g,'scratch');await seek(g,6);await expect(g.locator('.trace-step-details')).toContainText('Read Response');await expect(g.locator('.port-routed-edge[data-trace-state="current"]')).toHaveAttribute('data-trace-direction','reverse');
  await g.getByLabel('全屏框图').click();await g.getByLabel('适应视图').click();await page.waitForTimeout(350);await page.screenshot({path:shots+'/dual-ddr-return.png'});await g.getByLabel('全屏框图').click();await g.getByLabel('播放演示').click();
  await page.getByRole('button',{name:'单 DDR · SCRATCH_NATIVE=0',exact:true}).click();await expect(page.locator('.trace-step-details')).toHaveCount(0);await start(g,'scratch');await expect(g.locator('.trace-controls')).toContainText('单 DDR');await expect(g.locator('[data-id="plddr"]')).toHaveCount(0);
  await page.goto('/ip');const ip=page.locator(lower).first();await start(ip,'dvs');await ip.getByLabel('播放演示').click();await page.getByRole('checkbox',{name:'包含 SCRATCH_NATIVE=1 分支'}).check();await expect(ip.locator('.trace-step-details')).toHaveCount(0);g=page.locator('[data-hierarchy="state"] [data-graph-level="2"] .engineering-diagram');await start(g,'abort');await seek(g,5);await expect(g.locator('.trace-step-details')).toContainText('drain_ok && abort_pending');await expect(g.locator('[data-id="T_IDLE"] .hardware-node')).toHaveAttribute('data-trace-role','target');
  await g.getByLabel('演示通路').selectOption('skip-clear');await g.getByLabel('下一步').click();await expect(g.locator('.trace-step-details')).toContainText('start_pulse && !clear_en');await g.getByLabel('全屏框图').click();await g.getByLabel('适应视图').click();await page.waitForTimeout(350);await page.screenshot({path:shots+'/fsm-skip-clear.png'});
});
test('十种模块内部执行、浅深主题、减少动画与缩放全屏',async({page})=>{
  test.setTimeout(180000);
  for(const module of ['evt_reader','q12_weight','accum_engine','absmax_quant','quant_core','ldr_path','axi_master_mux_multi','scratch_channel','ui_async_bridge','mig_ui_master']){
    await page.goto('/ip?module='+module);const g=page.locator(lower).first();await start(g);await g.getByLabel('下一步').click();await expect(g.locator('.trace-step-details .katex-error')).toHaveCount(0);await expect(g.locator('.port-routed-edge')).not.toHaveCount(0);
  }
  await page.goto('/flow');const g=page.locator(lower).first();await start(g,'aps');await seek(g,5);await g.getByLabel('适应视图').click();await expect(g.locator('.trace-step-details')).toContainText('3×3');await expect(g.locator('.trace-step-details .katex')).not.toHaveCount(0);
  await seek(g,6);for(const zoom of [50,75,100,125,150,200]){await g.getByLabel('缩放比例').selectOption(String(zoom));await expect(g.locator('.port-routed-edge')).toHaveCount(19);await expect.poll(async()=>(await g.evaluate(auditEdges)).issues).toEqual([]);}
  await g.getByLabel('全屏框图').click();await expect.poll(()=>page.evaluate(()=>!!document.fullscreenElement)).toBe(true);await g.getByLabel('适应视图').click();await page.waitForTimeout(300);await page.screenshot({path:shots+'/aps-fullscreen.png'});await g.getByLabel('全屏框图').click();await page.getByRole('button',{name:'切换主题',exact:true}).click();await g.getByLabel('全屏框图').click();await g.getByLabel('适应视图').click();await page.waitForTimeout(300);await page.screenshot({path:shots+'/aps-dark.png'});await g.getByLabel('全屏框图').click();
  await page.emulateMedia({reducedMotion:'reduce'});await seek(g,6);await expect(g.locator('.trace-data-particle')).toHaveCSS('animation-name','none');
});
for(const route of ['/','/flow','/system','/memory','/ip'])test('全部场景逐步检查端口、箭头、标签：'+route,async({page})=>{
  test.setTimeout(150000);const results=[];
  await page.goto(route);const g=page.locator(lower).first();await start(g);await g.getByLabel('自动跟随').uncheck();
  await expect(g.locator('[data-route-state="temporary"]')).toHaveCount(0);await page.waitForTimeout(400);
  const options=await g.getByLabel('演示通路').locator('option').evaluateAll(ns=>ns.map(n=>(n as HTMLOptionElement).value));
  for(const scene of options){await g.getByLabel('演示通路').selectOption(scene);const max=Number(await g.getByLabel('演示进度').getAttribute('max'));
    for(let i=1;i<=max;i++){await seek(g,i);const r=await g.evaluate(auditEdges);expect(r.issues,route+' '+scene+' '+i).toEqual([]);}
    results.push({route,scene,steps:max});
  }
  fs.writeFileSync('docs/tracing-scenarios-'+(route==='/'?'overview':route.slice(1))+'.json',JSON.stringify(results,null,2));
});
test('真实粒子沿现有路径运动；手动视角不被同一步拉回，历史可关闭，内存双 DDR 预览正确',async({page})=>{
  await page.goto('/flow');const g=page.locator(lower).first();await start(g,'dvs');await seek(g,7);
  await g.getByLabel('保留已执行路径').uncheck();await expect(g.locator('[data-trace-state="completed"]')).toHaveCount(0);
  const sample=()=>g.locator('.trace-data-particle').evaluate(p=>{const particle=p as SVGCircleElement,r=p.getBoundingClientRect(),path=p.parentElement!.querySelector('.react-flow__edge-path') as SVGPathElement,m=path.getScreenCTM()!;let min=Infinity;for(let i=0;i<=2000;i++){const a=path.getPointAtLength(path.getTotalLength()*i/2000),b=new DOMPoint(a.x,a.y).matrixTransform(m);min=Math.min(min,Math.hypot(b.x-r.x-r.width/2,b.y-r.y-r.height/2));}return {distance:min,offset:parseFloat(getComputedStyle(particle).offsetDistance),direction:getComputedStyle(particle).animationDirection};});
  expect((await sample()).distance).toBeLessThan(4);expect((await sample()).direction).toBe('reverse');await g.getByLabel('演示速度').selectOption('0.25');await g.getByLabel('播放演示').click();const a=await sample();await page.waitForTimeout(170);const b=await sample();expect(b.distance).toBeLessThan(4);expect(b.offset).toBeLessThan(a.offset);await g.getByLabel('暂停演示').click();
  await g.getByLabel('缩放比例').selectOption('125');await page.waitForTimeout(350);const view=await g.locator('.react-flow__viewport').getAttribute('style');await page.waitForTimeout(400);await expect(g.locator('.react-flow__viewport')).toHaveAttribute('style',view!);
  await page.goto('/memory');await page.getByLabel('Scratch DDR 模式').selectOption('true');const memory=page.locator(lower).first();await start(memory,'scratch');await expect(memory.locator('[data-id="plddr"]')).toHaveCount(1);await expect(memory.getByLabel('演示通路').locator('option:checked')).toContainText('双 DDR');
});
test('完整任务同屏展示 APS/CLEAR 与 DVS/APS 两路重叠，最终等待后排空',async({page})=>{
  await page.goto('/');const g=page.locator(lower).first();await start(g,'task');await seek(g,3);
  await expect(g.locator('.trace-step-details')).toHaveAttribute('data-trace-step','parallel-start');await expect(g.locator('.port-routed-edge[data-trace-state="current"]')).toHaveCount(2);await expect(g.locator('.trace-step-details')).toContainText('不等待 DVS');
  await seek(g,11);await expect(g.locator('.trace-step-details')).toHaveAttribute('data-trace-step','parallel-compute');await expect(g.locator('.port-routed-edge[data-trace-state="current"]')).toHaveCount(2);
  await g.getByLabel('全屏框图').click();await g.getByLabel('适应视图').click();await page.waitForTimeout(350);await page.screenshot({path:shots+'/parallel-dvs-aps.png'});
  await seek(g,30);await expect(g.locator('.trace-step-details')).toContainText('T_LDR 只等待已启动');await expect(g.locator('.trace-step-details')).toContainText('posted done 不是整任务完成');
});
