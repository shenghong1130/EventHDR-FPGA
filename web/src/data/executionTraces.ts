import type {Graph} from './hierarchicalGraphs';
import type {ExecutionTrace,TraceOperation,TraceStep,TraceTransfer} from '../utils/traceGraph';
import {traceEdgeId,traceIds} from '../utils/traceGraph';

type Pair=readonly [string,string];
type Draft=Omit<TraceStep,'transfers'|'dependsOn'|'rtlRefs'> & {pairs?:Pair[];rtlRefs?:TraceStep['rtlRefs'];dependsOn?:string[]};
const ref=(module:string,line:number)=>[{module,line}];
const compute=(id:string,title:string,n:string,description:string,module=n,line=1,extra:Partial<Draft>={}):Draft=>({id,title,sourceNodeIds:[n],targetNodeIds:[n],description,operation:'compute',phase:'模块计算',rtlRefs:ref(module,line),...extra});
const move=(id:string,title:string,a:string,b:string,operation:TraceOperation,description:string,module:string,line:number,extra:Partial<Draft>={}):Draft=>({id,title,sourceNodeIds:[a],targetNodeIds:[b],pairs:[[a,b]],operation,description,phase:'模块间数据依赖',rtlRefs:ref(module,line),...extra});

// These are reviewed task/dependency sequences, NEVER the graph's edge order.
export const dvsSteps:Draft[]=[
  move('dvs-read','从 PS DDR 读取 Event2D','dvs','evt_reader','read-response','MM2S 返回 128-bit 事件记录；图中输入对象代表 PS DDR 缓冲区。读请求由 PL 发出，系统架构中可分段查看。','evt_reader',34,{dataFormat:'Event2D · 128 bit / record',dataSize:'N × 16 B',condition:'T_EVT；evt_start；rd_req 保持到 rd_ack'}),
  compute('dvs-decode','解析事件记录','evt_reader','从事件记录解码 x、y、p、t；这一步是同一 Reader 的内部处理。','evt_reader',1,{dataFormat:'x / y / p / t'}),
  compute('dvs-filter','时间窗筛选与 ROI 坐标转换','evt_reader','筛除半开窗与 ROI 外事件；输出局部坐标及相对时间。','evt_reader',1,{condition:'t₀ ≤ t < t₀+T；x∈[240,1040)，y∈[60,660)',formula:String.raw`x_l=x-240,\quad y_l=y-60,\quad \Delta t=t-t_0`}),
  move('dvs-weight','送入 Q12 时间权重计算','evt_reader','q12_weight','compute','当前 RTL 唯一实现为倒数乘法、加舍入项和右移；相对时间由 Reader 提供，不把组合逻辑拆成虚构时钟周期。','q12_weight',42,{formula:String.raw`u=\min(16384,(\Delta t K_Q+2^{27})\gg28)`,dataFormat:'Δt[13:0] → bin_L[2:0], w_L[12:0], w_R[11:0]'}),
  move('dvs-dispatch','分发坐标、bin 与权重','q12_weight','accum_engine','control','根据 ready 选择可接收的引擎。默认 4 个引擎可重叠处理不同事件；图中 Accumulation 代表引擎组。','efhi_preprocess_top',474,{parallelGroup:'4-engine-overlap',condition:'ev_valid && ev_ready；目标引擎空闲',dataFormat:'局部 x/y/p · bin_L · Q12 weights'}),
  move('rmw-request','发送 Scratch 读取请求','accum_engine','scratch','read-request','锁存当前事件对应地址和带符号增量，请求读取旧体素。读请求不携带旧体素值。','accum_engine',97,{phase:'RMW · Read request',dataFormat:'Scratch 地址 / word_sel',condition:'目标字权重非零；边界 bin 不越界'}),
  move('rmw-response','Scratch 返回旧体素值','scratch','accum_engine','read-response','复用同一条 RMW 双向连线，反向显示返回数据；等待 rmw_done。','accum_engine',110,{phase:'RMW · Read response',dataFormat:'旧值 INT32 · 相邻 bins'}),
  compute('rmw-modify','计算新的饱和累加值','accum_engine','分别将旧值与极性对应的 Q12 增量相加，执行 sat_add32；相同地址访问由上层仲裁保持一致性。','accum_engine',115,{phase:'RMW · Modify',formula:String.raw`V_{new}=\operatorname{sat}_{32}(V_{old}+p\,w)`,dataFormat:'INT32',parallelGroup:'4-engine-overlap'}),
  move('rmw-write','将新体素值写回 Scratch','accum_engine','scratch','write','写回更新后的体素；单引擎等待 rmw_wr_done 后才能接受下一增量，不把请求受理当成物理提交。','accum_engine',97,{phase:'RMW · Write',dataFormat:'新值 INT32',condition:'rmw_wr_done 后释放本引擎'}),
  compute('dvs-repeat','重复事件累加并等待排空','accum_engine','示范一个代表性事件的 RMW；所有事件及引擎完成后才允许扫描，扫描与本窗事件累加不并行。','efhi_preprocess_top',1420,{repeat:'对有效事件及其最多两个非零 bin 增量重复；默认 4 引擎可重叠。',condition:'ev_done：Reader 结束且引擎/待发请求排空'}),
  move('absmax-pass1','第一遍读取 Scratch','scratch','absmax_quant','read-response','S_SCAN 遍历同一本窗 Scratch 面的全部 INT32，计算整个张量的最大绝对值。','absmax_quant',270,{phase:'Absmax · Pass 1',wireLabel:'Pass 1 · INT32',dataFormat:'INT32 · 256-bit beat / 8 elements',dataSize:'600 × 800 × 5 × 4 = 9,600,000 B',repeat:'扫描整域，不是逐通道归一化。'}),
  compute('absmax-global','锁存全局最大绝对值 M','absmax_quant','S_BROAD 锁存 M。M=0 时进入 S_ZERO 直接写零，本常规场景接下来展示 M>0 分支。','absmax_quant',283,{phase:'Absmax · Global M',formula:String.raw`M=\max_i|V_i|`,dataFormat:'M · UINT32',condition:'第一遍所有读返回已消费'}),
  move('quant-params','向量化核提供 M 与 k127','absmax_quant','quant_core','control','S_RECIP 串行恢复余数除法，一窗求一次 K 与 k127，作为量化核的稳定参数。此箭头只传参数。','absmax_quant',305,{phase:'Quantization · Parameters',formula:String.raw`K=\lfloor2^{38}/M\rfloor,\quad k_{127}=127K`,condition:'M>0；倒数计算完成'}),
  move('quant-pass2','第二遍直接重读 Scratch','scratch','quant_core','read-response','原始 INT32 样本直接重新送入量化通路，不经过 Absmax 输出。M/k127 是另一独立输入。','absmax_quant',320,{phase:'Quantization · Pass 2',wireLabel:'Pass 2 · INT32',dataFormat:'INT32 · 256-bit beat',dataSize:'完整 Scratch 重读 9,600,000 B',dependsOn:['absmax-global','quant-params'],repeat:'4 beats / group；读缓冲与处理可重叠。'}),
  { ...compute('quant-compute','双输入就绪后执行 INT8 量化','quant_core','同时强调样本输入和参数输入。8 lane 并行，每核 S1/S2/S3 三拍流水、S4 组合校正/舍入/饱和；本步骤不是一拍仿真。','quant_core',20,{phase:'Quantization · Compute',wireLabel:'INT32 · M/k127',formula:String.raw`q=\operatorname{clip}_{[-128,127]}(\operatorname{round}_{even}(127V/M))`,parallelGroup:'8-lane-3-stage-pipeline',condition:'M、k127 在流水期间保持稳定；默认 tie-even'}),sourceNodeIds:['scratch','absmax_quant'],targetNodeIds:['quant_core'],pairs:[['scratch','quant_core'],['absmax_quant','quant_core']]},
  move('event-pack','打包 INT8 输出','quant_core','event-pack','write','absmax_quant 的父模块逻辑把 INT8 聚合成 32B 输出；并非新增一个独立 RTL 实例。','absmax_quant',403,{phase:'Output Packing',dataFormat:'INT8 → 256-bit / 32 B'}),
  move('event-write','写回 PS DDR 输出缓冲区','event-pack','event','write','经主 AXI 写口写回；量化 done 表示本来源停止新写；主 MUX 普通输出在 WLAST 受理时回 posted done，AXI B 仍需最终 DRAIN 排空。','absmax_quant',468,{dataFormat:'HWC INT8',dataSize:'2,400,000 B',condition:'输出写通道握手及完成条件满足'}),
  compute('event-ready','生成 Event INT8 Tensor','event','输出缓冲区包含 600×800×5 INT8 张量。下游 NPU 是逻辑消费者，本阶段表示逻辑结果形成；PS 消费仍须等待整任务 DRAIN / DONE，不声称 NPU 硬件或 PS 软件运行结果。','efhi_preprocess_top',424,{dataFormat:'600 × 800 × 5 · HWC INT8',dataSize:'2,400,000 B'}),
];
export const apsSteps:Draft[]=[
  compute('aps-ready','PS DDR 中准备 APS BGR888','aps','输入准备是系统使用前提，演示不代表相机接收或 PS 应用的实测运行结果。','ldr_path',1,{phase:'输入前提',dataFormat:'3840 × 2160 × 3 · UINT8 BGR',dataSize:'24,883,200 B'}),
  move('aps-request','请求 ROI 对应的完整原始行','aps-read','aps','read-request','PL 侧 MM2S 发起读取；静态输入线表达流入方向，此步沿同一路径反向显示请求。resize 模式读取 1800 条完整源行，含对齐开销。','ldr_path',374,{phase:'APS · Read request',dataFormat:'地址 / beats',dataSize:'请求总量 20,889,600 B（含对齐）；有效源行 20,736,000 B',condition:'START 触发 ldr_start；LDR_ENABLE；resize_en=1；rd_req/rd_ack'}),
  move('aps-return','DataMover 返回 BGR 源数据','aps','aps-read','read-response','DDR 数据经 MM2S 返回；请求和返回不是相同传输方向。','ldr_path',387,{dataFormat:'AXIS 256-bit / 32 B',condition:'rd_valid && rd_ready'}),
  move('aps-buffer','准备三行缓冲与像素窗口','aps-read','resize','read-response','接收三条对应源行并形成每通道 3×3 九抽头窗口；等待源数据有效再计算。','ldr_path',180,{dataFormat:'BGR UINT8 · 3 rows',condition:'S_R3_RD 收到 rd_last 后进入 S_R3_COL'}),
  compute('aps-average','计算 3×3 Area Average','resize','例如九个样本为 0..8，和为 36，输出 ((36+4)×1821)>>14 = 4。实际每个通道分别计算。','ldr_path',219,{formula:String.raw`y=((\sum_{j=0}^{8}p_j+4)\cdot1821)\gg14`,dataFormat:'UINT8 / channel'}),
  move('aps-map','映射 720P 逻辑坐标并取 ROI','resize','aps-roi','compute','源坐标与 720P ROI 坐标映射同时决定取样位置，不生成或存储完整 1280×720 中间帧。','ldr_path',180,{dataFormat:'ROI [240,1040) × [60,660)',condition:'直接产生 800×600 输出区域'}),
  move('aps-color','按 INPUT_BGR 重排通道','aps-roi','aps-rgb','compute','按参数选择 BGR→RGB 或保留输入顺序；没有 gamma 计算。','ldr_path',149,{dataFormat:'600 × 800 × 3 · RGB UINT8'}),
  move('aps-pack','打包 RGB 输出','aps-rgb','ldr_path','write','逐像素填充输出暂存，攒够 32B 后提交写请求；行尾按实际选通处理。','ldr_path',398,{phase:'Output Packing',dataFormat:'RGB UINT8 → 256-bit'}),
  move('aps-write','写回 PS DDR','ldr_path','ldr','write','wr_gnt 表示受理；wr_out 等待本来源 wr_done。当前主 MUX 普通输出在 WLAST 受理时回 posted done，并非 AXI B；整任务最终由 DRAIN 等待真正的在途排空。','ldr_path',330,{dataSize:'1,440,000 B',condition:'wr_out == 0',repeat:'对 ROI 的 600 行重复源行读取、计算、打包与写回。'}),
  compute('ldr-ready','生成 LDR UINT8 Tensor','ldr','逻辑结果为 HWC RGB UINT8；本模块 done 不等于整任务 DONE，PS 消费须等待 DRAIN / DONE。无完整 720P 中间帧落 DDR。','ldr_path',365,{dataFormat:'600 × 800 × 3 · RGB UINT8',dataSize:'1,440,000 B'}),
];

