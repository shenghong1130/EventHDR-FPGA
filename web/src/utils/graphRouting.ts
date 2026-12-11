import type {GraphItem,GraphLink} from '../types';
import {absolutePosition,bindGraphPorts,NODE_WIDTH,NODE_HEIGHT,PORT_LEAD,normals,portPosition} from './graphPorts';
import type {Side} from './graphPorts';
import {edgeStyle} from './edgeStyle';
export interface Point {x:number;y:number}
export interface Rect {x:number;y:number;w:number;h:number}
export interface MeasuredNode {x:number;y:number;width:number;height:number;layoutKey?:string;ports:{id:string;direction:'input'|'output';side:Side;x:number;y:number}[]}
export type GraphGeometry=Map<string,MeasuredNode>;
export const absolute=absolutePosition;
const EPS=.01;
export function inside(p:Point,r:Rect){return p.x>r.x+EPS&&p.x<r.x+r.w-EPS&&p.y>r.y+EPS&&p.y<r.y+r.h-EPS;}
export function crosses(a:Point,b:Point,r:Rect){
 if(Math.abs(a.x-b.x)<EPS)return a.x>r.x+EPS&&a.x<r.x+r.w-EPS&&Math.max(a.y,b.y)>r.y+EPS&&Math.min(a.y,b.y)<r.y+r.h-EPS;
 if(Math.abs(a.y-b.y)<EPS)return a.y>r.y+EPS&&a.y<r.y+r.h-EPS&&Math.max(a.x,b.x)>r.x+EPS&&Math.min(a.x,b.x)<r.x+r.w-EPS;
 return true;
}
const distance=(a:Point,b:Point)=>Math.abs(a.x-b.x)+Math.abs(a.y-b.y);
export function simplify(points:Point[]){
 const out:Point[]=[];
 for(const p of points){
  if(out.length&&distance(out.at(-1)!,p)<EPS)continue;
  while(out.length>1){const a=out.at(-2)!,b=out.at(-1)!;
   // Merge continuing straight segments, never hide a reversal.
   if((Math.abs(a.x-b.x)<EPS&&Math.abs(b.x-p.x)<EPS&&(b.y-a.y)*(p.y-b.y)>=0)||(Math.abs(a.y-b.y)<EPS&&Math.abs(b.y-p.y)<EPS&&(b.x-a.x)*(p.x-b.x)>=0))out.pop();else break;
  }out.push(p);
 }return out;
}
interface Search {key:number;vertex:number;dir:number;run:number;cost:number;score:number}
class Heap {
 private items:Search[]=[];
 get length(){return this.items.length;}
 push(v:Search){let i=this.items.length;this.items.push(v);while(i){const p=(i-1)>>1;if(this.items[p].score<=v.score)break;this.items[i]=this.items[p];i=p;}this.items[i]=v;}
 pop(){const first=this.items[0],last=this.items.pop()!;if(this.items.length){let i=0;while(i*2+1<this.items.length){let c=i*2+1;if(c+1<this.items.length&&this.items[c+1].score<this.items[c].score)c++;if(this.items[c].score>=last.score)break;this.items[i]=this.items[c];i=c;}this.items[i]=last;}return first;}
}
const directions=[{x:1,y:0},{x:0,y:1},{x:-1,y:0},{x:0,y:-1}];
const directionIndex:Record<Side,number>={right:0,bottom:1,left:2,top:3};
function overlapLength(a:Point,b:Point,c:Point,d:Point){
 if(Math.abs(a.y-b.y)<EPS&&Math.abs(c.y-d.y)<EPS&&Math.abs(a.y-c.y)<EPS)return Math.max(0,Math.min(Math.max(a.x,b.x),Math.max(c.x,d.x))-Math.max(Math.min(a.x,b.x),Math.min(c.x,d.x)));
 if(Math.abs(a.x-b.x)<EPS&&Math.abs(c.x-d.x)<EPS&&Math.abs(a.x-c.x)<EPS)return Math.max(0,Math.min(Math.max(a.y,b.y),Math.max(c.y,d.y))-Math.max(Math.min(a.y,b.y),Math.min(c.y,d.y)));
 return 0;
}
/** Search between external port leads, with direction, minimum run and bend costs. */
function findPath(start:Point,end:Point,sourceSide:Side,targetSide:Side,obstacles:Rect[],occupied:Point[][],margin:number):Point[]|null{
 if(obstacles.some(r=>inside(start,r)||inside(end,r)))return null;
 const xs=[...new Set([start.x,end.x,...obstacles.flatMap(r=>[r.x-margin,r.x+r.w+margin])])].sort((a,b)=>a-b);
 const ys=[...new Set([start.y,end.y,...obstacles.flatMap(r=>[r.y-margin,r.y+r.h+margin])])].sort((a,b)=>a-b);
 const width=xs.length,vertex=(x:number,y:number)=>y*width+x;
 const origin=vertex(xs.indexOf(start.x),ys.indexOf(start.y)),goal=vertex(xs.indexOf(end.x),ys.indexOf(end.y));
 const key=(v:number,dir:number,run:number)=>v*52+dir*13+Math.min(12,Math.floor(run));
 const initial=key(origin,directionIndex[sourceSide],PORT_LEAD),heap=new Heap();
 const dist=new Map<number,number>([[initial,0]]),prev=new Map<number,number>(),visited=new Set<number>();
 heap.push({key:initial,vertex:origin,dir:directionIndex[sourceSide],run:PORT_LEAD,cost:0,score:distance(start,end)});
 while(heap.length){
  const current=heap.pop();if(visited.has(current.key))continue;visited.add(current.key);
  if(current.vertex===goal&&current.dir!==directionIndex[targetSide]&&(current.dir===(directionIndex[targetSide]+2)%4||current.run>=12)){
   const path:Point[]=[];let k:number|undefined=current.key;
   while(k!==undefined){const v=Math.floor(k/52);path.push({x:xs[v%width],y:ys[Math.floor(v/width)]});k=prev.get(k);}return simplify(path.reverse());
  }
  const x=current.vertex%width,y=Math.floor(current.vertex/width),p={x:xs[x],y:ys[y]};
  for(let dir=0;dir<4;dir++){
   if(dir===(current.dir+2)%4||dir!==current.dir&&current.run<12)continue;
   const nx=x+directions[dir].x,ny=y+directions[dir].y;if(nx<0||ny<0||nx>=xs.length||ny>=ys.length)continue;
   const q={x:xs[nx],y:ys[ny]};if(obstacles.some(r=>inside(q,r)||crosses(p,q,r)))continue;
   const length=distance(p,q),run=dir===current.dir?current.run+length:length,k=key(vertex(nx,ny),dir,run);
   if(visited.has(k))continue;
   let shared=0;for(const line of occupied)for(let j=1;j<line.length;j++)shared+=overlapLength(p,q,line[j-1],line[j]);
   const cost=current.cost+length+(dir===current.dir?0:28)+shared*1.5;
   if(cost<(dist.get(k)??Infinity)){dist.set(k,cost);prev.set(k,current.key);heap.push({key:k,vertex:vertex(nx,ny),dir,run,cost,score:cost+distance(q,end)});}
  }
 }return null;
}
function nodeRect(n:GraphItem,items:GraphItem[],geometry?:GraphGeometry):Rect{
 const m=geometry?.get(n.id),p=m??absolute(n,items);return{x:p.x,y:p.y,w:m?.width??n.width??NODE_WIDTH,h:m?.height??n.height??NODE_HEIGHT};
}
function endpoint(n:GraphItem,id:string,direction:'input'|'output',items:GraphItem[],geometry?:GraphGeometry){
 const port=n.ports?.find(p=>p.id===id&&p.direction===direction);if(!port)throw new Error('Missing typed port '+n.id+':'+id);
 const measured=geometry?.get(n.id)?.ports.find(p=>p.id===id&&p.direction===direction);
 return{point:measured?{x:measured.x,y:measured.y}:portPosition(n,items,port),side:measured?.side??port.side};
}
let context:CanvasRenderingContext2D|null|undefined;
function textWidth(text:string){
 if(context===undefined&&typeof document!=='undefined'){context=document.createElement('canvas').getContext('2d');if(context)context.font='12px '+(getComputedStyle(document.documentElement).getPropertyValue('--font-ui')||'Segoe UI, sans-serif');}
 return context?context.measureText(text).width:[...text].reduce((n,c)=>n+(c.charCodeAt(0)>255?12:7),0);
}
function formatLabel(text:string,maxWidth:number){
 const width=Math.max(24,maxWidth-12),lines:string[]=[];let remaining=text.replace(/\s+/g,' ').trim();
 while(remaining&&lines.length<2){
  if(textWidth(remaining)<=width){lines.push(remaining);remaining='';break;}
  let count=1;while(count<remaining.length&&textWidth(remaining.slice(0,count+1))<=width)count++;
  const prefix=remaining.slice(0,count),space=prefix.lastIndexOf(' '),underscore=prefix.lastIndexOf('_');
  if(space>0)count=space;else if(underscore>0)count=underscore+1;
  lines.push(remaining.slice(0,count).trim());remaining=remaining.slice(count).trimStart();
 }
 if(remaining){const last=lines.length-1;while(textWidth(lines[last]+'…')>width&&lines[last])lines[last]=lines[last].slice(0,-1);lines[last]+='…';}
 return{text:lines.join('\n'),width:Math.ceil(Math.max(...lines.map(textWidth),20))+12,height:lines.length*edgeStyle.labelLineHeight+6};
}
const overlaps=(a:Rect,b:Rect)=>a.x<b.x+b.w&&a.x+a.w>b.x&&a.y<b.y+b.h&&a.y+a.h>b.y;
function commonFrame(source:GraphItem,target:GraphItem,items:GraphItem[],geometry?:GraphGeometry){
 const parents=(n:GraphItem):string[]=>n.parentId?[n.parentId,...parents(items.find(p=>p.id===n.parentId)!)]:[];
 const other=parents(target),id=parents(source).find(p=>other.includes(p));if(!id)return;
 const n=items.find(n=>n.id===id)!,r=nodeRect(n,items,geometry);return{x:r.x+10,y:r.y+62,w:r.w-20,h:r.h-72};
}
/** Labels stay 8 world pixels from a real path segment. Dense secondary details
 * remain available in the edge tooltip/Inspector instead of floating away. */
