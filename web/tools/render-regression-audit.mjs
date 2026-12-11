import fs from 'node:fs/promises';
import {chromium} from '@playwright/test';
import {auditEdges} from '../tests/browser/edgeGeometry.ts';
import {fileURLToPath} from 'node:url';
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
const dir='docs/screenshots/render-regression/after';await fs.mkdir(dir,{recursive:true});
const b=await chromium.launch({channel:'msedge',headless:true}),results=[];
for(const [width,height,dpr,zoom] of [[1366,768,1,1],[1600,900,1,1],[1920,1080,1,1],[1366,768,1.25,1],[1600,900,1.5,1],[1920,1080,2,1],[1600,900,1,1.1],[1600,900,1,1.25],[1600,900,1,.9]]){
 const c=await b.newContext({viewport:{width,height},deviceScaleFactor:dpr}),p=await c.newPage();await p.goto('http://127.0.0.1:5175/system');await p.locator('.hardware-node').first().waitFor();
 if(zoom!==1)await p.evaluate(z=>document.documentElement.style.zoom=String(z),zoom);
 await p.evaluate(()=>document.fonts.ready);await p.waitForTimeout(700);
 const graphs=[];for(const root of await p.locator('.engineering-diagram').all())graphs.push({routing:JSON.parse(await root.getAttribute('data-routing-audit')),geometry:await root.evaluate(auditEdges)});
 results.push({width,height,dpr,cssZoom:zoom,graphs});console.log(JSON.stringify({width,height,dpr,zoom,graphs:graphs.map(g=>({input:g.routing.inputLinks,geometry:g.routing.geometryNodes,precise:g.routing.precise,expected:g.geometry.expected,paths:g.geometry.paths,issues:g.geometry.issues}))}));
 if(zoom!==1)await p.screenshot({path:dir+'/system-'+width+'-'+dpr+'-'+zoom+'.png'});await c.close();
}
await fs.writeFile('docs/render-regression-environments.json',JSON.stringify(results,null,2));await b.close();
if(results.some(r=>r.graphs.some(g=>g.geometry.issues.length||g.geometry.paths!==g.geometry.expected||g.routing.precise!==g.geometry.expected)))process.exitCode=1;
