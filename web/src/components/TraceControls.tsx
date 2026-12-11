import type {TraceController} from '../hooks/useDataFlowTrace';

export function TraceControls({trace,onEnter}:{trace:TraceController;onEnter?:()=>void}){
  if(!trace.traces.length)return null;
  if(!trace.enabled)return <div className="trace-controls trace-static"><button onClick={()=>{onEnter?.();trace.enter();}}>动态演示</button><small>静态浏览 · 可按需进入数据流追踪</small></div>;
  const count=trace.scenario?.steps.length??0;
  return <div className="trace-controls" role="group" aria-label="数据流追踪控制">
    <select aria-label="演示通路" value={trace.scenario?.id} onChange={e=>trace.choose(e.target.value)}>{trace.traces.map(t=><option key={t.id} value={t.id}>{t.title}</option>)}</select>
    <button aria-label={trace.playing?'暂停演示':'播放演示'} disabled={!trace.playing&&trace.index===count-1} onClick={trace.togglePlay}>{trace.playing?'暂停':'播放'}</button>
    <button aria-label="上一步" disabled={trace.index===0} onClick={trace.previous}>上一步</button>
    <button aria-label="下一步" disabled={trace.index===count-1} onClick={trace.next}>下一步</button>
    <button onClick={trace.reset}>重置</button>
    <label className="trace-progress">{trace.index+1} / {count}<input aria-label="演示进度" type="range" min="1" max={count} value={trace.index+1} onChange={e=>trace.seek(Number(e.target.value)-1)}/></label>
    <select aria-label="演示速度" value={trace.speed} onChange={e=>trace.setSpeed(Number(e.target.value))}>{[.25,.5,1,2,4].map(s=><option key={s} value={s}>{s}×</option>)}</select>
    <label><input type="checkbox" checked={trace.history} onChange={e=>trace.setHistory(e.target.checked)}/>保留已执行路径</label>
    <label><input type="checkbox" checked={trace.follow} onChange={e=>trace.setFollow(e.target.checked)}/>自动跟随</label>
    <button onClick={trace.exit}>退出演示</button>
  </div>;
}
