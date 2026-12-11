import fs from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {chromium} from '@playwright/test';
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
const dir='docs/screenshots/v3/after';await fs.mkdir(dir,{recursive:true});
const browser=await chromium.launch({channel:'msedge',headless:true});const page=await browser.newPage({viewport:{width:1920,height:1080}});
for(const [name,url] of [['overview','/'],['flow','/flow'],['system','/system'],['ip','/ip']]){
 await page.goto('http://127.0.0.1:5175'+url);await page.locator('.hierarchy-viewer').first().waitFor();await page.waitForTimeout(350);
 for(const level of [1,2]){const graph=page.locator('.hierarchy-viewer').first().locator('[data-graph-level="'+level+'"]');await graph.getByLabel('全屏框图').click();await graph.getByLabel('适应视图').click();await page.waitForTimeout(400);await page.screenshot({path:dir+'/'+name+'-l'+level+'-full.png'});await graph.getByLabel('全屏框图').click();}
 if(name==='ip'){const graph=page.locator('[data-hierarchy="state"] [data-graph-level="2"]');await graph.getByLabel('全屏框图').click();await graph.getByLabel('适应视图').click();await page.waitForTimeout(400);await page.screenshot({path:dir+'/state-machine.png'});await graph.getByLabel('缩放比例').selectOption('125');await page.screenshot({path:dir+'/fullscreen-125.png'});await graph.getByLabel('全屏框图').click();}
}
await page.goto('http://127.0.0.1:5175');await page.locator('h1').waitFor();
const handle=page.getByRole('separator',{name:'调整详情宽度'}),r=await handle.boundingBox();await page.mouse.move(r.x+r.width/2,r.y+r.height/2);await page.mouse.down();await page.mouse.move(r.x-100,r.y+r.height/2,{steps:10});await page.mouse.up();await page.screenshot({path:dir+'/three-column-resize.png'});await browser.close();
