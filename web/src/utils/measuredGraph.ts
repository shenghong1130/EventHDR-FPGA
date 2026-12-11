import type {ReactFlowState} from '@xyflow/react';
import type {MeasuredNode} from './graphRouting';
import type {Side} from './graphPorts';
import {absolutePosition,portPosition} from './graphPorts';
import type {GraphItem} from '../types';
import type {GraphGeometry} from './graphRouting';
/** Layout/port switches briefly retain the previous React Flow measurements.
 * Wait for one complete, current snapshot before routing; never mix layouts. */
export function hasCurrentGeometry(items:GraphItem[],geometry:GraphGeometry){
 return items.every(n=>{
  const m=geometry.get(n.id),p=absolutePosition(n,items);
  if(!m||Math.abs(m.x-p.x)>.1||Math.abs(m.y-p.y)>.1)return false;
  return (n.ports??[]).every(port=>{
   const h=m.ports.find(h=>h.id===port.id&&h.direction===port.direction&&h.side===port.side);
   const expected=portPosition({...n,parentId:undefined,x:m.x,y:m.y,width:m.width,height:m.height},[],port);
   // The normal coordinate includes the DOM Handle's own border/rounding;
   // preserve that measured value. Only its offset along the side is modeled.
   return h&&(port.side==='left'||port.side==='right'?Math.abs(h.y-expected.y):Math.abs(h.x-expected.x))<.1;
  });
 });
}
/** Subscribe only to geometry/Handle bounds, never viewport, selection or zoom.
 * Points use the same outer Handle edge as React Flow's getEdgePosition. */
export function measuredGraphSnapshot(state:ReactFlowState){
 const entries:[string,MeasuredNode][]=[];
 for(const [id,n] of state.nodeLookup){
  if(!n.measured.width||!n.measured.height)continue;
  const p=n.internals.positionAbsolute,ports:MeasuredNode['ports']=[];
  for(const type of ['source','target'] as const)for(const h of n.internals.handleBounds?.[type]??[]){
   if(!h.id)continue;const side=h.position as Side;
   ports.push({id:h.id,side,direction:type==='source'?'output':'input',x:p.x+h.x+(side==='right'?h.width:side==='left'?0:h.width/2),y:p.y+h.y+(side==='bottom'?h.height:side==='top'?0:h.height/2)});
  }
  entries.push([id,{...p,width:n.measured.width,height:n.measured.height,ports}]);
 }
 return JSON.stringify(entries);
}
