import fs from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
import {chromium} from '@playwright/test';
const browser=await chromium.launch({channel:'msedge',headless:true});
const page=await browser.newPage({viewport:{width:1920,height:1080}});
const errors=[];page.on('pageerror',e=>errors.push(e.message));
const report={};await fs.mkdir('docs/screenshots/edge-fix/after',{recursive:true});
for(const [name,url] of [['overview','/'],['flow','/flow'],['system','/system'],['ip','/ip'],['q12','/ip?module=q12_weight'],['cdc','/ip?module=ui_async_bridge'],['memory','/memory'],['algorithm','/algorithms?lab=q12']]){
 await page.goto('http://127.0.0.1:5175'+url);await page.locator('.hierarchy-viewer').first().waitFor();await page.waitForTimeout(450);
 report[name]=await page.locator('.hierarchy-level').evaluateAll(levels=>levels.map(level=>{
  const nodes=[...level.querySelectorAll('.react-flow__node')].map(n=>({id:n.dataset.id,parent:n.querySelector('.hardware-node')?.dataset.parent,r:n.getBoundingClientRect(),group:!!n.querySelector('.hardware-container')}));
  const ancestors=id=>{const p=nodes.find(n=>n.id===id)?.parent;return p?[p,...ancestors(p)]:[];};
  const overlaps=[],crossings=[],overflow=[],labelOverlaps=[];
  nodes.forEach((a,i)=>nodes.slice(i+1).forEach(b=>{if(ancestors(a.id).includes(b.id)||ancestors(b.id).includes(a.id))return;if(a.r.left<b.r.right-2&&a.r.right>b.r.left+2&&a.r.top<b.r.bottom-2&&a.r.bottom>b.r.top+2)overlaps.push(a.id+'/'+b.id);}));
  level.querySelectorAll('.hardware-node').forEach(n=>{const r=n.getBoundingClientRect();for(const c of n.children){if(c.classList.contains('react-flow__handle'))continue;const b=c.getBoundingClientRect();if(b.bottom>r.bottom+2||b.right>r.right+2)overflow.push(n.parentElement.dataset.id+':'+c.className);}});
  for(const edge of level.querySelectorAll('.react-flow__edge')){const endpoints=edge.getAttribute('aria-label')?.match(/Edge from (.+) to (.+)/),path=edge.querySelector('.react-flow__edge-path');if(!path||!endpoints)continue;const m=path.getScreenCTM(),length=path.getTotalLength();if(!m)continue;for(let d=0;d<length;d+=Math.max(2,length/240)){const p=path.getPointAtLength(d),v=new DOMPoint(p.x,p.y).matrixTransform(m);for(const n of nodes){if(n.group||endpoints.includes(n.id))continue;if(v.x>n.r.left+4&&v.x<n.r.right-4&&v.y>n.r.top+4&&v.y<n.r.bottom-4)crossings.push(endpoints[1]+'>'+endpoints[2]+' crosses '+n.id);}}}
  const labels=[...level.querySelectorAll('.engineering-edge-label')];labels.forEach((l,i)=>{const r=l.getBoundingClientRect();for(const n of nodes){if(n.group)continue;if(r.left<n.r.right-1&&r.right>n.r.left+1&&r.top<n.r.bottom-1&&r.bottom>n.r.top+1)labelOverlaps.push(l.textContent+' / '+n.id);}for(const other of labels.slice(i+1)){const b=other.getBoundingClientRect();if(r.left<b.right-1&&r.right>b.left+1&&r.top<b.bottom-1&&r.bottom>b.top+1)labelOverlaps.push(l.textContent+' / '+other.textContent);}});
  return {labelOverlaps,level:level.dataset.graphLevel,ids:nodes.map(n=>n.id),overlaps,crossings:[...new Set(crossings)],overflow};
 }));
 await page.screenshot({path:'docs/screenshots/edge-fix/after/'+name+'-l1.png'});
 await page.locator('[data-graph-level="2"]').first().scrollIntoViewIfNeeded();await page.screenshot({path:'docs/screenshots/edge-fix/after/'+name+'-l2.png'});
 console.log(name,JSON.stringify(report[name].map(r=>({level:r.level,labelOverlaps:r.labelOverlaps,overlaps:r.overlaps,crossings:r.crossings,overflow:r.overflow}))));
}
report.errors=errors;await fs.writeFile('docs/edge-geometry-audit.json',JSON.stringify(report,null,2));await browser.close();
