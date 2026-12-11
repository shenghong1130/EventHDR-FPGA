import type {Graph} from '../data/hierarchicalGraphs';
import type {TraceController} from '../hooks/useDataFlowTrace';
import {traceIds} from '../utils/traceGraph';
import {SourceLink} from './common';
import {MathText} from './Math';

const operations={ 'read-request':'Read Request · 读取请求','read-response':'Read Response · 数据返回',write:'Write · 写入',compute:'Compute · 计算',control:'Control · 控制',interrupt:'IRQ · 中断','state-transition':'State Transition · 状态转换'};
const parallelNames:Record<string,string>={'dvs-aps-overlap':'同窗 DVS / APS 独立推进，共享写口仲裁','4-engine-overlap':'4 个累加引擎重叠处理不同事件','8-lane-3-stage-pipeline':'8 路量化核并行，各核三拍流水','axi-outstanding':'AXI 有界多笔在途事务','cmd-wdata-fifos':'独立的命令与写数据 FIFO','axi-write-channels':'AXI 读写通道独立握手','3-stage-pipeline':'不同样本在三拍流水内重叠','independent-clock-fifos':'前向与返回跨域 FIFO 独立运行'};
export function TraceStepDetails({trace,graph}:{trace:TraceController;graph:Graph}){
  const s=trace.step;if(!trace.enabled||!s)return null;
  const name=(id:string)=>graph.items.find(n=>n.id===id)?.title??id;
  const ports=s.transfers.flatMap(t=>{const e=graph.links.find(e=>traceIds(e).includes(t.edgeId));if(!e)return [];
    const [a,b]=t.direction==='forward'?[e.source,e.target]:[e.target,e.source];
    const [ap,bp]=t.direction==='forward'?[e.sourceHandle,e.targetHandle]:[e.targetHandle,e.sourceHandle];
    return [name(a)+(ap?' ['+ap+']':'')+' → '+name(b)+(bp?' ['+bp+']':'')];});
  return <section className="trace-step-details" data-trace-step={s.id} aria-label="当前执行步骤">
    <small>第 {trace.index+1} 步 / 共 {trace.scenario!.steps.length} 步 · {s.phase}</small>
    <h4>{s.title}</h4><p className="trace-direction">{JSON.stringify(s.sourceNodeIds)===JSON.stringify(s.targetNodeIds)?'当前对象：'+s.targetNodeIds.map(name).join(' + '):s.sourceNodeIds.map(name).join(' + ')+' → '+s.targetNodeIds.map(name).join(' + ')}</p>
    <dl><div><dt>操作类型</dt><dd>{operations[s.operation]}</dd></div>{s.dataFormat&&<div><dt>传输内容</dt><dd>{s.dataFormat}</dd></div>}{s.dataSize&&<div><dt>数据大小</dt><dd>{s.dataSize}</dd></div>}{s.condition&&<div><dt>执行条件</dt><dd>{s.condition}</dd></div>}</dl>
    <p>{s.description}</p>{s.formula&&<MathText tex={s.formula}/>}
    {!!ports.length&&<p className="trace-port-description">{ports.join('；')}{s.transfers.some(t=>t.direction==='reverse')&&' · 当前反向沿同一总线显示请求或返回，静态连接关系保持。'}</p>}
    {s.repeat&&<p>循环：{s.repeat}</p>}{s.parallelGroup&&<p>并行 / 重叠：{parallelNames[s.parallelGroup]??s.parallelGroup}。本单步表示依赖关系，不将各单元解释为完全串行。</p>}
    {!!s.dependsOn.length&&<p>前置：{s.dependsOn.map(id=>trace.scenario!.steps.find(s=>s.id===id)?.title??id).join('；')}</p>}
    {trace.scenario?.steps[trace.index+1]&&<p>下一步：{trace.scenario.steps[trace.index+1].title}</p>}
    <div className="trace-rtl">{s.rtlRefs.map(r=><SourceLink key={r.module+':'+r.line} path={'graduation_project/rtl/'+r.module+'.sv'} line={r.line}/>)}</div>
    {trace.scenario?.note&&<p>{trace.scenario.note}</p>}
    <small>教学级数据流 / 任务阶段追踪，不是逐周期 RTL 仿真；播放速度不代表 FPGA 速度。左右键可单步，输入框和代码区域保留原操作。</small>
  </section>;
}
