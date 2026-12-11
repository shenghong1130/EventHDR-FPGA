import type {CSSProperties} from 'react';
/** Motion follows the exact BaseEdge/preview path. No layout or per-frame JS. */
export function AnimatedDataEdge({path,direction,playing,speed,color}:{path:string;direction:'forward'|'reverse';playing:boolean;speed:number;color:string}){
  return <circle aria-hidden="true" className="trace-data-particle" r="3.5" fill={color} data-motion-direction={direction}
    style={{offsetPath:'path("'+path+'")',animationDirection:direction==='reverse'?'reverse':'normal',animationDuration:(1.4/speed)+'s',animationPlayState:playing?'running':'paused'} as CSSProperties}/>;
}
