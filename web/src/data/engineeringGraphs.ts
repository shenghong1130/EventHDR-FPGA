import type { GraphItem, GraphLink } from "../types";
import { stages } from "./catalog";

export const overviewItems: GraphItem[] = [
  {
    id: "ipgroup",
    title: "EventHDR Preprocessing IP",
    tag: "PL · 100 MHz",
    group: true,
    visual: "container",
    module: "efhi_preprocess_top",
    x: 330,
    y: 0,
    width: 520,
    height: 600,
    description:
      "RTL 顶层边界。同窗 APS 由 START 启动，可与 DVS 重叠；FSM 门控 DVS 阶段并在 T_LDR 等待 APS，最终 DRAIN。并非两帧并发。",
  },
  {
    id: "dvs",
    title: "DVS Event2D",
    tag: "事件输入 · PS DDR",
    visual: "events",
    kind: "event",
    x: 0,
    y: 95,
    width: 240,
    height: 215,
    math: String.raw`1280\times720\quad N\times16\,\mathrm B`,
    subtitle: "16 B / event · 小端记录\n窗口内 N 条事件",
    description:
      "坐标范围不是稠密图像。亮度变化事件由外部 SDK 解码后存入 PS DDR；当前工程不包含相机接收链路。",
  },
  {
    id: "aps",
    title: "APS BGR888",
    tag: "图像输入 · PS DDR",
    visual: "image",
    kind: "aps",
    x: 0,
    y: 365,
    width: 240,
    height: 215,
    math: String.raw`3840\times2160\times3`,
    subtitle: "UINT8 · BGR888\n24.8832 MB / frame",
  },
  {
    id: "eventpath",
    title: "Event Processing",
    tag: "DVS PATH · 逻辑算法阶段",
    module: "efhi_preprocess_top",
    visual: "arithmetic",
    kind: "event",
    parentId: "ipgroup",
    x: 30,
    y: 95,
    width: 460,
    height: 215,
    subtitle:
      "Window / ROI → Q12 Weight\n→ Voxel Accumulation → Absmax\n→ INT8 Quantization",
    description:
      "evt_reader → q12_weight → accum_engine → absmax_quant（含 quant_core）。Scratch 完整帧存储，两遍扫描分别求 M 与量化。",
  },
  {
    id: "apspath",
    title: "APS Processing",
    tag: "APS PATH",
    module: "ldr_path",
    visual: "image",
    kind: "aps",
    parentId: "ipgroup",
    x: 30,
    y: 365,
    width: 460,
    height: 215,
    subtitle: "3×3 Resize → ROI Crop → BGR to RGB\n三行缓冲 · 逐行打包写回",
    description:
      "实际 ldr_path 读取 ROI 对应完整源行，不产生落 DDR 的完整 720P 中间帧。",
  },
  {
    id: "event",
    title: "Event INT8 Tensor",
    tag: "预处理输出 · PS DDR",
    visual: "tensor",
    kind: "event",
    x: 950,
    y: 95,
    width: 245,
    height: 215,
    math: String.raw`600\times800\times5`,
    subtitle: "INT8 · HWC · 2.4 MB",
  },
  {
    id: "ldr",
    title: "LDR UINT8 Tensor",
    tag: "预处理输出 · PS DDR",
    visual: "tensor",
    kind: "aps",
    x: 950,
    y: 365,
    width: 245,
    height: 215,
    math: String.raw`600\times800\times3`,
    subtitle: "UINT8 · RGB / HWC · 1.44 MB",
  },
  {
    id: "npu",
    title: "NPU / HDR Network",
    tag: "工程范围之外 · 逻辑消费者",
    visual: "npu",
    kind: "output",
    x: 1325,
    y: 230,
    width: 245,
    height: 240,
    subtitle: "接收双路预处理张量\n下游执行 HDR 重建\n当前交付未包含完整 NPU",
    description:
      "箭头仅表达张量消费关系，不代表已实现的物理硬件接口或 NPU DMA。",
  },
];
export const overviewLinks: GraphLink[] = [
  {
    source: "dvs",
    target: "eventpath",
    label: "Event2D\n16N B",
    kind: "event",
  },
  { source: "aps", target: "apspath", label: "BGR888\nUINT8", kind: "aps" },
  { source: "eventpath", target: "event", label: "INT8\nHWC", kind: "event" },
  { source: "apspath", target: "ldr", label: "RGB\nHWC", kind: "aps" },
  {
    source: "event",
    target: "npu",
    label: "Event tensor",
    kind: "event",
    targetHandle: "event-input",
  },
  {
    source: "ldr",
    target: "npu",
    label: "LDR tensor",
    kind: "aps",
    targetHandle: "ldr-input",
  },
];