function placeLabel(edge:GraphLink,points:Point[],boxes:Rect[],labels:Rect[],tips:Rect[],frame?:Rect){
 if(!edge.label)return{labelHidden:true};
 const segments=points.slice(1).map((b,i)=>({a:points[i],b,length:distance(points[i],b)})).sort((a,b)=>b.length-a.length);
 const accept=(r:Rect)=>!boxes.some(b=>overlaps(r,b))&&!labels.some(b=>overlaps(r,b))&&!tips.some(b=>overlaps(r,b))&&(!frame||r.x>=frame.x&&r.y>=frame.y&&r.x+r.w<=frame.x+frame.w&&r.y+r.h<=frame.y+frame.h);
 for(const horizontal of [true,false])for(const s of segments){
  if((Math.abs(s.a.y-s.b.y)<EPS)!==horizontal)continue;
  for(const limit of (horizontal?[Math.min(170,s.length-16)]:[170,110,64])){
   if(limit<44)continue;const label=formatLabel(edge.label,limit);
   if(horizontal&&label.width>s.length-12||!horizontal&&label.height>s.length-12)continue;
   for(const fraction of [.5,.3,.7])for(const sign of [-1,1]){
    const x=horizontal?Math.max(Math.min(s.a.x,s.b.x)+label.width/2+6,Math.min(Math.max(s.a.x,s.b.x)-label.width/2-6,s.a.x+(s.b.x-s.a.x)*fraction)):s.a.x+sign*(edgeStyle.labelGap+label.width/2);
    const y=horizontal?s.a.y+sign*(edgeStyle.labelGap+label.height/2):Math.max(Math.min(s.a.y,s.b.y)+label.height/2+6,Math.min(Math.max(s.a.y,s.b.y)-label.height/2-6,s.a.y+(s.b.y-s.a.y)*fraction));
    const rect={x:x-label.width/2,y:y-label.height/2,w:label.width,h:label.height};
    if(accept(rect)){labels.push(rect);return{labelX:x,labelY:y,labelWidth:label.width,labelHeight:label.height,labelText:label.text,labelHidden:false};}
   }
  }
 }return{labelHidden:true,labelX:undefined,labelY:undefined};
}
export interface RoutingOptions {measuredOnly?:boolean;onIssue?:(edge:number,message:string)=>void}
export function routeGraph(rawItems:GraphItem[],rawLinks:GraphLink[],geometry?:GraphGeometry,options:RoutingOptions={}):GraphLink[]{
 const {items,links}=bindGraphPorts(rawItems,rawLinks),occupied:Point[][]=[],labels:Rect[]=[];
 const boxes=items.map(n=>{const r=nodeRect(n,items,geometry);return{...r,h:n.group?55:r.h};});
 const obstacles=boxes.map(r=>({x:r.x-8,y:r.y-8,w:r.w+16,h:r.h+16}));
 const terminals=links.map((e,index)=>{
  try{
   const source=items.find(n=>n.id===e.source),target=items.find(n=>n.id===e.target);
   if(!source||!target)throw new Error('Missing node: '+e.source+' → '+e.target);
   if(options.measuredOnly){for(const [node,id,direction] of [[source,e.sourceHandle,'output'],[target,e.targetHandle,'input']] as const){if(!geometry?.get(node.id)?.ports.some(p=>p.id===id&&p.direction===direction))throw new Error('Awaiting measured Handle '+node.id+':'+id);}}
   return{source,target,a:endpoint(source,e.sourceHandle!,'output',items,geometry),b:endpoint(target,e.targetHandle!,'input',items,geometry)};
  }catch(error){if(!options.onIssue)throw error;options.onIssue(index,(error as Error).message);return undefined;}
 });
 const arrowBox=(p:Point,side:Side)=>{const v=normals[side],q={x:p.x+v.x*edgeStyle.arrowLength,y:p.y+v.y*edgeStyle.arrowLength};return{x:Math.min(p.x,q.x)-(v.x?2:edgeStyle.arrowHeight/2+2),y:Math.min(p.y,q.y)-(v.y?2:edgeStyle.arrowHeight/2+2),w:v.x?edgeStyle.arrowLength+4:edgeStyle.arrowHeight+4,h:v.y?edgeStyle.arrowLength+4:edgeStyle.arrowHeight+4};};
 const tips=terminals.flatMap((t,i)=>t?[links[i].bidirectional?arrowBox(t.a.point,t.a.side):{x:t.a.point.x-5,y:t.a.point.y-5,w:10,h:10},arrowBox(t.b.point,t.b.side)]:[]);
 const routes=links.map((e,index)=>{
  const t=terminals[index];if(!t)return{...e,routePoints:undefined,labelHidden:true};
  const sv=normals[t.a.side],tv=normals[t.b.side];let path:Point[]|null=null;
  for(const lead of [PORT_LEAD,20,16]){
   const exit={x:t.a.point.x+sv.x*lead,y:t.a.point.y+sv.y*lead},entry={x:t.b.point.x+tv.x*lead,y:t.b.point.y+tv.y*lead};
   const middle=findPath(exit,entry,t.a.side,t.b.side,obstacles,occupied,16+(index%3)*8);
   if(middle){path=simplify([t.a.point,...middle,t.b.point]);break;}
  }
  if(!path){const message='No clear port route: '+e.source+' → '+e.target;if(!options.onIssue)throw new Error(message);options.onIssue(index,message);return{...e,routePoints:undefined,labelHidden:true};}
  occupied.push(path.slice(1,-1));
  return{...e,routePoints:path,points:path.slice(1,-1)};
 });
 const wires=routes.flatMap(e=>(e.routePoints??[]).slice(1).map((q,i)=>{const p=e.routePoints![i];return{x:Math.min(p.x,q.x)-1,y:Math.min(p.y,q.y)-1,w:Math.abs(q.x-p.x)+2,h:Math.abs(q.y-p.y)+2};}));
 return routes.map((e,index)=>{const t=terminals[index];return t&&e.routePoints?{...e,...placeLabel(e,e.routePoints,[...boxes,...wires],labels,tips,commonFrame(t.source,t.target,items,geometry))}:e;});
}
