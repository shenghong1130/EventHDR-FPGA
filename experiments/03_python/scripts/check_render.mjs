// Read existing web dependencies only; generated files stay in experiments.
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createRequire } from "node:module";
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),"../../..");
const base=path.join(root,"experiments/03_python");
const require=createRequire(path.join(root,"web/package.json"));
const {chromium}=require("@playwright/test");
const katex=require("katex");
const input=JSON.parse(await fs.readFile(path.join(base,"outputs/render_inputs.json"),"utf8"));
const results={math:[],mermaid:[]};
for(const item of input.math){
  try { katex.renderToString(item.code,{throwOnError:true,displayMode:item.display,strict:false}); results.math.push({...item,result:"PASS"}); }
  catch(error){ results.math.push({...item,result:"FAIL",error:String(error)}); }
}
const browser=await chromium.launch({channel:"msedge",headless:true});
const page=await browser.newPage({viewport:{width:1500,height:1000}});
await page.setContent('<html><head><meta charset="UTF-8"></head><body><div id="graph"></div></body></html>');
await page.addScriptTag({path:path.join(root,"web/node_modules/mermaid/dist/mermaid.min.js")});
await page.evaluate(()=>mermaid.initialize({startOnLoad:false,securityLevel:"strict",theme:"neutral",fontFamily:"Segoe UI"}));
for(let i=0;i<input.diagrams.length;i++){
  const item=input.diagrams[i];
  const result=await page.evaluate(async({code,id})=>{
    try{
      await mermaid.parse(code);
      const {svg}=await mermaid.render("diagram"+id,code);
      document.getElementById("graph").innerHTML=svg;
      const el=document.querySelector("#graph svg");
      return {result:"PASS",width:el.getBoundingClientRect().width,height:el.getBoundingClientRect().height,svg};
    }catch(e){return {result:"FAIL",error:String(e)};}
  },{code:item.code,id:i});
  if(result.result==="PASS"){
    await fs.writeFile(path.join(base,"outputs","diagram_"+(i+1)+".svg"),result.svg);
    delete result.svg;
  }
  results.mermaid.push({file:item.file,index:item.index,...result});
}
await browser.close();
results.passed=results.math.every(x=>x.result==="PASS")&&results.mermaid.every(x=>x.result==="PASS");
await fs.writeFile(path.join(base,"logs/render_validation.json"),JSON.stringify(results,null,2));
console.log(JSON.stringify({passed:results.passed,math:results.math.length,diagrams:results.mermaid.length,failures:[...results.math,...results.mermaid].filter(x=>x.result==="FAIL")},null,2));
