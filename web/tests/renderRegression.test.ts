import {describe,it,expect} from 'vitest';
import {bindGraphPorts,portPosition} from '../src/utils/graphPorts';
import {hasCurrentGeometry,nodeLayoutKey} from '../src/utils/measuredGraph';
import {resolveMeasuredRoutes} from '../src/utils/routeState';
import type {RouteCache} from '../src/utils/routeState';
import type {GraphGeometry} from '../src/utils/graphRouting';
function fixture(){
 const g=bindGraphPorts([{id:'a',title:'a',x:0,y:100,width:200,height:200},{id:'b',title:'b',x:500,y:100,width:200,height:200},{id:'c',title:'c',x:500,y:500,width:200,height:200}],[{source:'a',target:'b',label:'AXIS'},{source:'a',target:'c',label:'data'}]);
 const geometry:GraphGeometry=new Map(g.items.map(n=>[n.id,{x:n.x,y:n.y,width:200,height:200,layoutKey:nodeLayoutKey(n),ports:n.ports!.map(p=>({...p,...portPosition(n,g.items,p)}))}]));
 return{...g,geometry,cache:{layoutKey:'',links:new Map()} as RouteCache};
}
describe('per-edge measured rendering and layout-scoped recovery',()=>{
 it('accepts finite measured fractional coordinates without comparing guessed Handle centres',()=>{
  const g=fixture();g.geometry.get('a')!.ports[0].y+=.375;
  expect(hasCurrentGeometry(g.items,g.geometry)).toBe(true);
  const r=resolveMeasuredRoutes(g.items,g.links,g.geometry,'one',g.cache);
  expect(r.links).toHaveLength(2);expect(r.links.every(e=>e.routeState==='precise')).toBe(true);
  expect(r.links[0].routePoints![0].y).toBe(g.geometry.get('a')!.ports[0].y);
 });
 it('keeps other precise edges and this layout history when one endpoint is temporarily unmeasured',()=>{
  const g=fixture();resolveMeasuredRoutes(g.items,g.links,g.geometry,'one',g.cache);g.geometry.delete('c');
  expect(hasCurrentGeometry(g.items,g.geometry)).toBe(false);
  const r=resolveMeasuredRoutes(g.items,g.links,g.geometry,'one',g.cache);
  expect(r.links.map(e=>e.routeState)).toEqual(['precise','retained']);expect(r.links).toHaveLength(g.links.length);
  expect(r.diagnostics[0].message).toContain('c:');
 });
 it('does not reuse routes from another topology or layout',()=>{
  const g=fixture();resolveMeasuredRoutes(g.items,g.links,g.geometry,'one',g.cache);g.geometry.delete('c');
  const r=resolveMeasuredRoutes(g.items,g.links,g.geometry,'changed-layout',g.cache);
  expect(r.links.map(e=>e.routeState)).toEqual(['precise','temporary']);expect(r.links[1].routePoints).toBeUndefined();
 });
 it('preserves expected edges before any measurement and diagnoses each missing Handle',()=>{
  const g=fixture(),r=resolveMeasuredRoutes(g.items,g.links,new Map(),'one',g.cache);
  expect(r.links).toHaveLength(2);expect(r.links.every(e=>e.routeState==='temporary')).toBe(true);expect(r.diagnostics).toHaveLength(2);
 });
 it('rejects structurally stale node data rather than relying on pixel tolerances',()=>{
  const g=fixture();g.geometry.get('a')!.layoutKey='previous-layout';expect(hasCurrentGeometry(g.items,g.geometry)).toBe(false);
 });
});
