import type {GraphItem,GraphLink} from '../types';
import type {GraphGeometry} from './graphRouting';
import {routeGraph} from './graphRouting';
export interface RouteCache {layoutKey:string;links:Map<string,GraphLink>}
export const edgeKey=(e:GraphLink)=>JSON.stringify([e.source,e.sourceHandle,e.target,e.targetHandle]);
export function measuredEndpoints(e:GraphLink,g:GraphGeometry){
 const source=g.get(e.source)?.ports.find(p=>p.id===e.sourceHandle&&p.direction==='output'),target=g.get(e.target)?.ports.find(p=>p.id===e.targetHandle&&p.direction==='input');
 return source&&target?{source,target}:undefined;
}
export function resolveMeasuredRoutes(items:GraphItem[],links:GraphLink[],geometry:GraphGeometry,layoutKey:string,cache:RouteCache){
 if(cache.layoutKey!==layoutKey){cache.layoutKey=layoutKey;cache.links.clear();}
 const diagnostics:{edge:string;message:string}[]=[];
 const routed=routeGraph(items,links,geometry,{measuredOnly:true,onIssue:(i,message)=>diagnostics.push({edge:'edge'+i,message})});
 return{diagnostics,links:routed.map((e,index)=>{
  const key=index+'|'+edgeKey(e);
  if(e.routePoints?.length){cache.links.set(key,e);return{...e,routeState:'precise' as const};}
  const previous=cache.links.get(key),ends=measuredEndpoints(e,geometry);
  // Retain only this layout's last valid route. If endpoints moved, the edge
  // renderer must use the current real Handles for a temporary orthogonal path.
  if(previous?.routePoints&&(!ends||previous.routePoints[0].x===ends.source.x&&previous.routePoints[0].y===ends.source.y&&previous.routePoints.at(-1)!.x===ends.target.x&&previous.routePoints.at(-1)!.y===ends.target.y))return{...previous,routeState:'retained' as const};
  return{...e,routePoints:undefined,labelHidden:true,routeState:'temporary' as const};
 })};
}
