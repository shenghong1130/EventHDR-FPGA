import type {ReactNode} from 'react';
import type {RTLModule} from '../types';
import {formats,moduleInfo} from '../data/catalog';
import {MathText} from './Math';

type Page='overview'|'flow'|'system'|'ip'|'memory';
type Chapter={title:string;body:ReactNode};
function OutputTable(){
 return <div className="table-scroll"><table><thead><tr><th>数据对象</th><th>形状与存储类型</th><th>精确大小</th><th>位置</th></tr></thead><tbody>{formats.filter(f=>['scratch','event','ldr'].includes(f.id)).map(f=><tr key={f.id}><td>{f.name}</td><td>{f.shape} · {f.dtype}</td><td>{f.bytes.toLocaleString('zh-CN')} B</td><td>{f.memory}</td></tr>)}</tbody></table></div>;
}
function Chapters({chapters,kind}:{chapters:Chapter[];kind:string}){
 return <section className="diagram-explanation" data-explanation={kind} aria-label="框图讲解"><h2>框图讲解</h2><ol>{chapters.map(c=><li key={c.title}><h3>{c.title}</h3>{c.body}</li>)}</ol></section>;
}
export function DiagramExplanation({page,native=false}:{page:Page;native?:boolean}){
 let chapters:Chapter[]=[];
 if(page==='overview')chapters=[
  {title:'DVS 事件输入：按记录读取，而不是一幅稠密图像',body:<p>Event2D 采用 128-bit 记录，每条 16 B，携带坐标、极性和时间信息。1280 × 720 是事件坐标范围，记录数量 N 随场景变化，PS DDR 输入缓冲区大小为 16N B。<code>evt_reader.sv</code> 读取记录后执行时间窗和空间 ROI 筛选。</p>},
  {title:'APS 图像输入：4K BGR888',body:<p>PS DDR 中原始帧为 3840 × 2160 × 3，UINT8 BGR888，共 24,883,200 B。默认行跨度为 11,520 B。APS 图像提供亮度与颜色信息，DVS 记录提供时间变化信息，因此两者采用不同的预处理通路。</p>},
  {title:'FPGA Preprocessing IP：两条数据通路，共用任务调度',body:<p><code>efhi_preprocess_top.sv</code> 将寄存器控制、DVS、APS、Scratch 和写回接口组织在一起。PL 数据通路工作于 100 MHz；启用独立 PL DDR 时，native UI 侧使用 300 MHz。L1 将内部步骤收拢为功能块，L2 保留相同外部输入输出并展开内部模块。</p>},
  {title:'DVS Processing：从时间窗到 INT8',body:<><p><code>evt_reader</code> 将有效记录映射到 800 × 600 ROI。<code>q12_weight</code> 用 B=28 的倒数乘法计算相邻时间 bin 的 Q12 权重；<code>accum_engine</code> 将带极性的贡献累加到 INT32 Scratch。<code>absmax_quant</code> 先扫描全局绝对值最大值 M，再将第二遍读取的数据送入 <code>quant_core</code> 做舍入、限幅和 INT8 输出。</p><p><MathText tex="w_L+w_R=4096,\qquad M=\max_i |V_i|" />。计算中保留 Q12 与 INT32 精度，最后才缩减为 INT8。</p></>},
  {title:'APS Processing：读取、面积平均、裁剪与换色',body:<p><code>ldr_path.sv</code> 读取 ROI 对应的原始源行，用三行缓冲完成 3 × 3 面积平均，在 1280 × 720 逻辑坐标中裁剪 [240,1040) × [60,660)，再将 BGR 转为 RGB 并打包写回。这里不把完整 720P 中间帧写入 DDR，也不执行 gamma 或 tone mapping。</p>},
  {title:'输出张量：按 HWC 放入 PS DDR',body:<><p>Event 为 600 × 800 × 5 的有符号 INT8 张量；LDR 为 600 × 800 × 3 的 UINT8 RGB 张量。相同像素的通道相邻，便于下游按 HWC 读取。Scratch 是计算中间存储，不能当作第三路网络输入。</p><OutputTable/></>},
  {title:'下游 NPU：分别消费事件与图像张量',body:<p>青绿色 Event 连线进入左侧 Event Input，橙黄色 LDR 连线进入左侧 LDR Input。两个独立端口表达下游 HDR 网络对两种张量的逻辑消费关系；本工程没有给出完整 NPU 实现，图中连线也没有声明某种已实现的 NPU 硬件总线接口。</p>},
 ];
 if(page==='flow')chapters=[
  {title:'两条完整数据流与类型变化',body:<p>DVS：Event2D → 时间窗/ROI → Q12 权重 → INT32 Voxel → Absmax → INT8 量化 → Event Tensor。APS：BGR888 源行 → 3 × 3 面积平均 → ROI → RGB → UINT8 LDR Tensor。上方两层图保持双路完整结构，下方教学动画用于逐阶段观察当前通路。</p>},
  {title:'Q12 Scratch 保存尚未量化的累加结果',body:<p>每条有效事件向两个相邻时间 bin 贡献权重，满足 <MathText tex="w_L+w_R=4096" />。INT32 HWC Scratch 的地址按像素、通道展开，单面为 9,600,000 B；A/B 两面合计 19.2 MB。Scratch 位于 PS DDR 或可选 PL DDR，图中的存储块表示地址空间，并非额外计算模块。</p>},
  {title:'读改写：随机事件更新不能直接变成顺序输出',body:<p><code>accum_engine.sv</code> 根据 ROI 像素和时间 bin 发出读请求，取回旧 INT32 值，再加入带极性的 Q12 增量并写回。多个引擎要协调地址冲突及在途事务；图中的 RMW 回路用于表示这一真实依赖，不能省略读旧值的方向。</p>},
  {title:'Absmax 第一遍与量化第二遍',body:<p>全局缩放系数依赖整个窗口的 <MathText tex="M=\max_i|V_i|" />，因此在 M 尚未确定时不能完成最终量化。第一遍顺序读取 Scratch 求 M；第二遍重新读取同一面，依据 M 将每个值映射、舍入并限幅到 INT8。两遍读取本身合计 19,200,000 B，还没有计入清零与随机 RMW 流量。</p>},
  {title:'APS 实际读取量与完整原始帧大小不同',body:<p>4K 原始帧分配为 24.8832 MB。默认 ROI 对应 1,800 条原始源行，未补齐的行读量为 20,736,000 B；当前 <code>ldr_path.sv</code> 每个输出行以 2,048 B 请求粒度补齐，600 行合计 20,889,600 B。真正参与 ROI 面积平均的有效源像素为 12,960,000 B。这三个数字分别描述帧、实际请求和有效像素，不能互相替代。</p>},
  {title:'顺序写回定长结果',body:<><p><code>absmax_quant.sv</code> 写回 2.4 MB Event INT8，<code>ldr_path.sv</code> 写回 1.44 MB LDR UINT8，两者最终都在 PS DDR。DataMover 用于 EV/APS 的 MM2S 读取，随机 Scratch 和输出写回由对应主接口处理。</p><OutputTable/></>},
 ];
 if(page==='system')chapters=[
  {title:'PS 准备输入数据',body:<p>PS 软件负责组织 Event2D 记录和 APS BGR888 缓冲区，确定地址、记录数、图像行跨度与时间窗口，并在启动前维护共享 DDR 的缓存一致性。这是系统软件的职责，与 PL 内部的数据计算分开。</p>},
  {title:'PS DDR 同时保存输入和输出缓冲区',body:<p>Event2D 占 16N B，4K APS 原始帧占 24.8832 MB；预留 Event INT8 的 2.4 MB 和 LDR UINT8 的 1.44 MB 写回区域。PS DDR 位于 SoC 的外部存储边界，输入输出不会因选择双 DDR 而迁移到 PL DDR。</p>},
  {title:'通过 AXI4-Lite 配置任务',body:<p>PS 配置输入输出地址、Scratch A/B 地址、事件数量、WINDOW_END、WINDOW_US、FLAGS 和 CLEAR_CTRL。<code>ctrl_regs_axi_lite.sv</code> 接收 START/ABORT、保存状态并管理 W1C IRQ；AXI4-Lite 承载控制寄存器访问，不传输整批事件或像素。{native&&"双 DDR 模式下，PS 还应等待 DDR_READY 后再写 CTRL.START。"}</p>},
  {title:'HPM 与 Control SmartConnect 传递控制访问',body:<p>PS 的 M_AXI_HPM0_FPD 经 Control SmartConnect 到达 IP 的 S_AXI 控制口。返回的读数据和写响应沿同一控制互连回到 PS，不能把控制连接与 HP0_FPD 数据返回通路混为一条总线。</p>},
  {title:'EV / APS DataMover 读取 PS DDR',body:<p>顶层分别实例化事件与图像 MM2S 通路。读命令给出地址和长度，AXI 主读请求经 Data SmartConnect 与 S_AXI_HP0_FPD 访问 PS DDR，返回的 AXIS 数据分别进入事件读取与图像处理逻辑。图中没有额外假设一个通用 AXI DMA 核。</p>},
  {title:'FPGA IP 执行窗口内的两路预处理',body:<p><code>efhi_preprocess_top.sv</code> 的 FSM 依次推进 CLEAR、EVT、SCANQUANT、LDR 和 DRAIN，但当前可执行代码在 START 就启动启用的 APS，可与 CLEAR / DVS 重叠。T_LDR 只等待此前启动的 APS；同窗重叠不代表跨帧并行。</p>},
  {title:'Scratch 的随机读改写和两遍顺序扫描',body:<p><code>accum_engine.sv</code> 更新 INT32 Voxel；<code>absmax_quant.sv</code> 第一遍求全局 M，第二遍送量化核。<code>scratch_channel.sv</code>、清零与仲裁逻辑协调这些访问，保证阶段之间的数据依赖。</p>},
  {title:native?'双 DDR：只有 Scratch 改走 PL DDR':'单 DDR：Scratch 与输入输出共享 PS DDR',body:<p data-memory-mode={native?'dual':'single'}>{native?'SCRATCH_NATIVE=1 时，Scratch 访问选择 native 路由，经 CDC 与 MIG UI 到达独立 PL DDR；输入读取与输出写回仍经过 PS DDR 的 AXI 通路。':'SCRATCH_NATIVE=0 是顶层默认值。Scratch 随机访问与 SC/SCAN 流量经 u_axi_mux 和 Data SmartConnect 共用 PS DDR；当前图移除可选 PL DDR、MIG 数据路径及其 CDC 分支。'}</p>},
  {title:native?'CDC、MIG native UI 与独立 PL DDR':'单 DDR 模式旁路可选 native 接口',body:<p>{native?<><code>ui_async_bridge.sv</code> 用异步 FIFO 传递命令、数据及完成信息；<code>mig_ui_master.sv</code> 在 300 MHz UI 域驱动 MIG 的 app 接口。PL 侧 100 MHz 信号不能直接跨域采样 app_en 或 app_rdy，读返回也要按协议跨回。</>:<>本模式不需要 MIG native UI 承载 Scratch。100 MHz PL 域中的主接口直接参与 AXI 仲裁，PS DDR 控制器负责外部 DDR 事务；不能把被关闭的可选 CDC/MIG 路径画成仍在传输数据。</>}</p>},
  {title:'输出经 AXI 写回 PS DDR',body:<p>事件与图像输出打包为总线写数据，经主写接口、Data SmartConnect 和 HP0_FPD 回到指定输出缓冲区。写回与 native Scratch 是不同路径，即使启用独立 PL DDR，最终两路张量仍由 PS DDR 向软件及下游提供。</p>},
  {title:'DRAIN、DONE / IRQ 与 PS 收尾',body:<p>任务进入 DRAIN 后等待在途读写排空；正常完成时切换 Scratch 面并更新完成状态。IRQ 经 pl_ps_irq0 通知 PS，软件读取 STATUS / ERROR_CODE、按 W1C 清中断并消费输出。ABORT 与 SOFT_RESET 也先进入排空过程，不能简单丢弃尚未完成的总线事务。</p>},
 ];
 if(page==='ip')chapters=[
  {title:'Control Plane 与 Task FSM',body:<p><code>ctrl_regs_axi_lite.sv</code> 将 PS 的地址和控制寄存器变为任务配置；<code>efhi_preprocess_top.sv</code> 门控 DVS 阶段并等待 done；当前 START 直接启动启用的 APS，与 DVS 可重叠。普通输出 posted done 只推进本来源，整任务要在 DRAIN 排空。配置与批量数据路径分别表示。</p>},
  {title:'DVS Processing：读取、权重与累加',body:<p><code>evt_reader.sv</code> 筛选时间窗与 ROI，<code>q12_weight.sv</code> 产生相邻 bin 及 Q12 权重，<code>accum_engine.sv</code> 完成 INT32 饱和累加和随机 RMW。Voxelization 功能分组包含这些实例，不能把分组边框当成一个独立 RTL 实例。</p>},
  {title:'Absmax 与量化核心',body:<p><code>absmax_quant.sv</code> 组织两遍读取、求绝对值最大值和输出打包。第二遍数据交给多路 <code>quant_core.sv</code>，完成缩放、余数判断、舍入与 INT8 限幅，最后形成 HWC 的事件张量。</p>},
  {title:'APS Processing',body:<p><code>ldr_path.sv</code> 内部包含源行读取、三行缓冲、面积平均、ROI 映射、BGR → RGB 和写回打包。图中的这些阶段是同一模块内的逻辑步骤，不能据此认为每一步都拥有独立 SystemVerilog 实例或 DDR 中间帧。</p>},
  {title:'DataMover 只承担独立 MM2S 输入读取',body:<p>顶层分别连接事件与 APS 的 DataMover 命令、数据和状态通道。随机 Scratch RMW 与张量输出不绕经一个假想 S2MM DMA，仍按当前顶层主口连接完成。</p>},
  {title:'Scratch Management 与 AXI Master MUX',body:<p>清零引擎、累加引擎和扫描量化阶段访问相同的 Scratch 地址空间。<code>scratch_channel.sv</code> 组织访问协议，<code>axi_master_mux_multi.sv</code> 根据主口来源仲裁并保持读写响应对应关系；A/B 双面翻转发生在正常任务排空完成之后。</p>},
  {title:'CDC 与可选 DDR 接口',body:<p>启用 SCRATCH_NATIVE 后，<code>ui_async_bridge.sv</code> 跨越 100 MHz PL 与 300 MHz UI 域，<code>mig_ui_master.sv</code> 适配 MIG app 接口；关闭该参数时 Scratch 通过 AXI 路由访问 PS DDR。模式选择改变的是存储访问，不改变 Event/LDR 的数学定义。</p>},
 ];
 if(page==='memory')chapters=[
  {title:'控制访问与数据访问分开',body:<p>AXI4-Lite 用于寄存器配置；批量输入、输出与随机访存使用对应 AXI 主接口。下方的五通道实验分别展示 AW/W/B 与 AR/R，地址握手、数据握手和事务完成是不同事件。</p>},
  {title:'DataMover MM2S 与自定义主口',body:<p>EV 与 APS 的顺序读取经各自 DataMover MM2S 形成 AXIS 流。Scratch 的读改写、两遍扫描和最终输出走当前 RTL 的存储主口；命令提交不等于数据已经返回或写响应已经完成。</p>},
  {title:'Outstanding、突发与背压',body:<p>在途请求用来覆盖存储往返延迟，需要保留 ID、顺序与完成计数。AXI 突发不能跨越 4 KiB 边界；VALID 必须在 READY 未到来时维持数据稳定。下面的时序实验可以调整延迟、深度与起始周期，观察这些约束。</p>},
  {title:'CDC 与 native UI',body:<p>{native?'上方已切换到双 DDR，Scratch 经 CDC / MIG 到 PL DDR。':'上方为单 DDR 的 PS AXI 路径；下方 CDC 实验对应可选 PL DDR 分支。'}该分支以异步 FIFO 跨域，MIG 的命令接收与写数据接收分别受 app_rdy 与 app_wdf_rdy 控制。事务提交、读返回和完成信号都要遵守各自时钟域，不能把 UI 就绪当成整个任务 DONE。</p>},
 ];
 return <Chapters chapters={chapters} kind={page}/>;
}
export function ModuleDiagramExplanation({module}:{module:RTLModule}){
 const info=moduleInfo[module.id];
 return <Chapters kind={'module-'+module.id} chapters={[
  {title:module.name+' 的功能边界',body:<p>{info?.description??'此图依据当前模块的源码与已提取实例关系组织。'} 图中 Input / Configuration 与 Output / Status 是用于理解数据入口、出口的功能边界；实际端口名称与连接以 Inspector 和下方实例绑定表为准。</p>},
  {title:'输入、输出与存储关系',body:<><p>{info?.io}。{info?.memory}</p><div className="table-scroll"><table><thead><tr><th>方向</th><th>主要端口</th></tr></thead><tbody>{['input','output'].map(direction=><tr key={direction}><td>{direction==='input'?'输入':'输出'}</td><td>{module.ports.filter(p=>p.direction===direction&&!/clk|reset|rst/.test(p.name)).slice(0,8).map(p=>p.name+(p.width?' '+p.width:'')).join('，')||'见完整模块端口表'}</td></tr>)}</tbody></table></div></>},
  {title:'沿内部路径观察计算与完成条件',body:<p>从左侧输入端口开始，依次查看图中计算、缓冲、访存和输出步骤。涉及 ready / valid 或请求 / 完成的阶段应分别确认接收与完成条件；RTL 名称为 <code>{module.name}.sv</code>。下方的状态机说明继续解释顶层如何启动此模块并等待完成。</p>},
 ]}/>;
}
