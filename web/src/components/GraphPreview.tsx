import { createContext, useContext, useEffect, useRef, useState, useMemo, useId } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { useNavigate, useLocation } from "react-router-dom";
import { Pin, X, ExternalLink } from "lucide-react";
import { previewGraph } from "../data/hierarchicalGraphs";
import type { Graph } from "../data/hierarchicalGraphs";
import type { GraphItem } from "../types";
import { useProject } from "../context";
import {EdgeMarkers} from "./EdgeMarkers";
import {bindGraphPorts,portPosition,HANDLE_RADIUS,normals} from "../utils/graphPorts";
import {routeGraph} from "../utils/graphRouting";
import {edgeColors,edgeStyle,edgeDash,markerId} from "../utils/edgeStyle";
import {executionTraces} from '../data/executionTraces';
import {useDataFlowTrace,traceKeyboard} from '../hooks/useDataFlowTrace';
import {traceVisual,nodeTraceRole,edgeTraceState,traceBounds,traceEdgeLabel} from '../utils/traceGraph';
import {TraceControls} from './TraceControls';
import {TraceStepDetails} from './TraceStepDetails';
import {AnimatedDataEdge} from './AnimatedDataEdge';

interface PreviewAPI { show:(item:GraphItem,rect:DOMRect,pin?:boolean)=>void; leave:()=>void; cancel:()=>void; pan:()=>void }
const PreviewContext=createContext<PreviewAPI>({show:()=>{},leave:()=>{},cancel:()=>{},pan:()=>{}});
export const useGraphPreview=()=>useContext(PreviewContext);
function wrap(text:string,length=22){const words=text.split(/(?<=\s)|(?=[/])/);const lines:string[]=[];let line="";for(const word of words){if((line+word).length>length&&line){lines.push(line.trim());line=word;}else line+=word;}if(line)lines.push(line.trim());return lines.slice(0,3);}
export function MiniGraph({graph,onTraceEnter}:{graph:Graph;onTraceEnter?:()=>void}){
  const prefix="preview-arrow-"+useId().replace(/[^a-zA-Z0-9-]/g,"");
  const drawing=useMemo(()=>{
    const leaves=graph.items.filter(n=>!n.group).map((n,i)=>({...n,parentId:undefined,x:20+i*270,y:80,width:190,height:180}));
    const ids=new Set(leaves.map(n=>n.id));
    const bound=bindGraphPorts(leaves,graph.links.filter(e=>ids.has(e.source)&&ids.has(e.target)));
    return{items:bound.items,links:routeGraph(bound.items,bound.links)};
  },[graph]);
  const scroll=useRef<HTMLDivElement>(null),manualStep=useRef<string|undefined>(undefined);
  const module=graph.items.find(n=>n.id==='internal-root')?.module;
  const scope=graph.items.some(n=>['ps','dmev','dmaps','datasc','hp0','ctrlsc','hpm','psddrc','vendor-mig'].includes(n.id))?'system':'processing';
  const scenarios=useMemo(()=>executionTraces(graph,scope,graph.items.some(n=>n.scratchNative||n.id==='plddr'),module),[graph,module,scope]);
  const trace=useDataFlowTrace(scenarios,JSON.stringify([graph.items.map(n=>n.id),scope,module]));
  const visual=traceVisual(trace.enabled,trace.scenario?.steps??[],trace.index,trace.history,trace.playing,trace.speed,trace.follow);
  useEffect(()=>{
    if(!trace.enabled){manualStep.current=undefined;return;}
    if(!trace.follow||manualStep.current===trace.step?.id||!scroll.current)return;
    const b=traceBounds(drawing.items,[...visual.sources,...visual.targets]);if(!b)return;
    const el=scroll.current,area=b.width<el.clientWidth-40?b:traceBounds(drawing.items,visual.targets)??b;
    if(area.x<el.scrollLeft+20||area.x+area.width>el.scrollLeft+el.clientWidth-20||area.y<el.scrollTop+20||area.y+area.height>el.scrollTop+el.clientHeight-20)el.scrollTo({left:Math.max(0,area.x+area.width/2-el.clientWidth/2),top:Math.max(0,area.y+area.height/2-el.clientHeight/2),behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'});
  },[trace.enabled,trace.follow,trace.step?.id,drawing]);
  const all=drawing.links.flatMap(e=>e.routePoints??[]);
  const left=Math.min(0,...all.map(p=>p.x))-12,top=Math.min(0,...all.map(p=>p.y),...drawing.links.filter(e=>!e.labelHidden).map(e=>e.labelY!-e.labelHeight!/2))-12;
  const right=Math.max(480,...drawing.items.map(n=>n.x+190),...all.map(p=>p.x))+16,bottom=Math.max(270,...all.map(p=>p.y),...drawing.links.filter(e=>!e.labelHidden).map(e=>e.labelY!+e.labelHeight!/2))+16;
  return <div className="preview-trace" onKeyDown={e=>traceKeyboard(e,trace)}><TraceControls trace={trace} onEnter={onTraceEnter}/><div ref={scroll} onWheel={()=>{manualStep.current=trace.step?.id;}} onPointerDown={()=>{manualStep.current=trace.step?.id;}} className="preview-graph-scroll" tabIndex={0} aria-label="预览图滚动区域"><svg className="preview-graph" width={right-left} height={bottom-top} viewBox={[left,top,right-left,bottom-top].join(" ")} role="img" aria-label="关联结构预览">
    <EdgeMarkers prefix={prefix}/>
    {drawing.links.map((e,i)=><g key={i} data-preview-edge={i} data-trace-state={edgeTraceState(e,visual).state||undefined} data-trace-direction={edgeTraceState(e,visual).direction} opacity={trace.enabled?(edgeTraceState(e,visual).state==='current'?1:edgeTraceState(e,visual).state==='completed'?.55:.22):1} data-source={e.source} data-target={e.target} data-source-handle={e.sourceHandle} data-target-handle={e.targetHandle}>
      <title>{e.label+" "+(e.description||"")}</title>
      <path className="preview-edge-path" d={e.routePoints?.map((p,i)=>(i?"L":"M")+p.x+","+p.y).join(" ")} stroke={edgeColors[e.kind||"event"]||edgeColors.event} fill="none" strokeWidth={edgeTraceState(e,visual).state==='current'?2.5:edgeStyle.width} strokeLinejoin="round" strokeDasharray={edgeDash(e.kind)} markerStart={(edgeTraceState(e,visual).state==='current'?edgeTraceState(e,visual).direction==='reverse':e.bidirectional)?"url(#"+markerId(prefix,e.kind)+")":undefined} markerEnd={edgeTraceState(e,visual).state==='current'&&edgeTraceState(e,visual).direction==='reverse'?undefined:"url(#"+markerId(prefix,e.kind)+")"}/>
      {edgeTraceState(e,visual).state==='current'&&<AnimatedDataEdge path={e.routePoints?.map((p,i)=>(i?'L':'M')+p.x+','+p.y).join(' ')??''} direction={edgeTraceState(e,visual).direction??'forward'} playing={trace.playing} speed={trace.speed} color={edgeColors[e.kind??'event']??edgeColors.event}/>}
      {!e.labelHidden&&<g className="preview-edge-label" data-preview-label={i} transform={"translate("+(e.labelX!-e.labelWidth!/2)+","+(e.labelY!-e.labelHeight!/2)+")"}>
        <rect width={e.labelWidth} height={e.labelHeight} rx="2"/>
        {(traceEdgeLabel(e,visual)??e.labelText)?.split("\n").map((line,j)=><text key={j} x={e.labelWidth!/2} y={16+j*16} textAnchor="middle">{line}</text>)}
      </g>}
    </g>)}
    {drawing.items.map(n=><g key={n.id} transform={"translate("+n.x+","+n.y+")"} data-preview-node={n.id} data-trace-role={nodeTraceRole(n.id,visual)||undefined} opacity={trace.enabled?(nodeTraceRole(n.id,visual)==='pending'?.38:nodeTraceRole(n.id,visual)==='completed'?.72:1):1}>
      <rect width="190" height="180" rx="5" fill="var(--surface)" stroke={edgeColors[n.kind||"event"]||edgeColors.event} strokeWidth={['source','target','compute'].includes(nodeTraceRole(n.id,visual))?3:1.5}/>
      {['source','target','compute'].includes(nodeTraceRole(n.id,visual))&&<text x="12" y="170" className="preview-node-role">{nodeTraceRole(n.id,visual)==='source'?'Source / 发送端':nodeTraceRole(n.id,visual)==='target'?'Target / 接收端':'当前模块 / 计算'}</text>}
      {wrap(n.title,20).map((line,j)=><text key={j} x="12" y={26+j*21} className="preview-title">{line}</text>)}
      {(n.module?[n.module+".sv"]:[]).map(t=><text key={t} x="12" y="94" className="preview-source">{t}</text>)}
      {(n.subtitle||n.tag||"").split("\n").slice(0,3).map((line,j)=><text key={j} x="12" y={121+j*19} className="preview-note">{line.length>25?line.slice(0,24)+"…":line}</text>)}
      {n.ports?.map(port=>{const p=portPosition(n,drawing.items,port),v=normals[port.side];return <circle key={port.id} data-preview-port={port.id} data-port-side={port.side} data-port-type={port.direction} cx={p.x-n.x-v.x*HANDLE_RADIUS} cy={p.y-n.y-v.y*HANDLE_RADIUS} r={HANDLE_RADIUS} fill={edgeColors[port.kind??"event"]??edgeColors.event}><title>{port.label??port.id}</title></circle>;})}
    </g>)}
  </svg></div><TraceStepDetails trace={trace} graph={drawing}/></div>;
}
export function GraphPreviewProvider({children}:{children:ReactNode}){
  const [preview,setPreview]=useState<{item:GraphItem;rect:DOMRect;graph:Graph|null;pinned:boolean}|null>(null);
  const state=useRef(preview);state.current=preview;
  const openTimer=useRef<ReturnType<typeof setTimeout>|null>(null),closeTimer=useRef<ReturnType<typeof setTimeout>|null>(null);
  const navigate=useNavigate(),location=useLocation();const {select,inspect}=useProject();
  const cancel=()=>{if(openTimer.current)clearTimeout(openTimer.current);if(closeTimer.current)clearTimeout(closeTimer.current);};
  const close=()=>{cancel();setPreview(null);};
  useEffect(()=>{close();},[location.pathname,location.search]);
  useEffect(()=>{const key=(e:KeyboardEvent)=>{if(e.key==="Escape")close();};const blur=()=>{if(!state.current?.pinned)close();};window.addEventListener("keydown",key);window.addEventListener("resize",blur);window.addEventListener('eventhdr-graph-config',close);document.addEventListener("fullscreenchange",close);return()=>{cancel();window.removeEventListener("keydown",key);window.removeEventListener("resize",blur);window.removeEventListener('eventhdr-graph-config',close);document.removeEventListener("fullscreenchange",close);};},[]);
  const show=(item:GraphItem,rect:DOMRect,pin=false)=>{
    cancel();if(state.current?.pinned&&!pin)return;
    const open=()=>setPreview({item,rect,graph:previewGraph(item),pinned:pin});
    if(pin)open();else openTimer.current=setTimeout(open,380);
  };
  const leave=()=>{if(openTimer.current)clearTimeout(openTimer.current);if(!state.current?.pinned)closeTimer.current=setTimeout(()=>setPreview(null),220);};
  const go=(kind:"details"|"internal"|"flow"|"rtl")=>{
    if(!preview)return;const n=preview.item;select(n.module??n.id);inspect(n);
    if(kind==="details"){window.dispatchEvent(new CustomEvent("eventhdr-detail",{detail:n.id}));close();return;}
    const lane=n.preview==="aps"||n.kind==="aps"?"aps":"dvs";
    close();navigate(kind==="flow"?"/flow?lane="+lane:kind==="rtl"?"/rtl?module="+(n.module??"efhi_preprocess_top"):"/ip?module="+(n.module??(lane==="aps"?"ldr_path":"efhi_preprocess_top")));
  };
  const width=Math.min(960,window.innerWidth-32),height=preview?.graph?(preview.pinned?Math.min(820,window.innerHeight-80):430):225;
  const left=preview?Math.max(16,Math.min(preview.rect.left,window.innerWidth-width-16)):16;
  const top=preview?Math.max(64,Math.min(preview.rect.bottom+12,window.innerHeight-height-16)):64;
  return <PreviewContext.Provider value={{show,leave,cancel,pan:()=>{if(!state.current?.pinned)close();}}}>
    {children}
    {preview&&createPortal(<aside role="dialog" aria-label="模块关联预览" className={"graph-preview "+(preview.pinned?"is-pinned":"")} style={{left,top,width,maxHeight:Math.max(120,window.innerHeight-top-16)}} onMouseEnter={cancel} onMouseLeave={leave}>
      <header><div><small>关联结构 · 复用工程图数据</small><strong>{preview.item.title}</strong></div><button aria-label={preview.pinned?"取消固定预览":"固定预览"} aria-pressed={preview.pinned} onClick={()=>setPreview({...preview,pinned:!preview.pinned})}><Pin size={16}/></button><button aria-label="关闭预览" onClick={close}><X size={17}/></button></header>
      {preview.graph?<MiniGraph key={preview.item.id} graph={preview.graph} onTraceEnter={()=>{cancel();setPreview(p=>p?{...p,pinned:true}:p);}}/>:<p className="preview-properties">{preview.item.description||preview.item.subtitle||preview.item.tag}</p>}
      <footer><span>{preview.graph?"水平滚动查看完整节点与连接":"属性说明"} · Esc关闭</span><div><button onClick={()=>go("details")}>定位详细图</button><button onClick={()=>go("internal")}>内部原理</button><button onClick={()=>go("flow")}>数据流</button>{preview.item.module&&<button onClick={()=>go("rtl")}>RTL <ExternalLink size={13}/></button>}</div></footer>
    </aside>,document.fullscreenElement??document.body)}
  </PreviewContext.Provider>;
}