export function ipFunctionalGraph(native: boolean): {
  items: GraphItem[];
  links: GraphLink[];
} {
  const items: GraphItem[] = [
    {
      id: "ip-root",
      module: "efhi_preprocess_top",
      title: "efhi_preprocess_top",
      tag: "CUSTOM IP · 真实顶层边界",
      group: true,
      visual: "container",
      x: 0,
      y: 0,
      width: 2120,
      height: 1060,
      subtitle:
        "内部功能分区为逻辑分组；quant_core 的 parentId 则对应真实 RTL 子实例归属。",
    },
    {
      id: "控制平面",
      title: "Control Plane",
      tag: "逻辑分组 · 非额外 RTL 容器",
      kind: "control",
      group: true,
      parentId: "ip-root",
      x: 30,
      y: 115,
      width: 320,
      height: 885,
    },
    {
      id: "事件通路",
      title: "DVS Processing",
      tag: "逻辑分组",
      group: true,
      parentId: "ip-root",
      x: 390,
      y: 115,
      width: 1695,
      height: 420,
    },
    {
      id: "APS 通路",
      title: "APS Processing",
      tag: "逻辑分组",
      kind: "aps",
      group: true,
      parentId: "ip-root",
      x: 390,
      y: 610,
      width: 650,
      height: 390,
    },
    {
      id: "访存",
      title: "Memory Access / Scratch",
      tag: "逻辑分组 · 参数与宏决定实际路由",
      kind: "scratch",
      group: true,
      parentId: "ip-root",
      x: 1090,
      y: 610,
      width: 995,
      height: 390,
    },
    {
      id: "absmax_quant",
      module: "absmax_quant",
      title: "absmax_quant",
      tag: "真实 RTL 容器 · u_absmax_quant",
      group: true,
      parentId: "事件通路",
      x: 1030,
      y: 70,
      width: 635,
      height: 320,
    },
    {
      id: "ctrl_regs_axi_lite",
      module: "ctrl_regs_axi_lite",
      title: "ctrl_regs_axi_lite",
      tag: "u_ctrl",
      kind: "control",
      visual: "rtl",
      parentId: "控制平面",
      x: 25,
      y: 90,
      width: 270,
      height: 235,
      subtitle: "寄存器配置 / START / IRQ",
    },
    {
      id: "top-fsm",
      module: "efhi_preprocess_top",
      title: "Task FSM",
      tag: "顶层代码逻辑 · 非子实例",
      kind: "control",
      visual: "ip",
      parentId: "控制平面",
      x: 25,
      y: 425,
      width: 270,
      height: 235,
      subtitle: "CLEAR → EVT → SCANQUANT\n→ LDR → DRAIN → DONE",
    },
    {
      id: "evt_reader",
      module: "evt_reader",
      title: "evt_reader",
      tag: "u_evt_reader",
      visual: "rtl",
      parentId: "事件通路",
      x: 25,
      y: 95,
      width: 250,
      height: 235,
      subtitle: "Event2D / Window / ROI",
    },
    {
      id: "q12_weight",
      module: "q12_weight",
      title: "q12_weight",
      tag: "u_q12",
      visual: "arithmetic",
      parentId: "事件通路",
      x: 360,
      y: 95,
      width: 250,
      height: 235,
      subtitle: "B=28 倒数乘法 / 权重拆分",
      math: String.raw`w_L+w_R=4096`,
    },
    {
      id: "accum_engine",
      module: "accum_engine",
      title: "accum_engine",
      tag: "g_eng[ge].u_eng × NUM_ENGINES",
      visual: "rtl",
      parentId: "事件通路",
      x: 695,
      y: 95,
      width: 250,
      height: 235,
      subtitle: "分片 HWC INT32 RMW",
    },
    {
      id: "max-reduction",
      module: "absmax_quant",
      title: "Global M / Scan",
      tag: "内部代码功能 · 非子实例",
      visual: "arithmetic",
      parentId: "absmax_quant",
      x: 20,
      y: 65,
      width: 250,
      height: 235,
      subtitle: "Pass 1 求 M · Pass 2 读入 FIFO",
      math: String.raw`M=\max_i|V_i|`,
    },
    {
      id: "quant_core",
      module: "quant_core",
      title: "quant_core",
      tag: "g_q 阵列 × 8",
      visual: "arithmetic",
      parentId: "absmax_quant",
      x: 365,
      y: 65,
      width: 250,
      height: 235,
      subtitle: "3 拍流水 · 默认 tie-even",
    },
    {
      id: "dm-aps",
      module: "axi_datamover_mm2s",
      title: "APS MM2S",
      tag: "独立输入读取通路",
      kind: "aps",
      visual: "dma",
      parentId: "APS 通路",
      x: 25,
      y: 95,
      width: 250,
      height: 235,
      subtitle: "M_AXI_APS / AXIS",
    },
    {
      id: "ldr_path",
      module: "ldr_path",
      title: "ldr_path",
      tag: "u_ldr",
      kind: "aps",
      visual: "image",
      parentId: "APS 通路",
      x: 375,
      y: 95,
      width: 250,
      height: 235,
      subtitle: "3×3 / ROI / BGR → RGB",
    },
    {
      id: "dm-ev",
      module: "axi_datamover_mm2s",
      title: "EV MM2S",
      tag: "独立 EV 输入读取",
      visual: "dma",
      parentId: "访存",
      x: 25,
      y: 95,
      width: 250,
      height: 235,
      subtitle: "M_AXI_EV / AXIS",
    },
    {
      id: "axi_master_mux_multi",
      module: "axi_master_mux_multi",
      title: native ? "u_axi_mux / u_mux_ui" : "u_axi_mux",
      tag: native ? "AXI + NATIVE 条件路径" : "默认 AXI 路径",
      kind: "scratch",
      visual: "bus",
      parentId: "访存",
      x: 365,
      y: 95,
      width: 270,
      height: 235,
      subtitle: "读写仲裁 / 在途归属队列",
    },
    {
      id: "scratch-memory",
      title: "Scratch A / B",
      tag: "存储区域 · 不代表 IP 内部 BRAM",
      kind: "scratch",
      visual: "memory",
      parentId: "访存",
      x: 725,
      y: 95,
      width: 245,
      height: 235,
      subtitle: native ? "外部 PL DDR · native UI" : "外部 PS DDR · AXI",
      math: String.raw`2\times9.6\,\mathrm{MB}`,
    },
  ];
  const links: GraphLink[] = [
    { source: "evt_reader", target: "q12_weight", label: "坐标 / Δt" },
    { source: "q12_weight", target: "accum_engine", label: "bL / wL / wR" },
    {
      source: "accum_engine",
      target: "max-reduction",
      label: "经 Scratch\n第一遍扫描",
      kind: "scratch",
      description:
        "算法阶段依赖，非 accum 到 absmax 的直接数据导线。完整 INT32 帧经过 Scratch 存储。",
    },
    {
      source: "max-reduction",
      target: "quant_core",
      label: "M / k127",
      kind: "control",
      description:
        "全局 M 与倒数系数来自父模块，INT32 样本来自第二遍 Scratch 读取。",
    },
    {
      source: "dm-aps",
      target: "ldr_path",
      label: "256-bit AXIS",
      kind: "aps",
    },
    {
      source: "axi_master_mux_multi",
      target: "scratch-memory",
      label: native ? "UI / CDC / MIG" : "AXI4 / HP0",
      kind: "scratch",
    },
  ];
  return { items, links };
}

