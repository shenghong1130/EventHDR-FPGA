import { createContext, useContext, useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { createPortal } from "react-dom";
import { useNavigate, useLocation } from "react-router-dom";
import { Pin, X, ExternalLink } from "lucide-react";
import { previewGraph } from "../data/hierarchicalGraphs";
import type { Graph } from "../data/hierarchicalGraphs";
import type { GraphItem } from "../types";
import { useProject } from "../context";

interface PreviewAPI { show:(item:GraphItem,rect:DOMRect,pin?:boolean)=>void; leave:()=>void; cancel:()=>void; pan:()=>void }
const PreviewContext=createContext<PreviewAPI>({show:()=>{},leave:()=>{},cancel:()=>{},pan:()=>{}});
export const useGraphPreview=()=>useContext(PreviewContext);
const colors:Record<string,string>={event:"#168f89",aps:"#be8128",scratch:"#507ab8",control:"#8a64b5",axi:"#408cad",clock:"#976da5",output:"#6b8090"};
function wrap(text:string,length=22){const words=text.split(/(?<=\s)|(?=[/])/);const lines:string[]=[];let line="";for(const word of words){if((line+word).length>length&&line){lines.push(line.trim());line=word;}else line+=word;}if(line)lines.push(line.trim());return lines.slice(0,3);}
export function MiniGraph({graph}:{graph:Graph}){
  const leaves=graph.items.filter(n=>!n.group);
  const width=Math.max(500,leaves.length*230+30);
  const ids=new Map(leaves.map((n,i)=>[n.id,i]));
  // Read-only SVG uses the same semantic nodes/edges; scroll, rather than tiny
  // fonts, makes complete long paths available inside the bounded portal.
  return <div className="preview-graph-scroll" tabIndex={0} aria-label="预览图滚动区域"><svg className="preview-graph" width={width} height={290} viewBox={"0 0 "+width+" 290"} role="img" aria-label="关联结构预览">
    <defs><marker id="preview-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10Z" fill="context-stroke"/></marker></defs>
    {graph.links.map((e,i)=>{
      const a=ids.get(e.source),b=ids.get(e.target);if(a===undefined||b===undefined)return null;
      const x=20+a*230+190,end=20+b*230,y=150,channel=28+(i%4)*12;
      const d=b===a+1?"M"+x+","+y+"H"+end:"M"+x+","+y+"h16V"+channel+"H"+(end-15)+"V"+y+"H"+end;
      return <g key={i}><path d={d} stroke={colors[e.kind||"event"]||colors.event} fill="none" strokeWidth="2" strokeDasharray={e.kind==="control"?"6 4":e.kind==="clock"?"2 4":undefined} markerStart={e.bidirectional?"url(#preview-arrow)":undefined} markerEnd="url(#preview-arrow)"/><title>{e.label+" "+(e.description||"")}</title></g>;
    })}
    {leaves.map((n,i)=><g key={n.id} transform={"translate("+(20+i*230)+",80)"} data-preview-node={n.id}>
      <rect width="190" height="180" rx="5" fill="var(--surface)" stroke={colors[n.kind||"event"]||colors.event} strokeWidth="1.5"/>
      {wrap(n.title,20).map((line,j)=><text key={j} x="12" y={26+j*21} className="preview-title">{line}</text>)}
      {(n.module?[n.module+".sv"]:[]).map(t=><text key={t} x="12" y="94" className="preview-source">{t}</text>)}
      {(n.subtitle||n.tag||"").split("\n").slice(0,3).map((line,j)=><text key={j} x="12" y={121+j*19} className="preview-note">{line.length>25?line.slice(0,24)+"…":line}</text>)}
    </g>)}
  </svg></div>;
}
export function GraphPreviewProvider({children}:{children:ReactNode}){
  const [preview,setPreview]=useState<{item:GraphItem;rect:DOMRect;graph:Graph|null;pinned:boolean}|null>(null);
  const state=useRef(preview);state.current=preview;
  const openTimer=useRef<ReturnType<typeof setTimeout>|null>(null),closeTimer=useRef<ReturnType<typeof setTimeout>|null>(null);
  const navigate=useNavigate(),location=useLocation();const {select,inspect}=useProject();
  const cancel=()=>{if(openTimer.current)clearTimeout(openTimer.current);if(closeTimer.current)clearTimeout(closeTimer.current);};
  const close=()=>{cancel();setPreview(null);};
  useEffect(()=>{close();},[location.pathname,location.search]);
  useEffect(()=>{const key=(e:KeyboardEvent)=>{if(e.key==="Escape")close();};const blur=()=>{if(!state.current?.pinned)close();};window.addEventListener("keydown",key);window.addEventListener("resize",blur);document.addEventListener("fullscreenchange",close);return()=>{cancel();window.removeEventListener("keydown",key);window.removeEventListener("resize",blur);document.removeEventListener("fullscreenchange",close);};},[]);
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
  const width=Math.min(960,window.innerWidth-32),height=preview?.graph?430:225;
  const left=preview?Math.max(16,Math.min(preview.rect.left,window.innerWidth-width-16)):16;
  const top=preview?Math.max(64,Math.min(preview.rect.bottom+12,window.innerHeight-height-16)):64;
  return <PreviewContext.Provider value={{show,leave,cancel,pan:()=>{if(!state.current?.pinned)close();}}}>
    {children}
    {preview&&createPortal(<aside role="dialog" aria-label="模块关联预览" className={"graph-preview "+(preview.pinned?"is-pinned":"")} style={{left,top,width,maxHeight:Math.max(120,window.innerHeight-top-16)}} onMouseEnter={cancel} onMouseLeave={leave}>
      <header><div><small>关联结构 · 复用工程图数据</small><strong>{preview.item.title}</strong></div><button aria-label={preview.pinned?"取消固定预览":"固定预览"} aria-pressed={preview.pinned} onClick={()=>setPreview({...preview,pinned:!preview.pinned})}><Pin size={16}/></button><button aria-label="关闭预览" onClick={close}><X size={17}/></button></header>
      {preview.graph?<MiniGraph graph={preview.graph}/>:<p className="preview-properties">{preview.item.description||preview.item.subtitle||preview.item.tag}</p>}
      <footer><span>{preview.graph?"水平滚动查看完整节点与连接":"属性说明"} · Esc关闭</span><div><button onClick={()=>go("details")}>定位详细图</button><button onClick={()=>go("internal")}>内部原理</button><button onClick={()=>go("flow")}>数据流</button>{preview.item.module&&<button onClick={()=>go("rtl")}>RTL <ExternalLink size={13}/></button>}</div></footer>
    </aside>,document.fullscreenElement??document.body)}
  </PreviewContext.Provider>;
}
