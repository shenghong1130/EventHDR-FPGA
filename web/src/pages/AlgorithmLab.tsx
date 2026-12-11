import { HierarchyViewer } from "../components/HierarchyViewer";
import { BlockMath, algorithmMath } from "../components/Math";
import { useEffect, useMemo, useState } from "react";
import { useSearchParams } from "react-router-dom";
import { Plus, RotateCcw } from "lucide-react";
import { algorithms, moduleInfo, RTL } from "../data/catalog";
import { useProject, fmt } from "../context";
import {
  Badge,
  Notice,
  NumberField,
  Section,
  SourceLink,
} from "../components/common";
import {
  decodeEvent,
  encodeEvent,
  offset,
  q12,
  quantize,
  resize3x3,
  roi,
  sat32,
} from "../utils/algorithms";

function EventLab() {
  const { datasets } = useProject();
  const [hex, setHex] = useState(
      "f0 00 3c 00 01 00 00 00 35 0c 00 00 00 00 00 00",
    ),
    [x, setX] = useState(240),
    [y, setY] = useState(60),
    [p, setP] = useState(1),
    [t, setT] = useState("3125");
  let decoded: ReturnType<typeof decodeEvent> | null = null,
    error = "";
  try {
    decoded = decodeEvent(hex);
  } catch (e) {
    error = (e as Error).message;
  }
  return (
    <>
      <label className="field">
        <span>16 字节十六进制（小端）</span>
        <textarea
          aria-label="Event2D 十六进制"
          rows={2}
          value={hex}
          onChange={(e) => setHex(e.target.value)}
        />
      </label>
      <button
        onClick={async () => {
          const d =
            datasets.find((v) => v.name === "out_golden_real/frame_w0") ??
            datasets[0];
          if (!d) return;
          const r = await fetch("/generated/" + d.preview).then((r) =>
            r.json(),
          );
          if (r.events?.sample[0]) {
            const [a, b, c, d] = r.events.sample[0];
            setHex(encodeEvent(a, b, c, BigInt(d)));
          }
        }}
      >
        加载交付数据中的首条采样记录
      </button>
      {error ? (
        <Notice>{error}</Notice>
      ) : (
        decoded && (
          <>
            <div className="byte-map">
              {decoded.bytes.map((b, i) => (
                <div
                  key={i}
                  className={
                    i < 2
                      ? "x"
                      : i < 4
                        ? "y"
                        : i === 4
                          ? "p"
                          : i < 8
                            ? "pad"
                            : "t"
                  }
                >
                  <small>{i.toString().padStart(2, "0")}</small>
                  <strong>
                    {b.toString(16).padStart(2, "0").toUpperCase()}
                  </strong>
                  <small>
                    {i < 2
                      ? "x"
                      : i < 4
                        ? "y"
                        : i === 4
                          ? "p"
                          : i < 8
                            ? "pad"
                            : "t"}
                  </small>
                </div>
              ))}
            </div>
            <div className="result-grid">
              {[
                ["x", decoded.x, "uint16 / offset 0"],
                ["y", decoded.y, "uint16 / offset 2"],
                ["极性", decoded.p, "uint8 / offset 4"],
                ["时间戳", decoded.t + " µs", "uint64 / offset 8（BigInt）"],
              ].map(([name, v, sub]) => (
                <div key={name}>
                  <span>{name}</span>
                  <strong>{v}</strong>
                  <small>{sub}</small>
                </div>
              ))}
            </div>
            <Notice>
              偏移 5..7 为填充字节，解析时忽略。时间戳使用 BigInt 解码，避免
              JavaScript Number 对 64 位整数损失精度。
            </Notice>
          </>
        )
      )}
      <Section title="手动编码记录">
        <div className="form-grid">
          <NumberField label="x" value={x} onChange={setX} max={65535} />
          <NumberField label="y" value={y} onChange={setY} max={65535} />
          <NumberField label="p（0/1）" value={p} onChange={setP} max={1} />
          <label className="field">
            <span>t uint64 / µs</span>
            <input value={t} onChange={(e) => setT(e.target.value)} />
          </label>
        </div>
        <button
          onClick={() => {
            try {
              const n = BigInt(t);
              if (n < 0n || n > 18446744073709551615n) throw new Error();
              setHex(encodeEvent(x, y, p, n));
            } catch {
              setHex("无效时间戳：需要 uint64 整数");
            }
          }}
        >
          编码并检查字节
        </button>
      </Section>
    </>
  );
}
function WindowLab() {
  const [end, setEnd] = useState(20000),
    [T, setT] = useState(10000),
    [raw, setRaw] = useState("9999,10000,10001,15000,19999,20000,20001");
  const start = end - T;
  const values = raw
    .split(/[,，\s]+/)
    .filter(Boolean)
    .map(Number)
    .filter(Number.isFinite);
  const lo = Math.min(start - T * 0.15, ...values),
    hi = Math.max(end + T * 0.15, ...values);
  const px = (v: number) => 40 + ((v - lo) / (hi - lo || 1)) * 820;
  return (
    <>
      <div className="form-grid">
        <NumberField
          label="WINDOW_END / µs"
          value={end}
          onChange={setEnd}
          min={T}
        />
        <label className="field">
          <span>WINDOW_US / µs</span>
          <select
            value={T}
            onChange={(e) => {
              const next = Number(e.target.value);
              setT(next);
              setEnd((current) => Math.max(current, next));
            }}
          >
            <option>5000</option>
            <option>10000</option>
          </select>
        </label>
        <div className="calculated">
          <span>IP 计算 t₀</span>
          <strong>{start} µs</strong>
        </div>
      </div>
      <label className="field">
        <span>输入时间戳（逗号分隔）</span>
        <textarea value={raw} onChange={(e) => setRaw(e.target.value)} />
      </label>
      <svg
        className="timeline-svg"
        viewBox="0 0 900 160"
        role="img"
        aria-label="左闭右开事件时间轴"
      >
        <rect
          x={px(start)}
          y={25}
          width={px(end) - px(start)}
          height={85}
          fill="var(--teal-soft)"
        />
        <line
          x1="35"
          y1="80"
          x2="865"
          y2="80"
          stroke="var(--line)"
          strokeWidth="2"
        />
        {[start, end].map((v, i) => (
          <g key={i}>
            <line
              x1={px(v)}
              y1="25"
              x2={px(v)}
              y2="115"
              stroke="var(--teal)"
              strokeDasharray={i ? "4 4" : undefined}
            />
            <text x={px(v)} y="140" textAnchor="middle" fill="currentColor">
              {v} {i ? "右端点：排除" : "左端点：包含"}
            </text>
          </g>
        ))}
        {values.map((v, i) => (
          <circle
            key={i}
            cx={px(v)}
            cy={55 + (i % 3) * 15}
            r={6}
            fill={v >= start && v < end ? "#159f99" : "#e29a48"}
          >
            <title>
              {v}µs：{v >= start && v < end ? "保留" : "过滤"}
            </title>
          </circle>
        ))}
      </svg>
      <div className="table-scroll">
        <table>
          <thead>
            <tr>
              <th>事件 t / µs</th>
              <th>dt = t − t₀</th>
              <th>t₀ ≤ t &lt; t_end</th>
            </tr>
          </thead>
          <tbody>
            {values.map((v, i) => (
              <tr key={i}>
                <td>{v}</td>
                <td>{v - start}</td>
                <td>
                  <Badge tone={v >= start && v < end ? "teal" : "amber"}>
                    {v >= start && v < end ? "保留" : "过滤"}
                  </Badge>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <Notice>
        这是终点模式的窗口教学。FLAGS[6] WIN_CENTER
        另有曝光/帧跨度配置路径，请查看顶层 window_t0/window_t1 计算。旧
        window_slicer 描述写时对齐，v2 IP 还可读取全帧并自行过滤；EVT_SEEK
        为可选宏。
      </Notice>
    </>
  );
}
function RoiLab() {
  const [x, setX] = useState(300),
    [y, setY] = useState(150);
  const r = roi(x, y);
  return (
    <>
      <div className="form-grid">
        <NumberField label="原始 x" value={x} onChange={setX} max={1279} />
        <NumberField label="原始 y" value={y} onChange={setY} max={719} />
        <div className="calculated">
          <span>裁剪结果</span>
          <strong>{r.keep ? `(${r.x}, ${r.y})` : "丢弃 / DROP_ROI"}</strong>
        </div>
      </div>
      <svg
        className="roi-svg"
        viewBox="0 0 1280 720"
        onClick={(e) => {
          const b = e.currentTarget.getBoundingClientRect();
          setX(
            Math.min(1279, Math.floor(((e.clientX - b.left) / b.width) * 1280)),
          );
          setY(
            Math.min(719, Math.floor(((e.clientY - b.top) / b.height) * 720)),
          );
        }}
        role="img"
        aria-label="点击 1280×720 坐标平面选择事件"
      >
        <rect width="1280" height="720" fill="var(--surface2)" />
        <rect
          x="240"
          y="60"
          width="800"
          height="600"
          fill="var(--teal-soft)"
          stroke="#159f99"
          strokeWidth="3"
        />
        <text x="260" y="105" fill="currentColor" fontSize="25">
          ROI (240,60) · 800×600
        </text>
        <circle
          cx={x}
          cy={y}
          r="12"
          fill={r.keep ? "#0b8b86" : "#e19945"}
          stroke="white"
          strokeWidth="4"
        />
        <text
          x={x > 1000 ? x - 230 : x + 25}
          y={Math.max(35, y - 20)}
          fill="currentColor"
          fontSize="25"
        >
          ({x}, {y})
        </text>
      </svg>
      <Notice>
        可点击平面。ROI 为 [240,1040) × [60,660)，右/下边界不包含。局部坐标为
        x−240、y−60；这一步不做几何配准。
      </Notice>
    </>
  );
}
function Q12Lab() {
  const [dt, setDt] = useState(3125),
    [T, setT] = useState(10000),
    [p, setP] = useState(1);
  const r = q12(Math.min(dt, T), T);
  return (
    <>
      <div className="form-grid">
        <NumberField
          label="dt / µs"
          value={dt}
          onChange={(n) => setDt(Math.min(T, Math.round(n)))}
          max={T}
        />
        <label className="field">
          <span>T / µs</span>
          <select
            value={T}
            onChange={(e) => {
              const n = Number(e.target.value);
              setT(n);
              setDt(Math.min(dt, n));
            }}
          >
            <option>5000</option>
            <option>10000</option>
          </select>
        </label>
        <label className="field">
          <span>事件极性</span>
          <select value={p} onChange={(e) => setP(Number(e.target.value))}>
            <option value="1">正事件 +1</option>
            <option value="-1">负事件 −1</option>
          </select>
        </label>
      </div>
      <input
        aria-label="事件相对时间"
        className="full-range"
        type="range"
        min={0}
        max={T}
        value={dt}
        onChange={(e) => setDt(Number(e.target.value))}
      />
      <div className="q12-bins">
        {[0, 1, 2, 3, 4].map((c) => {
          const w = (r.left === c ? r.wl : 0) + (r.right === c ? r.wr : 0);
          return (
            <div key={c}>
              <div className="bin-column">
                <i
                  style={{
                    height: (w / 4096) * 100 + "%",
                    background: p > 0 ? "var(--teal)" : "var(--amber)",
                  }}
                />
                <strong>{p * w}</strong>
              </div>
              <span>bin {c}</span>
              <small>{(w / 4096).toFixed(4)}</small>
            </div>
          );
        })}
      </div>
      <div className="result-grid">
        <div>
          <span>理想时间位置 u</span>
          <strong>{r.u.toFixed(6)}</strong>
        </div>
        <div>
          <span>Python 精确 Q12</span>
          <strong>{r.exact}</strong>
        </div>
        <div>
          <span>当前 RTL Q12</span>
          <strong>{r.rtl}</strong>
        </div>
        <div>
          <span>整数权重守恒</span>
          <strong>
            {r.wl} + {r.wr} = 4096
          </strong>
        </div>
      </div>
      <div className="formula">
        <BlockMath
          tex={String.raw`K_Q=${r.k},\quad B=28,\quad u_{\mathrm{RTL}}=\min\!\left(16384,\left\lfloor\frac{\Delta tK_Q+2^{27}}{2^{28}}\right\rfloor\right)`}
        />
        <BlockMath
          tex={String.raw`b_L=${r.left},\quad b_R=${r.right},\quad p w_L=${p * r.wl},\quad p w_R\mathbf1_{b_R<5}=${r.right < 5 ? p * r.wr : 0}`}
        />
      </div>
      <Notice>
        当前 RTL 已删除 use_exact 组合除法分支，源码头部部分注释仍旧。这里只对
        T=5000/10000 的合法窗口计算。dt=T
        可观察端点权重，但真实时间窗右端点会先被 evt_reader 排除。
      </Notice>
    </>
  );
}
type Event = { x: number; y: number; dt: number; p: number };
function VoxelLab() {
  const [x, setX] = useState(2),
    [y, setY] = useState(3),
    [dt, setDt] = useState(3125),
    [p, setP] = useState(1),
    [bin, setBin] = useState(1),
    [events, setEvents] = useState<Event[]>([
      { x: 2, y: 3, dt: 3125, p: 1 },
      { x: 5, y: 1, dt: 5000, p: -1 },
    ]);
  const tensor = useMemo(() => {
    const a = new Array(8 * 6 * 5).fill(0);
    events.forEach((e) => {
      const r = q12(e.dt, 10000);
      for (const [c, w] of [
        [r.left, r.wl],
        [r.right, r.wr],
      ])
        if (c < 5) {
          const i = (e.y * 8 + e.x) * 5 + c;
          a[i] = sat32(a[i] + e.p * w).value;
        }
    });
    return a;
  }, [events]);
  const max = Math.max(4096, ...tensor.map(Math.abs));
  return (
    <>
      <Notice>
        可交互的 8×6 局部教学网格，5 个时间通道；完整工程仍为
        800×600。新增事件按顺序累加，数值不是项目真实数据。
      </Notice>
      <div className="form-grid">
        <NumberField label="局部 x（0..7）" value={x} onChange={setX} max={7} />
        <NumberField label="局部 y（0..5）" value={y} onChange={setY} max={5} />
        <NumberField label="dt / µs" value={dt} onChange={setDt} max={9999} />
        <label className="field">
          <span>极性</span>
          <select value={p} onChange={(e) => setP(Number(e.target.value))}>
            <option value={1}>+1</option>
            <option value={-1}>−1</option>
          </select>
        </label>
      </div>
      <div className="toolbar">
        <button
          className="primary"
          disabled={events.length >= 500}
          onClick={() => setEvents([...events, { x, y, dt, p }])}
        >
          <Plus size={16} />
          添加事件
        </button>
        <button onClick={() => setEvents([])}>
          <RotateCcw size={16} />
          清空
        </button>
        <span>{events.length} 条教学事件</span>
      </div>
      <div className="tabs">
        {[0, 1, 2, 3, 4].map((c) => (
          <button
            key={c}
            className={bin === c ? "active" : ""}
            onClick={() => setBin(c)}
          >
            bin {c}
          </button>
        ))}
      </div>
      <div className="voxel-grid">
        {Array.from({ length: 48 }, (_, i) => {
          const v = tensor[i * 5 + bin];
          return (
            <button
              key={i}
              style={{
                background: v
                  ? `rgba(${v > 0 ? "20,158,151" : "224,145,64"},${0.18 + (Math.abs(v) / max) * 0.72})`
                  : undefined,
              }}
              onClick={() => {
                setX(i % 8);
                setY(Math.floor(i / 8));
              }}
            >
              <small>
                ({i % 8},{Math.floor(i / 8)})
              </small>
              <strong>{v}</strong>
            </button>
          );
        })}
      </div>
      <div className="result-grid">
        {[0, 1, 2, 3, 4].map((c) => (
          <div key={c}>
            <span>
              像素 ({x},{y}) / bin {c}
            </span>
            <strong>{tensor[(y * 8 + x) * 5 + c]}</strong>
            <small>完整 HWC 字节偏移：{offset(x, y, c).hwc}</small>
          </div>
        ))}
      </div>
      <p>单像素包含 5×4=20B；单事件通常只更新左右两个 bin（最多 8B）。</p>
    </>
  );
}
function RMWLab() {
  const [old, setOld] = useState(2147482000),
    [inc, setInc] = useState(3072),
    [x, setX] = useState(2),
    [y, setY] = useState(3),
    [c, setC] = useState(1),
    [engines, setEngines] = useState(4);
  const r = sat32(old + inc),
    a = offset(x, y, c).hwc;
  return (
    <>
      <div className="form-grid">
        <NumberField label="局部 x" value={x} onChange={setX} max={799} />
        <NumberField label="局部 y" value={y} onChange={setY} max={599} />
        <NumberField label="bin" value={c} onChange={setC} max={4} />
        <NumberField
          label="有效引擎数"
          value={engines}
          onChange={setEngines}
          min={1}
          max={4}
        />
        <NumberField
          label="旧 INT32"
          value={old}
          onChange={setOld}
          min={-2147483648}
          max={2147483647}
        />
        <NumberField
          label="事件贡献"
          value={inc}
          onChange={setInc}
          min={-4096}
          max={4096}
        />
      </div>
      <div className="process-strip">
        {[
          ["计算地址", `base + ${fmt(a)} B`],
          ["读取", String(old)],
          ["有符号相加", `${old} + ${inc}`],
          ["饱和写回", String(r.value)],
        ].map(([t, v]) => (
          <div key={t}>
            <small>{t}</small>
            <strong>{v}</strong>
          </div>
        ))}
      </div>
      <Notice>
        {r.saturated ? "已发生 INT32 饱和，RTL 置 sat_flag。" : "结果未饱和。"}{" "}
        目标引擎 = (y &gt;&gt; 3) % {engines} = {(y >> 3) % engines}
        。当前每引擎只允许一笔 RMW 未完成；同址事件必须等待回写。FWD_TBL_DEPTH
        参数存在，冲突转发表仍为 TODO。
      </Notice>
      <p>
        Python 模型实际先在 int64 张量中累加，最后 clip；RTL 是每次
        sat_add32。发生溢出后又有反向贡献时，不能保证两者等价。本网站分别说明这两种行为。
      </p>
    </>
  );
}
function QuantLab({ onlyAbs = false }: { onlyAbs?: boolean }) {
  const [raw, setRaw] = useState("-4096,-2048,-1024,-1,0,1,1024,2048,4096"),
    [mode, setMode] = useState("tie_even");
  const values = raw
      .split(/[,，\s]+/)
      .filter(Boolean)
      .map(Number)
      .filter((v) => Number.isInteger(v) && v >= -2147483648 && v <= 2147483647)
      .slice(0, 128),
    r = quantize(values, mode),
    alt = quantize(values, "legacy");
  return (
    <>
      <label className="field">
        <span>输入 INT32 体素值，逗号分隔（最多 128 个）</span>
        <textarea value={raw} onChange={(e) => setRaw(e.target.value)} />
      </label>
      <div className="toolbar">
        <label>
          舍入模式{" "}
          <select value={mode} onChange={(e) => setMode(e.target.value)}>
            <option value="tie_even">tie-even（FLAGS[3]=0）</option>
            <option value="legacy">legacy（FLAGS[3]=1）</option>
          </select>
        </label>
        <Badge>全局 M = {fmt(r.m)}</Badge>
      </div>
      <div className="quant-bars">
        {values.map((v, i) => (
          <div key={i}>
            <small>{v}</small>
            <div className="signed-bar">
              <i
                style={{
                  width: (Math.abs(v) / (r.m || 1)) * 47 + "%",
                  left:
                    v < 0 ? 50 - (Math.abs(v) / (r.m || 1)) * 47 + "%" : "50%",
                  background: v < 0 ? "var(--amber)" : "var(--teal)",
                }}
              />
            </div>
            <strong>{onlyAbs ? Math.abs(v) : r.q[i]}</strong>
          </div>
        ))}
      </div>
      <table>
        <thead>
          <tr>
            <th>V</th>
            <th>|V|</th>
            <th>127V/M</th>
            <th>{mode}</th>
            <th>legacy 对照</th>
          </tr>
        </thead>
        <tbody>
          {values.map((v, i) => (
            <tr key={i}>
              <td>{v}</td>
              <td>{Math.abs(v)}</td>
              <td>{r.m ? ((127 * v) / r.m).toFixed(6) : "M=0"}</td>
              <td>{r.q[i]}</td>
              <td>{alt.q[i]}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <Notice>
        M=0 输出全零。legacy = trunc(127V/M +
        0.5)，负值向零截断，有非对称偏置。当前 quant_core 用 2³⁸ 倒数乘法 +
        一次余数校正，按三拍流水计算精确结果；此处只展示数值语义，不模拟流水。
      </Notice>
    </>
  );
}
function ResizeLab() {
  const [pixels, setPixels] = useState(
    Array.from(
      { length: 27 },
      (_, i) => 40 + Math.floor(i / 3) * 15 + (i % 3) * 20,
    ),
  );
  const result = resize3x3(pixels);
  return (
    <>
      <Notice>
        九个输入像素按 B、G、R 顺序填写；只演示一个 3×3 区块。Python 的
        ldr_prepare 不含完整 resize；gen_golden_from_events.py 的 resize3x3_area
        提供独立缩放参考。
      </Notice>
      <div className="resize-layout">
        <div className="resize-grid">
          {Array.from({ length: 9 }, (_, i) => (
            <div
              key={i}
              style={{
                borderColor: `rgb(${pixels[i * 3 + 2]},${pixels[i * 3 + 1]},${pixels[i * 3]})`,
              }}
            >
              <div
                className="pixel-color"
                style={{
                  background: `rgb(${pixels[i * 3 + 2]},${pixels[i * 3 + 1]},${pixels[i * 3]})`,
                }}
              />
              {["B", "G", "R"].map((c, k) => (
                <label key={c}>
                  {c}
                  <input
                    aria-label={`像素${i}通道${c}`}
                    type="number"
                    min={0}
                    max={255}
                    value={pixels[i * 3 + k]}
                    onChange={(e) =>
                      setPixels(
                        pixels.map((v, j) =>
                          j === i * 3 + k
                            ? Math.max(
                                0,
                                Math.min(
                                  255,
                                  Math.round(Number(e.target.value)),
                                ),
                              )
                            : v,
                        ),
                      )
                    }
                  />
                </label>
              ))}
            </div>
          ))}
        </div>
        <div className="resized-pixel">
          <small>3×3 面积平均 → BGR / RGB</small>
          <div style={{ background: `rgb(${result.rgb.join(",")})` }} />
          <strong>RGB ({result.rgb.join(", ")})</strong>
          <p>BGR ({result.bgr.join(", ")})</p>
          <code>out = (Σ9 + 4) × 1821 &gt;&gt; 14</code>
        </div>
      </div>
      <p>
        坐标映射：ROI 输出 (x,y) 对应原始 4K 起点 (3×(240+x),
        3×(60+y))。每输出行读取三条完整源行并补齐，完整 720P 帧仅是逻辑概念。
      </p>
    </>
  );
}
function LayoutLab() {
  const [x, setX] = useState(2),
    [y, setY] = useState(3),
    [c, setC] = useState(1),
    [bytes, setBytes] = useState(4);
  const r = offset(x, y, c, 800, 600, bytes);
  return (
    <>
      <div className="form-grid">
        <NumberField label="x" value={x} onChange={setX} max={799} />
        <NumberField label="y" value={y} onChange={setY} max={599} />
        <NumberField label="channel" value={c} onChange={setC} max={4} />
        <label className="field">
          <span>元素字节数</span>
          <select
            value={bytes}
            onChange={(e) => setBytes(Number(e.target.value))}
          >
            <option value="4">INT32 Q12（4B）</option>
            <option value="1">INT8（1B）</option>
          </select>
        </label>
      </div>
      <div className="two-col">
        <div className="memory-layout">
          <h3>HWC · DDR 顺序</h3>
          <pre>{`((y × 800 + x) × 5 + c) × ${bytes}\n= ${fmt(r.hwc)} B`}</pre>
          <div className="chips">
            {Array.from({ length: 10 }, (_, i) => (
              <code key={i} className="chip">
                x{Math.floor(i / 5)}.c{i % 5}
              </code>
            ))}
          </div>
        </div>
        <div className="memory-layout">
          <h3>CHW · Python 返回视图</h3>
          <pre>{`((c × 600 + y) × 800 + x) × ${bytes}\n= ${fmt(r.chw)} B`}</pre>
          <div className="chips">
            {Array.from({ length: 10 }, (_, i) => (
              <code key={i} className="chip">
                c0.x{i}
              </code>
            ))}
          </div>
        </div>
      </div>
      <Notice>
        events_to_voxel_q12 返回 CHW 数组；chw_to_hwc 使用 transpose(1,2,0) 并
        contiguous 后写 Golden。地址只是相对偏移，物理基地址由当前运行配置决定。
      </Notice>
    </>
  );
}
export function AlgorithmLab() {
  const [params, setParams] = useSearchParams();
  const selected = params.get("lab") ?? "q12";
  const lab = algorithms.find((a) => a.id === selected) ?? algorithms[3];
  const { functions, modules, select } = useProject();
  useEffect(() => select(lab.rtl), [lab.rtl]);
  const m = modules.find((m) => m.id === lab.rtl);
  const py = functions.find(
    (f) =>
      f.name === lab.python && f.path.startsWith("graduation_project/model/"),
  );
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">ALGORITHM LAB</span>
          <h1>算法实验室</h1>
          <p>
            修改输入，观察整数运算、内存表示与边界行为；所有交互均为教学计算。
          </p>
        </div>
        <Badge tone="amber">可操作的数值实验 · 非 RTL 仿真</Badge>
      </div>
      <div className="lab-nav">
        {algorithms.map((a) => (
          <button
            key={a.id}
            onClick={() => setParams({ lab: a.id })}
            className={lab.id === a.id ? "active" : ""}
          >
            <strong>{a.name}</strong>
            <small>{a.summary}</small>
          </button>
        ))}
      </div>
      <HierarchyViewer module={lab.rtl} />
      <Section
        title={lab.name}
        aside={<SourceLink path={RTL + lab.rtl + ".sv"} line={m?.line ?? 1} />}
      >
        <div className="formula">
          <BlockMath tex={algorithmMath[lab.id]} />
        </div>
        <div key={lab.id}>
          {lab.id === "event2d" ? (
            <EventLab />
          ) : lab.id === "window" ? (
            <WindowLab />
          ) : lab.id === "roi" ? (
            <RoiLab />
          ) : lab.id === "q12" ? (
            <Q12Lab />
          ) : lab.id === "voxel" ? (
            <VoxelLab />
          ) : lab.id === "rmw" ? (
            <RMWLab />
          ) : lab.id === "quant" || lab.id === "absmax" ? (
            <QuantLab onlyAbs={lab.id === "absmax"} />
          ) : lab.id === "resize" ? (
            <ResizeLab />
          ) : (
            <LayoutLab />
          )}
        </div>
      </Section>
      <Section title="实验与源码的对应关系">
        <div className="two-col">
          <div>
            <h3>Python 参考</h3>
            {py ? (
              <>
                <SourceLink path={py.path} line={py.line}>
                  {py.name}({py.signature})
                </SourceLink>
                <p>{py.description.split("\n")[0]}</p>
              </>
            ) : (
              <p>当前参考入口缺失或没有等价函数。</p>
            )}
            {lab.id === "resize" && (
              <Notice>
                ldr_prepare 仅做 ROI/换色；完整 Python 缩放位于
                gen_golden_from_events.py::resize3x3_area，RTL 规则来自
                ldr_path。
              </Notice>
            )}
          </div>
          <div>
            <h3>RTL 与验证</h3>
            <SourceLink path={RTL + lab.rtl + ".sv"} line={m?.line ?? 1} />
            <p>{moduleInfo[lab.rtl]?.status}</p>
            {m?.testbenches.slice(0, 5).map((t) => (
              <SourceLink key={t} path={t} />
            ))}
            <small>列出相关 TB，不表示本次已通过。</small>
          </div>
        </div>
      </Section>
    </>
  );
}
