import {describe,it,expect} from 'vitest';
import {hierarchy,internalHierarchy,projectHierarchy} from '../src/data/hierarchicalGraphs';
import {dataFlowGraph,systemGraph,overviewItems,overviewLinks} from '../src/data/engineeringGraphs';
import {moduleSchematic} from '../src/data/moduleSchematics';
import {bindGraphPorts,normals,portPosition} from '../src/utils/graphPorts';
import {routeGraph,absolute,crosses} from '../src/utils/graphRouting';
import type {GraphGeometry} from '../src/utils/graphRouting';
import type {GraphItem,GraphLink} from '../src/types';
import {hasCurrentGeometry} from '../src/utils/measuredGraph';

function verify(items:GraphItem[],links:GraphLink[]){
 const graph=bindGraphPorts(items,links),routes=routeGraph(graph.items,graph.links);
 expect(routes.length).toBe(links.length);
 for(const e of routes){
  const a=graph.items.find(n=>n.id===e.source)!,b=graph.items.find(n=>n.id===e.target)!;
  const s=a.ports!.find(p=>p.id===e.sourceHandle&&p.direction==='output'),t=b.ports!.find(p=>p.id===e.targetHandle&&p.direction==='input');
  expect(s,e.source).toBeDefined();expect(t,e.target).toBeDefined();
  const path=e.routePoints!,sv=normals[s!.side],tv=normals[t!.side];
  expect(path[0]).toEqual(portPosition(a,graph.items,s!));expect(path.at(-1)).toEqual(portPosition(b,graph.items,t!));
  const first={x:path[1].x-path[0].x,y:path[1].y-path[0].y},last={x:path.at(-1)!.x-path.at(-2)!.x,y:path.at(-1)!.y-path.at(-2)!.y};
  expect(first.x*sv.x+first.y*sv.y,e.source+' exit').toBeGreaterThanOrEqual(16);
  expect(-(last.x*tv.x+last.y*tv.y),e.target+' approach').toBeGreaterThanOrEqual(16);
  expect(Math.abs(first.x*sv.y-first.y*sv.x)).toBeLessThan(.01);expect(Math.abs(last.x*tv.y-last.y*tv.x)).toBeLessThan(.01);
  for(let i=1;i<path.length;i++){
   const p=path[i-1],q=path[i],length=Math.abs(p.x-q.x)+Math.abs(p.y-q.y);
   expect(Math.min(Math.abs(p.x-q.x),Math.abs(p.y-q.y))).toBeLessThan(.01);
   expect(length,e.source+'>'+e.target+' short bend').toBeGreaterThanOrEqual(i===1||i===path.length-1?16:12);
   for(const n of graph.items){if(n.group)continue;const pos=absolute(n,graph.items);expect(crosses(p,q,{...pos,w:n.width??250,h:n.height??220}),e.source+'>'+e.target+' crosses '+n.id).toBe(false);}
  }
  if(!e.labelHidden){
   const r={x:e.labelX!-e.labelWidth!/2,y:e.labelY!-e.labelHeight!/2,w:e.labelWidth!,h:e.labelHeight!};
   const near=path.slice(1).some((q,i)=>{const p=path[i];return Math.abs(p.y-q.y)<.01&&r.x>=Math.min(p.x,q.x)&&r.x+r.w<=Math.max(p.x,q.x)&&Math.min(Math.abs(r.y+r.h-p.y),Math.abs(r.y-p.y))===8||Math.abs(p.x-q.x)<.01&&r.y>=Math.min(p.y,q.y)&&r.y+r.h<=Math.max(p.y,q.y)&&Math.min(Math.abs(r.x+r.w-p.x),Math.abs(r.x-p.x))===8;});
   expect(near,e.label+' is detached from its path').toBe(true);
  }
 }
 return routes;
}
describe('typed ports and orthogonal edge rendering',()=>{
 it('separates automatic input and output pins on the same side',()=>{
  const items:GraphItem[]=[{id:'a',title:'a',x:0,y:0},{id:'b',title:'b',x:500,y:0},{id:'c',title:'c',x:0,y:400}];
  const g=bindGraphPorts(items,[{source:'a',target:'b'},{source:'b',target:'c'}]),pins=g.items.find(n=>n.id==='b')!.ports!;
  expect(pins).toHaveLength(2);expect(pins[0].side).toBe(pins[1].side);expect(pins[0].offset).not.toBe(pins[1].offset);
 });
 it('rejects stale layout measurements until all actual Handles are updated',()=>{
  const g=bindGraphPorts([{id:'a',title:'a',x:0,y:0},{id:'b',title:'b',x:500,y:0}],[{source:'a',target:'b'}]);
  const geometry:GraphGeometry=new Map(g.items.map(n=>[n.id,{x:n.x,y:n.y,width:250,height:220,ports:n.ports!.map(p=>({...p,...portPosition(n,g.items,p)}))}]));
  expect(hasCurrentGeometry(g.items,geometry)).toBe(true);
  const changed=bindGraphPorts(g.items.map(n=>({...n,x:0,y:n.id==='b'?300:0,ports:[]})),[{source:'a',target:'b',sourceHandle:'bottom',targetHandle:'top'}]);
  expect(hasCurrentGeometry(changed.items,geometry)).toBe(false);
 });
 for(const page of ['overview','flow','system','ip','state','memory'] as const)for(const level of [1,2] as const)for(const native of (page==='system'||page==='memory'?[false,true]:[false])){
  it(page+' L'+level+' native='+native,()=>{const g=projectHierarchy(hierarchy(page,native),level,false);verify(g.items,g.links);});
 }
 for(const level of [1,2] as const)it('NPU L'+level+' has two distinct LEFT logical inputs',()=>{
  const g=projectHierarchy(hierarchy('overview'),level,false),routes=verify(g.items,g.links),n=g.items.find(n=>n.id==='npu')!;
  for(const [source,id] of [['event','event-input'],['ldr','ldr-input']]){const e=routes.find(e=>e.source===source&&e.target==='npu')!;expect(e.targetHandle).toBe(id);expect(n.ports!.find(p=>p.id===id)?.side).toBe('left');expect(e.labelHidden).toBe(false);}
  expect(routes.find(e=>e.source==='event'&&e.target==='npu')!.routePoints!.at(-1)!.y).not.toBe(routes.find(e=>e.source==='ldr'&&e.target==='npu')!.routePoints!.at(-1)!.y);
 });
 for(const id of ['evt_reader','q12_weight','accum_engine','absmax_quant','quant_core','ldr_path','axi_master_mux_multi','scratch_channel','ui_async_bridge','mig_ui_master'])it(id+' L3 and legacy principle',()=>{const full=internalHierarchy(id)!.full,legacy=moduleSchematic(id)!;verify(full.items,full.links);verify(legacy.items,legacy.links);});
 it('legacy overview and physical buses',()=>{verify(overviewItems,overviewLinks);for(const native of [false,true]){const g=systemGraph(native);verify(g.items,g.links);}});
 for(const vertical of [false,true])for(const mode of ['all','dvs','aps','formats','rtl','ddr'])it('legacy flow '+mode+' vertical='+vertical,()=>{const g=dataFlowGraph('dvs',true,vertical,mode);verify(g.items,g.links);});
 it('uses measured absolute port bounds after a nested node resize',()=>{
  const items:GraphItem[]=[{id:'group',title:'IP',x:100,y:100,width:1100,height:600,group:true},{id:'a',title:'a',x:40,y:130,width:200,height:220,parentId:'group'},{id:'b',title:'b',x:650,y:130,width:220,height:220,parentId:'group'}];
  const g=bindGraphPorts(items,[{source:'a',target:'b',label:'AXIS'}]),a=g.links[0].sourceHandle!,b=g.links[0].targetHandle!;
  const geometry:GraphGeometry=new Map([['a',{x:150,y:250,width:260,height:240,ports:[{id:a,direction:'output',side:'right',x:413,y:370}]}],['b',{x:780,y:245,width:220,height:250,ports:[{id:b,direction:'input',side:'left',x:777,y:370}]}]]);
  const path=routeGraph(g.items,g.links,geometry)[0].routePoints!;expect(path[0]).toEqual({x:413,y:370});expect(path.at(-1)).toEqual({x:777,y:370});
 });
});
