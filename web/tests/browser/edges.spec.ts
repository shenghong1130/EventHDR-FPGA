import {test,expect} from '@playwright/test';
import type {Page,Locator} from '@playwright/test';
import fs from 'node:fs';
import {auditEdges} from './edgeGeometry';
const folder='docs/screenshots/tracing/regression';
async function audit(graph:Locator){await expect.poll(async()=>{const r=await graph.evaluate(auditEdges);return r.edges>0?r.issues:['No edges'];}).toEqual([]);return graph.evaluate(auditEdges);}
async function centerNpu(page:Page,graph:Locator){
 const pane=graph.locator('.flow-canvas');
 await page.waitForTimeout(300);
 for(let i=0;i<12;i++){
  const a=(await pane.boundingBox())!,n=(await graph.locator('[data-id=npu]').boundingBox())!;
  const dx=Math.max(-a.width*.45,Math.min(a.width*.45,a.x+a.width/2-n.x-n.width/2)),dy=Math.max(-a.height*.3,Math.min(a.height*.3,a.y+a.height/2-n.y-n.height/2));
  if(Math.abs(dx)<2&&Math.abs(dy)<2)return;
  const x=a.x+a.width/2,y=a.y+a.height/2;
  await graph.locator('.engineering-diagram').focus();await page.mouse.move(x,y);
  await page.keyboard.down('Space');await page.waitForTimeout(40);await page.mouse.wheel(-dx*2,-dy*2);await page.waitForTimeout(80);await page.keyboard.up('Space');
 }
 throw new Error('NPU did not reach the visible canvas centre');
}
test('共享页面的实际 Handle、路径、箭头和标签坐标',async({page})=>{
 test.setTimeout(180000);fs.mkdirSync(folder,{recursive:true});const results=[];
 const routes=['/','/flow','/system','/ip','/memory','/algorithms?lab=q12','/rtl?module=absmax_quant',...['evt_reader','q12_weight','accum_engine','absmax_quant','quant_core','ldr_path','axi_master_mux_multi','scratch_channel','ui_async_bridge','mig_ui_master'].map(id=>'/ip?module='+id)];
 for(const route of routes){
  await page.goto(route);await expect(page.locator('.hardware-node').first()).toBeAttached();
  for(const graph of await page.locator('.engineering-diagram').all())results.push({route,...await audit(graph)});
  if(['/','/system','/ip','/flow'].includes(route)){
   const levels=page.locator('.hierarchy-viewer').first().locator('.hierarchy-level');
   for(let i=0;i<2;i++){const graph=levels.nth(i);await graph.getByLabel('全屏框图').click();await graph.getByLabel('适应视图').click();await page.waitForTimeout(300);await audit(graph);await page.screenshot({path:folder+'/'+(route==='/'?'overview':route.slice(1))+'-l'+(i+1)+'-fit.png'});await graph.getByLabel('全屏框图').click();}
  }
 }
 fs.writeFileSync('docs/tracing-regression-geometry.json',JSON.stringify(results,null,2));
});
test('NPU 双输入在六档比例、全图和全屏中准确且选中不放大箭头',async({page})=>{
 test.setTimeout(180000);await page.setViewportSize({width:1920,height:1080});await page.goto('/');
 for(const level of [1,2]){
  const graph=page.locator('[data-graph-level="'+level+'"]');await graph.getByLabel('全屏框图').click();await centerNpu(page,graph);
  for(const zoom of [50,75,100,125,150,200]){
   await graph.getByLabel('缩放比例').selectOption(String(zoom));await centerNpu(page,graph);const result=await audit(graph);
   expect(result.npu.map(n=>n.handle).sort()).toEqual(['event-input','ldr-input']);expect(result.npu.every(n=>n.side==='left')).toBe(true);expect(result.npu[0].y).not.toBe(result.npu[1].y);
   expect(result.npu.find(n=>n.source==='event')?.color).toBe('rgb(22, 143, 137)');expect(result.npu.find(n=>n.source==='ldr')?.color).toBe('rgb(206, 139, 48)');
   await page.screenshot({path:folder+'/npu-l'+level+'-'+zoom+'.png'});
  }
  if(level===2){await graph.locator('[data-id=npu] .hardware-node').click();await audit(graph);await page.screenshot({path:folder+'/npu-selected.png'});}
  await graph.getByLabel('适应视图').click();await page.waitForTimeout(300);await audit(graph);await graph.getByLabel('全屏框图').click();
 }
});
test('面板调整及播放高亮保留正确端点与固定箭头尺寸',async({page})=>{
 await page.goto('/flow');const controls=page.locator('[data-graph-level="2"]').first();await controls.getByRole('button',{name:'动态演示',exact:true}).click();await controls.getByLabel('演示速度').selectOption('4');await controls.getByLabel('播放演示').click();await expect(page.locator('.trace-data-particle').first()).toBeAttached();await controls.getByLabel('暂停演示').click();
 const handle=page.getByRole('separator',{name:'调整详情宽度'}),r=(await handle.boundingBox())!;await page.mouse.move(r.x+r.width/2,r.y+r.height/2);await page.mouse.down();await page.mouse.move(r.x-90,r.y+r.height/2,{steps:8});await page.mouse.up();
 for(const graph of await page.locator('.engineering-diagram').all())await audit(graph);
 await controls.getByRole('button',{name:'退出演示',exact:true}).click();for(const graph of await page.locator('.engineering-diagram').all())await audit(graph);await page.screenshot({path:folder+'/playback-and-resized-panels.png'});
});
test('六种教学数据流在横向与纵向切换后使用当前端口测量',async({page})=>{
 test.setTimeout(120000);const errors:string[]=[];page.on('pageerror',e=>errors.push(e.message));await page.goto('/flow');
 const graph=page.locator('.flow-teaching-view .engineering-diagram');
 for(const direction of ['horizontal','vertical']){
  await page.getByLabel('数据流方向').selectOption(direction);
  for(const mode of ['all','dvs','aps','formats','rtl','ddr']){
   await page.getByLabel('数据流查看模式').selectOption(mode);
   await expect(graph.locator('.port-routed-edge').first()).toHaveAttribute('data-source-handle',direction==='vertical'?/output-bottom/:/output-right/);
   await audit(graph);
  }
 }
 expect(errors).toEqual([]);
});
test('悬浮预览采用相同端口、正交路径和 marker 尺寸',async({page})=>{
 test.setTimeout(120000);const results=[];
 for(const [name,route,id,level] of [['dvs','/flow','dvs',1],['aps','/flow','aps',1],['q12','/ip?module=q12_weight','internal-root',1],['cdc','/ip?module=ui_async_bridge','internal-root',1],['datamover','/system','dmev',2],['mig','/system','vendor-mig',2]] as const){
  await page.goto(route);const graph=page.locator('[data-graph-level="'+level+'"]').first();await graph.getByLabel('全屏框图').click();await graph.getByLabel('适应视图').click();await page.waitForTimeout(300);await graph.locator('[data-id="'+id+'"] .hardware-node').hover();
  const popup=page.getByRole('dialog',{name:'模块关联预览'});await expect(popup.locator('svg.preview-graph')).toBeVisible();await popup.hover();await popup.getByLabel('固定预览',{exact:true}).click();
  const issues=await popup.evaluate(root=>{
   const failures:string[]=[],normals:Record<string,{x:number;y:number}>={left:{x:-1,y:0},right:{x:1,y:0},top:{x:0,y:-1},bottom:{x:0,y:1}};
   for(const edge of root.querySelectorAll<SVGGElement>('[data-preview-edge]')){
    const path=edge.querySelector<SVGPathElement>('.preview-edge-path')!,length=path.getTotalLength(),matrix=path.getScreenCTM()!;
    for(const end of ['source','target'] as const){const node=edge.dataset[end]!,id=end==='source'?edge.dataset.sourceHandle!:edge.dataset.targetHandle!,port=root.querySelector<SVGCircleElement>('[data-preview-node="'+CSS.escape(node)+'"] [data-preview-port="'+CSS.escape(id)+'"]');if(!port){failures.push('missing '+node+':'+id);continue;}
     const v=normals[port.dataset.portSide!],expected=new DOMPoint(Number(port.getAttribute('cx'))+v.x*3,Number(port.getAttribute('cy'))+v.y*3).matrixTransform(port.getScreenCTM()!),p=path.getPointAtLength(end==='source'?0:length),actual=new DOMPoint(p.x,p.y).matrixTransform(matrix);
     if(Math.hypot(expected.x-actual.x,expected.y-actual.y)>.2)failures.push('wrong pin '+id);
     const a=path.getPointAtLength(end==='source'?0:length-12),b=path.getPointAtLength(end==='source'?12:length),dx=b.x-a.x,dy=b.y-a.y;if(Math.abs(dx*v.y-dy*v.x)>.1||(end==='source'?1:-1)*(dx*v.x+dy*v.y)<11.9)failures.push('wrong approach '+id);
    }
    if(parseFloat(getComputedStyle(path).strokeWidth)!==1.75)failures.push('wrong stroke');
    const marker=root.querySelector('marker');if(marker?.getAttribute('markerUnits')!=='userSpaceOnUse'||marker.getAttribute('markerWidth')!=='9')failures.push('wrong marker');
   }return failures;
  });
  expect(issues,name).toEqual([]);results.push({name,issues});await page.screenshot({path:folder+'/preview-'+name+'.png'});await page.keyboard.press('Escape');await graph.getByLabel('全屏框图').click();
 }
 fs.writeFileSync('docs/tracing-regression-previews.json',JSON.stringify(results,null,2));
});
