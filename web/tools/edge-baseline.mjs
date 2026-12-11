import fs from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {chromium} from '@playwright/test';
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
const dir='docs/screenshots/edge-fix/before';await fs.mkdir(dir,{recursive:true});
const browser=await chromium.launch({channel:'msedge',headless:true});
const page=await browser.newPage({viewport:{width:1920,height:1080}});await page.goto('http://127.0.0.1:5175');
const audit=[];
for(const level of [1,2]){
 const graph=page.locator('[data-graph-level="'+level+'"]');await graph.getByLabel('全屏框图').click();await graph.getByLabel('适应视图').click();await page.waitForTimeout(400);
 audit.push(await graph.evaluate(root=>({level:root.dataset.graphLevel,
  npuHandles:[...root.querySelectorAll('[data-id="npu"] .react-flow__handle')].map(h=>({id:h.dataset.handleid,position:h.dataset.handlepos,type:h.classList.contains('source')?'source':'target'})),
  edges:[...root.querySelectorAll('.react-flow__edge')].map(e=>{const p=e.querySelector('.react-flow__edge-path'),length=p.getTotalLength(),end=p.getPointAtLength(length),near=p.getPointAtLength(Math.max(0,length-12));return{edge:e.getAttribute('aria-label'),path:p.getAttribute('d'),end:{x:end.x,y:end.y},lastVector:{x:end.x-near.x,y:end.y-near.y},stroke:getComputedStyle(p).strokeWidth,marker:p.getAttribute('marker-end')};}),
  markers:[...root.querySelectorAll('marker')].map(m=>({width:m.getAttribute('markerWidth'),height:m.getAttribute('markerHeight'),units:m.getAttribute('markerUnits')}))
 })));
 await page.screenshot({path:dir+'/overview-l'+level+'.png'});await graph.getByLabel('全屏框图').click();
}
await fs.writeFile('docs/edge-before-audit.json',JSON.stringify(audit,null,2));await browser.close();console.log('Saved actual pre-fix NPU paths, handles and markers');
