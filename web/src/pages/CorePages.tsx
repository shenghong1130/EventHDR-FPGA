import { HierarchyViewer } from "../components/HierarchyViewer";
import { useEffect, useMemo, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import {
  Play,
  Pause,
  RotateCcw,
  SkipForward,
  ChevronRight,
  Layers3,
  FileCode2,
} from "lucide-react";
import { useProject, fmt, mb } from "../context";
import { Diagram } from "../components/Diagram";
import {
  AlgorithmLinks,
  Badge,
  Notice,
  NumberField,
  Section,
  SourceLink,
} from "../components/common";
import {
  formats,
  moduleInfo,
  RTL,
  stages,
  stateNotes,
  DOC,
} from "../data/catalog";
import type { GraphItem, GraphLink } from "../types";
import { dataVolumes } from "../utils/algorithms";
import {
  overviewItems,
  overviewLinks,
  dataFlowGraph,
  ipFunctionalGraph,
} from "../data/engineeringGraphs";
import { moduleSchematic } from "../data/moduleSchematics";
import { MathText, TensorShape, EngineeringUnit } from "../components/Math";

export function Overview() {
  const { project, select } = useProject();
  const navigate = useNavigate();
  return (
    <>
      <div className="page-intro">
        <div>
          <Badge>源码驱动的工程视图</Badge>
          <h1>项目总览</h1>
          <p>从双路输入到定长张量，逐层追踪算法、RTL 与硬件连接。</p>
        </div>
        <Link className="button primary" to="/flow">
          <Layers3 size={16} />
          沿数据流探索
        </Link>
      </div>
      <div className="metrics">
        <div>
          <span>目标器件 / 开发板</span>
          <strong>
            XCZU15EG <small>AXU15EG</small>
          </strong>
        </div>
        <div>
          <span>输出 ROI / 时间通道</span>
          <strong>
            <TensorShape dimensions={[800, 600]} /> <small>5 bins</small>
          </strong>
        </div>
        <div>
          <span>目标帧率 / 预算</span>
          <strong>
            <EngineeringUnit value={15} unit="FPS" />{" "}
            <small>
              <EngineeringUnit value="66.67" unit="ms" />
            </small>
          </strong>
        </div>
        <div>
          <span>本地 RTL / Testbench</span>
          <strong>
            {project.rtlCount} <small>/ {project.testbenchCount}</small>
          </strong>
        </div>
      </div>
      <Section
        title="系统数据通路"
        aside={<Badge tone="gray">逻辑功能关系 · 非 Vivado 网表</Badge>}
      >
        <HierarchyViewer page="overview" />
      </Section>
      <div className="two-col">
        <Section title="从这里继续">
          <div className="learning-path">
            {[
              [
                "/flow",
                "数据经过每一步后，变成什么？",
                "查看形状、类型、字节数及动态演示",
              ],
              [
                "/ip",
                "这些计算由哪些 RTL 模块完成？",
                "进入功能分组、实际实例与顶层状态机",
              ],
              [
                "/algorithms?lab=q12",
                "一条事件如何贡献到两个 bin？",
                "修改时间与极性，观察 Q12 与内存地址",
              ],
            ].map(([to, title, sub]) => (
              <Link key={to} to={to}>
                <div>
                  <strong>{title}</strong>
                  <small>{sub}</small>
                </div>
                <ChevronRight size={18} />
              </Link>
            ))}
          </div>
        </Section>
        <Section title="当前工程口径">
          <div className="fact-list">
            <p>
              <Badge tone="teal">当前 RTL</Badge>B=28 Q12 倒数乘法；EV/APS 独立
              MM2S；可选双 DDR。
            </p>
            <p>
              <Badge tone="amber">交付限制</Badge>PS 软件、IP
              打包资产缺失；真实数据生成入口为空。
            </p>
            <p>
              <Badge tone="gray">验证边界</Badge>历史 PASS
              仅代表原记录。本次网页测试与 RTL/真板验证分开。
            </p>
          </div>
          <SourceLink path={DOC + "需求基线与预算_v2.md"} />
          <SourceLink
            path="graduation_project/scripts/create_project.tcl"
            line={31}
          />
        </Section>
      </div>
      <div className="footnote">
        器件 part：xczu15eg-ffvb1156-2-i（Tcl） · PL 100MHz / MIG UI
        300MHz（配置与源码） · 索引 {project.fileCount} 个交付文件
      </div>
    </>
  );
}

export function DataFlow() {
  const [lane, setLane] = useState<"dvs" | "aps">(new URLSearchParams(window.location.search).get("lane")==="aps"?"aps":"dvs"),
    [step, setStep] = useState(0),
    [playing, setPlaying] = useState(false),
    [speed, setSpeed] = useState(1),
    [events, setEvents] = useState(97000),
    [fps, setFps] = useState(15),
    [windowUs, setWindow] = useState(10000),
    [flowView, setFlowView] = useState("all"),
    [orientation, setOrientation] = useState("horizontal");
  const { select } = useProject();
  const data = stages[lane];
  const v = dataVolumes(events, fps);
  useEffect(() => {
    if (!playing) return;
    const t = setInterval(
      () =>
        setStep((s) => {
          if (s >= data.length - 1) {
            setPlaying(false);
            return s;
          }
          return s + 1;
        }),
      1100 / speed,
    );
    return () => clearInterval(t);
  }, [playing, speed, data.length]);
  const { items, links } = dataFlowGraph(
    lane,
    flowView === "all" ||
      flowView === "formats" ||
      flowView === "rtl" ||
      flowView === "ddr",
    orientation === "vertical",
    flowView,
  );
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">DATA FLOW</span>
          <h1>数据流可视化</h1>
          <p>
            按逻辑处理阶段查看数据变化；RTL 调度与中间帧是否落 DDR 单独说明。
          </p>
        </div>
      </div>
      <div className="toolbar">
        <div className="tabs">
          {(["dvs", "aps"] as const).map((l) => (
            <button
              key={l}
              className={lane === l ? "active" : ""}
              onClick={() => {
                setLane(l);
                setFlowView(l);
                setStep(0);
                setPlaying(false);
              }}
            >
              {l === "dvs" ? "DVS 事件通路" : "APS 图像通路"}
            </button>
          ))}
        </div>
        <div className="playback">
          <button
            aria-label={playing ? "暂停数据流" : "播放数据流"}
            onClick={() => {
              if (step === data.length - 1) setStep(0);
              setPlaying(!playing);
            }}
          >
            {playing ? <Pause size={16} /> : <Play size={16} />}{" "}
            {playing ? "暂停" : "播放"}
          </button>
          <button
            onClick={() => {
              setPlaying(false);
              setStep((step + 1) % data.length);
            }}
          >
            <SkipForward size={16} />
            单步
          </button>
          <button
            aria-label="重置数据流"
            onClick={() => {
              setPlaying(false);
              setStep(0);
            }}
          >
            <RotateCcw size={16} />
          </button>
          <select
            aria-label="播放速度"
            value={speed}
            onChange={(e) => setSpeed(Number(e.target.value))}
          >
            {[0.5, 1, 2, 4].map((s) => (
              <option key={s} value={s}>
                {s}×
              </option>
            ))}
          </select>
        </div>
      </div>
      <div className="flow-view-options">
        <label>
          查看模式{" "}
          <select
            aria-label="数据流查看模式"
            value={flowView}
            onChange={(e) => {
              setFlowView(e.target.value);
              if (e.target.value === "dvs" || e.target.value === "aps") {
                setLane(e.target.value);
                setStep(0);
                setPlaying(false);
              }
            }}
          >
            <option value="all">全部数据流</option>
            <option value="dvs">仅 DVS 通路</option>
            <option value="aps">仅 APS 通路</option>
            <option value="formats">数据格式与大小</option>
            <option value="rtl">RTL 映射</option>
            <option value="ddr">DDR 访问路径</option>
          </select>
        </label>
        <label>
          方向{" "}
          <select
            aria-label="数据流方向"
            value={orientation}
            onChange={(e) => setOrientation(e.target.value)}
          >
            <option value="horizontal">从左到右</option>
            <option value="vertical">从上到下</option>
          </select>
        </label>
      </div>
      {flowView === "ddr" && (
        <Notice>
          输入从 PS DDR 经独立 MM2S 读取；RMW / Scan 通过主口或 native
          Scratch。图中蓝色分支分别标出 RMW 读旧值及量化第二遍重读。
        </Notice>
      )}
      <HierarchyViewer page="flow" active={(lane === "dvs" ? ["dvs","evt_reader","q12_weight","accum_engine","scratch","absmax_quant","quant_core","event"] : ["aps","aps-read","resize","aps-roi","aps-rgb","ldr"])[step]} onPick={id=>{const ids=lane==="dvs"?["dvs","evt_reader","q12_weight","accum_engine","scratch","absmax_quant","quant_core","event"]:["aps","aps-read","resize","aps-roi","aps-rgb","ldr"];const at=ids.indexOf(id);if(at>=0)setStep(at);}} />
      <Section title="当前通路演示 / 视图过滤">
        <div className="flow-teaching-view"><Diagram items={items} links={links} active={"stage"+step} caption="单通路教学动画 · 方向与过滤应用于此图" onPick={id=>{if(id.startsWith("stage"))setStep(Number(id.slice(5)));}} /></div>
      </Section>
      <div className="stage-detail">
        <Badge tone={lane === "aps" ? "amber" : "teal"}>
          当前阶段 {step + 1}
        </Badge>
        <h3>{data[step][0]}</h3>
        <p>{data[step][1]}</p>
        <SourceLink path={RTL + data[step][2] + ".sv"} />
        <AlgorithmLinks ids={[data[step][3]]} />
      </div>
      <Section
        title="数据格式与精确大小"
        aside={
          <span className="muted">
            DDR 张量均为 HWC；MB = 10⁶ B，MiB = 2²⁰ B
          </span>
        }
      >
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>数据对象</th>
                <th>形状 / 类型</th>
                <th>精确字节 / MB / MiB</th>
                <th>计算与存储</th>
              </tr>
            </thead>
            <tbody>
              {formats.map((f) => (
                <tr key={f.id}>
                  <td>
                    <strong>{f.name}</strong>
                    <small>{f.note}</small>
                  </td>
                  <td>
                    <MathText
                      tex={f.shape.replaceAll("×", String.raw`\times `)}
                    />
                    <small>{f.dtype}</small>
                  </td>
                  <td>
                    {fmt(f.bytes || events * 16)} B
                    <small>{mb(f.bytes || events * 16)}</small>
                  </td>
                  <td>
                    <MathText
                      tex={f.formula.replaceAll("×", String.raw`\times `)}
                    />
                    <small>{f.memory}</small>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Section>
      <Section title="数据量与带宽估算">
        <div className="form-grid">
          <NumberField
            label="每窗记录 N"
            value={events}
            onChange={setEvents}
            max={10000000}
          />
          <NumberField
            label="目标帧率 FPS"
            value={fps}
            onChange={setFps}
            min={1}
            max={240}
          />
          <label className="field">
            <span>时间窗（µs）</span>
            <select
              value={windowUs}
              onChange={(e) => setWindow(Number(e.target.value))}
            >
              <option>5000</option>
              <option>10000</option>
            </select>
          </label>
          <div className="calculated">
            <span>对应窗内事件率</span>
            <strong>{(events / (windowUs / 1e6) / 1e6).toFixed(2)} MEPS</strong>
          </div>
        </div>
        <div className="bar-chart">
          {[
            ["Event2D", v.input],
            ["APS 原始", v.aps],
            ["Scratch INT32", v.scratch],
            ["Event INT8", v.event],
            ["LDR UINT8", v.ldr],
          ].map(([name, n]) => (
            <div key={name}>
              <span>{name}</span>
              <div>
                <i
                  style={{
                    width: `${(Number(n) / Math.max(v.aps, v.input)) * 100}%`,
                  }}
                />
              </div>
              <strong>{(Number(n) / 1e6).toFixed(3)} MB</strong>
            </div>
          ))}
        </div>
        <Notice>
          教学估算：输入/输出逻辑带宽 {(v.ioBytesPerSec / 1e6).toFixed(2)}{" "}
          MB/s；对象合计 {mb(v.uniqueBytes)}。这是数据对象大小之和，不是总 DDR
          流量。另需 Scratch 清零、随机
          RMW、两遍扫描与读请求补齐；不会由时间窗或 FPS 推定真实记录数量。
        </Notice>
        {lane === "aps" && (
          <Notice>
            RTL 源码：每输出行请求 ceil(3×11520/2048)×2048 = 34816B，600 行合计
            20,889,600B；ROI 有效像素只需 12,960,000B。720P 完整中间帧不写入
            DDR。
          </Notice>
        )}
        <SourceLink path={RTL + "ldr_path.sv"} line={172} />
      </Section>
    </>
  );
}

const categories = [
  "事件通路",
  "APS 通路",
  "控制平面",
  "Scratch",
  "访存",
  "DDR / CDC",
  "仿真模型",
];
export function IPArchitecture() {
  const [params, setParams] = useSearchParams();
  const module = params.get("module");
  const group = params.get("group");
  const [mode, setMode] = useState("functional"),
    [native, setNative] = useState(false),
    [childPage, setChildPage] = useState(0),
    [configuration, setConfiguration] = useState("default"),
    [moduleView, setModuleView] = useState("principle");
  const { modules, select } = useProject();
  const top = modules.find((m) => m.id === "efhi_preprocess_top")!;
  const mod = modules.find((m) => m.id === module);
  let items: GraphItem[] = [],
    links: GraphLink[] = [];
  if (mod) {
    const subs = mod.instances
      .filter((i) => i.configurations.includes(configuration))
      .slice(childPage * 4, childPage * 4 + 4);
    items = [
      {
        id: mod.id,
        title: mod.name,
        subtitle: moduleInfo[mod.id]?.title,
        module: mod.id,
        kind: "control",
        tag: "PARENT MODULE",
        x: 0,
        y: Math.max(0, (subs.length - 1) * 90),
      },
    ];
    subs.forEach((s, i) => {
      items.push({
        id: s.name + i,
        title: s.module,
        subtitle: s.name + " · line " + s.line,
        module: s.module,
        kind: "event",
        tag: "LEXICAL INSTANCE · 含条件/循环",
        x: 420,
        y: i * 275,
      });
      links.push({ source: mod.id, target: s.name + i, label: "实例化" });
    });
    if (!subs.length) {
      const steps =
        mod.id === "ldr_path"
          ? [
              "三行源数据缓冲",
              "九抽头求和 / 1821 乘移",
              "ROI 坐标 / BGR 换色",
              "输出 32B 打包 / 等待写回",
            ]
          : mod.id === "accum_engine"
            ? [
                "按 y 区带选择引擎",
                "计算 HWC 地址 / 锁存增量",
                "请求 RMW / 等待读回",
                "sat_add32 / 写回完成",
              ]
            : mod.id === "quant_core"
              ? [
                  "S1 |V| × k127",
                  "S2 ×127 与取商高位",
                  "S3 余数计算",
                  "组合校正 / 舍入 / clip",
                ]
              : mod.states.slice(0, 12);
      items = steps.map((s, i) => ({
        id: "internal" + i,
        module: mod.id,
        title: s,
        subtitle: "功能步骤 · 非独立 RTL 子实例",
        tag: "CODE FUNCTION",
        kind: "event",
        x: (i % 3) * 350,
        y: Math.floor(i / 3) * 290,
      }));
      links = items
        .slice(1)
        .map((s, i) => ({ source: "internal" + i, target: s.id }));
    }
  } else if (group) {
    const ms = modules.filter((m) => moduleInfo[m.id]?.category === group);
    items = ms.map((m, i) => ({
      id: m.id,
      title: m.name,
      subtitle: moduleInfo[m.id]?.title,
      module: m.id,
      kind: group === "APS 通路" ? "aps" : "event",
      tag: moduleInfo[m.id]?.status.startsWith("当前")
        ? "CURRENT SOURCE"
        : "配置 / 兼容 / 独立",
      x: (i % 3) * 350,
      y: Math.floor(i / 3) * 280,
    }));
    if (group === "事件通路")
      links = [
        ["evt_reader", "q12_weight"],
        ["q12_weight", "accum_engine"],
        ["accum_engine", "absmax_quant"],
        ["absmax_quant", "quant_core"],
      ].map(([source, target]) => ({
        source,
        target,
        label: source === "absmax_quant" ? "实际子实例" : "逻辑数据流",
      }));
  } else if (mode === "instances") {
    const allChildren = top.instances.filter(
      (i) =>
        i.configurations.includes(configuration) &&
        (i.name !== "u_mux_ui" || native),
    );
    const children = allChildren.slice(childPage * 4, childPage * 4 + 4);
    items = [
      {
        id: top.id,
        module: top.id,
        title: top.id,
        subtitle: "顶层默认 + 指定 native 分支",
        tag: "ROOT INSTANCE",
        kind: "control",
        x: 0,
        y: Math.max(0, (children.length - 1) * 80),
      },
    ];
    children.forEach((i, n) => {
      items.push({
        id: i.name + n,
        module: i.module,
        title: i.module,
        subtitle:
          i.name + (i.name === "u_eng" ? " · g_eng[0..NUM_ENGINES−1]" : ""),
        tag: "源码实例 · 宏条件保留",
        kind: moduleInfo[i.module]?.category === "APS 通路" ? "aps" : "event",
        x: 480,
        y: n * 275,
      });
      links.push({
        source: top.id,
        target: i.name + n,
        label: "实例化 · " + i.line,
      });
    });
  } else {
    const graph = ipFunctionalGraph(native);
    items = graph.items;
    links = graph.links;
  }
  const schematic =
    mod && moduleView === "principle" ? moduleSchematic(mod.id) : null;
  if (schematic) {
    items = schematic.items;
    links = schematic.links;
  }
  const expand = (id: string) => {
    if (id.startsWith("edge:")) return;
    if (!mod && !group && mode === "functional") {
      const target = items.find((i) => i.id === id)?.module;
      if (target) {
        select(target);
        setChildPage(0);
        setParams({ module: target });
      } else if (categories.includes(id)) setParams({ group: id });
    } else {
      const target = items.find((i) => i.id === id)?.module;
      if (target) {
        select(target);
        setChildPage(0);
        setParams({ module: target });
      }
    }
  };
  const stateItems = [
    "T_IDLE",
    "T_CLEAR",
    "T_EVT",
    "T_SCANQUANT",
    "T_LDR",
    "T_DRAIN",
    "T_DONE",
  ].map((s, i) => ({
    id: s,
    title: s,
    subtitle: stateNotes[s],
    tag: "TOP FSM · 源码状态",
    kind: "control",
    x: (Math.floor(i / 3) % 2 === 0 ? i % 3 : 2 - (i % 3)) * 390,
    y: Math.floor(i / 3) * 240,
    width: 310,
    height: 185,
  }));
  const stateLinks: GraphLink[] = [
    ["T_IDLE", "T_CLEAR", "start && clear_en"],
    ["T_IDLE", "T_EVT", "start && !clear_en"],
    ["T_CLEAR", "T_EVT", "clear done + drain"],
    ["T_EVT", "T_SCANQUANT", "ev_done"],
    ["T_SCANQUANT", "T_LDR", "quant_done"],
    ["T_LDR", "T_DRAIN", "ldr_done / disable"],
    ["T_DRAIN", "T_DONE", "drain_ok && !abort"],
    ["T_DONE", "T_IDLE", "next cycle"],
    ["T_DRAIN", "T_IDLE", "drain_ok && abort"],
  ].map(([source, target, label]) => {
    const from = stateItems.find((i) => i.id === source)!,
      to = stateItems.find((i) => i.id === target)!;
    return {
      source,
      target,
      label,
      kind: "control",
      ...(source === "T_IDLE" && target === "T_EVT"
        ? { sourceHandle: "top-out", targetHandle: "top" }
        : to.y < from.y
          ? { sourceHandle: "left", targetHandle: "left-in" }
          : from.y !== to.y
            ? { sourceHandle: "bottom", targetHandle: "top" }
            : to.x < from.x
              ? { sourceHandle: "left", targetHandle: "right" }
              : {}),
    };
  });
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">IP ARCHITECTURE</span>
          <h1>FPGA IP 内部架构</h1>
          <p>
            功能分组、实际实例与源码内部步骤分别标注，避免把算法阶段当成 RTL
            module。
          </p>
        </div>
      </div>
      <div className="breadcrumbs">
        <button onClick={() => setParams({})}>FPGA IP</button>
        {(group || mod) && (
          <>
            <ChevronRight size={14} />
            <button
              onClick={() =>
                setParams(
                  group
                    ? { group }
                    : { group: moduleInfo[mod!.id]?.category ?? "事件通路" },
                )
              }
            >
              {group ?? moduleInfo[mod!.id]?.category}
            </button>
          </>
        )}
        {mod && (
          <>
            <ChevronRight size={14} />
            <span>{mod.name}</span>
          </>
        )}
      </div>
      <div className="toolbar">
        <div className="tabs">
          <button
            className={mode === "functional" ? "active" : ""}
            onClick={() => {
              setMode("functional");
              setChildPage(0);
              setParams({});
            }}
          >
            功能分组
          </button>
          <button
            className={mode === "instances" ? "active" : ""}
            onClick={() => {
              setMode("instances");
              setChildPage(0);
              setParams({});
            }}
          >
            顶层实例关系
          </button>
        </div>
        <label className="check-label">
          <input
            type="checkbox"
            checked={native}
            onChange={(e) => setNative(e.target.checked)}
          />
          包含 SCRATCH_NATIVE=1 分支
        </label>
      </div>
      {(mod || mode === "instances") && (
        <div className="toolbar">
          <label>
            宏配置{" "}
            <select
              aria-label="实例宏配置"
              value={configuration}
              onChange={(e) => {
                setConfiguration(e.target.value);
                setChildPage(0);
              }}
            >
              {["default", "serial", "native_sim", "native_sim_real_dm"].map(
                (c) => (
                  <option value={c} key={c}>
                    {c}
                  </option>
                ),
              )}
            </select>
          </label>
          <button
            disabled={childPage === 0}
            onClick={() => setChildPage(childPage - 1)}
          >
            上一组子实例
          </button>
          <button
            disabled={
              (childPage + 1) * 4 >=
              (mod ?? top).instances.filter(
                (i) =>
                  i.configurations.includes(configuration) &&
                  (mod || i.name !== "u_mux_ui" || native),
              ).length
            }
            onClick={() => setChildPage(childPage + 1)}
          >
            下一组子实例
          </button>
          <span>
            每组最多 4 个，当前第 {childPage + 1} 组；完整绑定见下表 / 详情
          </span>
        </div>
      )}
      {mod && moduleSchematic(mod.id) && (
        <div className="tabs module-view-switch">
          <button
            className={moduleView === "principle" ? "active" : ""}
            onClick={() => setModuleView("principle")}
          >
            教学原理图
          </button>
          <button
            className={moduleView === "rtl" ? "active" : ""}
            onClick={() => setModuleView("rtl")}
          >
            真实 RTL 子实例 / 源码状态
          </button>
        </div>
      )}
      {!mod && !group && mode === "functional" ? <HierarchyViewer page="ip" native={native} /> : mod && schematic && moduleView === "principle" ? <HierarchyViewer module={mod.id} /> : (<Diagram
        items={items}
        links={links}
        height={480}
        caption={
          mod
            ? `${mod.name} / ${schematic ? "教学原理 · 非展开网表" : mod.instances.length ? "真实子实例" : "源码功能步骤"}`
            : (group ??
              (mode === "functional"
                ? "Level 1 / 功能分组"
                : "未展开的词法实例关系"))
        }
        onExpand={expand}
        onPick={(id) => {
          if (!mod && !group && mode === "functional") expand(id);
        }}
      />)}
      {mod && (
        <Section title="实例参数与端口绑定">
          <SourceLink path={mod.sourcePath} line={mod.line} />
          {mod.instances.length ? (
            mod.instances.map((i, n) => (
              <details key={n}>
                <summary>
                  {i.name} : {i.module}{" "}
                  <Badge tone="gray">条件 / generate 需结合源码</Badge>
                </summary>
                <SourceLink path={mod.sourcePath} line={i.line} />
                <pre>{i.parameters}</pre>
                <div className="table-scroll">
                  <table>
                    <thead>
                      <tr>
                        <th>子模块端口</th>
                        <th>父模块信号表达式</th>
                      </tr>
                    </thead>
                    <tbody>
                      {i.connections.map((c) => (
                        <tr key={c.port}>
                          <td>
                            <code>{c.port}</code>
                          </td>
                          <td>
                            <code>{c.signal || "未连接"}</code>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </details>
            ))
          ) : (
            <Notice>
              该模块无已识别的 RTL
              子实例；图中展示的是从状态/计算代码组织的功能步骤。
            </Notice>
          )}
        </Section>
      )}
      <Section
        title="顶层任务状态机"
        aside={<SourceLink path={top.sourcePath} line={380} />}
      >
        <HierarchyViewer page="state" />
        <div className="two-col">
          {Object.entries(stateNotes).map(([s, n]) => (
            <div className="state-note" key={s}>
              <code>{s}</code>
              <p>{n}</p>
            </div>
          ))}
        </div>
        <Notice>
          ABORT / SOFT_RESET 在任何状态可优先转入 T_DRAIN；排空后回
          IDLE。没有独立 T_ERROR / T_ABORT 枚举。pingpong 在正常 T_DRAIN
          完成时翻转，整个调度仍按阶段顺序执行，不能据此宣称跨帧并行。
        </Notice>
      </Section>
    </>
  );
}

export function RTLExplorer() {
  const [params, setParams] = useSearchParams();
  const { modules, select, selected, sources, openSource } = useProject();
  const [query, setQuery] = useState(""),
    [category, setCategory] = useState("all"),
    [view, setView] = useState("功能分类");
  const active = params.get("module") ?? selected ?? "efhi_preprocess_top";
  const mod = modules.find((m) => m.id === active) ?? modules[0];
  useEffect(() => {
    select(mod.id);
  }, [mod.id]);
  const filtered = modules.filter(
    (m) =>
      (category === "all" ||
        (view === "时钟域"
          ? m.clockDomains.includes(category)
          : moduleInfo[m.id]?.category === category)) &&
      (m.name + " " + moduleInfo[m.id]?.title)
        .toLowerCase()
        .includes(query.toLowerCase()),
  );
  const ports = mod.ports;
  const grouped = [
    ports.filter((p) => p.direction === "input"),
    ports.filter((p) => p.direction !== "input"),
  ];
  const portNodes: GraphItem[] = [
    {
      id: mod.id,
      module: mod.id,
      title: mod.name,
      subtitle: moduleInfo[mod.id]?.title,
      tag: "MODULE",
      kind: "event",
      x: 340,
      y: 130,
      width: 280,
      height: 160,
    },
    ...grouped.flatMap((ps, side) => {
      const categories = [...new Set(ps.map((p) => p.group))];
      return categories.map((g, i) => ({
        id: side + "-" + g,
        module: mod.id,
        title: (side ? "OUT / INOUT · " : "INPUT · ") + g,
        subtitle:
          ps
            .filter((p) => p.group === g)
            .map((p) => `${p.name} ${p.width}`)
            .slice(0, 2)
            .join("\n") +
          (ps.filter((p) => p.group === g).length > 2
            ? "\n完整端口与位宽见下表"
            : ""),
        tag: "真实端口分组",
        kind: g === "clock/reset" ? "clock" : "event",
        x: side ? 780 : 0,
        y: i * 220,
        width: 280,
        height: 180,
      }));
    }),
  ];
  const portLinks = portNodes
    .filter((n) => n.id !== mod.id)
    .map((n) => ({
      source: n.id.startsWith("0") ? n.id : mod.id,
      target: n.id.startsWith("0") ? mod.id : n.id,
    }));
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">RTL EXPLORER</span>
          <h1>RTL 模块浏览器</h1>
          <p>真实声明、端口和实例绑定均来自只读源码快照。</p>
        </div>
        <SourceLink path={mod.sourcePath} line={mod.line} />
      </div>
      <div className="toolbar">
        <input
          aria-label="搜索 RTL 模块"
          placeholder="搜索模块名称或功能…"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <select
          aria-label="RTL 视图"
          value={view}
          onChange={(e) => {
            setView(e.target.value);
            setCategory("all");
          }}
        >
          {["功能分类", "文件分类", "时钟域", "实例层次", "算法通路"].map(
            (v) => (
              <option key={v}>{v}</option>
            ),
          )}
        </select>
        <select
          aria-label="模块筛选"
          value={category}
          onChange={(e) => setCategory(e.target.value)}
        >
          <option value="all">全部模块</option>
          {(view === "时钟域"
            ? [...new Set(modules.flatMap((m) => m.clockDomains))]
            : categories
          ).map((c) => (
            <option key={c}>{c}</option>
          ))}
        </select>
      </div>
      <div className="rtl-layout">
        <div className="module-list">
          {filtered.map((m) => (
            <button
              key={m.id}
              className={mod.id === m.id ? "active" : ""}
              onClick={() => setParams({ module: m.id })}
            >
              <FileCode2 size={16} />
              <div>
                <strong>{m.name}</strong>
                <small>
                  {view === "文件分类"
                    ? m.sourcePath.split("/").at(-1)
                    : view === "时钟域"
                      ? m.clockDomains.join(", ")
                      : moduleInfo[m.id]?.title}
                </small>
                {view === "实例层次" && (
                  <small>
                    {m.parentInstances
                      .map((p) => p.module + "." + p.instance)
                      .join(" / ") || "无父实例"}
                  </small>
                )}
                {view === "算法通路" && (
                  <small>{moduleInfo[m.id]?.algorithms.join(" / ")}</small>
                )}
              </div>
            </button>
          ))}
          {!filtered.length && <p className="muted">没有匹配模块</p>}
          <h4>共享头文件</h4>
          {sources
            .filter((s) => s.extension === ".svh" && s.path.includes("/rtl/"))
            .map((s) => (
              <button key={s.path} onClick={() => openSource(s.path)}>
                <FileCode2 size={14} />
                {s.name}
              </button>
            ))}
        </div>
        <div className="rtl-content">
          <div className="module-summary">
            <Badge>{moduleInfo[mod.id]?.category}</Badge>
            <h2>{mod.name}</h2>
            <p>{moduleInfo[mod.id]?.description}</p>
            <p className="muted">{moduleInfo[mod.id]?.status}</p>
            <AlgorithmLinks ids={moduleInfo[mod.id]?.algorithms ?? []} />
          </div>
          <Diagram
            items={portNodes}
            links={portLinks}
            height={350}
            caption="端口图 · 实际名称 / 位宽 · 按功能分组"
          />
          <Section title={`${ports.length} 个端口`}>
            <div className="table-scroll">
              <table>
                <thead>
                  <tr>
                    <th>方向</th>
                    <th>信号</th>
                    <th>位宽表达式</th>
                    <th>类型 / 分组</th>
                    <th>源码</th>
                  </tr>
                </thead>
                <tbody>
                  {ports.map((p) => (
                    <tr key={p.name}>
                      <td>
                        <Badge
                          tone={p.direction === "input" ? "teal" : "amber"}
                        >
                          {p.direction}
                        </Badge>
                      </td>
                      <td>
                        <code>{p.name}</code>
                      </td>
                      <td>
                        <code>{p.width}</code>
                      </td>
                      <td>
                        {p.type} / {p.group}
                      </td>
                      <td>
                        <SourceLink path={mod.sourcePath} line={p.line}>
                          {p.line}
                        </SourceLink>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </Section>
          <Section title="参数默认值">
            <table>
              <thead>
                <tr>
                  <th>参数</th>
                  <th>默认值</th>
                </tr>
              </thead>
              <tbody>
                {mod.parameters.map((p) => (
                  <tr key={p.name}>
                    <td>{p.name}</td>
                    <td>
                      <code>{p.default}</code>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            {!mod.parameters.length && <p>无 module 参数。</p>}
          </Section>
          <Link className="button" to={`/ip?module=${mod.id}`}>
            查看子实例与绑定
          </Link>
        </div>
      </div>
    </>
  );
}
