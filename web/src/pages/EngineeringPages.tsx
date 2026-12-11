import { BlockMath, EngineeringUnit } from "../components/Math";
import { useEffect, useMemo, useState } from "react";
import { Link } from "react-router-dom";
import {
  ChevronDown,
  ChevronRight,
  Folder,
  FileText,
  Search,
} from "lucide-react";
import { useProject, fmt, mb } from "../context";
import {
  Badge,
  Notice,
  NumberField,
  Section,
  SourceLink,
} from "../components/common";
import { Diagram } from "../components/Diagram";
import { DOC, MODEL, RTL, moduleInfo, algorithmRoute } from "../data/catalog";
import type { SourceFile } from "../types";

function BinaryCompare() {
  const [left, setLeft] = useState<File | null>(null),
    [right, setRight] = useState<File | null>(null),
    [result, setResult] = useState(""),
    [running, setRunning] = useState(false);
  return (
    <details>
      <summary>手动逐字节比较两个输出文件（浏览器本地）</summary>
      <div className="form-grid">
        <label className="field">
          <span>参考 / Golden</span>
          <input
            type="file"
            aria-label="选择 Golden 文件"
            onChange={(e) => {
              setLeft(e.target.files?.[0] ?? null);
              setResult("");
            }}
          />
        </label>
        <label className="field">
          <span>待比较输出</span>
          <input
            type="file"
            aria-label="选择待比较文件"
            onChange={(e) => {
              setRight(e.target.files?.[0] ?? null);
              setResult("");
            }}
          />
        </label>
      </div>
      <button
        className="primary"
        disabled={!left || !right || running}
        onClick={async () => {
          if (!left || !right) return;
          setRunning(true);
          try {
            if (Math.max(left.size, right.size) > 32 * 1024 * 1024) {
              setResult("比较上限为每文件 32MiB，请使用离线工具处理更大文件。");
              return;
            }
            const [a, b] = await Promise.all([
              left.arrayBuffer(),
              right.arrayBuffer(),
            ]);
            const av = new Uint8Array(a),
              bv = new Uint8Array(b);
            let mismatch = Math.abs(av.length - bv.length);
            const first = [];
            for (let i = 0; i < Math.min(av.length, bv.length); i++)
              if (av[i] !== bv[i]) {
                mismatch++;
                if (first.length < 12)
                  first.push(`0x${i.toString(16)}: ${av[i]} → ${bv[i]}`);
              }
            setResult(
              mismatch
                ? `FAIL：${fmt(mismatch)} 个不同/缺失字节。参考 ${fmt(av.length)}B；输出 ${fmt(bv.length)}B。\n${first.join("\n")}`
                : `PASS：${fmt(av.length)} 字节完全一致（仅这两个所选文件）。`,
            );
          } finally {
            setRunning(false);
          }
        }}
      >
        {running ? "比较中…" : "逐字节比较"}
      </button>
      {result && <pre>{result}</pre>}
    </details>
  );
}
export function Verification() {
  const { testbenches, modules } = useProject();
  const [query, setQuery] = useState(""),
    [selected, setSelected] = useState("tb_arith_core"),
    [layer, setLayer] = useState("all");
  const tb = testbenches.find((t) => t.id === selected) ?? testbenches[0];
  const filtered = testbenches.filter(
    (t) =>
      (t.id + " " + t.dut.join(" "))
        .toLowerCase()
        .includes(query.toLowerCase()) &&
      (layer === "all" ||
        (layer === "board"
          ? /board|mig|ui_/.test(t.id)
          : !/board|mig|ui_/.test(t.id))),
  );
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">VERIFICATION</span>
          <h1>仿真与验证</h1>
          <p>
            把算法 Golden、RTL 自检、系统集成和真实板级验证放回各自的证据层级。
          </p>
        </div>
        <Badge tone="amber">本次未运行 Vivado / RTL / 真板</Badge>
      </div>
      <Diagram
        items={[
          {
            id: "input",
            title: "输入数据",
            subtitle: "Event2D / APS / 窗口与 FLAGS",
            kind: "event",
            tag: "FIXTURE",
            x: 0,
            y: 130,
          },
          {
            id: "python",
            title: "Python Reference",
            subtitle: "模型 / Golden 生成工具",
            kind: "event",
            tag: "REFERENCE",
            x: 360,
            y: 0,
          },
          {
            id: "rtl",
            title: "RTL + Testbench",
            subtitle: "激励 / 反压 / 协议 / 自检",
            kind: "aps",
            tag: "DUT",
            x: 360,
            y: 260,
          },
          {
            id: "golden",
            title: "Golden Data",
            subtitle: "Q12 / Event INT8 / LDR UINT8",
            kind: "event",
            tag: "EXPECTED",
            x: 720,
            y: 0,
          },
          {
            id: "rtlout",
            title: "RTL Output",
            subtitle: "仿真工具实际输出文件",
            kind: "aps",
            tag: "ACTUAL",
            x: 720,
            y: 260,
          },
          {
            id: "compare",
            title: "逐字节比较",
            subtitle: "同一输入、规则、布局和版本",
            kind: "output",
            tag: "PASS / FAIL",
            x: 1080,
            y: 130,
          },
        ]}
        links={[
          { source: "input", target: "python" },
          { source: "input", target: "rtl", kind: "aps" },
          { source: "python", target: "golden" },
          { source: "rtl", target: "rtlout", kind: "aps" },
          { source: "golden", target: "compare" },
          { source: "rtlout", target: "compare", kind: "aps" },
        ]}
        height={345}
        caption="验证关系 · 不表示本次运行结果"
      />
      <Section title="验证层级与证据">
        <div className="verification-levels">
          {[
            [
              "Python 算法",
              "model/regression.py 与窗口/算术等价检查；本次网页数值实验有独立交叉测试。",
            ],
            ["RTL 算术核心", "tb_arith_core；Q12、饱和、舍入、量化边界。"],
            ["RTL 单模块", "窗口 seek、resize、mux、UI bridge 等自检 TB。"],
            [
              "IP 端到端",
              "tb_efhi_preprocess；三类输出与 Golden 对比，仍需对应入口和工具。",
            ],
            [
              "DDR / MIG / BD",
              "校准、时钟与互连接口；完整 BD 的数据注入限制需单独处理。",
            ],
            [
              "FPGA 真板",
              "需要实际 bit/XSA/PS 软件和硬件；交接记录 ACCEPTED=0 待定位。",
            ],
          ].map(([t, n]) => (
            <div key={t}>
              <h3>{t}</h3>
              <p>{n}</p>
              <Badge tone="gray">本次硬件验证未运行</Badge>
            </div>
          ))}
        </div>
      </Section>
      <Section
        title="Testbench 浏览"
        aside={<Badge tone="gray">{testbenches.length} 个实际 TB</Badge>}
      >
        <div className="toolbar">
          <input
            aria-label="搜索 Testbench"
            placeholder="搜索 TB 或 DUT…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
          <select value={layer} onChange={(e) => setLayer(e.target.value)}>
            <option value="all">全部层级</option>
            <option value="module">算术 / 模块 / IP</option>
            <option value="board">板级 / MIG / UI</option>
          </select>
        </div>
        <div className="tb-layout">
          <div className="tb-list">
            {filtered.map((t) => (
              <button
                className={tb.id === t.id ? "active" : ""}
                onClick={() => setSelected(t.id)}
                key={t.id}
              >
                <strong>{t.id}</strong>
                <small>{t.dut.join(", ") || "BD / 外部 IP 或接口测试"}</small>
              </button>
            ))}
          </div>
          <div className="tb-detail">
            <h3>{tb.id}</h3>
            <SourceLink path={tb.path} />
            <p>{tb.tool}</p>
            <Badge tone="amber">{tb.status}</Badge>
            <h4>DUT（按源码类型引用）</h4>
            <div className="chips">
              {tb.dut.map((id) => (
                <Link className="chip" key={id} to={`/rtl?module=${id}`}>
                  {id}
                </Link>
              ))}
            </div>
            <h4>文件头 / 测试目标</h4>
            <pre>{tb.header}</pre>
            <h4>实际激励与检查代码</h4>
            {tb.checks.length ? (
              tb.checks.slice(0, 25).map((c, i) => (
                <div className="check-code" key={i}>
                  <SourceLink path={tb.path} line={c.line}>
                    {c.line}
                  </SourceLink>
                  <code>{c.text}</code>
                </div>
              ))
            ) : (
              <p>未找到通用自检关键字，请人工阅读完整 TB。</p>
            )}
            <h4>交付中的运行入口</h4>
            {tb.runners.length ? (
              tb.runners.map((r) => <SourceLink path={r} key={r} />)
            ) : (
              <Notice>
                未找到直接引用此 TB 名称的 .do / Tcl
                入口。脚本中可能使用旧路径，需在复现时适配；网页不自动执行原工程脚本。
              </Notice>
            )}
            <p className="muted">
              DUT 关系为词法索引，宏分支和外部厂商 wrapper
              仍需仿真工具展开确认。
            </p>
          </div>
        </div>
      </Section>
      <Section title="历史报告与当前边界">
        <Notice>
          2026-11-02《板级仿真交接》记录：A 档可验证数据，完整 BD 可检查 MIG
          校准、寄存器和状态机，但 PS VIP 路径的数据注入不可用；当时真板
          ACCEPTED=0 尚未定位。历史记录不等于当前版本已重新验证。
        </Notice>
        <SourceLink path={DOC + "板级仿真交接_20261102.md"} />
        <SourceLink path={DOC + "整板ModelSim仿真_20261030.md"} />
        <SourceLink path={DOC + "验证与验收判据.md"} />
        <SourceLink path={MODEL + "regression.py"} />
        <BinaryCompare />
      </Section>
      <p className="footnote">
        模块与测试索引覆盖 {modules.length} 个 RTL
        module；测试存在、历史测试通过和本次测试通过为三种不同状态。
      </p>
    </>
  );
}