function branch(drafts:Draft[],first:string[]=[],group?:string):Draft[]{return drafts.map((d,i)=>({...d,dependsOn:d.dependsOn??(i?[drafts[i-1].id]:first),parallelGroup:d.parallelGroup??group}));}
function together(id:string,title:string,a:Draft,b:Draft):Draft{
  return {id,title,phase:'可重叠的独立通路',operation:'control',sourceNodeIds:[...new Set([...a.sourceNodeIds,...b.sourceNodeIds])],targetNodeIds:[...new Set([...a.targetNodeIds,...b.targetNodeIds])],pairs:[...(a.pairs??[]),...(b.pairs??[])],description:a.title+'：'+a.description+' '+b.title+'：'+b.description+' 两路仅为同屏合并展示，各自按握手推进，无跨路数据依赖，不表示同一个 RTL 时钟周期。',rtlRefs:[...(a.rtlRefs??[]),...(b.rtlRefs??[])],dataFormat:[a.dataFormat,b.dataFormat].filter(Boolean).join('；'),dependsOn:[...new Set([...(a.dependsOn??[]),...(b.dependsOn??[])])],parallelGroup:'dvs-aps-overlap'};
}
function processingTask(control:Draft[],clear:Draft[]):Draft[]{
  const dvs=branch(dvsSteps,['ip-start'],'dvs-aps-overlap'),aps=branch(apsSteps,[],'dvs-aps-overlap');
  aps[1]={...aps[1],dependsOn:['aps-ready','ip-control']};
  const clr={...clear[0],dependsOn:['ip-control'],dataFormat:'Scratch 全零写'},start={...control[1],dependsOn:['ip-clear']};
  const launch=together('parallel-start','START：APS 与可选 CLEAR 可重叠',clr,aps[1]);launch.rtlRefs!.push({module:'efhi_preprocess_top',line:681});
  launch.condition='场景：clear_en=1、LDR_ENABLE=1；APS 由 START 启动，不等待 DVS';
  const dual=together('parallel-compute','并行依赖示例：Q12 权重与 APS ROI',dvs[3],aps[5]);dual.operation='compute';
  const aliases:Record<string,string>={'ip-clear':'parallel-start','aps-request':'parallel-start','dvs-weight':'parallel-compute','aps-map':'parallel-compute'};
  const join=compute('ip-drain','等待两路完成，DRAIN 后 DONE / IRQ','control','T_LDR 只等待已启动的 APS（完成脉冲已锁存）；quant_done / ldr_done 只推进阶段。最终 drain_ok 包含主口 B 在途，正常切面后 DONE；本地 posted done 不是整任务完成。','efhi_preprocess_top',1493,{rtlRefs:[{module:'efhi_preprocess_top',line:681},{module:'efhi_preprocess_top',line:1493},{module:'efhi_preprocess_top',line:1526}],condition:'event/ldr 来源不再发新写；drain_ok && !abort_pending',dependsOn:['event-ready','ldr-ready']});
  const order=[{...control[0],dependsOn:[]},aps[0],launch,aps[2],start,dvs[0],aps[3],dvs[1],dvs[2],aps[4],dual,dvs[4],dvs[5],aps[6],dvs[6],dvs[7],aps[7],dvs[8],dvs[9],aps[8],aps[9],...dvs.slice(10),join];
  return order.map(d=>({...d,dependsOn:[...new Set((d.dependsOn??[]).map(id=>aliases[id]??id))]}));
}

