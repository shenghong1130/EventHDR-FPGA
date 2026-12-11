import { HierarchyViewer } from "../components/HierarchyViewer";
import { useEffect, useState } from "react";
import { useProject, fmt } from "../context";
import {
  Badge,
  Notice,
  NumberField,
  Section,
  SourceLink,
} from "../components/common";
import { Diagram } from "../components/Diagram";
import { RTL, DOC } from "../data/catalog";
import type { GraphItem, GraphLink } from "../types";
import { systemGraph } from "../data/engineeringGraphs";
import { BlockMath, EngineeringUnit } from "../components/Math";
import { splitBurst, transactionSchedule } from "../utils/algorithms";

export function SystemArchitecture() {
  const [native, setNative] = useState(true),
    [focus, setFocus] = useState("all"),
    [query, setQuery] = useState("");
  const { registers } = useProject();
  const { items: route, links: systemLinks } = systemGraph(native, focus);
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">SYSTEM ARCHITECTURE</span>
          <h1>PS / PL 系统架构</h1>
          <p>
            依据 RTL 与 Tcl 重建的分通路逻辑图；没有把历史注释当成当前 BD 网表。
          </p>
        </div>
      </div>
      <div className="toolbar">
        <div className="tabs">
          <button
            className={!native ? "active" : ""}
            onClick={() => setNative(false)}
          >
            单 DDR · SCRATCH_NATIVE=0
          </button>
          <button
            className={native ? "active" : ""}
            onClick={() => setNative(true)}
          >
            双 DDR · SCRATCH_NATIVE=1
          </button>
        </div>
        <select
          aria-label="系统通路筛选"
          value={focus}
          onChange={(e) => setFocus(e.target.value)}
        >
          {[
            ["all", "全部通路"],
            ["control", "控制 / IRQ"],
            ["dvs", "DVS 数据流"],
            ["aps", "APS 数据流"],
            ["scratch", "Scratch 访存"],
            ["axi", "AXI / DataMover"],
            ["clock", "时钟与 CDC"],
          ].map(([v, n]) => (
            <option key={v} value={v}>
              {n}
            </option>
          ))}
        </select>
      </div>
      <HierarchyViewer page="system" native={native} emphasis={focus==="all"?undefined:route.map(n=>n.id)} />
      <Notice>
        {native
          ? "双 DDR 选项对应已交付 RTL 的条件路由和增量 MIG 脚本，不代表当前缺失的 XSA/BD 已按此构建。输入/输出仍在 PS DDR，只有 Scratch 改走 PL DDR。"
          : "单 DDR 是 top 参数默认值；输入、输出、Scratch 均使用 PS DDR。SC/SCAN 走 u_axi_mux，不需要 MIG 数据通路。"}{" "}
        原始 create_project.tcl
        未集成所有后续增量修改，不能仅运行它就认定生成最新双 DDR + DataMover
        系统。
      </Notice>
      <div className="two-col">
        <Section title="总线与构建证据">
          <SourceLink
            path="graduation_project/scripts/create_project.tcl"
            line={120}
          />
          <SourceLink
            path="graduation_project/scripts/add_dm_axim.tcl"
            line={73}
          />
          <SourceLink
            path="graduation_project/scripts/add_mig_pl_ddr.tcl"
            line={88}
          />
          <SourceLink
            path="graduation_project/scripts/create_mig_ip.tcl"
            line={65}
          />
          <p>
            三个读写主口经数据 SmartConnect 共享
            HP0_FPD。没有证据证明当前设计另含一个通用 AXI DMA 核；DataMover
            仅配置 MM2S。
          </p>
        </Section>
        <Section title="时钟、复位与地址">
          <p>
            PL0 100MHz（增量 Tcl 对齐为 99,999,001 Hz）；UI 300MHz。native UI 的
            app_en 不能直接跨域采样。
          </p>
          <p>
            控制基地址需以实际 BD/XSA 为准。create_project 使用
            assign_bd_address，0xA0000000 仅在顶部示意中，不当作本次已核实分配。
          </p>
          <SourceLink path={RTL + "ui_async_bridge.sv"} line={1} />
          <SourceLink path={RTL + "efhi_preprocess_top.sv"} line={1622} />
        </Section>
      </div>
      <Section title="PS / PL 一次任务">
        <div className="task-sequence">
          {[
            ["PS", "准备 Event2D / APS，维护缓存，确保地址与长度合法"],
            [
              "PS",
              "配置输出、Scratch A/B、WINDOW_END、WINDOW_US、FLAGS 和 CLEAR_CTRL",
            ],
            ["PS", "等待 DDR_READY（native），写 CTRL.START"],
            ["PL", "CLEAR → EVT → SCANQUANT → LDR；阶段顺序受状态机控制"],
            ["PL", "DRAIN：排空在途读写；正常完成时切换 Scratch 面"],
            [
              "PS",
              "检查 STATUS / ERROR_CODE，清 W1C IRQ，读取两路输出交给下游",
            ],
          ].map(([actor, text], i) => (
            <div key={i}>
              <Badge tone={actor === "PS" ? "purple" : "teal"}>{actor}</Badge>
              <span>{text}</span>
            </div>
          ))}
        </div>
        <SourceLink path={DOC + "PS软件接口说明_20261026.md"} />
      </Section>
      <Section
        title="寄存器浏览器"
        aside={
          <input
            aria-label="搜索寄存器"
            placeholder="名称 / 偏移 / 位域…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        }
      >
        <Notice>
          偏移来自 defs.svh；读写属性结合 ctrl_regs
          写解码。宏注释可能包含尚未接线的位（例如
          CLEAR_CTRL[1:2]），以实际解码为准；部分未写宏注释的位域可点击源码查看。
        </Notice>
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>偏移</th>
                <th>寄存器</th>
                <th>访问</th>
                <th>位域 / 说明</th>
                <th>证据</th>
              </tr>
            </thead>
            <tbody>
              {registers
                .filter((r) =>
                  (r.name + r.offset + r.description)
                    .toLowerCase()
                    .includes(query.toLowerCase()),
                )
                .map((r) => (
                  <tr key={r.name}>
                    <td>
                      <code>{r.offset}</code>
                    </td>
                    <td>
                      <code>{r.name}</code>
                    </td>
                    <td>{r.access}</td>
                    <td>{r.description}</td>
                    <td>
                      <SourceLink path={r.path} line={r.line}>
                        定义
                      </SourceLink>
                      {r.decodeLine && (
                        <SourceLink path={r.decodePath} line={r.decodeLine}>
                          解码
                        </SourceLink>
                      )}
                    </td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
      </Section>
    </>
  );
}

export function MemoryArchitecture() {
  const [validStart, setValid] = useState(1),
    [readyStart, setReady] = useState(5),
    [count, setCount] = useState(12),
    [latency, setLatency] = useState(12),
    [depth, setDepth] = useState(4),
    [cycle, setCycle] = useState(0),
    [playing, setPlaying] = useState(false),
    [address, setAddress] = useState(0x1fc0),
    [beats, setBeats] = useState(12),
    [beatBytes, setBeatBytes] = useState(32),
    [buffer, setBuffer] = useState(0);
  const schedule = transactionSchedule(count, latency, depth),
    serial = transactionSchedule(count, latency, 1),
    handshake = Math.max(validStart, readyStart);
  const parts = splitBurst(
    Math.floor(address / beatBytes) * beatBytes,
    beats,
    beatBytes,
  );
  const totalCycles = schedule.cycles;
  useEffect(() => {
    if (!playing) return;
    const t = setInterval(
      () =>
        setCycle((c) => {
          if (c >= totalCycles) {
            setPlaying(false);
            return c;
          }
          return c + 1;
        }),
      180,
    );
    return () => clearInterval(t);
  }, [playing, totalCycles]);
  const wave = (name: string, high: (i: number) => boolean, y: number) => (
    <g key={name}>
      <text x="10" y={y + 16} fill="currentColor">
        {name}
      </text>
      <path
        d={Array.from(
          { length: 14 },
          (_, i) =>
            `${i ? "L" : "M"} ${130 + i * 46} ${y + (high(i) ? 0 : 22)} L ${130 + (i + 1) * 46} ${y + (high(i) ? 0 : 22)}`,
        ).join(" ")}
        fill="none"
        stroke={name === "READY" ? "#d99848" : "#159f99"}
        strokeWidth="2"
      />
    </g>
  );
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">AXI / DMA / DDR</span>
          <h1>访存与通信实验</h1>
          <p>把握手、突发、在途请求与跨域拆开观察，再对应真实实现。</p>
        </div>
        <Badge tone="amber">教学时序 · 不代表项目实测</Badge>
      </div>
      <HierarchyViewer page="memory" />
      <Section title="AXI 五通道与 VALID / READY">
        <div className="channel-grid">
          {[
            ["AW", "写地址"],
            ["W", "写数据"],
            ["B", "写响应"],
            ["AR", "读地址"],
            ["R", "读数据"],
          ].map(([c, n]) => (
            <div key={c}>
              <strong>{c}</strong>
              <span>{n}</span>
            </div>
          ))}
        </div>
        <div className="form-grid">
          <NumberField
            label="VALID 开始周期"
            value={validStart}
            onChange={setValid}
            max={10}
          />
          <NumberField
            label="READY 开始周期"
            value={readyStart}
            onChange={setReady}
            max={12}
          />
          <div className="calculated">
            <span>首个握手周期</span>
            <strong>{handshake}</strong>
          </div>
        </div>
        <svg
          className="wave-svg"
          viewBox="0 0 830 180"
          role="img"
          aria-label="VALID READY 反压波形"
        >
          {Array.from({ length: 14 }, (_, i) => (
            <g key={i}>
              <line
                x1={130 + i * 46}
                y1="20"
                x2={130 + i * 46}
                y2="155"
                stroke="var(--line)"
                strokeDasharray="3 5"
              />
              <text x={130 + i * 46} y="174" fill="currentColor">
                {i}
              </text>
            </g>
          ))}
          <rect
            x={130 + handshake * 46}
            y="20"
            width="46"
            height="135"
            fill="var(--teal-soft)"
          />
          {wave("VALID", (i) => i >= validStart && i <= handshake, 35)}
          {wave("READY", (i) => i >= readyStart, 85)}
          {wave("TRANSFER", (i) => i === handshake, 130)}
        </svg>
        <Notice>
          仅当 VALID &amp;&amp; READY 同拍为 1 才完成传输。READY=0 时发送者保持
          VALID 与 payload，不因超时自行撤回。AW/W/B 之间有事务依赖，但 AW 与 W
          通道独立握手。
        </Notice>
        <SourceLink path={RTL + "axi_master_mux_multi.sv"} />
      </Section>
      <Section title="Burst 与 4KB 边界">
        <BlockMath
          tex={String.raw`\mathrm{AWLEN}=\mathrm{ARLEN}=n_{\mathrm{beats}}-1,\quad \left\lfloor\frac{A}{4096}\right\rfloor=\left\lfloor\frac{A+n_{\mathrm{beats}}s-1}{4096}\right\rfloor`}
        />
        <div className="form-grid">
          <NumberField
            label="起始字节地址（十进制）"
            value={address}
            onChange={setAddress}
            max={0xffffffff}
          />
          <NumberField
            label="总 beat 数"
            value={beats}
            onChange={setBeats}
            min={1}
            max={512}
          />
          <label className="field">
            <span>总线字节 / beat</span>
            <select
              value={beatBytes}
              onChange={(e) => setBeatBytes(Number(e.target.value))}
            >
              {[4, 8, 16, 32, 64].map((v) => (
                <option value={v} key={v}>
                  {v}B / {v * 8}-bit
                </option>
              ))}
            </select>
          </label>
        </div>
        <p>
          按 beat 对齐后起址：0x
          {(Math.floor(address / beatBytes) * beatBytes)
            .toString(16)
            .toUpperCase()}
          ；ARLEN / AWLEN = burst beats − 1。
        </p>
        <div className="burst-parts">
          {parts.map((p, i) => (
            <div key={i}>
              <Badge tone="gray">BURST {i + 1}</Badge>
              <strong>0x{p.address.toString(16).toUpperCase()}</strong>
              <p>
                {p.beats} beats × {beatBytes} B = {fmt(p.bytes)} B
              </p>
              <small>
                末字节 0x{(p.address + p.bytes - 1).toString(16).toUpperCase()}
              </small>
            </div>
          ))}
        </div>
        <Notice>
          拆分结果保证每个 INCR burst 不跨 4KB，并遵循 256 beats
          上限；特定主机可能使用更小上限（DataMover 外壳默认
          64）。这是通用边界教学，真实命令切分以对应 RTL 为准。
        </Notice>
      </Section>
      <Section title="串行与 Outstanding 队列">
        <div className="form-grid">
          <NumberField
            label="请求数量"
            value={count}
            onChange={(n) => {
              setCount(n);
              setCycle(0);
            }}
            min={1}
            max={32}
          />
          <NumberField
            label="每笔固定延迟 / cycles"
            value={latency}
            onChange={(n) => {
              setLatency(n);
              setCycle(0);
            }}
            min={2}
            max={50}
          />
          <NumberField
            label="Outstanding 深度"
            value={depth}
            onChange={(n) => {
              setDepth(n);
              setCycle(0);
            }}
            min={1}
            max={16}
          />
        </div>
        <div className="toolbar">
          <button
            className="primary"
            onClick={() => {
              if (cycle === totalCycles) setCycle(0);
              setPlaying(!playing);
            }}
          >
            {playing ? "暂停" : "播放请求"}
          </button>
          <button
            onClick={() => {
              setPlaying(false);
              setCycle(Math.min(totalCycles, cycle + 1));
            }}
          >
            单步
          </button>
          <button
            onClick={() => {
              setCycle(0);
              setPlaying(false);
            }}
          >
            重置
          </button>
          <span>
            cycle {cycle} / {totalCycles}
          </span>
        </div>
        <input
          className="full-range"
          aria-label="在途请求周期"
          type="range"
          min={0}
          max={totalCycles}
          value={Math.min(cycle, totalCycles)}
          onChange={(e) => {
            setPlaying(false);
            setCycle(Number(e.target.value));
          }}
        />
        <div className="request-queue">
          {schedule.issue.map((issued, i) => (
            <div
              key={i}
              className={
                cycle < issued
                  ? "queued"
                  : cycle < schedule.completion[i]
                    ? "inflight"
                    : "completed"
              }
            >
              <strong>REQ {i}</strong>
              <small>
                {cycle < issued
                  ? "等待发起"
                  : cycle < schedule.completion[i]
                    ? "在途 / 等响应"
                    : "响应完成"}
              </small>
              <small>
                {issued} → {schedule.completion[i]}
              </small>
            </div>
          ))}
        </div>
        <div className="result-grid">
          <div>
            <span>串行 cycles</span>
            <strong>{serial.cycles}</strong>
          </div>
          <div>
            <span>多未完成 cycles</span>
            <strong>{schedule.cycles}</strong>
          </div>
          <div>
            <span>模型加速比</span>
            <strong>{(serial.cycles / schedule.cycles).toFixed(2)}×</strong>
          </div>
          <div>
            <span>当前在途</span>
            <strong>
              {
                schedule.issue.filter(
                  (v, i) => v <= cycle && schedule.completion[i] > cycle,
                ).length
              }
            </strong>
          </div>
        </div>
        <Notice>
          模型假定每周期最多发一个请求、固定响应延迟、无响应带宽/冲突限制。仅演示延迟隐藏，不是
          axi_master_mux_multi 的逐周期仿真。当前 accum_engine 单引擎 RMW
          仍为单未完成；存在队列不意味着所有访存都可任意并发。
        </Notice>
        <SourceLink path={RTL + "axi_master_mux.sv"} />
        <SourceLink path={RTL + "axi_master_mux_multi.sv"} />
        <SourceLink path={DOC + "多未完成队列设计.md"} />
      </Section>
      <Section title="DataMover MM2S 与 native DDR / CDC">
        <div className="process-strip">
          {[
            "PS DDR",
            "AXI-MM Read",
            "DataMover",
            "AXI Stream",
            "evt_reader / ldr_path",
          ].map((v) => (
            <div key={v}>
              <strong>{v}</strong>
            </div>
          ))}
        </div>
        <p>
          EV 与 APS 各自实例化一个命令序列器和 MM2S 外壳。命令通道 72-bit，BTT
          外壳默认 16-bit；长请求分段。M_AXI_EV / M_AXI_APS 独立接
          SmartConnect，共享 HP0。随机 RMW 与输出写回走另一条主口。
        </p>
        <div className="two-col">
          <div>
            <SourceLink path={RTL + "dm_cmd.sv"} line={65} />
            <SourceLink path={RTL + "axi_datamover_mm2s.sv"} line={20} />
            <SourceLink path={RTL + "efhi_preprocess_top.sv"} line={851} />
          </div>
          <div>
            <SourceLink path={RTL + "ui_async_bridge.sv"} line={166} />
            <SourceLink path={RTL + "mig_ui_master.sv"} />
            <p>
              命令/写数据 FIFO 100→300MHz，读数据/commit FIFO 300→100MHz。MIG
              未校准时不得发送有效 app 请求。UI 的物理地址单位与 AXI
              字节地址映射以 mig_ui_master 代码为准。
            </p>
          </div>
        </div>
      </Section>
      <Section title="Ping-Pong：当前面与下一面">
        <div className="buffer-toggle">
          {["A", "B"].map((v, i) => (
            <div key={v} className={buffer === i ? "active" : ""}>
              <Badge tone={buffer === i ? "teal" : "gray"}>
                {buffer === i ? "本窗 Scratch" : "下一窗 Scratch"}
              </Badge>
              <strong>Buffer {v}</strong>
              <span>9,600,000 B</span>
            </div>
          ))}
        </div>
        <button onClick={() => setBuffer(1 - buffer)}>
          模拟正常 DRAIN 排空完成，切换面
        </button>
        <Notice>
          真实 top 以 scratch_cur = pingpong ? B : A 选择本窗；正常 T_DRAIN 且
          drain_ok 时翻转，ABORT 排空后回 IDLE。它不会仅因为拥有 A/B
          就同时跑两帧；输出地址也是独立配置，不能假设自动双缓冲。
        </Notice>
        <SourceLink path={RTL + "efhi_preprocess_top.sv"} line={386} />
        <SourceLink path={RTL + "efhi_preprocess_top.sv"} line={449} />
      </Section>
    </>
  );
}
