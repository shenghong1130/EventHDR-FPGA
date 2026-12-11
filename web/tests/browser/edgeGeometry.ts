/** Runs inside the browser; all coordinates are checked against actual DOM
 * Handles, not duplicated graph-model endpoints. Also used for screenshot QA. */
export function auditEdges(root:Element){
 const issues:string[]=[],stats={expected:0,edges:0,paths:0,labels:0,markers:0,internalEndpointDeltaMax:0,npu:[] as {source:string;handle:string;side:string;y:number;color:string}[]};
 const diagram=root.matches('.engineering-diagram')?root:root.querySelector('.engineering-diagram');
 const identity={caption:diagram?.querySelector('.diagram-toolbar>span')?.textContent??'',level:diagram?.closest('[data-graph-level]')?.getAttribute('data-graph-level')??'',hierarchy:diagram?.closest('[data-hierarchy]')?.getAttribute('data-hierarchy')??''};
 const expected: {id:string;source:string;target:string;sourceHandle:string;targetHandle:string;bidirectional:boolean}[]=JSON.parse(diagram?.getAttribute('data-expected-edges')??'[]');stats.expected=expected.length;
 if(!expected.length)issues.push('Missing non-empty graph edge manifest');
 for(const e of expected){
  const matches=root.querySelectorAll('.react-flow__edge[data-id="'+CSS.escape(e.id)+'"]');
  if(matches.length!==1){issues.push(e.id+': expected edge missing/duplicated');continue;}
  const edge=matches[0],binding=edge.querySelector<SVGGElement>('.port-routed-edge'),path=edge.querySelector<SVGPathElement>('.react-flow__edge-path');
  if(!path){issues.push(e.id+': expected visible SVG path missing');continue;}stats.paths++;
  const style=getComputedStyle(path);let hidden=false;
  for(let parent:Element|null=path;parent&&parent!==diagram;parent=parent.parentElement){const s=getComputedStyle(parent);if(s.display==='none'||s.visibility==='hidden'||Number(s.opacity)===0)hidden=true;}
  if(hidden||style.stroke==='none'||path.getTotalLength()<=0)issues.push(e.id+': path is not renderable');
  if(binding?.dataset.sourceHandle!==e.sourceHandle||binding.dataset.targetHandle!==e.targetHandle)issues.push(e.id+': incorrect graph Handle binding');
  if(edge.getAttribute('aria-label')!=='Edge from '+e.source+' to '+e.target)issues.push(e.id+': incorrect graph endpoints');
  const requiredMarkers=binding?.dataset.traceState==='current'?(binding.dataset.traceDirection==='reverse'?['marker-start']:['marker-end']):e.bidirectional?['marker-start','marker-end']:['marker-end'];
  for(const attr of requiredMarkers)if(!path.getAttribute(attr))issues.push(e.id+': required '+attr+' missing');
 }
 if(root.querySelectorAll('.react-flow__edge').length!==expected.length)issues.push('Actual edge count differs from graph manifest');
 const normals:Record<string,{x:number;y:number}>={left:{x:-1,y:0},right:{x:1,y:0},top:{x:0,y:-1},bottom:{x:0,y:1}};
 const nodes=[...root.querySelectorAll<HTMLElement>('.react-flow__node')].map(n=>({id:n.dataset.id!,r:n.getBoundingClientRect(),group:!!n.querySelector('.hardware-container'),heading:n.querySelector('.hardware-node-heading')?.getBoundingClientRect()}));
 const paths=new Map<string,SVGPathElement>();
 const overlap=(a:DOMRect,b:DOMRect)=>a.left<b.right-1&&a.right>b.left+1&&a.top<b.bottom-1&&a.bottom>b.top+1;
 for(const edge of root.querySelectorAll('.react-flow__edge')){
  const endpoints=edge.getAttribute('aria-label')?.match(/Edge from (.+) to (.+)/),binding=edge.querySelector<SVGGElement>('.port-routed-edge'),path=edge.querySelector<SVGPathElement>('.react-flow__edge-path');
  if(!endpoints)continue;stats.edges++;const name=endpoints[1]+' → '+endpoints[2];
  if(!path||!binding){issues.push(name+': missing rendered path');continue;}
  paths.set(binding.dataset.edgeId!,path);
  stats.internalEndpointDeltaMax=Math.max(stats.internalEndpointDeltaMax,Number(binding.dataset.internalEndpointDelta??0));
  const points=[...path.getAttribute('d')!.matchAll(/[ML]\s*(-?[\d.eE+-]+)[,\s]+(-?[\d.eE+-]+)/g)].map(m=>({x:Number(m[1]),y:Number(m[2])}));
  const matrix=path.getScreenCTM()!;if(points.length<2){issues.push(name+': invalid path');continue;}
  for(let index=0;index<2;index++){
   const node=nodes.find(n=>n.id===endpoints[index+1]),id=index?binding.dataset.targetHandle:binding.dataset.sourceHandle;
   const host=node&&root.querySelector<HTMLElement>('[data-id="'+CSS.escape(node.id)+'"]');
   const handle=host?.querySelector<HTMLElement>('.react-flow__handle.'+(index?'target':'source')+'[data-handleid="'+CSS.escape(id??'')+'"]');
   if(!handle){issues.push(name+': missing typed Handle '+id);continue;}
   const side=handle.dataset.portSide!,r=handle.getBoundingClientRect(),expected=side==='left'?{x:r.left,y:r.top+r.height/2}:side==='right'?{x:r.right,y:r.top+r.height/2}:side==='top'?{x:r.left+r.width/2,y:r.top}:{x:r.left+r.width/2,y:r.bottom};
   const end=path.getPointAtLength(index?path.getTotalLength():0),screen=new DOMPoint(end.x,end.y).matrixTransform(matrix);
   if(Math.hypot(screen.x-expected.x,screen.y-expected.y)>.3)issues.push(name+': endpoint misses '+id);
   const n=normals[side],a=index?points.at(-2)!:points[0],b=index?points.at(-1)!:points[1],v={x:b.x-a.x,y:b.y-a.y};
   if(Math.abs(v.x*n.y-v.y*n.x)>.05||(index?-1:1)*(v.x*n.x+v.y*n.y)<15.9)issues.push(name+': wrong/short port approach '+id);
   if(index&&endpoints[2]==='npu')stats.npu.push({source:endpoints[1],handle:id!,side,y:screen.y,color:getComputedStyle(path).stroke});
  }
  for(let i=1;i<points.length;i++){const a=points[i-1],b=points[i],length=Math.abs(a.x-b.x)+Math.abs(a.y-b.y);if(Math.min(Math.abs(a.x-b.x),Math.abs(a.y-b.y))>.05)issues.push(name+': diagonal segment');if(length<11.9)issues.push(name+': short fold '+length);}
  const width=parseFloat(getComputedStyle(path).strokeWidth);if(binding.dataset.traceState==='current'?width!==2.5:width!==1.75&&width!==2)issues.push(name+': inconsistent stroke '+width);
  for(const attr of ['marker-start','marker-end']){const url=path.getAttribute(attr);if(!url)continue;const id=url.match(/#([^'")]+)/)?.[1],marker=id&&document.getElementById(id);if(!marker||marker.getAttribute('markerUnits')!=='userSpaceOnUse'||Number(marker.getAttribute('markerWidth'))!==9||Number(marker.getAttribute('markerHeight'))!==8)issues.push(name+': inconsistent marker');else stats.markers++;}
  const length=path.getTotalLength();for(let d=0;d<=length;d+=Math.max(2,length/300)){const q=path.getPointAtLength(d),p=new DOMPoint(q.x,q.y).matrixTransform(matrix);
   for(const n of nodes){const r=n.group?n.heading:n.r;if(!r)continue;if(p.x>r.left+2&&p.x<r.right-2&&p.y>r.top+2&&p.y<r.bottom-2)issues.push(name+': crosses '+(n.group?'title ':'node ')+n.id);}
  }
 }
 const labels=[...root.querySelectorAll<HTMLElement>('.engineering-edge-label')];
 for(const label of labels){
  stats.labels++;const path=paths.get(label.dataset.edgeLabel!),name=label.getAttribute('aria-label')!,r=label.getBoundingClientRect();
  if(!path){issues.push(name+': detached label path');continue;}
  const m=path.getScreenCTM()!,inverse=m.inverse(),topLeft=new DOMPoint(r.left,r.top).matrixTransform(inverse),bottomRight=new DOMPoint(r.right,r.bottom).matrixTransform(inverse),points=[...path.getAttribute('d')!.matchAll(/[ML]\s*(-?[\d.eE+-]+)[,\s]+(-?[\d.eE+-]+)/g)].map(v=>({x:Number(v[1]),y:Number(v[2])}));
  let gap=Infinity;
  for(let i=1;i<points.length;i++){const a=points[i-1],b=points[i],dx=Math.max(Math.min(a.x,b.x)-bottomRight.x,topLeft.x-Math.max(a.x,b.x),0),dy=Math.max(Math.min(a.y,b.y)-bottomRight.y,topLeft.y-Math.max(a.y,b.y),0);gap=Math.min(gap,Math.hypot(dx,dy));}
  if(gap<5.9||gap>10.2)issues.push(name+': label/path distance '+gap);
  for(const n of nodes)if(overlap(r,n.group?n.heading!:n.r))issues.push(name+': overlaps '+n.id);
  for(const other of labels)if(other!==label&&overlap(r,other.getBoundingClientRect()))issues.push(name+': overlaps another label');
  // Label boxes must not cover another edge's arrow tip.
  for(const other of paths.values()){const q=other.getPointAtLength(other.getTotalLength()),p=new DOMPoint(q.x,q.y).matrixTransform(other.getScreenCTM()!);if(p.x>r.left&&p.x<r.right&&p.y>r.top&&p.y<r.bottom)issues.push(name+': covers an arrow');}
 }
 return{...identity,...stats,issues:[...new Set(issues)]};
}