function fsmDrafts(scenario:string):Draft[]{
  const start=scenario==='skip-clear'?['T_IDLE','T_EVT']:['T_IDLE','T_CLEAR','T_EVT'];
  const states=scenario==='abort'? [...start,'T_DRAIN','T_IDLE']: [...start,'T_SCANQUANT','T_LDR','T_DRAIN','T_DONE','T_IDLE'];
  const conditions:Record<string,string>={'T_IDLE>T_CLEAR':'start_pulse && clear_en','T_IDLE>T_EVT':'start_pulse && !clear_en','T_CLEAR>T_EVT':'clr_started && clr_done && mux_outstanding==0','T_EVT>T_SCANQUANT':'ev_done','T_SCANQUANT>T_LDR':'quant_done','T_LDR>T_DRAIN':scenario==='no-ldr'?'!flags[FLAG_LDR_ENABLE]':'ldr_done','T_EVT>T_DRAIN':'abort_pulse / soft_reset_pulse（优先级覆盖）','T_DRAIN>T_DONE':'drain_ok && !abort_pending','T_DRAIN>T_IDLE':'drain_ok && abort_pending','T_DONE>T_IDLE':'下一拍'};
  return [compute('fsm-idle','等待 START','T_IDLE','初始状态；等待配置及 START。','efhi_preprocess_top',408,{phase:'Task FSM'}),...states.slice(1).map((to,i)=>{
    const from=states[i];return move('fsm-'+i+'-'+to,from+' → '+to,from,to,'state-transition',to==='T_DRAIN'?(scenario==='abort'?'中止先进入 DRAIN，等待事务及引擎排空，之后回 IDLE；不会经过 DONE。':'LDR 完成或禁用后进入 DRAIN，保持在途事务排空。'):to==='T_DONE'?'正常排空后翻转本窗 ping-pong 面并进入 DONE。':to==='T_LDR'?(scenario==='no-ldr'?'仍短暂进入 T_LDR，禁用条件直接转 DRAIN；START 时未启动 APS。':'进入等待已由 START 启动的 APS 的状态；APS 可能已经结束，T_LDR 不负责首次启动。'):from==='T_IDLE'?'START 同时启动启用的 APS；FSM 按 clear_en 选择 CLEAR / EVT，DVS 须等待可选清零完成。':'根据真实条件跳转；没有独立 T_ABORT 或 T_ERROR 状态。','efhi_preprocess_top',408,{phase:'Task FSM',condition:conditions[from+'>'+to],dataFormat:to==='T_DONE'?'DONE / IRQ source':undefined});}),
  ];
}
function systemDrafts(native:boolean){
  const cfg=[move('cpu-hpm','ARM 发起寄存器访问','ps','hpm','control','PS 通过 HPM 发起 AXI-Lite 配置，此演示表示访问关系，不代表 PS 驱动已经运行。','ctrl_regs_axi_lite',1),move('hpm-sc','控制请求进入 SmartConnect','hpm','ctrlsc','control','Control SmartConnect 将控制事务送往 IP。','ctrl_regs_axi_lite',1),move('sc-regs','写入配置并发出 START','ctrlsc','ctrl_regs_axi_lite','control','配置时间窗、地址、FLAGS、CLEAR_CTRL；dual DDR 先检查 DDR_READY，START 后由顶层 FSM 调度。','efhi_preprocess_top',408,{condition:native?'init_calib_complete；STATUS.DDR_READY；配置合法':'配置合法；start_pulse'}),compute('start-task','IP 调度 CLEAR → EVT → SCANQUANT → LDR','ctrl_regs_axi_lite','FSM 门控 CLEAR→EVT→SCANQUANT，但当前可执行代码在 START 直接触发 ldr_start，APS 可与 CLEAR / DVS 重叠；T_LDR 是后续等待状态。','efhi_preprocess_top',408)];
  const input=(dm:string,lane:string)=>[
    move(lane+'-ar-dm',lane+' PL 发起 AXI 读请求',dm,'datasc','read-request','AR 请求向 PS 内存系统前进；MM2S 的 R 返回方向相反。','efhi_preprocess_top',1,{dataFormat:'ARADDR / ARLEN',condition:lane==='APS'?'START 后 ldr_start && LDR_ENABLE；不等待 T_LDR':'evt_start；若清零则等待 CLEAR 完成及排空',parallelGroup:'dvs-aps-overlap'}),
    move(lane+'-ar-hp',lane+' 请求经过 HP0','datasc','hp0','read-request','经 Data SmartConnect 到 HP0_FPD。','efhi_preprocess_top',1),
    move(lane+'-ar-ddrc',lane+' 请求到 PS DDR Controller','hp0','psddrc','read-request','PS 内部访存路径为逻辑表示。','efhi_preprocess_top',1),
    move(lane+'-ar-ddr',lane+' DDR 读取','psddrc','ddr','read-request','发起内存读取，数据尚未返回。','efhi_preprocess_top',1),
    move(lane+'-r-ddrc',lane+' 返回读数据','ddr','psddrc','read-response','DDR 物理读取数据经控制器转换为 AXI R；此图是系统访问关系，不展开 DDR 电气时序。','efhi_preprocess_top',1,{dataFormat:'DDR 物理读数据 → 控制器'}),
    move(lane+'-r-hp',lane+' 读数据经过 HP0','psddrc','hp0','read-response','AXI 响应方向与 AR 相反。','efhi_preprocess_top',1,{dataFormat:'RDATA / RVALID / RLAST'}),
    move(lane+'-r-sc',lane+' 响应返回 Data SmartConnect','hp0','datasc','read-response','可存在多个 Outstanding 事务；本演示选取代表性一笔，不声明逐周期对应。','axi_master_mux_multi',1,{parallelGroup:'axi-outstanding'}),
    move(lane+'-r-dm',lane+' 数据返回 MM2S / 处理模块','datasc',dm,'read-response','MM2S 将数据送往 IP 内部处理模块；此系统图没有单独画 AXIS 内部线，可进入 DVS/APS 原理图查看。','efhi_preprocess_top',1,{dataFormat:'256-bit AXIS；ready/valid 反压'}),
  ];
  const chain=native?['mainaxi','scratch-route','cdc-fifos','mig_ui_master','vendor-mig','plddr']:['mainaxi','datasc','hp0','psddrc','ddr'];
  const scratch=[...chain.slice(1).map((b,i)=>move('sc-req-'+i,'Scratch 读请求 · '+chain[i]+' → '+b,chain[i],b,'read-request',native?'100 MHz 本地请求经 Scratch Routing、异步命令 FIFO 到 300 MHz MIG native UI 和 PL DDR。':'SCRATCH_NATIVE=0：Scratch 经主 AXI 访问 PS DDR，不经过 CDC / MIG / PL DDR。','efhi_preprocess_top',809,{phase:'Scratch · Read request',condition:native?'MIG 已校准；命令 / FIFO ready':'AXI 请求受理',dataFormat:'地址 / beats'})),
    ...chain.slice(0,-1).reverse().map((b,i)=>{const a=[...chain].reverse()[i];return move('sc-rsp-'+i,'Scratch 旧值返回 · '+a+' → '+b,a,b,'read-response',native?'按相反方向返回读取数据；异步返回 FIFO 与前向命令 FIFO 独立。':'按相反方向经 AXI R 通道返回旧体素数据；没有异步 FIFO。',native?'ui_async_bridge':'axi_master_mux_multi',native?174:1,{phase:'Scratch · Read response',dataFormat:a==='ddr'||a==='plddr'?'DDR 物理数据（逻辑载荷 INT32）':'256-bit / INT32'});}),
    compute('sc-rmw','执行 RMW 修改，扫描等待事件排空','mainaxi','累加先读旧值、修改再写回；事件结束后第一遍求 M，再第二遍重读样本量化。详细算法在 DVS 场景逐步展示。','accum_engine',115),
    ...chain.slice(1).map((b,i)=>move('sc-write-'+i,'Scratch 写入 · '+chain[i]+' → '+b,chain[i],b,'write','写命令与写数据存在独立握手和反压；请求受理不等于写提交。','efhi_preprocess_top',809,{phase:'Scratch · Write',dataFormat:'新 INT32 / byte strobes',parallelGroup:native?'cmd-wdata-fifos':'axi-write-channels'})),
    compute('sc-commit-source',native?'MIG UI 主控生成 posted commit':'PS DDR 控制器返回 AXI B',native?'mig_ui_master':'psddrc',native?'命令与写数据被 UI 接受后，由 mig_ui_master 产生令牌；不是外部 DDR4 返回写 ACK，也不是软件可见性证明。':'AXI B 由内存控制器接口返回；物理 DDR 芯片不生成 AXI B。普通 SC 等 B；SC_DONE_AT_W 宏可提前本地 done，最终仍靠 DRAIN。',native?'mig_ui_master':'axi_master_mux_multi',native?239:1186,{phase:'Scratch · Commit',operation:'control',dataFormat:native?'posted commit token':'BRESP'}),
    ...(native?['mig_ui_master','cdc-fifos','scratch-route','mainaxi']:['psddrc','hp0','datasc','mainaxi']).slice(1).map((b,i)=>{const path=native?['mig_ui_master','cdc-fifos','scratch-route','mainaxi']:['psddrc','hp0','datasc','mainaxi'];const a=path[i];return move('sc-commit-'+i,'Scratch 完成返回 · '+a+' → '+b,a,b,'control',native?'UI 主控的 posted commit 经返回 FIFO 跨回 PL，不沿物理 DDR 连线虚构 ACK。':'AXI B 沿 HP0 与 Data SmartConnect 回到主口，在途计数独立回收。',native?'ui_async_bridge':'axi_master_mux_multi',native?238:1186,{phase:'Scratch · Commit',dataFormat:native?'commit token':'BRESP'});})];
  const outChain=['mainaxi','datasc','hp0','psddrc','ddr'];
  const output=[...outChain.slice(1).map((b,i)=>move('out-'+i,'输出写回 · '+outChain[i]+' → '+b,outChain[i],b,'write','Event/LDR 均写 PS DDR。普通输出 out_wr_done 当前在 WLAST 受理时返回，属于 posted 本地完成；最终 DRAIN 还要等 AXI B 在途排空。','efhi_preprocess_top',698,{phase:'Output Write',dataFormat:'AXI AW / W / B；256 bit'})),compute('drain','DRAIN 等待所有在途事务','mainaxi','同时满足主口无在途、全部引擎 idle、无待发 RMW、quant 不忙，才正常切面并 DONE。','efhi_preprocess_top',1526,{condition:'mux_outstanding==0 && (&eng_idle) && !pend_v && !quant_busy'}),compute('done-status','更新完成状态','ctrl_regs_axi_lite','顶层 T_DONE 更新状态；IRQ_EN 与中断源锁存控制通知。','efhi_preprocess_top',444,{dataFormat:'PAIR_READY / LDR_DONE / EVENT_DONE'}),move('irq','IRQ 通知 PS','ctrl_regs_axi_lite','ps','interrupt','pl_ps_irq0 通知；ABORT 排空路径回 IDLE，不走正常 DONE。','efhi_preprocess_top',1315,{condition:'IRQ_EN && 锁存中断源'}),compute('ps-results','PS 可读取结果缓冲区','ps','这是系统使用关系：软件应按平台要求完成缓存一致性处理后消费结果；此处不虚构已执行的 PS 应用或 NPU 推理。','efhi_preprocess_top',444)];
  const status=[move('status-sc','PS 读取状态：寄存器返回','ctrl_regs_axi_lite','ctrlsc','read-response','AXI-Lite 读状态时，R 响应沿控制总线反向返回。','ctrl_regs_axi_lite',1),move('status-hpm','状态返回 HPM','ctrlsc','hpm','read-response','不把 PS 寄存器访问的发起方向当成读取数据方向。','ctrl_regs_axi_lite',1),move('status-ps','PS 接收 STATUS','hpm','ps','read-response','可轮询状态或在 IRQ 后读取状态，清中断按寄存器语义处理。','ctrl_regs_axi_lite',1)];
  return {cfg,input,scratch,output,status};
}

