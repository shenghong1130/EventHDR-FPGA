import {describe,it,expect} from 'vitest';
import {hierarchy,internalHierarchy,projectHierarchy,previewGraph} from '../src/data/hierarchicalGraphs';
import {executionTraces} from '../src/data/executionTraces';
import {traceEdgeId,traceIds,traceVisual,edgeTraceState} from '../src/utils/traceGraph';
import {sameMeasuredGeometry} from '../src/utils/measuredGraph';
import {readFileSync} from 'node:fs';

describe('源码执行依赖与现有图的绑定',()=>{
  for(const page of ['overview','flow','system','ip','memory','state'] as const)for(const native of [false,true])it(page+' / native='+native+' 每步均引用真实节点与语义连线',()=>{
    const g=hierarchy(page,native).full,scenarios=executionTraces(g,page,native);expect(scenarios.length).toBeGreaterThan(0);
    for(const scene of scenarios){expect(new Set(scene.steps.map(s=>s.id)).size).toBe(scene.steps.length);
      scene.steps.forEach((s,i)=>{for(const n of [...s.sourceNodeIds,...s.targetNodeIds])expect(g.items.some(n2=>n2.id===n),s.id+':'+n).toBe(true);
        for(const t of s.transfers){const e=g.links.find(e=>traceEdgeId(e)===t.edgeId);expect(e,s.id).toBeDefined();
          const [a,b]=t.direction==='forward'?[e!.source,e!.target]:[e!.target,e!.source];expect(s.sourceNodeIds).toContain(a);expect(s.targetNodeIds).toContain(b);}
        for(const dep of s.dependsOn)expect(scene.steps.slice(0,i).some(s=>s.id===dep),s.id+':'+dep).toBe(true);
        expect(s.rtlRefs.length).toBeGreaterThan(0);
      });
    }
  });
  it('DVS 完整 18 步；同一 RMW 线正向请求、反向旧值返回、正向写入',()=>{
    const s=executionTraces(hierarchy('flow').full,'flow').find(t=>t.id==='dvs')!.steps;expect(s).toHaveLength(18);
    const request=s.find(s=>s.id==='rmw-request')!,response=s.find(s=>s.id==='rmw-response')!,write=s.find(s=>s.id==='rmw-write')!;
    expect(request.transfers[0].edgeId).toBe(response.transfers[0].edgeId);expect(write.transfers[0].edgeId).toBe(request.transfers[0].edgeId);
    expect([request.transfers[0].direction,response.transfers[0].direction,write.transfers[0].direction]).toEqual(['forward','reverse','forward']);
    const q=s.find(s=>s.id==='quant-compute')!;expect(q.sourceNodeIds).toEqual(['scratch','absmax_quant']);expect(q.transfers).toHaveLength(2);expect(s.find(s=>s.id==='quant-pass2')!.dependsOn).toEqual(['absmax-global','quant-params']);
  });
  it('合并线保留两遍读取的当前标签；commit 不从物理 DDR 发出',()=>{
    const dvs=executionTraces(hierarchy('flow').full,'flow').find(t=>t.id==='dvs')!;
    expect(dvs.steps.find(s=>s.id==='absmax-pass1')!.wireLabel).toContain('Pass 1');expect(dvs.steps.find(s=>s.id==='quant-pass2')!.wireLabel).toContain('Pass 2');
    for(const native of [false,true]){const sc=executionTraces(hierarchy('system',native).full,'system',native).find(t=>t.id==='scratch')!;
      const commit=sc.steps.filter(s=>s.id.startsWith('sc-commit'));expect(commit[0].sourceNodeIds).toEqual([native?'mig_ui_master':'psddrc']);for(const s of commit)expect(s.sourceNodeIds).not.toContain(native?'plddr':'ddr');}
  });
  it('可执行 RTL 在 START 触发 APS；完整任务展示真实重叠并保留分支自身依赖',()=>{
    const source=readFileSync(new URL('../../graduation_project/rtl/efhi_preprocess_top.sv',import.meta.url),'utf8').replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g,'');
    expect(source).toMatch(/if\s*\(start_pulse\)\s*begin\s*ldr_start\s*<=\s*flags\[/);
    const task=executionTraces(hierarchy('ip').full,'ip').find(t=>t.id==='task')!;
    expect(task.steps.find(s=>s.id==='parallel-start')!.transfers).toHaveLength(2);
    expect(task.steps.find(s=>s.id==='parallel-compute')!.transfers).toHaveLength(2);
    expect(task.steps.find(s=>s.id==='absmax-pass1')!.dependsOn).toEqual(['dvs-repeat']);
    expect(task.steps.find(s=>s.id==='aps-return')!.dependsOn).toEqual(['parallel-start']);
    expect(task.steps.at(-1)!.dependsOn).toEqual(['event-ready','ldr-ready']);
    const sys=executionTraces(hierarchy('system',true).full,'system',true).find(t=>t.id==='task')!;
    expect(sys.steps.find(s=>s.id==='APS-ar-dm')!.dependsOn).toEqual(['start-task']);
    expect(sys.steps.find(s=>s.id==='system-ldr')!.title).toContain('等待已启动');
  });
  it('执行顺序不依赖连线数组排列；L1 合并路径保留每一原始语义 ID',()=>{
    const model=hierarchy('flow'),original=executionTraces(model.full,'flow');
    expect(executionTraces({...model.full,links:[...model.full.links].reverse()},'flow')).toEqual(original);
    const g=projectHierarchy(model,1,false),s=original.find(t=>t.id==='dvs')!.steps.find(s=>s.id==='dvs-weight')!;
    expect(g.links.some(e=>traceIds(e).includes(s.transfers[0].edgeId))).toBe(true);
    const v=traceVisual(true,[s],0,true,false,1,true);expect(g.links.filter(e=>edgeTraceState(e,v).state==='current')).toHaveLength(1);
  });
  it('预览与完整页面共用 DVS/APS 步骤，局部预览不产生不存在的连接',()=>{
    const model=hierarchy('flow');for(const [id,lane] of [['eventpath','dvs'],['apspath','aps']]){
      const g=previewGraph(model.full.items.find(n=>n.id===id)!)!;
      expect(executionTraces(g).find(t=>t.id===lane)!.steps).toEqual(executionTraces(model.full,'flow').find(t=>t.id===lane)!.steps);
    }
  });
  it('单 DDR 不引用 MIG/CDC；双 DDR 含前向、返回及 commit',()=>{
    const single=executionTraces(hierarchy('system',false).full,'system',false).find(t=>t.id==='scratch')!;
    expect(JSON.stringify(single)).not.toMatch(/cdc-fifos|plddr|vendor-mig|ui_async_bridge/);
    const dual=executionTraces(hierarchy('system',true).full,'system',true).find(t=>t.id==='scratch')!;
    expect(dual.steps.some(s=>s.targetNodeIds.includes('plddr')&&s.operation==='read-request')).toBe(true);
    expect(dual.steps.some(s=>s.sourceNodeIds.includes('plddr')&&s.operation==='read-response')).toBe(true);
    expect(dual.steps.some(s=>s.id.startsWith('sc-commit-'))).toBe(true);
  });
  it('悬浮预览继承当前 DDR 模式；浮点噪声不触发重新走线，真实端口变化仍更新',()=>{
    for(const native of [false,true]){const node=hierarchy('system',native).full.items.find(n=>n.id==='ddr')!;const g=previewGraph(node)!;expect(g.items.some(n=>n.id==='plddr')).toBe(native);}
    const n={x:0,y:0,width:260,height:245,layoutKey:'test',ports:[{id:'out',direction:'output' as const,side:'right' as const,x:263,y:120}]};
    const a=new Map([['n',n]]);expect(sameMeasuredGeometry(a,new Map([['n',{...n,x:.0003}]]))).toBe(true);
    expect(sameMeasuredGeometry(a,new Map([['n',{...n,ports:[{...n.ports[0],y:121}]}]]))).toBe(false);
  });
  it('FSM 跳过清零、禁用 LDR 与 ABORT 按真实分支，ABORT 不进入 DONE',()=>{
    const traces=executionTraces(hierarchy('state').full,'state');
    expect(traces.find(t=>t.id==='skip-clear')!.steps.flatMap(s=>s.targetNodeIds)).not.toContain('T_CLEAR');
    expect(traces.find(t=>t.id==='no-ldr')!.steps.find(s=>s.targetNodeIds.includes('T_DRAIN'))!.condition).toContain('!flags');
    const abort=traces.find(t=>t.id==='abort')!;expect(abort.steps.flatMap(s=>s.targetNodeIds)).not.toContain('T_DONE');expect(abort.steps.at(-1)!.targetNodeIds).toEqual(['T_IDLE']);
  });
  for(const module of ['evt_reader','q12_weight','accum_engine','absmax_quant','quant_core','ldr_path','axi_master_mux_multi','scratch_channel','ui_async_bridge','mig_ui_master'])it(module+' 内部图存在完整绑定并复用预览',()=>{
    const g=internalHierarchy(module)!.full,trace=executionTraces(g,'processing',false,module)[0];expect(trace.steps.length).toBeGreaterThan(4);
    for(const s of trace.steps)for(const t of s.transfers)expect(g.links.some(e=>traceEdgeId(e)===t.edgeId)).toBe(true);
  });
});
