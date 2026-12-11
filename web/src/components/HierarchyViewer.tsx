import {useEffect,useMemo,useRef,useState} from "react";
import {useNavigate} from "react-router-dom";
import {Diagram} from "./Diagram";
import {hierarchy,internalHierarchy,projectHierarchy} from "../data/hierarchicalGraphs";
import type {GraphPage} from "../data/hierarchicalGraphs";
export function HierarchyViewer({page="overview",module,native=false,active,onPick,emphasis}:{page?:GraphPage;module?:string;native?:boolean;active?:string;onPick?:(id:string)=>void;emphasis?:string[]}) {
  const navigate=useNavigate(),upper=useRef<HTMLDivElement>(null),lower=useRef<HTMLDivElement>(null);
  const [focus,setFocus]=useState<string>();
  const model=useMemo(()=>module?internalHierarchy(module):hierarchy(page,native),[page,module,native]);
  const graphs=useMemo(()=>model?[projectHierarchy(model,1,false),projectHierarchy(model,2,false)]:[],[model]);
  const locate=(id:string)=>{setFocus(undefined);requestAnimationFrame(()=>setFocus(id));lower.current?.scrollIntoView({behavior:"smooth",block:"start"});};
  useEffect(()=>{const listener=(e:Event)=>{const id=(e as CustomEvent<string>).detail;if(model?.full.items.some(n=>n.id===id))locate(id);};window.addEventListener("eventhdr-detail",listener);return()=>window.removeEventListener("eventhdr-detail",listener);},[model]);
  if(!model)return null;
  const expand=(id:string)=>{const n=model.full.items.find(n=>n.id===id);if(n?.preview==="dvs"||n?.preview==="aps")navigate("/flow?lane="+n.preview);else if(n?.module)navigate("/ip?module="+n.module);else locate(id);};
  const representative=(id?:string):string|undefined=>{if(!id)return;if(model.compact[id])return id;const alias=model.aliases?.[id];return alias??representative(model.full.items.find(n=>n.id===id)?.parentId);};
  return <section className="hierarchy-viewer" data-hierarchy={model.id}>
    <div ref={upper} className="hierarchy-level" data-graph-level="1"><header><div><small>LEVEL 1 · 完整系统边界</small><h3>完整精简架构</h3></div><p>单击选择并定位下方详细图；悬浮查看关联结构，双击进入原理。</p></header>
      <Diagram {...graphs[0]} caption="L1 · 完整精简架构" active={representative(active)} emphasis={emphasis?.map(id=>representative(id)??id)} onPick={id=>{onPick?.(id);locate(id);}} onExpand={expand}/>
    </div>
    <div ref={lower} className="hierarchy-level" data-graph-level="2"><header><div><small>LEVEL 2 · 保留全部主要节点与连接</small><h3>完整详细架构</h3></div><button onClick={()=>upper.current?.scrollIntoView({behavior:"smooth",block:"start"})}>返回精简图 ↑</button></header>
      <Diagram {...graphs[1]} caption="L2 · 完整详细架构" active={active} focus={focus} emphasis={emphasis} onPick={onPick} onExpand={expand}/>
    </div>
  </section>;
}