const internalDefinitions:Record<string,{title:string;description:string;line:number;formula?:string;operation?:TraceOperation}[]>={
  q12_weight:[{title:'读取相对时间并乘 K_Q',description:'Δt 已由 evt_reader 产生；LANES generate 为组合计算，不把此教学分解误写成流水寄存器。',line:42},{title:'加舍入项、右移与饱和保护',description:'加 2²⁷ 后按 k_shift（当前 B=28）右移，上限 16384。',line:55,formula:String.raw`u=\min(16384,(\Delta tK_Q+2^{27})\gg28)`},{title:'拆分 bin 与右权重',description:'bin_L=u[14:12]；w_R=u[11:0]。',line:59},{title:'计算守恒的左权重',description:'w_L 为 13 bit，允许 4096；w_L+w_R=4096。',line:61,formula:String.raw`w_L=4096-w_R`}],
  quant_core:[{title:'S1 宽乘与符号寄存',description:'|V| × k127。',line:42},{title:'S2 估计商',description:'生成 |V|×127，取 prod>>38。',line:63},{title:'S3 精确余数',description:'r=127|V|−q₀M，乘回并相减。',line:77},{title:'S4 组合校正、舍入、符号与 clip',description:'最多一次商校正；默认 tie-even，legacy 是独立配置；恢复符号、夹到 [-128,127]。输入到输出三拍，S4 为组合逻辑；多样本流水重叠。',line:95,formula:String.raw`q=\operatorname{clip}_{[-128,127]}(\operatorname{round}_{even}(127V/M))`}],
  ldr_path:[{title:'接收三条源行',description:'resize_en=1 的代表性数据块；不生成完整 720P 中间帧。',line:374,operation:'read-response'},{title:'准备九抽头像素',description:'每通道读取 3×3 源窗口。',line:180},{title:'面积平均与 ROI 映射',description:'只产生 ROI 区域输出，坐标映射用于选取源窗口。',line:219,formula:String.raw`y=((\sum p_j+4)\cdot1821)\gg14`},{title:'BGR/RGB 与 32B 打包',description:'由 INPUT_BGR 选择通道顺序。',line:398},{title:'AXI 写回并等待完成',description:'wr_gnt 受理，wr_out==0 才本模块完成；当前普通输出 wr_done 为 WLAST posted，整任务另等 DRAIN / AXI B。',line:365,operation:'write'}],
  ui_async_bridge:[{title:'PL 100 MHz 发起请求',description:'本地电平请求保持到 ack；FIFO 满时反压而不是丢请求。',line:185},{title:'前向 cmd / wdata FIFO',description:'两条 FIFO 可并行，Gray 指针跨时钟域；不把跨域当作固定一拍。',line:166},{title:'MIG UI 300 MHz 消费命令',description:'请求经 mig_ui_master 到 native UI；写数据独立握手。',line:251},{title:'返回 rdata / commit FIFO',description:'读数据及 posted commit 经独立返回 FIFO 回到 100 MHz。',line:174}],
  accum_engine:[{title:'生成地址与带符号增量',description:'最多相邻两个非零 bin；右端边界不越界。',line:72},{title:'锁存 RMW 请求并等待读返回',description:'rmw_req 保持；收到 rmw_done 后才能相加。',line:97,operation:'read-request'},{title:'sat_add32 修改旧值',description:'逐次饱和加法，与 INT32 参考口径一致。',line:115},{title:'写回并等待 rmw_wr_done',description:'一个引擎只允许一笔未完成 RMW；多个引擎可重叠。',line:97,operation:'write'}],
  absmax_quant:[{title:'第一遍读 Scratch',description:'S_SCAN 读取完整 INT32 面。',line:270,operation:'read-response'},{title:'计算每 beat 绝对值最大值',description:'8 个 INT32 比较后更新全局 M。',line:157},{title:'锁存 M 并准备 k127',description:'M>0：39 拍串行求倒数；M=0 则全零快路径，省略第二遍读。',line:283},{title:'第二遍直接重读 Scratch',description:'此教学连线是先后依赖，不表示 INT32 数据流经 M 寄存器。量化样本直接来自 Scratch，另一路输入为 M/k127。',line:320,operation:'read-response'},{title:'8 lane 并行量化',description:'每核三拍流水；样本与参数为两种输入。',line:139},{title:'打包写回与完成门控',description:'写残留排空后才 done；读缓冲、计算、写可重叠。',line:403,operation:'write'}],
  evt_reader:[{title:'解码 Event2D',description:'128-bit 记录 x/y/p/t。',line:1},{title:'窗口与 ROI 过滤',description:'半开时间窗、坐标范围与可选热点剔除。',line:1},{title:'局部坐标及 Δt',description:'减去 ROI 偏移与窗口起点。',line:1},{title:'ready/valid 分发',description:'下游反压；Reader 完成并不等于引擎已排空。',line:1}],
  axi_master_mux_multi:[{title:'请求仲裁',description:'多客户端请求竞争主口；按当前实现仲裁。',line:1},{title:'读 Outstanding 归属',description:'记录事务所有者与长度，有界多在途，不是全串行请求。',line:1},{title:'写所有者与 AW/W/B',description:'写通道可独立握手，并与读取重叠。',line:1},{title:'响应按归属回传',description:'R/B 按归属路由；反压与计数共同保证完成语义。',line:1}],
  scratch_channel:[{title:'SCAN/CLEAR 命令',description:'一次一笔；当前 scratch_channel 不承接 SC RMW。',line:1},{title:'分段与读上下文',description:'锁存 base/left/off/seg。',line:1},{title:'扫描读或 CLEAR 零写',description:'SCAN 读流直通；CLEAR 写全零与选通。',line:1},{title:'等待 commit 并 done',description:'锁存 commit_seen；受理不等于提交。',line:1}],
  mig_ui_master:[{title:'校准门控',description:'init_calib_complete 后才能访问。',line:1},{title:'native 命令',description:'字节地址换算 app_addr；app_rdy 握手。',line:1},{title:'写数据或读返回',description:'app_wdf 与 app_rd_data 分别握手。',line:1},{title:'完成回传',description:'posted commit 为 UI 接收语义，不虚构外部软件已观察到结果。',line:1}],
};
function internalDrafts(module:string):Draft[]{
  const defs=internalDefinitions[module];if(!defs)return [];
  const n=(i:number)=>module+'-principle-'+i;
  const ds:Draft[]=[move('internal-input','输入 / 配置就绪','internal-in',n(0),'control','输入参数稳定后启动下面的源码处理依赖；这是教学分解，不是新 RTL 实例。',module,defs[0].line)];
  defs.forEach((d,i)=>ds.push(i===0?compute('internal-'+i,d.title,n(i),d.description,module,d.line,{formula:d.formula,operation:d.operation??'compute'}):move('internal-'+i,d.title,n(i-1),n(i),d.operation??'compute',d.description,module,d.line,{formula:d.formula,parallelGroup:module==='quant_core'?'3-stage-pipeline':undefined})));
  if(module==='ui_async_bridge')ds.push(move('internal-return','读数据 / commit 回到 PL',n(3),n(0),'read-response','返回 FIFO 回到 100 MHz，和前向命令、写数据通路独立。',module,238,{parallelGroup:'independent-clock-fifos'}));
  if(module==='accum_engine')ds.push(move('internal-repeat','写完成后处理下一增量',n(3),n(0),'control','必须先完成本次写再释放该引擎；代表循环，默认不逐事件播放。',module,97,{repeat:'对有效增量重复 RMW。'}));
  ds.push(move('internal-output','输出 / 状态有效',n(defs.length-1),'internal-out','control','消费输出或完成状态；以实际端口握手为准。',module,defs.at(-1)!.line));return ds;
}

