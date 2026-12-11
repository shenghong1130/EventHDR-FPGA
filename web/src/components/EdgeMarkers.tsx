import {edgeColors,edgeStyle,markerId} from '../utils/edgeStyle';
/** userSpaceOnUse keeps arrow geometry independent of stroke/highlight width. */
export function EdgeMarkers({prefix}:{prefix:string}){
 return <defs>{Object.entries(edgeColors).map(([kind,color])=><marker key={kind} id={markerId(prefix,kind)} viewBox="0 0 10 10" markerWidth={edgeStyle.arrowLength} markerHeight={edgeStyle.arrowHeight} markerUnits="userSpaceOnUse" refX="10" refY="5" orient="auto-start-reverse"><path d="M0 0L10 5L0 10Z" fill={color} stroke="none"/></marker>)}</defs>;
}
