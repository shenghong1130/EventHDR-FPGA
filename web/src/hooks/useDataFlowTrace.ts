import {useEffect,useState} from 'react';
import type {ExecutionTrace} from '../utils/traceGraph';

export interface TraceController extends ReturnType<typeof useDataFlowTrace> {}
export function useDataFlowTrace(traces:ExecutionTrace[],identity:string,initial?:string){
  const [enabled,setEnabled]=useState(false),[playing,setPlaying]=useState(false),[index,setIndex]=useState(0);
  const [scenarioId,setScenarioId]=useState(initial??traces[0]?.id??''),[speed,setSpeed]=useState(1),[history,setHistory]=useState(true),[follow,setFollow]=useState(true);
  // Render the new graph statically immediately; an old timer must never advance
  // a different DDR mode/module before effect cleanup runs.
  const [owner,setOwner]=useState(identity);
  const currentOwner=owner===identity;
  const scenario=traces.find(t=>t.id===scenarioId)??traces[0];
  const safeIndex=Math.min(index,Math.max(0,(scenario?.steps.length??1)-1));
  useEffect(()=>{setOwner(identity);setPlaying(false);setEnabled(false);setIndex(0);setScenarioId(initial??traces[0]?.id??'');},[identity,initial]);
  useEffect(()=>{
    if(!playing||!enabled||!currentOwner||!scenario)return;
    if(safeIndex>=scenario.steps.length-1){setPlaying(false);return;}
    const timer=setTimeout(()=>setIndex(i=>Math.min(i+1,scenario.steps.length-1)),1400/speed);
    return()=>clearTimeout(timer);
  },[playing,enabled,currentOwner,scenario,safeIndex,speed]);
  const seek=(i:number)=>{setPlaying(false);setIndex(Math.max(0,Math.min(i,(scenario?.steps.length??1)-1)));};
  const choose=(id:string)=>{setPlaying(false);setIndex(0);setScenarioId(id);};
  const enter=()=>{setEnabled(true);setPlaying(false);setIndex(0);};
  const exit=()=>{setPlaying(false);setEnabled(false);setIndex(0);};
  return {traces,scenario,index:safeIndex,step:scenario?.steps[safeIndex],enabled:enabled&&currentOwner,playing:playing&&currentOwner,speed,history,follow,
    setSpeed,setHistory,setFollow,choose,enter,exit,seek,next:()=>seek(safeIndex+1),previous:()=>seek(safeIndex-1),reset:()=>seek(0),
    togglePlay:()=>{if(safeIndex>=((scenario?.steps.length??1)-1))return;setPlaying(p=>!p);}};
}
/** Scoped handler: never consumes caret/code navigation or global page keys. */
export function traceKeyboard(e:{key:string;target:EventTarget|null;preventDefault:()=>void;stopPropagation:()=>void;altKey:boolean;ctrlKey:boolean;metaKey:boolean},trace?:TraceController){
  if(!trace?.enabled||e.altKey||e.ctrlKey||e.metaKey)return;
  const el=e.target as HTMLElement;
  if(el.closest('input,textarea,select,[contenteditable="true"],pre,code,[role="textbox"],.code-viewer,.source-viewer'))return;
  if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();e.stopPropagation();e.key==='ArrowLeft'?trace.previous():trace.next();}
}