/** Bind curated semantic steps to existing graph identities. Preview subsets use
 * the very same drafts; omitted prerequisites are explicitly stated, not invented. */
function bindScenario(graph:Graph,id:string,title:string,drafts:Draft[],partial=false):ExecutionTrace|null{
  const nodes=new Set(graph.items.map(n=>n.id));const steps:TraceStep[]=[];
  for(const d of drafts){
    if([...d.sourceNodeIds,...d.targetNodeIds].some(n=>!nodes.has(n)))continue;
    const transfers:TraceTransfer[]=[];let missing=false;
    for(const [a,b] of d.pairs??[]){const e=graph.links.find(e=>e.source===a&&e.target===b)??graph.links.find(e=>e.source===b&&e.target===a);if(!e){missing=true;break;}transfers.push({edgeId:traceIds(e)[0]??traceEdgeId(e),direction:e.source===a?'forward':'reverse'});}
    if(missing)continue;
    const {pairs:_,...rest}=d;steps.push({...rest,transfers,rtlRefs:d.rtlRefs??[],dependsOn:d.dependsOn??(steps.length?[steps.at(-1)!.id]:[])});
  }
  if(!steps.length)return null;
  const ids=new Set(steps.map(s=>s.id)),external=steps.some(s=>s.dependsOn.some(id=>!ids.has(id)));for(const s of steps)s.dependsOn=s.dependsOn.filter(id=>ids.has(id));
  return{id,title,steps,note:partial&&(steps.length<drafts.length||external)?'局部片段：未绘出的前置阶段假定已完成。执行步骤与完整页面共用。':undefined};
}
export function executionTraces(graph:Graph,scope='processing',native=false,module?:string):ExecutionTrace[]{
  const candidates:{id:string;title:string;steps:Draft[]}[]=[];
  if(module)candidates.push({id:'internal-'+module,title:module+' 内部执行依赖',steps:internalDrafts(module)});
  else if(scope==='state')for(const [id,title] of [['normal','正常任务'],['skip-clear','跳过 Scratch Clear'],['no-ldr','禁用 LDR'],['abort','ABORT 与排空'],['drain','正常 DRAIN 完成']])candidates.push({id,title,steps:id==='drain'?fsmDrafts('normal').slice(-4):fsmDrafts(id)});
  else if(scope==='system'||scope==='memory'){
    const {cfg,input,scratch,output,status}=systemDrafts(native);
    const config=branch(cfg,['prepare']);
    const apsInput=branch(input('dmaps','APS'),['start-task'],'dvs-aps-overlap');
    const dvsInput=branch(input('dmev','DVS'),['system-clear'],'dvs-aps-overlap');
    const mem=branch(scratch,[dvsInput.at(-1)!.id]);
    const apsOutput=branch(output.slice(0,4).map(s=>({...s,id:'aps-'+s.id,title:'APS '+s.title})),[apsInput.at(-1)!.id],'dvs-aps-overlap');
    const eventOutput=branch(output.slice(0,4).map(s=>({...s,id:'event-'+s.id,title:'Event '+s.title})),['system-scanquant'],'dvs-aps-overlap');
    const waitLdr=compute('system-ldr','T_LDR 等待已启动的 APS','dmaps','当前实际 ldr_start 在 START 时发出，可与 CLEAR / EVT / SCANQUANT 重叠；进入 T_LDR 只等待锁存的 ldr_done 或禁用条件，不是此时启动。','efhi_preprocess_top',681,{condition:'quant_done 推进状态；ldr_done || !LDR_ENABLE',dependsOn:[eventOutput.at(-1)!.id]});
    const finish=branch(output.slice(4),['system-ldr',apsOutput.at(-1)!.id]);
    candidates.push({id:'task',title:'完整系统任务（含 APS 重叠）',steps:[compute('prepare','PS 准备输入缓冲区','ddr','PS DDR 中已有 Event2D 与 APS 输入；这是任务前提，不代表软件实测运行结果。','efhi_preprocess_top',408,{dependsOn:[]}),...config,
      compute('system-launch','START 并行启动 APS 与可选 CLEAR','dmaps','当前代码在 start_pulse 分支直接令 ldr_start=FLAGS[LDR_ENABLE]；可选 Scratch Clear 同时开始，DVS 则等待 CLEAR 门控。旧注释写进入 T_LDR 才启动，与当前赋值冲突，此处采用可执行逻辑。','efhi_preprocess_top',681,{sourceNodeIds:['dmaps','mainaxi'],targetNodeIds:['dmaps','mainaxi'],operation:'control',parallelGroup:'dvs-aps-overlap',dependsOn:['start-task']}),...apsInput,
      compute('system-clear','确认可选 CLEAR 完成后启动 EVT','mainaxi','clear_en 时须 clr_started、clr_done 且主口排空才进入 EVT；APS 读取与这条门控没有先后依赖。本场景顺序是一个教学交错例子，不是固定硬件时序。','efhi_preprocess_top',416,{condition:'clear_en；clr_started && clr_done && mux_outstanding==0',dependsOn:['start-task'],parallelGroup:'dvs-aps-overlap'}),...dvsInput,
      { ...move('system-parallel-read','两路 MM2S 请求可并发在途','dmev','datasc','read-request','EV / APS 通过独立 MM2S 发请求，在 Data SmartConnect / HP 共享带宽并受仲裁与反压；高亮两条路径表示允许重叠，不表示同拍同时被共享总线接受。','efhi_preprocess_top',681,{parallelGroup:'dvs-aps-overlap',dependsOn:['system-clear','start-task']}),sourceNodeIds:['dmev','dmaps'],targetNodeIds:['datasc'],pairs:[['dmev','datasc'],['dmaps','datasc']]},...mem,...apsOutput,
      compute('system-scanquant','事件排空后进入 SCANQUANT','mainaxi','DVS 在事件 RMW 排空后第一遍求 M，再第二遍直接重读样本量化。APS 独立推进并可能已输出；两路共享写口按来源仲裁。','efhi_preprocess_top',424,{condition:'ev_done；M=0 时为全零快路径',dependsOn:[mem.at(-1)!.id],parallelGroup:'dvs-aps-overlap'}),...eventOutput,waitLdr,...finish,...branch(status,[finish.at(-1)!.id])]},
      {id:'control',title:'AXI-Lite 控制通路',steps:[...cfg,...output.slice(-3),...status]},{id:'input-dvs',title:'DVS 输入：请求与返回',steps:input('dmev','DVS')},{id:'input-aps',title:'APS 输入：请求与返回',steps:input('dmaps','APS')},{id:'scratch',title:native?'双 DDR · Scratch / CDC / MIG':'单 DDR · Scratch / AXI',steps:scratch},{id:'output',title:'输出写回、DONE 与 IRQ',steps:output});
  }else{
    candidates.push({id:'dvs',title:'DVS · RMW 与两遍扫描',steps:dvsSteps},{id:'aps',title:'APS · 源行到 LDR',steps:apsSteps});
    if(graph.items.some(n=>n.id==='control')){
      const control=[compute('ip-control','Control Plane：配置与 START','control','配置后 START 直接启动启用的 APS；FSM 门控 CLEAR / EVT / SCANQUANT，再等待 APS 并 DRAIN。','efhi_preprocess_top',408),move('ip-start','启动 Event Reader','control','evt_reader','control','只有完成可选 Scratch Clear 并排空后才 evt_start，避免清零与累加竞争同一面。','efhi_preprocess_top',469)];
      const clear=[move('ip-clear','Scratch Clear：本窗面零写','scratch_clear','scratch','write','clear_en 时先清本窗面，clr_started / clr_done 与主口排空共同门控 EVT；A/B 不是两帧同时处理。','efhi_preprocess_top',416,{condition:'clear_en；clr_started && clr_done && mux_outstanding==0',dataSize:'9,600,000 B / 面'})];
      // Native/AXI detail lives in the existing system graph, rather than inventing wires here.
      candidates.unshift({id:'task',title:'完整 IP 任务',steps:processingTask(control,clear)});
      candidates.push({id:'control',title:'Control Plane',steps:control},{id:'scratch',title:'Scratch Management',steps:[...clear,...dvsSteps.filter(d=>d.id.startsWith('rmw-')||d.id==='absmax-pass1'||d.id==='quant-pass2')]},{id:'axi',title:'AXI Memory Access',steps:[dvsSteps[0],...apsSteps.slice(1,4),dvsSteps[16],apsSteps[8]]},{id:'packing',title:'Output Packing',steps:[dvsSteps[15],dvsSteps[16],...apsSteps.slice(7,9)]});
    }
  }
  return candidates.map(c=>bindScenario(graph,c.id,c.title,c.steps,true)).filter((t):t is ExecutionTrace=>!!t);
}
