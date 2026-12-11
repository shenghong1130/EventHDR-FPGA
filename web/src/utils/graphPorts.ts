import type {GraphItem,GraphLink,GraphPort} from '../types';

export const NODE_WIDTH=250, NODE_HEIGHT=220, HANDLE_RADIUS=3, PORT_LEAD=24;
export type Side=GraphPort['side'];
export const normals:Record<Side,{x:number;y:number}>={left:{x:-1,y:0},right:{x:1,y:0},top:{x:0,y:-1},bottom:{x:0,y:1}};
export const npuPorts:GraphPort[]=[
 {id:'event-input',direction:'input',side:'left',offset:.32,label:'Event Input · 逻辑消费关系',kind:'event'},
 {id:'ldr-input',direction:'input',side:'left',offset:.72,label:'LDR Input · 逻辑消费关系',kind:'aps'},
];
export function absolutePosition(n:GraphItem,items:GraphItem[]):{x:number;y:number}{
 const parent=items.find(p=>p.id===n.parentId),p=parent?absolutePosition(parent,items):{x:0,y:0};return{x:p.x+n.x,y:p.y+n.y};
}
const legacy:Record<string,{side:Side;offset?:number}>={
 'left-in':{side:'left'},left:{side:'left'},right:{side:'right'},top:{side:'top'},'top-out':{side:'top'},bottom:{side:'bottom'},'bottom-in':{side:'bottom'},
 'irq-out':{side:'right',offset:.2},axi0:{side:'right',offset:.8},axi1:{side:'right',offset:.2},axi2:{side:'right',offset:.5},
};
/** Bind every edge to typed, named Handles. No default/first-handle lookup. */
export function bindGraphPorts(items:GraphItem[],links:GraphLink[]){
 const nodes=items.map(n=>({...n,ports:n.id==='npu'?npuPorts.map(p=>({...p})):(n.ports??[]).map(p=>({...p}))}));
 const requests=new Map<string,{edge:number;end:'source'|'target';side:Side;port:GraphPort}[]>();
 const bound=links.map((e,index)=>{
  const source=nodes.find(n=>n.id===e.source),target=nodes.find(n=>n.id===e.target);if(!source||!target)return{...e};
  const a=absolutePosition(source,nodes),b=absolutePosition(target,nodes),dx=b.x-a.x;
  // Vertical/control/storage pins are explicit. A nearly equal X coordinate
  // alone must not choose a top pin buried in its parent's title band.
  const sides:Side[]=dx>=0?['right','left']:['left','right'];
  const ids=([source,target] as const).map((n,end)=>{
   const direction=end===0?'output':'input',field=end===0?'source':'target';
   let requested=end===0?e.sourceHandle:e.targetHandle;
   if(n.id==='npu'&&end===1)requested=e.source==='ldr'||e.kind==='aps'?'ldr-input':'event-input';
   const existing=n.ports.find(p=>p.id===requested&&p.direction===direction);
   if(existing)return existing.id;
   const old=requested?legacy[requested]:undefined,side=old?.side??sides[end];
   const id=old?direction+'-'+requested:direction+'-'+side+'-'+index;
   let port=n.ports.find(p=>p.id===id&&p.direction===direction);
   if(!port){port={id,direction,side,offset:old?.offset??.5,label:e.label,kind:e.kind};n.ports.push(port);}
   // Explicit legacy bus pins keep their defined offset; unnamed connections
   // receive separate, evenly spaced pins instead of sharing the first Handle.
   if(!old){const key=n.id+'|'+side;const list=requests.get(key)??[];list.push({edge:index,end:field,side,port});requests.set(key,list);}
   return id;
  });
  return{...e,sourceHandle:ids[0],targetHandle:ids[1]};
 });
 for(const list of requests.values())list.forEach((r,i)=>{r.port.offset=list.length===1?.5:.18+.64*i/(list.length-1);});
 // Small row/height differences must not turn a straight data connection into
 // a 2 px dogleg. Align automatic pins within their existing node boundaries.
 for(const e of bound){
  const a=nodes.find(n=>n.id===e.source),b=nodes.find(n=>n.id===e.target);if(!a||!b)continue;
  const p=a.ports.find(p=>p.id===e.sourceHandle),q=b.ports.find(p=>p.id===e.targetHandle);
  if(!p||!q||!/^output-(left|right)-\d+$/.test(p.id)||!/^input-(left|right)-\d+$/.test(q.id))continue;
  const ap=absolutePosition(a,nodes),bp=absolutePosition(b,nodes),ah=a.height??NODE_HEIGHT,bh=b.height??NODE_HEIGHT;
  const ay=ap.y+Math.round(ah*(p.offset??.5)),by=bp.y+Math.round(bh*(q.offset??.5));
  if(Math.abs(ay-by)<24){const y=Math.round((ay+by)/2);p.offset=(y-ap.y)/ah;q.offset=(y-bp.y)/bh;}
 }
 // Retain only connected pins, plus the NPU's two declared logical inputs.
 for(const n of nodes)if(n.id!=='npu')n.ports=n.ports.filter(p=>bound.some(e=>e.source===n.id&&e.sourceHandle===p.id||e.target===n.id&&e.targetHandle===p.id));
 return{items:nodes,links:bound};
}
export function portPosition(n:GraphItem,items:GraphItem[],port:GraphPort){
 const p=absolutePosition(n,items),w=n.width??NODE_WIDTH,h=n.height??NODE_HEIGHT,t=port.offset??.5,v=normals[port.side];
 const center=port.side==='left'?{x:p.x,y:p.y+Math.round(h*t)}:port.side==='right'?{x:p.x+w,y:p.y+Math.round(h*t)}:port.side==='top'?{x:p.x+Math.round(w*t),y:p.y}:{x:p.x+Math.round(w*t),y:p.y+h};
 return{x:center.x+v.x*HANDLE_RADIUS,y:center.y+v.y*HANDLE_RADIUS};
}