export function Performance() {
  const [clock, setClock] = useState(100),
    [cycles, setCycles] = useState(4190000),
    [n, setN] = useState(650000),
    [accepted, setAccepted] = useState(48562),
    [width, setWidth] = useState(256),
    [fps, setFps] = useState(15),
    [burst, setBurst] = useState(64),
    [depth, setDepth] = useState(4),
    [latency, setLatency] = useState(30);
  useEffect(() => setAccepted((value) => Math.min(value, n)), [n]);
  const elapsed = cycles / (clock * 1e3),
    budget = 1000 / fps,
    volumes = [
      ["Scratch 清零", 9600000],
      ["全帧事件读取", n * 16],
      ["RMW 读写（128B/事件假设）", accepted * 128],
      ["两遍 Scratch 扫描", 19200000],
      ["Event / LDR 输出", 3840000],
      ["APS 读取（含补齐）", 20889600],
    ] as [string, number][];
  const bytes = volumes.reduce((a, v) => a + v[1], 0);
  const peak = (clock * 1e6 * width) / 8,
    burstCycles = latency + burst,
    limited = Math.min(1, (depth * burst) / burstCycles);
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">PERFORMANCE</span>
          <h1>性能分析与预算</h1>
          <p>
            从逻辑字节、总线流量与周期建立可检查的估算；硬件性能另需实际报告。
          </p>
        </div>
        <Badge tone="amber">交互数值均为教学估算</Badge>
      </div>
      <Section title="周期 / 带宽计算器">
        <BlockMath
          tex={String.raw`t_{\mathrm{ms}}=\frac{C}{f_{\mathrm{MHz}}\cdot10^3},\quad \mathrm{FPS}=\frac{10^3}{t_{\mathrm{ms}}},\quad B_{\mathrm{peak}}=f\frac{W_{\mathrm{bits}}}{8}`}
        />
        <div className="form-grid">
          <NumberField
            label="主时钟 / MHz"
            value={clock}
            onChange={setClock}
            min={1}
            max={500}
          />
          <NumberField
            label="处理周期"
            value={cycles}
            onChange={setCycles}
            min={1}
            max={1e9}
          />
          <NumberField
            label="读取记录 N（全帧或切窗）"
            value={n}
            onChange={setN}
            max={10000000}
          />
          <NumberField
            label="ROI 内接受事件 R"
            value={accepted}
            onChange={setAccepted}
            max={n}
          />
          <NumberField
            label="数据总线 / bit"
            value={width}
            onChange={setWidth}
            min={32}
            max={1024}
            step={32}
          />
          <NumberField
            label="Burst beats"
            value={burst}
            onChange={setBurst}
            min={1}
            max={256}
          />
          <NumberField
            label="Outstanding 深度"
            value={depth}
            onChange={setDepth}
            min={1}
            max={32}
          />
          <NumberField
            label="往返延迟 / cycles"
            value={latency}
            onChange={setLatency}
            min={1}
            max={500}
          />
          <NumberField
            label="目标 FPS"
            value={fps}
            onChange={setFps}
            min={1}
            max={240}
          />
        </div>
        <div className="result-grid">
          <div>
            <span>单帧时间</span>
            <strong>
              <EngineeringUnit value={elapsed.toFixed(3)} unit="ms" />
            </strong>
            <small>{((clock * 1e6) / cycles).toFixed(2)} 理论 FPS</small>
          </div>
          <div>
            <span>预算 / 余量</span>
            <strong>
              <EngineeringUnit value={budget.toFixed(3)} unit="ms" />
            </strong>
            <small>
              {(budget - elapsed).toFixed(3)} ms{" "}
              {elapsed <= budget ? "预算内" : "超预算"}
            </small>
          </div>
          <div>
            <span>理想总线峰值</span>
            <strong>{(peak / 1e9).toFixed(3)} GB/s</strong>
            <small>MHz × bit / 8，不含协议开销</small>
          </div>
          <div>
            <span>队列简化吞吐上限</span>
            <strong>{((peak * limited) / 1e9).toFixed(3)} GB/s</strong>
            <small>min(1,D×burst/(latency+burst))</small>
          </div>
        </div>
        <div className="budget-bar">
          <i
            style={{
              width: Math.min(100, (elapsed / budget) * 100) + "%",
              background: elapsed > budget ? "var(--amber)" : "var(--teal)",
            }}
          />
        </div>
        <Notice>
          周期输入是可编辑假设，不来自本次硬件测量。队列公式假设理想并行请求，忽略
          RMW 冲突、响应顺序、位宽转换、CDC 与总线竞争；不可用来证明设计达标。
        </Notice>
      </Section>
      <Section title="每帧访存账本">
        <div className="bar-chart">
          {volumes.map(([name, n]) => (
            <div key={name}>
              <span>{name}</span>
              <div>
                <i
                  style={{
                    width:
                      (n / Math.max(...volumes.map((v) => v[1]))) * 100 + "%",
                  }}
                />
              </div>
              <strong>{(n / 1e6).toFixed(3)} MB</strong>
            </div>
          ))}
        </div>
        <div className="result-grid">
          <div>
            <span>假设流量合计</span>
            <strong>{(bytes / 1e6).toFixed(3)} MB/frame</strong>
          </div>
          <div>
            <span>@{fps} FPS 所需带宽</span>
            <strong>{((bytes * fps) / 1e9).toFixed(3)} GB/s</strong>
          </div>
          <div>
            <span>理想传输下界</span>
            <strong>{((bytes / peak) * 1000).toFixed(3)} ms</strong>
          </div>
        </div>
        <Notice>
          RMW 按两拍读、两拍写的 256-bit 假设计 128B/接受事件，实际以所选
          mux、UI 和 beat 合并行为为准。APS 以当前 RTL 三行请求补齐计算
          20,889,600B；旧预算文档中的 12.96MB 是 ROI
          有效像素量。此账本未计协议空泡、额外重读、寻址与 FIFO 等待。
        </Notice>
        <SourceLink path={RTL + "ldr_path.sv"} line={172} />
        <SourceLink path={DOC + "带宽与时序预算.md"} />
      </Section>
      <div className="two-col">
        <Section title="版本与性能记录">
          <table>
            <thead>
              <tr>
                <th>口径</th>
                <th>证据与适用范围</th>
              </tr>
            </thead>
            <tbody>
              <tr>
                <td>旧需求</td>
                <td>30 FPS / 33.3ms，PS resize。不能套用当前 v2。</td>
              </tr>
              <tr>
                <td>v2（2026-10-16）</td>
                <td>
                  15 FPS / 66.7ms，FPGA resize。41.9ms
                  是文档中组合估算，含历史阶段值。
                </td>
              </tr>
              <tr>
                <td>串行 mux 41.0ms</td>
                <td>
                  多未完成队列设计文档中的历史功能基线；未按本次源码重测。
                </td>
              </tr>
              <tr>
                <td>多引擎 / 队列</td>
                <td>
                  真实引擎仍为单未完成；不能用计划中的冲突表、200MHz
                  或并行跨帧冒充已实现收益。
                </td>
              </tr>
            </tbody>
          </table>
          <SourceLink path={DOC + "需求基线与预算_v2.md"} />
          <SourceLink path={DOC + "多未完成队列设计.md"} />
        </Section>
        <Section title="资源与时序：需要新的报告">
          <table>
            <thead>
              <tr>
                <th>指标</th>
                <th>当前交付结论</th>
              </tr>
            </thead>
            <tbody>
              {[
                "LUT / FF",
                "BRAM / URAM",
                "DSP",
                "WNS / TNS",
                "实际 DDR 带宽",
                "Latency / Throughput",
              ].map((v) => (
                <tr key={v}>
                  <td>{v}</td>
                  <td>待当前版本综合、实现或真板测量</td>
                </tr>
              ))}
            </tbody>
          </table>
          <p>
            资源评估文档含 2026-10-13 直接裁剪与 10-16 resize 两个阶段，旧
            BRAM=0 结论已在文档中声明作废。不混合这些不同版本数字。
          </p>
          <SourceLink path={DOC + "资源评估与ldr缓冲修复.md"} />
          <SourceLink path={DOC + "优化落地计划与台账_20261023.md"} />
        </Section>
      </div>
    </>
  );
}

