import {describe,it,expect} from 'vitest';
import {hierarchy,internalHierarchy,projectHierarchy} from '../src/data/hierarchicalGraphs';
import {absolute,crosses} from '../src/utils/graphRouting';
describe('完整分层工程关系',()=>{
 for(const page of ['overview','flow','system','ip','state','memory'] as const) for(const native of [false,true]) {
  it(page+' native='+native+' 保留主要节点且子边界完整',()=>{
   const model=hierarchy(page,native),small=projectHierarchy(model,1,false),full=projectHierarchy(model,2,false);
   for(const n of small.items)expect(full.items.some(f=>f.id===n.id),n.id).toBe(true);
   for(const graph of [small,full])for(const n of graph.items){if(!n.parentId)continue;const p=graph.items.find(p=>p.id===n.parentId)!;expect(p,n.id).toBeDefined();expect(n.x).toBeGreaterThanOrEqual(0);expect(n.y).toBeGreaterThanOrEqual(0);expect(n.x+(n.width??250),n.id).toBeLessThanOrEqual(p.width!);expect(n.y+(n.height??220),n.id).toBeLessThanOrEqual(p.height!);}
  });
 }
 it('CDC 原理保留两侧时钟域与返回通道',()=>{const g=internalHierarchy('ui_async_bridge')!.full;expect(g.items.find(n=>n.id==='ui_async_bridge-principle-0')?.parentId).toBe('clock100');expect(g.items.find(n=>n.id==='ui_async_bridge-principle-2')?.parentId).toBe('clock300');expect(g.links.some(e=>e.target==='ui_async_bridge-principle-0')).toBe(true);});
 it('Scratch 外置，RMW 双向且 M 与第二遍数据分别进入量化核',()=>{const g=hierarchy('overview').full;expect(g.items.find(n=>n.id==='scratch')?.parentId).toBeUndefined();expect(g.links.find(e=>e.source==='accum_engine'&&e.target==='scratch')?.bidirectional).toBe(true);for(const source of ['scratch','absmax_quant'])expect(g.links.some(e=>e.source===source&&e.target==='quant_core')).toBe(true);});
 it('两种 DDR 的正交路径均避开无关叶节点',()=>{for(const native of [false,true]){const g=projectHierarchy(hierarchy('system',native),2);for(const e of g.links){const path=e.points??[];for(let i=1;i<path.length;i++)for(const n of g.items){if(n.group||n.id===e.source||n.id===e.target)continue;const p=absolute(n,g.items);expect(crosses(path[i-1],path[i],{...p,w:n.width!,h:n.height!}),e.source+'>'+e.target+' crosses '+n.id).toBe(false);}}}});
});