export function dataFlowGraph(
  lane: "dvs" | "aps",
  all = false,
  vertical = false,
  view = "all",
) {
  const items: GraphItem[] = [],
    links: GraphLink[] = [];
  const lanes: ("dvs" | "aps")[] = all ? ["dvs", "aps"] : [lane];
  lanes.forEach((l, row) => {
    const base = row * 430;
    const id = (i: number) => (l === lane ? "stage" + i : l + "stage" + i);
    stages[l].forEach((s, i) => {
      const visual =
        l === "dvs"
          ? i === 0
            ? "events"
            : i === 4
              ? "memory"
              : i === 7
                ? "tensor"
                : i === 1 || i === 3
                  ? "rtl"
                  : "arithmetic"
          : i === 0
            ? "image"
            : i === 1
              ? "dma"
              : i === 2
                ? "arithmetic"
                : i === 5
                  ? "tensor"
                  : "rtl";
      const module = (l === "dvs" ? [0, 4, 7] : [0, 5]).includes(i)
        ? undefined
        : s[2];
      items.push({
        id: id(i),
        title: s[0],
        subtitle: view === "rtl" ? `${s[2]}.sv\n${s[1]}` : s[1],
        tag:
          l === "dvs"
            ? "DVS · " + (i === 4 ? "DDR STORAGE" : "LOGICAL STAGE")
            : "APS · LOGICAL STAGE",
        kind:
          i === 4 && l === "dvs" ? "scratch" : l === "aps" ? "aps" : "event",
        module,
        visual,
        x: vertical ? base : i * 330,
        y: vertical ? i * 300 : base + 60,
        width: 250,
        height: 225,
        description:
          i === 4 && l === "dvs"
            ? "Q12 Scratch 是 HWC INT32 存储区域。RMW 更新后，Absmax 完整读第一遍，量化完整读第二遍；不是独立计算模块。"
            : s[1],
      });
    });
    const add = (
      source: number,
      target: number,
      label: string,
      kind = l === "aps" ? "aps" : "event",
      extra: Partial<GraphLink> = {},
    ) =>
      links.push({
        source: id(source),
        target: id(target),
        label,
        kind,
        ...(vertical ? { sourceHandle: "bottom", targetHandle: "top" } : {}),
        ...extra,
      });
    if (l === "dvs") {
      add(0, 1, "Event2D\n128-bit / record");
      add(1, 2, "局部坐标 / Δt");
      add(2, 3, "bL · wL[12:0]\nwR[11:0]");
      add(3, 4, "sat32 写回", "scratch");
      add(4, 5, "Pass 1\nINT32 scan", "scratch");
      add(5, 6, "全局 M[31:0]", "control");
      add(6, 7, "INT8 / HWC");
      if (!vertical) {
        add(4, 3, "RMW 读旧值", "scratch", {
          sourceHandle: "top-out",
          targetHandle: "top",
          points: [
            { x: 1445, y: base + 10 },
            { x: 1115, y: base + 10 },
          ],
          labelX: 1280,
          labelY: base + 10,
        });
        add(4, 6, "Pass 2 · 重读 Scratch / 9.6 MB", "scratch", {
          sourceHandle: "bottom",
          targetHandle: "bottom-in",
          points: [
            { x: 1445, y: base + 345 },
            { x: 2105, y: base + 345 },
          ],
          labelX: 1775,
          labelY: base + 345,
        });
      } else {
        add(4, 3, "RMW 读旧值", "scratch", {
          sourceHandle: "left",
          targetHandle: "left-in",
          points: [
            { x: base - 60, y: 1312.5 },
            { x: base - 60, y: 1012.5 },
          ],
          labelX: base - 60,
          labelY: 1160,
        });
        add(4, 6, "Pass 2 · Scratch 重读", "scratch", {
          sourceHandle: "right",
          targetHandle: "right",
          points: [
            { x: base + 320, y: 1312.5 },
            { x: base + 320, y: 1912.5 },
          ],
          labelX: base + 320,
          labelY: 1610,
        });
      }
    } else {
      [
        "BGR888 / 源行",
        "三行缓冲 / 3×3",
        "UINT8 平均值",
        "ROI 像素 / RGB",
        "32 B 写回打包",
      ].forEach((label, i) => add(i, i + 1, label));
    }
  });
  if (view === "rtl") for (const i of items) i.height = 270;
  if (view === "formats") {
    const dvsMath = [
      String.raw`N\times16\,\mathrm B`,
      String.raw`[t_{\mathrm{end}}-T,t_{\mathrm{end}})`,
      String.raw`w_L+w_R=4096`,
      String.raw`V\in\mathrm{INT32}`,
      String.raw`600\times800\times5\times4\,\mathrm B`,
      String.raw`M=\max_i|V_i|`,
      String.raw`q_i\in[-128,127]`,
      String.raw`600\times800\times5`,
    ];
    const apsMath = [
      String.raw`3840\times2160\times3`,
      String.raw`1800\times11520\,\mathrm B`,
      String.raw`\sum_{j=0}^{8}p_j`,
      String.raw`600\times800`,
      String.raw`\mathrm{BGR}\to\mathrm{RGB}`,
      String.raw`600\times800\times3`,
    ];
    for (const i of items) {
      const isAps = i.kind === "aps";
      const index = Number(i.id.match(/(\d+)$/)?.[1] || 0);
      i.math = (isAps ? apsMath : dvsMath)[index];
      i.height = 265;
    }
  }
  if (view === "ddr") {
    for (const l of lanes) {
      const row = lanes.indexOf(l),
        prefix = l === lane ? "stage" : l + "stage",
        input = items.find((i) => i.id === prefix + "0")!;
      input.visual = "memory";
      input.tag = "PS DDR · INPUT BUFFER";
      for (const i of items.filter(
        (i) =>
          i.kind === (l === "aps" ? "aps" : "event") ||
          (l === "dvs" && i.kind === "scratch"),
      )) {
        if (i.id !== input.id) {
          if (vertical) i.y += 300;
          else i.x += 330;
        }
      }
      const first = links.findIndex(
        (e) => e.source === prefix + "0" && e.target === prefix + "1",
      );
      if (first >= 0) links.splice(first, 1);
      const dma = l + "-mm2s";
      items.push({
        id: dma,
        title: l === "dvs" ? "EV DataMover MM2S" : "APS DataMover MM2S",
        module: "axi_datamover_mm2s",
        visual: "dma",
        kind: l === "aps" ? "aps" : "event",
        tag: "INSIDE PREPROCESS IP",
        x: vertical ? row * 430 : 330,
        y: vertical ? 300 : row * 430 + 60,
        width: 250,
        height: 225,
        subtitle:
          l === "dvs" ? "M_AXI_EV · 256-bit AXIS" : "M_AXI_APS · 256-bit AXIS",
      });
      links.push(
        {
          source: input.id,
          target: dma,
          label: "MM2S 读返回数据",
          kind: l === "aps" ? "aps" : "event",
          ...(vertical ? { sourceHandle: "bottom", targetHandle: "top" } : {}),
        },
        {
          source: dma,
          target: prefix + "1",
          label: "AXIS 256-bit",
          kind: l === "aps" ? "aps" : "event",
          ...(vertical ? { sourceHandle: "bottom", targetHandle: "top" } : {}),
        },
      );
    }
    for (const e of links) {
      if (e.points) {
        e.points = e.points.map((p) =>
          vertical ? { ...p, y: p.y + 300 } : { ...p, x: p.x + 330 },
        );
        if (vertical && e.labelY) e.labelY += 300;
        if (!vertical && e.labelX) e.labelX += 330;
      }
    }
  }
  return { items, links };
}