interface Tree {
  name: string;
  path: string;
  children: Map<string, Tree>;
  file?: SourceFile;
}
function TreeItem({
  node,
  depth = 0,
  forceOpen = false,
}: {
  node: Tree;
  depth?: number;
  forceOpen?: boolean;
}) {
  const [open, setOpen] = useState(depth < 1);
  const { openSource } = useProject();
  const children = [...node.children.values()].sort(
    (a, b) =>
      Number(!!a.file) - Number(!!b.file) || a.name.localeCompare(b.name),
  );
  return (
    <div className="tree-item">
      {node.file ? (
        <button
          className="tree-file"
          style={{ paddingLeft: 14 + depth * 19 }}
          onClick={() => openSource(node.file!.path)}
        >
          <FileText size={15} />
          <span>{node.name}</span>
          <small>
            {node.file.size < 1024
              ? node.file.size + " B"
              : (node.file.size / 1024).toFixed(1) + " KiB"}
          </small>
          {!node.file.snapshot && <Badge tone="gray">资产</Badge>}
        </button>
      ) : (
        <>
          <button
            className="tree-folder"
            style={{ paddingLeft: 10 + depth * 19 }}
            onClick={() => setOpen(!open)}
          >
            {open || forceOpen ? (
              <ChevronDown size={14} />
            ) : (
              <ChevronRight size={14} />
            )}
            <Folder size={16} />
            <strong>{node.name}/</strong>
            <small>{children.length}</small>
          </button>
          {(open || forceOpen) &&
            children.map((n) => (
              <TreeItem
                key={n.path}
                node={n}
                depth={depth + 1}
                forceOpen={forceOpen}
              />
            ))}
        </>
      )}
    </div>
  );
}
const purposes: Record<string, string> = {
  model:
    "算法参考、Event2D I/O、窗口与 Golden 生成。真实入口 gen_golden_real.py 为空。",
  rtl: "可综合源码、兼容路径、接口定义及仿真 DataMover 模型。",
  sim: "Testbench、AXI RAM/协议检查器、系统仿真 wrapper。",
  scripts: "Vivado 工程、IP 封装、MIG / DataMover 增量构建与仿真导出。",
  constraints: "器件管脚、时钟组与板级 DDR 约束。",
  test_data: "输入二进制、Golden、Manifest 与统计；浏览器只按需读有限预览。",
  docs: "设计、接口、需求 v2、优化与板级交接；注意不同日期版本。",
  references: "原始需求与历史基线，包括 Word 文档、参考 Python / C++。",
  tools: "历史验证、生成、修补与文档辅助脚本；含旧路径，不自动执行。",
  sw: "空目录：可运行 PS 软件未包含在交付中。",
  ip_repo: "空目录：已打包 IP 与生成产物未包含在交付中。",
  web: "本次创建的独立前端、索引工具、测试与说明（属于现有工作区，不建立 Git 仓库）。",
};
export function ProjectMap() {
  const { sources, functions, modules, project } = useProject();
  const [query, setQuery] = useState(""),
    [type, setType] = useState("all");
  const filtered = sources.filter(
    (s) =>
      (type === "all" || s.extension === type) &&
      s.path.toLowerCase().includes(query.toLowerCase()),
  );
  const root = useMemo(() => {
    const root: Tree = { name: "EventHDR-FPGA", path: "", children: new Map() };
    for (const file of filtered) {
      let node = root;
      const parts = file.path.split("/");
      parts.forEach((name, i) => {
        if (!node.children.has(name))
          node.children.set(name, {
            name,
            path: parts.slice(0, i + 1).join("/"),
            children: new Map(),
          });
        node = node.children.get(name)!;
        if (i === parts.length - 1) node.file = file;
      });
    }
    return root;
  }, [query, type, sources]);
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">PROJECT MAP</span>
          <h1>项目目录与文档</h1>
          <p>真实文件树、学习笔记与跨语言索引。点击文本文件打开只读快照。</p>
        </div>
        <Badge tone="gray">{project.fileCount} 个原始文件</Badge>
      </div>
      <div className="toolbar">
        <label className="search-input">
          <Search size={16} />
          <input
            aria-label="项目文件搜索"
            placeholder="搜索目录或文件名…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </label>
        <select
          aria-label="文件类型筛选"
          value={type}
          onChange={(e) => setType(e.target.value)}
        >
          <option value="all">全部类型</option>
          {[...new Set(sources.map((s) => s.extension))].sort().map((e) => (
            <option value={e} key={e}>
              {e || "无扩展名"}
            </option>
          ))}
        </select>
        <span>{filtered.length} 项</span>
      </div>
      <div className="two-col project-map">
        <Section title="交付文件树">
          <div className="file-tree">
            <TreeItem node={root} forceOpen={!!query || type !== "all"} />
          </div>
        </Section>
        <div>
          <Section title="目录职责">
            {Object.entries(purposes).map(([name, description]) => (
              <div className="directory-purpose" key={name}>
                <code>{name}/</code>
                <p>{description}</p>
              </div>
            ))}
          </Section>
          <Section title="学习笔记">
            {sources
              .filter(
                (s) =>
                  /^\d{2}_.*\.md$/.test(s.name) &&
                  !s.path.startsWith("graduation_project/"),
              )
              .map((s) => (
                <SourceLink path={s.path} key={s.path}>
                  {s.name}
                </SourceLink>
              ))}
            <p>
              后续 03—08 笔记放入工程根目录，以两位数字开头；运行 refresh-data
              后自动出现在这里。不预建不存在的章节。
            </p>
          </Section>
        </div>
      </div>
      <Section title="Python 函数与调用索引">
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>函数 / 签名</th>
                <th>文件</th>
                <th>函数体内调用（词法）</th>
              </tr>
            </thead>
            <tbody>
              {functions
                .filter(
                  (f) =>
                    f.path.startsWith(MODEL) &&
                    (!query ||
                      (f.name + f.path)
                        .toLowerCase()
                        .includes(query.toLowerCase())),
                )
                .map((f) => (
                  <tr key={f.id}>
                    <td>
                      <code>
                        {f.name}({f.signature})
                      </code>
                      <small>{f.description.split("\n")[0]}</small>
                    </td>
                    <td>
                      <SourceLink path={f.path} line={f.line} />
                    </td>
                    <td>
                      <small>{f.calls.join(", ") || "—"}</small>
                    </td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
        <Notice>
          调用列表由 Python AST 提取，包含
          numpy/内置函数表达式。它不是跨模块动态调用图；实际参考链为
          preprocess_one_window → unpack_records → events_to_voxel_q12 →
          quantize_int8 → absmax。
        </Notice>
      </Section>
      <Section title="RTL / 算法 / 测试关联索引">
        <table>
          <thead>
            <tr>
              <th>RTL Module</th>
              <th>算法实验</th>
              <th>Python 名称</th>
              <th>直接关联 TB</th>
            </tr>
          </thead>
          <tbody>
            {modules.map((m) => (
              <tr key={m.id}>
                <td>
                  <Link to={`/rtl?module=${m.id}`}>{m.name}</Link>
                </td>
                <td>
                  {moduleInfo[m.id]?.algorithms.map((a) => (
                    <Link
                      className="inline-link"
                      key={a}
                      to={algorithmRoute(a)}
                    >
                      {a}
                    </Link>
                  ))}
                </td>
                <td>{moduleInfo[m.id]?.python.join(", ")}</td>
                <td>
                  {m.testbenches.length} 个 ·{" "}
                  <Link to="/verification">查看验证</Link>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </Section>
      <Section title="资产缺口与版本差异">
        {project.issues.map((i) => (
          <div key={i.title} className="issue">
            <h3>{i.title}</h3>
            <p>{i.detail}</p>
          </div>
        ))}
      </Section>
    </>
  );
}
