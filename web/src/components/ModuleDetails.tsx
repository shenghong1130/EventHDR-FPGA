import { useState } from "react";
import { Link } from "react-router-dom";
import { ChevronRight, PanelRightClose, Cpu, FileText } from "lucide-react";
import { useProject } from "../context";
import { moduleInfo, formats, DOC } from "../data/catalog";
import { AlgorithmLinks, Badge, SourceLink } from "./common";

const special: Record<string, { title: string; description: string }> = {
  dvs: {
    title: "DVS Event Camera",
    description:
      "亮度变化事件已由 SDK 解码为 Event2D 并放入 PS DDR。1280×720 是坐标范围，每窗记录数可变。每条 16B，小端 x/y/p/pad/t。",
  },
  aps: {
    title: "APS Image",
    description:
      "v2 输入 3840×2160 BGR888。有效像素 24,883,200B，源 stride 示例 11520B。RTL 按 ROI 对应的三行完整源行读取，并对请求补齐到 2048B。",
  },
  npu: {
    title: "NPU / HDR Network",
    description:
      "下游逻辑边界：消费 Event INT8 与 LDR UINT8 张量。当前交付不含完整 NPU 或 HDR 网络实现，也不含相机 USB 接收链路。",
  },
  event: {
    title: "Event INT8 Tensor",
    description:
      "600×800×5，HWC，2,400,000B。按全局 Absmax 归一化量化，默认 tie-even。",
  },
  ldr: {
    title: "LDR UINT8 Tensor",
    description: "600×800×3，RGB HWC，1,440,000B；无 gamma。",
  },
  ps: {
    title: "PS / ARM CPU",
    description:
      "准备输入数据与缓存维护、配置寄存器、启动任务、等待状态或 IRQ、检查错误并读取结果。sw/ 未交付可运行 PS 应用。",
  },
  ddr: {
    title: "PS DDR",
    description:
      "输入 Event2D、APS 和最终输出；SCRATCH_NATIVE=0 时还承载 Scratch。示例物理地址不应视作所有 XSA 通用地址。",
  },
  plddr: {
    title: "PL DDR4 / MIG",
    description:
      "SCRATCH_NATIVE=1 将 Scratch 清零、RMW 和扫描切换到 native UI。MIG DDR4-2400 / 4:1 对应 300MHz UI；以实际生成配置和约束为准。",
  },
  clock: {
    title: "时钟 / 复位",
    description:
      "create_project.tcl 配置 PL0 为 100MHz；MIG UI 为 300MHz（RTL 与 MIG Tcl）。跨域用 Gray FIFO，等待 ddr_ready / init_calib_complete。",
  },
  ctrlsc: {
    title: "控制 SmartConnect",
    description:
      "当前 create_project.tcl 的实际 connect 命令使用 M_AXI_HPM0_FPD；文件顶部 LPD 示意已过时。控制地址使用 assign_bd_address，具体基地址需检查实际 BD/XSA。",
  },
  datasc: {
    title: "数据 SmartConnect / HP0",
    description:
      "add_dm_axim.tcl 将 NUM_SI 设为 3，M_AXI、M_AXI_EV、M_AXI_APS 分别接 S00/S01/S02，共享 HP0_FPD 到 PS DDR。AXI DataMover 是 MM2S 读通路，不是通用 AXI DMA。",
  },
};
export function ModuleDetails() {
  const { selected, select, modules, functions, openSource } = useProject();
  const [tab, setTab] = useState("概览");
  const mod = modules.find((m) => m.id === selected),
    info = mod ? moduleInfo[mod.id] : null;
  const object = special[selected ?? ""];
  return (
    <aside className="details">
      <div className="details-heading">
        <div>
          <span className="eyebrow">INSPECTOR</span>
          <h2>工程详情</h2>
        </div>
        <button
          className="icon-button"
          aria-label="关闭详情"
          onClick={() => select(null)}
        >
          <PanelRightClose size={18} />
        </button>
      </div>
      {!selected ? (
        <div className="empty-inspector">
          <Cpu size={32} />
          <h3>选择一个节点</h3>
          <p>点击框图中的模块，查看数据格式、真实端口、源码与关联测试。</p>
          <div className="legend-list">
            <span>
              <i className="dot teal" />
              DVS 事件通路
            </span>
            <span>
              <i className="dot amber" />
              APS 图像通路
            </span>
            <span>
              <i className="dot purple" />
              配置与控制
            </span>
          </div>
        </div>
      ) : mod && info ? (
        <>
          <div className="inspector-title">
            <Badge tone={info.category === "APS 通路" ? "amber" : "teal"}>
              {info.category}
            </Badge>
            <h3>{mod.name}</h3>
            <p>{info.title}</p>
            <SourceLink path={mod.sourcePath} line={mod.line} />
          </div>
          <div className="tabs small">
            {["概览", "端口", "关联"].map((v) => (
              <button
                key={v}
                onClick={() => setTab(v)}
                className={tab === v ? "active" : ""}
              >
                {v}
              </button>
            ))}
          </div>
          <div className="details-scroll">
            {tab === "概览" ? (
              <>
                <h4>负责什么</h4>
                <p>{info.description}</p>
                <h4>输入与输出</h4>
                <p>{info.io}</p>
                <h4>访存与数据流</h4>
                <p>{info.memory}</p>
                <h4>实现状态</h4>
                <p className="status-text">{info.status}</p>
                <h4>时钟触发信号（词法）</h4>
                <div className="chips">
                  {mod.clockDomains.length ? (
                    mod.clockDomains.map((v) => (
                      <code className="chip" key={v}>
                        {v}
                      </code>
                    ))
                  ) : (
                    <small>
                      未见 edge 触发；组合运算或外部实例时钟需沿绑定核对。
                    </small>
                  )}
                </div>
                <h4>算法实验</h4>
                <AlgorithmLinks ids={info.algorithms} />
                <h4>状态机</h4>
                <div className="chips">
                  {mod.states.length ? (
                    mod.states.map((s) => (
                      <span className="chip" key={s}>
                        {s}
                      </span>
                    ))
                  ) : (
                    <small>无独立枚举状态机；详见源码时序块。</small>
                  )}
                </div>
                <Link className="primary-link" to={`/ip?module=${mod.id}`}>
                  查看内部架构
                  <ChevronRight size={16} />
                </Link>
                <Link className="primary-link" to={`/rtl?module=${mod.id}`}>
                  打开 RTL Explorer
                  <ChevronRight size={16} />
                </Link>
              </>
            ) : tab === "端口" ? (
              <>
                <h4>参数与默认值</h4>
                {mod.parameters.map((p) => (
                  <div className="param" key={p.name}>
                    <code>{p.name}</code>
                    <strong>{p.default}</strong>
                  </div>
                ))}
                <h4>{mod.ports.length} 个真实端口</h4>
                {mod.ports.map((p) => (
                  <button
                    className="port-row"
                    key={p.name}
                    onClick={() => openSource(mod.sourcePath, p.line)}
                  >
                    <span className={p.direction === "input" ? "in" : "out"}>
                      {p.direction}
                    </span>
                    <code>{p.name}</code>
                    <small>{p.width}</small>
                  </button>
                ))}
              </>
            ) : (
              <>
                <h4>父实例 · 词法关系</h4>
                {mod.parentInstances.length ? (
                  mod.parentInstances.map((p, i) => (
                    <div className="relationship" key={i}>
                      <button onClick={() => select(p.module)}>
                        {p.module}
                      </button>
                      <SourceLink path={p.path} line={p.line}>
                        {p.instance} : {p.line}
                      </SourceLink>
                    </div>
                  ))
                ) : (
                  <p>未发现已交付 RTL 中的父实例。</p>
                )}
                <h4>子实例 · 含条件分支</h4>
                {mod.instances.map((child, i) => (
                  <div className="relationship" key={i}>
                    <button onClick={() => select(child.module)}>
                      {child.module}
                    </button>
                    <SourceLink path={mod.sourcePath} line={child.line}>
                      {child.name} : {child.line}
                    </SourceLink>
                  </div>
                ))}
                <h4>Python 参考</h4>
                {info.python.flatMap((name) =>
                  functions
                    .filter(
                      (f) =>
                        f.name === name &&
                        f.path.startsWith("graduation_project/model/"),
                    )
                    .map((f) => (
                      <SourceLink key={f.id} path={f.path} line={f.line}>
                        {f.name}()
                      </SourceLink>
                    )),
                )}
                <h4>Testbench</h4>
                {mod.testbenches.length ? (
                  mod.testbenches.map((t) => <SourceLink key={t} path={t} />)
                ) : (
                  <p>没有直接实例化该模块的 TB；需沿父模块检查覆盖。</p>
                )}
                <h4>设计文档</h4>
                {info.docs.map((d) => (
                  <SourceLink key={d} path={DOC + d} />
                ))}
              </>
            )}
          </div>
        </>
      ) : (
        <div className="details-scroll">
          <Badge tone="gray">系统 / 数据对象</Badge>
          <h3>{object?.title ?? selected}</h3>
          <p>
            {object?.description ??
              "这是系统级或算法功能节点，不应视为单独的 RTL 实例。请沿关联数据流继续查看。"}
          </p>
          {formats
            .filter(
              (f) =>
                f.id === selected || (selected === "dvs" && f.id === "events"),
            )
            .map((f) => (
              <div key={f.id}>
                <h4>数据规格</h4>
                <p>
                  {f.shape}
                  <br />
                  {f.dtype}
                  <br />
                  {f.formula} Bytes
                </p>
                <p>{f.note}</p>
              </div>
            ))}
          {selected === "dvs" && (
            <Link className="primary-link" to="/algorithms?lab=event2d">
              解码一条真实记录
              <ChevronRight size={16} />
            </Link>
          )}
          {selected === "aps" && (
            <Link className="primary-link" to="/algorithms?lab=resize">
              探索 3×3 平均
              <ChevronRight size={16} />
            </Link>
          )}
          <Link className="primary-link" to="/data">
            查看实际数据
            <ChevronRight size={16} />
          </Link>
          <div className="inspector-note">
            <FileText size={16} />
            依据本地工程建立；硬件结果需另行验证。
          </div>
        </div>
      )}
    </aside>
  );
}
