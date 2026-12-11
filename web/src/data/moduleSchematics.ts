import type { GraphItem, GraphLink } from "../types";
import { algorithmMath } from "../components/Math";
interface Step {
  title: string;
  note: string;
  visual?: string;
  math?: string;
}
const schemes: Record<string, Step[]> = {
  evt_reader: [
    {
      title: "Event2D Decode",
      note: "128-bit 记录 · x/y/p/t",
      visual: "events",
    },
    {
      title: "Window / ROI Filter",
      note: "半开时间窗 · 坐标裁剪",
      math: algorithmMath.window,
    },
    {
      title: "Local Coordinate",
      note: "x−240 / y−60 · 时间差 Δt",
      math: algorithmMath.roi,
    },
    {
      title: "Lane Dispatch",
      note: "按 ready 握手送往 Q12 / 引擎",
      visual: "fifo",
    },
  ],
  q12_weight: [
    {
      title: "Δt × K_Q",
      note: "K_Q = round(2⁴²/T) · B=28",
      math: String.raw`\Delta t\cdot K_Q`,
    },
    {
      title: "Round / Shift",
      note: "加 2²⁷，再右移 28 位",
      math: String.raw`u=\min(16384,(\Delta tK_Q+2^{27})\gg28)`,
    },
    {
      title: "Integer / Fraction",
      note: "bin_L[2:0] · w_R[11:0]",
      math: String.raw`b_L=u\gg12,\quad w_R=u\bmod4096`,
    },
    {
      title: "Conserved Weights",
      note: "w_L 为 13 位，可取 4096",
      math: String.raw`w_L=4096-w_R`,
    },
  ],
  accum_engine: [
    {
      title: "Address / Increment",
      note: "HWC INT32 地址 · 极性 × 权重",
      math: algorithmMath.rmw,
    },
    {
      title: "RMW Request",
      note: "锁存地址 / 增量 · 等待读返回",
      visual: "fifo",
    },
    {
      title: "sat_add32",
      note: "逐次更新有符号 32 位饱和",
      math: algorithmMath.voxel,
    },
    {
      title: "Write / Commit",
      note: "等待写完成后继续 · 单引擎 RMW 单未完成",
      visual: "memory",
    },
  ],
  absmax_quant: [
    {
      title: "Scratch Read · Pass 1",
      note: "遍历完整 HWC INT32 Scratch",
      visual: "memory",
    },
    {
      title: "Absolute Value",
      note: "绝对值比较 · 保留全局最大值",
      math: String.raw`|V_i|`,
    },
    {
      title: "Maximum / M Register",
      note: "扫描完成后锁存全局 M",
      math: algorithmMath.absmax,
    },
    {
      title: "Scratch Read · Pass 2",
      note: "重新读取原始 INT32 样本",
      visual: "memory",
    },
    {
      title: "quant_core × 8",
      note: "倒数乘法 / 余数校正 / 舍入 / 饱和",
      math: algorithmMath.quant,
    },
    {
      title: "Packing / AXI Write",
      note: "INT8 打包 · 输出写回 PS DDR",
      visual: "dma",
    },
  ],
  quant_core: [
    {
      title: "S1 Magnitude Product",
      note: "|V| × k127 · 符号流水",
      math: String.raw`|V|\,k_{127}`,
    },
    {
      title: "S2 Quotient Estimate",
      note: "×127 · 取乘积高位",
      math: String.raw`\widehat q`,
    },
    {
      title: "S3 Remainder",
      note: "由 M 和估计商求余数",
      math: String.raw`r=127|V|-\widehat q M`,
    },
    {
      title: "Correction / Round / Clip",
      note: "校正商 · tie-even 默认 · 恢复符号",
      math: algorithmMath.quant,
    },
  ],
  ldr_path: [
    {
      title: "Three Source Rows",
      note: "三行完整源数据 · ROI 对应源行",
      visual: "memory",
    },
    {
      title: "3×3 Pixel Taps",
      note: "九抽头像素求和",
      visual: "image",
      math: String.raw`S=\sum_{j=0}^{8}p_j`,
    },
    {
      title: "Average / ROI",
      note: "1821 乘移 · 720P 坐标系裁剪",
      math: algorithmMath.resize,
    },
    {
      title: "BGR → RGB / Pack",
      note: "首尾通道交换 · 32 B 打包",
      visual: "tensor",
    },
    { title: "AXI Write / Wait", note: "逐行写回 · 等待完成", visual: "dma" },
  ],
  axi_master_mux_multi: [
    {
      title: "Request Arbitration",
      note: "固定接口握手 · 选择请求源",
      visual: "bus",
    },
    {
      title: "Read Outstanding Queue",
      note: "记录归属与长度 · 有界在途",
      visual: "fifo",
    },
    {
      title: "Write Owner Queue",
      note: "写地址 / 数据 / 响应的依赖关系",
      visual: "fifo",
    },
    {
      title: "Response Routing",
      note: "按队列归属路由 R/B · 反压",
      visual: "bus",
    },
  ],
  scratch_channel: [
    {
      title: "SCAN / CLEAR Command",
      note: "cmd_start · 一次一笔，当前不含 SC RMW",
      visual: "bus",
    },
    {
      title: "Segment / Context",
      note: "base_q / left_q / off_q / seg_q · 独立读上下文",
      visual: "rtl",
    },
    {
      title: "SCAN Read / CLEAR Zero",
      note: "SCAN 读流直通；CLEAR 全零拍与字节选通",
      visual: "memory",
    },
    {
      title: "Commit / Done",
      note: "锁存 commit_seen · beats_issued / done",
      visual: "fifo",
    },
  ],
  ui_async_bridge: [
    { title: "PL Clock Domain", note: "100 MHz · 命令 / 写数据", visual: "ip" },
    {
      title: "Async Command / Write FIFO",
      note: "Gray 指针跨域 · 两条前向 FIFO",
      visual: "fifo",
    },
    {
      title: "MIG UI Clock Domain",
      note: "300 MHz · 读数据 / commit",
      visual: "ip",
    },
    {
      title: "Async Read / Commit FIFO",
      note: "两条返回 FIFO · 300 → 100 MHz",
      visual: "fifo",
    },
  ],
  mig_ui_master: [
    {
      title: "Calibration Gate",
      note: "init_calib_complete / ddr_ready",
      visual: "rtl",
    },
    {
      title: "Native Command",
      note: "字节地址转 app_addr · 读写命令",
      visual: "bus",
    },
    {
      title: "Write Data / Read Return",
      note: "app_wdf_* / app_rd_data_* 握手",
      visual: "fifo",
    },
    {
      title: "Commit / Completion",
      note: "完成回传至请求侧",
      visual: "memory",
    },
  ],
};
export function moduleSchematic(
  id: string,
): { items: GraphItem[]; links: GraphLink[] } | null {
  const steps = schemes[id];
  if (!steps) return null;
  const items: GraphItem[] = steps.map((s, i) => ({
    id: `${id}-principle-${i}`,
    module: id,
    title: s.title,
    subtitle: s.note,
    visual: s.visual || "arithmetic",
    math:
      s.math === algorithmMath.quant
        ? String.raw`q_i=\operatorname{round}_{\mathrm{even}}(127V_i/M)`
        : s.math,
    formula: s.math,
    tag: "教学原理 · 非独立 RTL 实例",
    kind:
      id === "ldr_path" ? "aps" : id === "ui_async_bridge" ? "clock" : "event",
    x: i * 350,
    y: 70,
    width: 265,
    height: 245,
    description: s.note,
  }));
  const links: GraphLink[] = items.slice(1).map((n, i) => ({
    source: items[i].id,
    target: n.id,
    label:
      id === "absmax_quant" && i === 2
        ? "Pass 1 完成后启动 Pass 2"
        : "握手 / 计算依赖",
    kind: id === "ldr_path" ? "aps" : "event",
  }));
  if (id === "ui_async_bridge") {
    const first = items[0],
      forward = items[1],
      ui = items[2],
      back = items[3];
    Object.assign(first, {
      parentId: "clock100",
      x: 30,
      y: 130,
      width: 250,
      height: 220,
    });
    Object.assign(forward, { x: 420, y: 130, width: 280, height: 220 });
    Object.assign(ui, {
      parentId: "clock300",
      x: 30,
      y: 130,
      width: 250,
      height: 220,
    });
    Object.assign(back, { x: 420, y: 470, width: 280, height: 220 });
    items.unshift(
      {
        id: "clock100",
        title: "100 MHz · PL",
        tag: "CLOCK DOMAIN · 逻辑边界",
        group: true,
        visual: "container",
        kind: "clock",
        x: 0,
        y: 0,
        width: 320,
        height: 730,
      },
      {
        id: "clock300",
        title: "300 MHz · MIG UI",
        tag: "CLOCK DOMAIN · 逻辑边界",
        group: true,
        visual: "container",
        kind: "clock",
        x: 1060,
        y: 0,
        width: 320,
        height: 730,
      },
    );
    links[0].label = "cmd / wdata · 100 → 300";
    links[1].label = "跨域后的命令 / 写数据";
    Object.assign(links[2], {
      label: "rdata / commit · 300 → 100",
      kind: "clock",
      sourceHandle: "bottom",
      targetHandle: "right",
      points: [
        { x: 1215, y: 420 },
        { x: 800, y: 420 },
        { x: 800, y: 580 },
      ],
      labelX: 1020,
      labelY: 420,
    });
    links.push({
      source: back.id,
      target: first.id,
      label: "读数据 / commit 返回",
      kind: "clock",
      sourceHandle: "left",
      targetHandle: "bottom-in",
      points: [{ x: 155, y: 580 }],
      labelX: 275,
      labelY: 580,
    });
  }
  if (id === "accum_engine")
    links.push({
      source: items[3].id,
      target: items[0].id,
      label: "写完成后处理下一增量",
      kind: "scratch",
      sourceHandle: "bottom",
      targetHandle: "bottom-in",
      points: [
        { x: 1182.5, y: 380 },
        { x: 132.5, y: 380 },
      ],
      labelX: 660,
      labelY: 380,
    });
  return { items, links };
}
