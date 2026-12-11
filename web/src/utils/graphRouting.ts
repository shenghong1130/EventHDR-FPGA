import type { GraphItem, GraphLink } from "../types";
export interface Point { x: number; y: number }
export interface Rect { x: number; y: number; w: number; h: number }
export function absolute(item: GraphItem, items: GraphItem[]): Point {
  const parent=items.find(n=>n.id===item.parentId);
  const p=parent?absolute(parent,items):{x:0,y:0};
  return {x:item.x+p.x,y:item.y+p.y};
}
export function inside(p: Point,r: Rect) { return p.x>r.x+.1&&p.x<r.x+r.w-.1&&p.y>r.y+.1&&p.y<r.y+r.h-.1; }
export function crosses(a: Point,b: Point,r: Rect) {
  if(a.x===b.x) return a.x>r.x+.1&&a.x<r.x+r.w-.1&&Math.max(a.y,b.y)>r.y+.1&&Math.min(a.y,b.y)<r.y+r.h-.1;
  if(a.y===b.y) return a.y>r.y+.1&&a.y<r.y+r.h-.1&&Math.max(a.x,b.x)>r.x+.1&&Math.min(a.x,b.x)<r.x+r.w-.1;
  return true;
}
function simplify(points: Point[]) {
  const out:Point[]=[];
  for(const p of points){
    if(out.length&&out.at(-1)!.x===p.x&&out.at(-1)!.y===p.y)continue;
    while(out.length>1){const a=out.at(-2)!,b=out.at(-1)!;if((a.x===b.x&&b.x===p.x)||(a.y===b.y&&b.y===p.y))out.pop();else break;}
    out.push(p);
  }return out;
}
// Orthogonal visibility grid. Vertices are obstacle margins and terminal channels;
// paths cannot cross unrelated nodes or group title bands.
function findPath(start:Point,end:Point,obstacles:Rect[],margin:number):Point[]{
  const xs=[...new Set([start.x,end.x,...obstacles.flatMap(r=>[r.x-margin,r.x+r.w+margin])])].sort((a,b)=>a-b);
  const ys=[...new Set([start.y,end.y,...obstacles.flatMap(r=>[r.y-margin,r.y+r.h+margin])])].sort((a,b)=>a-b);
  const width=xs.length,key=(x:number,y:number)=>y*width+x;
  const sx=xs.indexOf(start.x),sy=ys.indexOf(start.y),ex=xs.indexOf(end.x),ey=ys.indexOf(end.y);
  const from=key(sx,sy),goal=key(ex,ey),dist=new Map<number,number>([[from,0]]),prev=new Map<number,number>();
  const queue:[number,number][]=[[from,0]],visited=new Set<number>();
  while(queue.length){
    queue.sort((a,b)=>b[1]-a[1]);const [id]=queue.pop()!;
    if(visited.has(id))continue;visited.add(id);
    if(id===goal){const path:Point[]=[];let k:number|undefined=id;while(k!==undefined){path.push({x:xs[k%width],y:ys[Math.floor(k/width)]});k=prev.get(k);}return simplify(path.reverse());}
    const x=id%width,y=Math.floor(id/width),p={x:xs[x],y:ys[y]};
    for(const [nx,ny] of [[x-1,y],[x+1,y],[x,y-1],[x,y+1]]){
      if(nx<0||ny<0||nx>=xs.length||ny>=ys.length)continue;
      const q={x:xs[nx],y:ys[ny]},next=key(nx,ny);
      if(visited.has(next)||obstacles.some(r=>inside(q,r)||crosses(p,q,r)))continue;
      const cost=dist.get(id)!+Math.abs(q.x-p.x)+Math.abs(q.y-p.y);
      if(cost<(dist.get(next)??Infinity)){dist.set(next,cost);prev.set(next,id);queue.push([next,cost+Math.abs(q.x-end.x)+Math.abs(q.y-end.y)]);}
    }
  }
  // Endpoints on enclosing boundaries can share a title corner; keep orthogonal.
  return [start,{x:start.x,y:Math.min(start.y,end.y)-margin}, {x:end.x,y:Math.min(start.y,end.y)-margin},end];
}
function terminal(n:GraphItem,items:GraphItem[],side:string):Point {
  const p=absolute(n,items),w=n.width??280,h=n.height??240;
  if(side==="top"||side==="top-out")return{x:p.x+w/2,y:p.y};
  if(side==="bottom"||side==="bottom-in")return{x:p.x+w/2,y:p.y+h};
  if(side==="left"||side==="left-in")return{x:p.x,y:p.y+h/2};
  return{x:p.x+w,y:p.y+h/2};
}
export function routeGraph(items:GraphItem[],links:GraphLink[]):GraphLink[]{
  const labels:Rect[]=[];
  return links.map((edge,index)=>{
    const source=items.find(n=>n.id===edge.source),target=items.find(n=>n.id===edge.target);
    if(!source||!target)return edge;
    const a=absolute(source,items),b=absolute(target,items),dx=b.x-a.x,dy=b.y-a.y;
    const horizontal=Math.abs(dx)>=Math.abs(dy);
    const sh=edge.sourceHandle??(horizontal?(dx>=0?undefined:"left"):(dy>=0?"bottom":"top-out"));
    const th=edge.targetHandle??(horizontal?(dx>=0?undefined:"right"):(dy>=0?"top":"bottom-in"));
    const start=terminal(source,items,sh??"right"),end=terminal(target,items,th??"left");
    const margin=20+(index%5)*5;
    const obstacles=items.filter(n=>n.id!==source.id&&n.id!==target.id).map(n=>{
      const p=absolute(n,items);return{x:p.x-8,y:p.y-8,w:(n.width??280)+16,h:n.group?62:(n.height??240)+16};
    });
    const points=findPath(start,end,obstacles,margin);
    const candidates=points.slice(1).map((p,i)=>({a:points[i],b:p,length:Math.abs(p.x-points[i].x)+Math.abs(p.y-points[i].y)})).sort((a,b)=>b.length-a.length);
    let lx=(start.x+end.x)/2,ly=(start.y+end.y)/2-24;
    // Reserve the maximum rendered label bounds, including Chinese glyphs,
    // wrapping and padding. Short gaps use an adjacent free annotation band.
    const labelWidth=210, labelHeight=48;
    let found=false;
    for(const segment of candidates){
      for(const offset of [-32,36,-72,76,-120,124,-170,174,-230,234,-300,304,-400,404,-520,524,-680,684]){
        const x=(segment.a.x+segment.b.x)/2+(segment.a.x===segment.b.x?labelWidth/2+12:0);
        const y=(segment.a.y+segment.b.y)/2+offset;
        const rect={x:x-labelWidth/2,y:y-labelHeight/2,w:labelWidth,h:labelHeight};
        const overlap=(r:Rect)=>rect.x<r.x+r.w&&rect.x+rect.w>r.x&&rect.y<r.y+r.h&&rect.y+rect.h>r.y;
        const nodeBoxes=items.map(n=>{const p=absolute(n,items);return{x:p.x,y:p.y,w:n.width??280,h:n.group?55:n.height??240};});
        if(!nodeBoxes.some(overlap)&&!labels.some(overlap)){lx=x;ly=y;labels.push(rect);found=true;break;}
      }if(found)break;
    }
    return {...edge,sourceHandle:sh,targetHandle:th,points:points.slice(1,-1),labelX:lx,labelY:ly};
  });
}