// Source evidence: create_project.tcl 120+, add_dm_axim.tcl 73+,
// efhi_preprocess_top.sv 851+, ui_async_bridge.sv 166+, add_mig_pl_ddr.tcl.
export function systemGraph(
  native: boolean,
  focus = "all",
): { items: GraphItem[]; links: GraphLink[] } {
  const items: GraphItem[] = [
    {
      id: "soc",
      title: "Zynq UltraScale+ MPSoC · XCZU15EG",
      tag: "SOC PHYSICAL BOUNDARY",
      group: true,
      visual: "soc",
      x: 390,
      y: 0,
      width: 1740,
      height: 1530,
    },
    {
      id: "ps-region",
      title: "PS · Processing System",
      tag: "ARM / PS HARD INTERFACES",
      group: true,
      visual: "ps",
      kind: "control",
      parentId: "soc",
      x: 30,
      y: 70,
      width: 1680,
      height: 320,
    },
    {
      id: "pl-region",
      title: "PL · Programmable Logic",
      tag: "PL0 · 100 MHz / MIG UI · 300 MHz",
      group: true,
      visual: "pl",
      parentId: "soc",
      x: 30,
      y: 395,
      width: 1680,
      height: 1100,
    },
    {
      id: "ip-region",
      title: "EventHDR Preprocessing IP",
      tag: "CUSTOM IP · efhi_preprocess_top",
      module: "efhi_preprocess_top",
      group: true,
      visual: "container",
      parentId: "pl-region",
      x: 380,
      y: 90,
      width: 1265,
      height: native ? 740 : 325,
    },
    {
      id: "ps",
      title: "ARM CPU / Software",
      tag: "PS",
      visual: "ip",
      kind: "control",
      parentId: "ps-region",
      x: 45,
      y: 85,
      width: 250,
      height: 205,
      subtitle: "准备数据 / 配置 / 等待 IRQ\nsw/ 未交付可运行应用",
    },
    {
      id: "psddrc",
      title: "PS DDR Controller",
      tag: "PS HARD DDR CONTROLLER",
      visual: "memory",
      kind: "axi",
      parentId: "ps-region",
      x: 390,
      y: 85,
      width: 250,
      height: 205,
      subtitle: "连接外部 PS DDR",
    },
    {
      id: "hpm",
      title: "M_AXI_HPM0_FPD",
      tag: "PS MASTER → PL",
      visual: "bus",
      kind: "control",
      parentId: "ps-region",
      x: 775,
      y: 85,
      width: 270,
      height: 205,
      subtitle: "AXI4-Lite 控制到 IP",
    },
    {
      id: "hp0",
      title: "S_AXI_HP0_FPD",
      tag: "PL MASTER → PS",
      visual: "bus",
      kind: "axi",
      parentId: "ps-region",
      x: 1290,
      y: 85,
      width: 300,
      height: 205,
      subtitle: "三个主口共享 PS DDR\nM_AXI / M_AXI_EV / M_AXI_APS",
    },
    {
      id: "ctrlsc",
      title: "Control SmartConnect",
      tag: "AXI4-LITE",
      visual: "bus",
      kind: "control",
      parentId: "pl-region",
      x: 35,
      y: 110,
      width: 270,
      height: 190,
      subtitle: "HPM0_FPD → S_AXI",
    },
    {
      id: "ctrl_regs_axi_lite",
      title: "ctrl_regs_axi_lite",
      module: "ctrl_regs_axi_lite",
      tag: "CONTROL PLANE",
      kind: "control",
      visual: "rtl",
      parentId: "ip-region",
      x: 35,
      y: 75,
      width: 255,
      height: 220,
      subtitle: "START / STATUS / IRQ",
    },
    {
      id: "dmev",
      title: "EV MM2S",
      module: "axi_datamover_mm2s",
      tag: "DATAMOVER × 1 · INSIDE IP",
      visual: "dma",
      parentId: "ip-region",
      x: 355,
      y: 75,
      width: 245,
      height: 220,
      subtitle: "M_AXI_EV · AXIS 256-bit\nevt_reader / Q12 / accum",
    },
    {
      id: "dmaps",
      title: "APS MM2S",
      module: "axi_datamover_mm2s",
      tag: "DATAMOVER × 1 · INSIDE IP",
      kind: "aps",
      visual: "dma",
      parentId: "ip-region",
      x: 670,
      y: 75,
      width: 245,
      height: 220,
      subtitle: "M_AXI_APS · AXIS 256-bit\nldr_path",
    },
    {
      id: "mainaxi",
      title: "RMW / Scan / Output",
      module: "efhi_preprocess_top",
      tag: "MEMORY ACCESS · M_AXI",
      visual: "rtl",
      kind: "axi",
      parentId: "ip-region",
      x: 985,
      y: 75,
      width: 245,
      height: 220,
      subtitle: "Scratch / 输出写回\n单 DDR：u_axi_mux",
    },
    {
      id: "datasc",
      title: "Data SmartConnect",
      tag: "NUM_SI = 3",
      visual: "bus",
      kind: "axi",
      parentId: "pl-region",
      x: 35,
      y: 420,
      width: 270,
      height: 210,
      subtitle: "S00 M_AXI · S01 M_AXI_EV\nS02 M_AXI_APS → HP0_FPD",
    },
    ...(native
      ? ([
          {
            id: "scratch-route",
            title: "u_mux_ui / Scratch",
            module: "axi_master_mux_multi",
            tag: "SCRATCH_NATIVE = 1",
            visual: "bus",
            kind: "scratch",
            parentId: "ip-region",
            x: 10,
            y: 450,
            width: 245,
            height: 235,
            subtitle: "CLEAR / RMW / SCAN\n路由到 native UI",
          },
          {
            id: "ui_async_bridge",
            title: "ui_async_bridge",
            module: "ui_async_bridge",
            tag: "真实 RTL 边界 · u_ui_mig",
            visual: "container",
            group: true,
            kind: "clock",
            parentId: "ip-region",
            x: 335,
            y: 425,
            width: 660,
            height: 300,
          },
          {
            id: "cdc-fifos",
            title: "Async FIFO × 4",
            module: "ui_async_bridge",
            tag: "CDC · FOUR GRAY FIFOS",
            visual: "fifo",
            kind: "clock",
            parentId: "ui_async_bridge",
            x: 20,
            y: 70,
            width: 245,
            height: 210,
            subtitle: "100 ↔ 300 MHz\n命令 / 写 / 读 / commit",
          },
          {
            id: "mig_ui_master",
            title: "mig_ui_master",
            module: "mig_ui_master",
            tag: "真实子实例 · u_eng",
            visual: "rtl",
            kind: "scratch",
            parentId: "ui_async_bridge",
            x: 350,
            y: 70,
            width: 275,
            height: 210,
            subtitle: "MIG app_* native UI\n桥内部，非厂商 MIG",
          },
          {
            id: "vendor-mig",
            title: "MIG DDR4 IP",
            tag: "VENDOR IP · OUTSIDE CUSTOM IP",
            visual: "memory",
            kind: "scratch",
            parentId: "pl-region",
            x: 1040,
            y: 865,
            width: 275,
            height: 200,
            subtitle: "物理 DDR4 控制器\ninit_calib_complete / ui_clk",
          },
        ] as GraphItem[])
      : []),
    {
      id: "ddr",
      title: native ? "PS DDR" : "PS DDR / Scratch",
      tag: "EXTERNAL MEMORY · OUTSIDE SOC",
      visual: "memory",
      kind: "axi",
      x: 0,
      y: 135,
      width: 290,
      height: native ? 440 : 520,
      partitions: [
        "DVS Input · 16N B",
        "APS Input · 24.8832 MB",
        "Event INT8 · 2.4 MB",
        "LDR UINT8 · 1.44 MB",
        ...(!native ? ["Scratch A · 9.6 MB", "Scratch B · 9.6 MB"] : []),
      ],
      description:
        "DDR Controller 位于 PS 内；DRAM 存储颗粒位于芯片外。地址由软件与实际 BD/XSA 配置，图中没有假设固定物理地址。",
    },
    ...(native
      ? [
          {
            id: "plddr",
            title: "PL DDR4 / Scratch",
            tag: "EXTERNAL MEMORY · OUTSIDE SOC",
            visual: "memory",
            kind: "scratch",
            x: 2250,
            y: 1240,
            width: 285,
            height: 280,
            partitions: ["Scratch A · 9.6 MB", "Scratch B · 9.6 MB"],
            subtitle: "本窗 / 下一窗切换\n正常 DRAIN 排空后翻转",
            description:
              "只有 Scratch 切换到 PL DDR，输入和最终输出仍位于 PS DDR。A/B 存储面不意味着两帧并发。",
          } as GraphItem,
        ]
      : []),
  ];
  const links: GraphLink[] = [
    {
      source: "psddrc",
      target: "ddr",
      bidirectional: true,
      label: "PS DDR\n物理内存接口",
      kind: "axi",
      sourceHandle: "bottom",
      targetHandle: "right",
      points: [
        { x: 935, y: 480 },
        { x: 335, y: 480 },
        { x: 335, y: native ? 355 : 395 },
      ],
      labelX: 380,
      labelY: 480,
    },
    {
      source: "ps",
      target: "hpm",
      label: "寄存器访问",
      kind: "control",
      sourceHandle: "top-out",
      targetHandle: "top",
      points: [
        { x: 590, y: 145 },
        { x: 1330, y: 145 },
      ],
      labelX: 960,
      labelY: 145,
    },
    {
      source: "hpm",
      target: "ctrlsc",
      label: "AXI4-Lite / S_AXI",
      kind: "control",
      sourceHandle: "bottom",
      targetHandle: "top",
      points: [
        { x: 1330, y: 390 },
        { x: 770, y: 390 },
        { x: 770, y: 495 },
        { x: 590, y: 495 },
      ],
      labelX: 1200,
      labelY: 390,
    },
    {
      source: "ctrlsc",
      target: "ctrl_regs_axi_lite",
      label: "配置 / 状态",
      kind: "control",
    },
    {
      source: "ctrl_regs_axi_lite",
      target: "ps",
      label: "IRQ · pl_ps_irq0",
      kind: "irq",
      sourceHandle: "irq-out",
      targetHandle: "bottom-in",
      points: [
        { x: 1120, y: 604 },
        { x: 1120, y: 450 },
        { x: 795, y: 450 },
        { x: 795, y: 370 },
        { x: 590, y: 370 },
      ],
      labelX: 1050,
      labelY: 450,
    },
    {
      source: "datasc",
      target: "hp0",
      label: "AXI4 请求 ↑ / R,B 响应 ↓\nHP0_FPD",
      kind: "axi",
      sourceHandle: "left",
      targetHandle: "right",
      points: [
        { x: 355, y: 920 },
        { x: 355, y: 63 },
        { x: 2180, y: 63 },
        { x: 2180, y: 257.5 },
      ],
      labelX: 1260,
      labelY: 63,
      description:
        "PL 主口发起 AR/AW/W，PS 返回 R/B；箭头表示主从事务发起方向，不把 DDR 读数据方向画成写事务。",
    },
    {
      source: "hp0",
      target: "psddrc",
      bidirectional: true,
      label: "PS 内部访存路径（逻辑）",
      kind: "axi",
      sourceHandle: "bottom",
      targetHandle: "bottom-in",
      points: [
        { x: 1860, y: 385 },
        { x: 935, y: 385 },
      ],
      labelX: 1615,
      labelY: 385,
    },
    {
      source: "dmev",
      target: "datasc",
      label: "M_AXI_EV\nMM2S 读请求 / R 返回",
      kind: "event",
      sourceHandle: "bottom",
      targetHandle: "axi1",
      points: [
        { x: 1277.5, y: 835 },
        { x: 760, y: 835 },
        { x: 760, y: 857 },
      ],
      labelX: 1170,
      labelY: 835,
    },
    {
      source: "dmaps",
      target: "datasc",
      label: "M_AXI_APS\nMM2S 读请求 / R 返回",
      kind: "aps",
      sourceHandle: "bottom",
      targetHandle: "axi2",
      points: [
        { x: 1592.5, y: 865 },
        { x: 775, y: 865 },
        { x: 775, y: 920 },
      ],
      labelX: 1460,
      labelY: 865,
    },
    {
      source: "mainaxi",
      target: "datasc",
      label: native ? "M_AXI · 输出写回" : "M_AXI · RMW / Scan / 输出",
      kind: "axi",
      sourceHandle: "bottom",
      targetHandle: "axi0",
      points: [
        { x: 1907.5, y: 895 },
        { x: 790, y: 895 },
        { x: 790, y: 983 },
      ],
      labelX: 1800,
      labelY: 895,
    },
    ...(native
      ? ([
          {
            source: "mainaxi",
            target: "scratch-route",
            label: "Scratch 请求 / 返回",
            kind: "scratch",
            sourceHandle: "right",
            targetHandle: "left-in",
            points: [
              { x: 2048, y: 670 },
              { x: 2048, y: 1205 },
              { x: 805, y: 1205 },
              { x: 805, y: 1052.5 },
            ],
            labelX: 1490,
            labelY: 1205,
          },
          {
            source: "scratch-route",
            target: "cdc-fifos",
            label: "ui_*\n100 MHz",
            kind: "scratch",
          },
          {
            source: "cdc-fifos",
            target: "mig_ui_master",
            label: "FIFO / native\n300 MHz",
            kind: "clock",
          },
          {
            source: "mig_ui_master",
            target: "vendor-mig",
            label: "app_* native UI",
            kind: "scratch",
            sourceHandle: "bottom",
            targetHandle: "top",
            description:
              "原 RTL 内部 mig_ui_master 驱动厂商 MIG 的 app_*，二者不是同一个模块。",
          },
          {
            source: "vendor-mig",
            target: "plddr",
            label: "DDR4 物理接口",
            kind: "scratch",
            bidirectional: true,
          },
        ] as GraphLink[])
      : []),
  ];
  if (!native) {
    items.find((i) => i.id === "soc")!.height = 1135;
    items.find((i) => i.id === "pl-region")!.height = 705;
  }
  // Filtering changes emphasis while keeping physical ownership boundaries intact.
  if (focus === "all") return { items, links };
  const keep: Record<string, string[]> = {
    control: ["ps", "hpm", "ctrlsc", "ctrl_regs_axi_lite"],
    dvs: ["ddr", "psddrc", "hp0", "datasc", "dmev", "mainaxi"],
    aps: ["ddr", "psddrc", "hp0", "datasc", "dmaps", "mainaxi"],
    scratch: [
      "ddr",
      "psddrc",
      "hp0",
      "datasc",
      "mainaxi",
      "scratch-route",
      "ui_async_bridge",
      "cdc-fifos",
      "mig_ui_master",
      "vendor-mig",
      "plddr",
    ],
    axi: ["ddr", "psddrc", "hp0", "datasc", "dmev", "dmaps", "mainaxi"],
    clock: [
      "scratch-route",
      "ui_async_bridge",
      "cdc-fifos",
      "mig_ui_master",
      "vendor-mig",
      "plddr",
    ],
  };
  const ids = new Set(keep[focus] || items.map((i) => i.id));
  return {
    items: items.filter((i) => i.group || ids.has(i.id)),
    links: links.filter((l) => ids.has(l.source) && ids.has(l.target)),
  };
}
