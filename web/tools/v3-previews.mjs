import fs from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {chromium,expect} from '@playwright/test';
process.chdir(fileURLToPath(new URL('..',import.meta.url)));
const browser=await chromium.launch({channel:'msedge',headless:true});const page=await browser.newPage({viewport:{width:1600,height:900}});const results=[];
for(const [width,height] of [[1920,1080],[1600,900],[1366,768]]){
 await page.setViewportSize({width,height});
 for(const [name,url,id,expected] of [['dvs','/flow','dvs','q12_weight'],['aps','/flow','aps','resize'],['q12','/ip?module=q12_weight','internal-root','q12_weight-principle-0'],['cdc','/ip?module=ui_async_bridge','internal-root','ui_async_bridge-principle-0'],['datamover','/system','dmev','dmev'],['mig','/system','vendor-mig','vendor-mig']]){
  await page.goto('http://127.0.0.1:5175'+url);const level=page.locator('[data-graph-level="'+(['datamover','mig'].includes(name)?2:1)+'"]').first();await level.getByLabel('全屏框图').click();await level.getByLabel('适应视图').click();await page.waitForTimeout(400);
  await level.locator('[data-id="'+id+'"] .hardware-node').hover();const popup=page.getByRole('dialog',{name:'模块关联预览'});await expect(popup).toBeVisible();await expect(popup.locator('[data-preview-node="'+expected+'"]')).toBeAttached();await popup.hover();await popup.getByLabel('固定预览',{exact:true}).click();
  const r=await popup.boundingBox(),button=await popup.getByRole('button',{name:'定位详细图',exact:true}).boundingBox();expect(r.y+r.height).toBeLessThanOrEqual(height);expect(r.x+r.width).toBeLessThanOrEqual(width);expect(button.y+button.height).toBeLessThanOrEqual(r.y+r.height);results.push({width,height,name,bounds:r,footerVisible:true});
  await page.screenshot({path:'docs/screenshots/v3/after/preview-'+name+'-'+width+'.png'});await page.keyboard.press('Escape');await level.getByLabel('全屏框图').click();
 }
}
await fs.writeFile('docs/v3-preview-audit.json',JSON.stringify(results,null,2));await browser.close();console.log('Verified '+results.length+' graph previews, bounded portals and visible actions');
