import {useLayoutEffect,useState} from 'react';
import type {RefObject} from 'react';
import type {ReactFlowState} from '@xyflow/react';
import type {GraphItem,GraphLink} from '../types';
import type {GraphGeometry,MeasuredNode} from './graphRouting';

export const nodeLayoutKey=(n:GraphItem)=>JSON.stringify([n.id,n.x,n.y,n.parentId,n.width,n.height,n.ports]);
/** Readiness describes structural completeness, not equality with guessed border
 * coordinates. It is diagnostic; it never gates the entire edge collection. */
export function hasCurrentGeometry(items:GraphItem[],geometry:GraphGeometry){
 return items.every(n=>{
  const m=geometry.get(n.id);if(!m||m.layoutKey&&m.layoutKey!==nodeLayoutKey(n))return false;
  if(![m.x,m.y,m.width,m.height].every(Number.isFinite)||m.width<=0||m.height<=0)return false;
  return(n.ports??[]).every(p=>m.ports.some(h=>h.id===p.id&&h.direction===p.direction&&h.side===p.side&&Number.isFinite(h.x)&&Number.isFinite(h.y)));
 });
}
/** React Flow measurements trigger a DOM read; their coordinates are not mixed
 * with ResizeObserver/CSS pixels. Include unconnected containers as well. */
export function measuredGraphSnapshot(state:ReactFlowState){
 return JSON.stringify([...state.nodeLookup].map(([id,n])=>[id,n.position,n.measured,n.internals.positionAbsolute,n.internals.handleBounds]));
}
/** The SVG frame lives in ViewportPortal. Its inverse screen matrix handles the
 * complete chain: parent positions, pan/zoom, CSS zoom and fractional pixels. */
export function readMeasuredGraph(root:HTMLElement,frame:SVGGElement,items:GraphItem[]):GraphGeometry{
 const matrix=frame.getScreenCTM();if(!matrix||!matrix.a||!matrix.d)return new Map();const inverse=matrix.inverse();
 const world=(x:number,y:number)=>{const p=new DOMPoint(x,y).matrixTransform(inverse);return{x:Math.round(p.x*10000)/10000,y:Math.round(p.y*10000)/10000};};
 const geometry:GraphGeometry=new Map();
 for(const item of items){
  const host=root.querySelector<HTMLElement>('.react-flow__node[data-id="'+CSS.escape(item.id)+'"]'),body=host?.querySelector<HTMLElement>('.hardware-node');
  if(!host||body?.dataset.nodeLayout!==nodeLayoutKey(item))continue;
  const rect=host.getBoundingClientRect(),a=world(rect.left,rect.top),b=world(rect.right,rect.bottom);
  if(b.x<=a.x||b.y<=a.y)continue;
  const ports:MeasuredNode['ports']=[];
  for(const p of item.ports??[]){
   const h=body.querySelector<HTMLElement>('.react-flow__handle.'+(p.direction==='input'?'target':'source')+'[data-handleid="'+CSS.escape(p.id)+'"]');
   if(!h||h.dataset.portSide!==p.side)continue;
   const r=h.getBoundingClientRect(),point=world(p.side==='left'?r.left:p.side==='right'?r.right:r.left+r.width/2,p.side==='top'?r.top:p.side==='bottom'?r.bottom:r.top+r.height/2);
   ports.push({id:p.id,direction:p.direction,side:p.side,...point});
  }
  geometry.set(item.id,{...a,width:b.x-a.x,height:b.y-a.y,layoutKey:nodeLayoutKey(item),ports});
 }
 return geometry;
}
/** An edge's own SVG frame remains usable while the shared frame is mounting.
 * This keeps temporary paths on real Handles even with CSS/page scaling. */
export function readEdgeEndpoints(root:HTMLElement,frame:SVGGElement,edge:GraphLink){
 const matrix=frame.getScreenCTM();if(!matrix)return;const inverse=matrix.inverse();
 const ends=(['source','target'] as const).map(end=>{
  const node=root.querySelector<HTMLElement>('.react-flow__node[data-id="'+CSS.escape(edge[end])+'"]');
  const h=node?.querySelector<HTMLElement>('.react-flow__handle.'+(end==='source'?'source':'target')+'[data-handleid="'+CSS.escape(edge[end==='source'?'sourceHandle':'targetHandle']??'')+'"]');
  if(!h)return;const side=h.dataset.portSide as 'left'|'right'|'top'|'bottom',r=h.getBoundingClientRect();
  const p=new DOMPoint(side==='left'?r.left:side==='right'?r.right:r.left+r.width/2,side==='top'?r.top:side==='bottom'?r.bottom:r.top+r.height/2).matrixTransform(inverse);
  return{x:p.x,y:p.y,side};
 });
 return ends[0]&&ends[1]?{source:ends[0],target:ends[1]}:undefined;
}
/** CSS/SVG matrix round trips can differ by a few ten-thousandths when a
 * viewport pans or a trace badge mounts. Keep the last route for that noise;
 * real size/Handle changes still publish a fresh measured snapshot. */
export function sameMeasuredGeometry(a:GraphGeometry,b:GraphGeometry){
 if(a.size!==b.size)return false;
 const near=(x:number,y:number)=>Math.abs(x-y)<.002;
 for(const [id,n] of a){const m=b.get(id);if(!m||n.layoutKey!==m.layoutKey||!near(n.x,m.x)||!near(n.y,m.y)||!near(n.width,m.width)||!near(n.height,m.height)||n.ports.length!==m.ports.length)return false;
  if(n.ports.some((p,i)=>{const q=m.ports[i];return p.id!==q.id||p.direction!==q.direction||p.side!==q.side||!near(p.x,q.x)||!near(p.y,q.y);}))return false;
 }return true;
}
export function useMeasuredGraph(items:GraphItem[],layoutKey:string,trigger:string,root:RefObject<HTMLDivElement|null>,frame:RefObject<SVGGElement|null>){
 const [snapshot,setSnapshot]=useState({layoutKey:'',json:'[]'});
 useLayoutEffect(()=>{
  let alive=true,request=0;
  const measure=()=>{request=0;if(!alive||!root.current||!frame.current)return;const next=readMeasuredGraph(root.current,frame.current,items),json=JSON.stringify([...next]);setSnapshot(old=>old.layoutKey===layoutKey&&(old.json===json||sameMeasuredGeometry(new Map(JSON.parse(old.json)),next))?old:{layoutKey,json});};
  const schedule=()=>{if(!request)request=requestAnimationFrame(measure);};
  const mutation=new MutationObserver(schedule),resize=new ResizeObserver(schedule);
  if(root.current){mutation.observe(root.current,{subtree:true,childList:true,attributes:true,attributeFilter:['style','class','data-node-layout','data-handleid']});resize.observe(root.current);}
  const pageStyle=new MutationObserver(schedule);pageStyle.observe(document.documentElement,{attributes:true,attributeFilter:['style','class']});
  document.fonts.ready.then(schedule);document.fonts.addEventListener('loadingdone',schedule);window.addEventListener('resize',schedule);measure();schedule();
  return()=>{alive=false;cancelAnimationFrame(request);mutation.disconnect();pageStyle.disconnect();resize.disconnect();document.fonts.removeEventListener('loadingdone',schedule);window.removeEventListener('resize',schedule);};
 },[items,layoutKey,trigger,root,frame]);
 return snapshot.layoutKey===layoutKey?snapshot.json:'[]';
}
