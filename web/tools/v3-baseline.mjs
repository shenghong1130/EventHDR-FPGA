import fs from "node:fs/promises";
import path from "node:path";
import crypto from "node:crypto";
import { fileURLToPath } from "node:url";
import { chromium } from "@playwright/test";
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),"../..");
const hash=async p=>crypto.createHash("sha256").update(await fs.readFile(p)).digest("hex");
async function walk(dir){const a=[];for(const e of await fs.readdir(dir,{withFileTypes:true})){const p=path.join(dir,e.name);if(e.isDirectory())a.push(...await walk(p));else a.push(p);}return a;}
const files=[...await walk(path.join(root,"graduation_project")),...await walk(path.join(root,"experiments")),...(await fs.readdir(root)).filter(n=>/^0[123]_.*\.md$/.test(n)).map(n=>path.join(root,n))];
const protectedFiles={};
for(const p of files)protectedFiles[path.relative(root,p).replaceAll("\\","/")]=await hash(p);
await fs.writeFile(path.join(root,"web/docs/v3-protected-before.json"),JSON.stringify(protectedFiles,null,2));
const dir=path.join(root,"web/docs/screenshots/v3/before");await fs.mkdir(dir,{recursive:true});
const browser=await chromium.launch({channel:"msedge",headless:true});
const page=await browser.newPage({viewport:{width:1920,height:1080}});
await page.goto("http://127.0.0.1:5175");await page.locator("h1").first().waitFor();
const audit={};
for(const [name,route] of [["overview","/"],["flow","/flow"],["system","/system"],["ip","/ip"],["q12","/ip?module=q12_weight"]]){
 await page.goto("http://127.0.0.1:5175"+route);await page.locator(".hardware-node").first().waitFor();await page.waitForTimeout(500);
 audit[name]=await page.locator(".hardware-node").evaluateAll(nodes=>nodes.map(n=>{const c=getComputedStyle(n);return {id:n.parentElement?.dataset.id,classes:n.className,borders:[c.borderTopWidth,c.borderRightWidth,c.borderBottomWidth,c.borderLeftWidth],clipPath:c.clipPath,overflow:c.overflow,scrollHeight:n.scrollHeight,clientHeight:n.clientHeight};}));
 await page.screenshot({path:path.join(dir,name+".png")});
}
await page.goto("http://127.0.0.1:5175");
const pane=page.locator(".react-flow__pane").first();await pane.click({position:{x:10,y:10}});
const viewport=page.locator(".react-flow__viewport").first();
const before=await viewport.getAttribute("style");await pane.hover();await page.mouse.wheel(0,-400);await page.waitForTimeout(250);
audit.wheel={before,after:await viewport.getAttribute("style")};
await fs.writeFile(path.join(root,"web/docs/v3-before-audit.json"),JSON.stringify(audit,null,2));
await browser.close();console.log("Captured before screenshots and protected "+files.length+" files");
