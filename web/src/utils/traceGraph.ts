import type {GraphItem,GraphLink} from '../types';

export type TraceOperation='read-request'|'read-response'|'write'|'compute'|'control'|'interrupt'|'state-transition';
export interface TraceTransfer {edgeId:string;direction:'forward'|'reverse'}
export interface TraceStep {
  id:string;title:string;description:string;phase:string;operation:TraceOperation;
  sourceNodeIds:string[];targetNodeIds:string[];transfers:TraceTransfer[];
  dataFormat?:string;dataSize?:string;condition?:string;formula?:string;
  wireLabel?:string;
  rtlRefs:{module:string;line:number}[];dependsOn:string[];
  parallelGroup?:string;repeat?:string;
}
export interface ExecutionTrace {id:string;title:string;steps:TraceStep[];note?:string}
export interface TraceVisual {
  enabled:boolean;stepId?:string;playing:boolean;speed:number;follow:boolean;
  wireLabel?:string;
  sources:string[];targets:string[];edges:Record<string,'forward'|'reverse'>;
  completedNodes:string[];completedEdges:string[];
}
/** Semantic identity, independent of edge array order, coordinates and routing. */
export function traceEdgeId(e:GraphLink){return JSON.stringify([e.logicalSource??e.source,e.logicalTarget??e.target,e.kind??'event',e.label??'']);}
export function traceIds(e:GraphLink){return e.traceIds??[traceEdgeId(e)];}
export function traceVisual(enabled:boolean,steps:TraceStep[],index:number,history:boolean,playing:boolean,speed:number,follow:boolean,map=(id:string)=>id):TraceVisual {
  const current=steps[index],past=history?steps.slice(0,index):[];
  return {enabled,stepId:current?.id,wireLabel:current?.wireLabel,playing,speed,follow,
    sources:[...new Set((current?.sourceNodeIds??[]).map(map))],targets:[...new Set((current?.targetNodeIds??[]).map(map))],
    edges:Object.fromEntries(current?.transfers.map(t=>[t.edgeId,t.direction])??[]),
    completedNodes:[...new Set(past.flatMap(s=>[...s.sourceNodeIds,...s.targetNodeIds]).map(map))],
    completedEdges:[...new Set(past.flatMap(s=>s.transfers.map(t=>t.edgeId)))]};
}
export function nodeTraceRole(id:string,v?:TraceVisual){
  if(!v?.enabled)return '';
  if(v.sources.includes(id)&&v.targets.includes(id))return 'compute';
  if(v.sources.includes(id))return 'source';
  if(v.targets.includes(id))return 'target';
  return v.completedNodes.includes(id)?'completed':'pending';
}
export function edgeTraceState(e:GraphLink,v?:TraceVisual):{state:string;direction?:'forward'|'reverse'} {
  if(!v?.enabled)return {state:''};
  for(const id of traceIds(e))if(v.edges[id])return {state:'current',direction:v.edges[id]};
  return {state:traceIds(e).some(id=>v.completedEdges.includes(id))?'completed':'pending'};
}
/** A merged L1 wire can represent both passes: show the current semantic label
 * inside its existing box, without changing path, box size or label position. */
export function traceEdgeLabel(e:GraphLink,v?:TraceVisual){return v?.enabled&&traceIds(e).length>1&&edgeTraceState(e,v).state==='current'?v.wireLabel:undefined;}
export function traceBounds(items:GraphItem[],ids:string[]){
  const pos=(n:GraphItem):{x:number;y:number}=>{const p=items.find(p=>p.id===n.parentId),a=p?pos(p):{x:0,y:0};return{x:a.x+n.x,y:a.y+n.y};};
  const ns=items.filter(n=>ids.includes(n.id));if(!ns.length)return;
  const boxes=ns.map(n=>({...pos(n),w:n.width??250,h:n.height??220}));
  const x=Math.min(...boxes.map(n=>n.x)),y=Math.min(...boxes.map(n=>n.y));
  return{x,y,width:Math.max(...boxes.map(n=>n.x+n.w))-x,height:Math.max(...boxes.map(n=>n.y+n.h))-y};
}
