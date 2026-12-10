import { useEffect, useRef, useState } from "react";
import { useSearchParams } from "react-router-dom";
import { Upload, Image as ImageIcon } from "lucide-react";
import { useProject, fmt, mb } from "../context";
import {
  Badge,
  Notice,
  NumberField,
  Section,
  SourceLink,
} from "../components/common";
import { encodeEvent } from "../utils/algorithms";

interface EventPreview {
  path: string;
  count: number;
  firstTimestamp: string;
  lastTimestamp: string;
  ordered: boolean;
  positive: number;
  negative: number;
  sample: [number, number, number, string][];
  sampleMethod: string;
}
interface TensorPreview {
  voxelPath: string;
  eventPath: string;
  shape: number[];
  width: number;
  height: number;
  min: number;
  max: number;
  absmax: number;
  nonzero: number;
  int8Min: number;
  int8Max: number;
  int8Nonzero: number;
  layers: number[][];
  quantLayers: number[][];
  coordinates: [number, number][][];
  sampling: string;
}
interface Preview {
  dataset: string;
  events: EventPreview | null;
  tensor: TensorPreview | null;
  aps: {
    path: string;
    sourceWidth: number;
    sourceHeight: number;
    width: number;
    height: number;
    rgb: number[];
    inputOrder: string;
    sampling: string;
  } | null;
  manifestChecks: {
    name: string;
    expectedBytes: number;
    actualBytes: number;
    sizeMatch: boolean | null;
    sha256Match: boolean | null;
  }[];
}
function EventView({ data }: { data: EventPreview }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [fraction, setFraction] = useState(100),
    [polarity, setPolarity] = useState("all"),
    [zoom, setZoom] = useState(1),
    [picked, setPicked] = useState(0);
  const start = BigInt(
      data.firstTimestamp === "None" ? "0" : data.firstTimestamp,
    ),
    end = BigInt(data.lastTimestamp === "None" ? "0" : data.lastTimestamp);
  const current = start + ((end - start) * BigInt(fraction)) / 100n;
  const events = data.sample.filter(
    (e) =>
      BigInt(e[3]) <= current &&
      (polarity === "all" || (polarity === "positive" ? e[2] > 0 : e[2] === 0)),
  );
  useEffect(() => {
    const ctx = canvas.current?.getContext("2d");
    if (!ctx) return;
    ctx.fillStyle = "#101e2b";
    ctx.fillRect(0, 0, 640, 360);
    ctx.strokeStyle = "#243546";
    for (let x = 0; x < 640; x += 80) {
      ctx.beginPath();
      ctx.moveTo(x, 0);
      ctx.lineTo(x, 360);
      ctx.stroke();
    }
    for (let y = 0; y < 360; y += 60) {
      ctx.beginPath();
      ctx.moveTo(0, y);
      ctx.lineTo(640, y);
      ctx.stroke();
    }
    ctx.strokeStyle = "#6c8396";
    ctx.strokeRect(120, 30, 400, 300);
    for (const e of events) {
      ctx.fillStyle = e[2] > 0 ? "#49d0bd" : "#efb56c";
      ctx.fillRect(e[0] / 2, e[1] / 2, 2, 2);
    }
  }, [data, fraction, polarity]);
  const chosen = events[Math.min(picked, events.length - 1)];
  return (
    <>
      <div className="toolbar">
        <label>
          显示极性{" "}
          <select
            aria-label="事件极性筛选"
            value={polarity}
            onChange={(e) => setPolarity(e.target.value)}
          >
            <option value="all">正负全部</option>
            <option value="positive">正事件</option>
            <option value="negative">负事件</option>
          </select>
        </label>
        <label>
          缩放{" "}
          <select
            value={zoom}
            onChange={(e) => setZoom(Number(e.target.value))}
          >
            {[1, 2, 4].map((z) => (
              <option key={z} value={z}>
                {z}×
              </option>
            ))}
          </select>
        </label>
        <span>
          显示 {events.length} / {data.sample.length} 条采样
        </span>
      </div>
      <div className="event-canvas-scroll">
        <canvas
            role="img"
          ref={canvas}
          width={640}
          height={360}
          style={{ width: 640 * zoom, height: 360 * zoom }}
          aria-label="DVS 事件空间分布"
          onClick={(e) => {
            const b = e.currentTarget.getBoundingClientRect(),
              x = ((e.clientX - b.left) / b.width) * 1280,
              y = ((e.clientY - b.top) / b.height) * 720;
            let best = 0,
              dist = Infinity;
            events.forEach((v, i) => {
              const d = (v[0] - x) ** 2 + (v[1] - y) ** 2;
              if (d < dist) {
                dist = d;
                best = i;
              }
            });
            setPicked(best);
          }}
        />
      </div>
      <label className="field">
        <span>时间滑块：截至 {current.toString()} µs</span>
        <input
          aria-label="事件时间滑块"
          type="range"
          min={0}
          max={100}
          value={fraction}
          onChange={(e) => setFraction(Number(e.target.value))}
        />
      </label>
      <div className="result-grid">
        <div>
          <span>原始记录数</span>
          <strong>{fmt(data.count)}</strong>
        </div>
        <div>
          <span>正 / 负事件</span>
          <strong>
            {fmt(data.positive)} / {fmt(data.negative)}
          </strong>
        </div>
        <div>
          <span>全文件时间单调性</span>
          <strong>{data.ordered ? "非递减" : "存在乱序"}</strong>
        </div>
      </div>
      <Notice>
        {data.sampleMethod}。时间戳保持 uint64 字符串，筛选使用
        BigInt。图中矩形为 ROI；可点击查询最近的采样事件。
      </Notice>
      {chosen && (
        <div className="selected-event">
          <strong>
            采样事件：x={chosen[0]}, y={chosen[1]}, p={chosen[2]}, t={chosen[3]}{" "}
            µs
          </strong>
          <code>
            {encodeEvent(chosen[0], chosen[1], chosen[2], BigInt(chosen[3]))}
          </code>
        </div>
      )}
      <details>
        <summary>原始采样记录（前 100 条）</summary>
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>x</th>
                <th>y</th>
                <th>p</th>
                <th>t / µs</th>
              </tr>
            </thead>
            <tbody>
              {events.slice(0, 100).map((v, i) => (
                <tr key={i}>
                  {v.map((c, k) => (
                    <td key={k}>{c}</td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </details>
    </>
  );
}
function TensorView({ data }: { data: TensorPreview }) {
  const canvas = useRef<HTMLCanvasElement>(null),
    [bin, setBin] = useState(0),
    [mode, setMode] = useState("q12"),
    [scale, setScale] = useState("log"),
    [cell, setCell] = useState(0);
  const values = mode === "q12" ? data.layers[bin] : data.quantLayers[bin];
  useEffect(() => {
    const ctx = canvas.current?.getContext("2d");
    if (!ctx) return;
    const pixels = ctx.createImageData(data.width, data.height);
    const max = Math.max(1, ...values.map(Math.abs));
    values.forEach((v, i) => {
      const n =
        scale === "log"
          ? Math.log1p(Math.abs(v)) / Math.log1p(max)
          : Math.abs(v) / max;
      const col = v > 0 ? [35, 187, 171] : [237, 165, 79];
      for (let c = 0; c < 3; c++)
        pixels.data[i * 4 + c] = Math.round(18 + (col[c] - 18) * n);
      pixels.data[i * 4 + 3] = 255;
    });
    ctx.putImageData(pixels, 0, 0);
  }, [data, bin, mode, scale]);
  const index = Math.min(cell, values.length - 1),
    xy = data.coordinates[bin][index];
  return (
    <>
      <div className="toolbar">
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
        <select
          aria-label="张量格式"
          value={mode}
          onChange={(e) => setMode(e.target.value)}
        >
          <option value="q12">INT32 Q12</option>
          <option value="int8">Event INT8</option>
        </select>
        <select
          aria-label="热图颜色尺度"
          value={scale}
          onChange={(e) => setScale(e.target.value)}
        >
          <option value="log">对数色阶</option>
          <option value="linear">线性色阶</option>
        </select>
      </div>
      <div className="tensor-preview">
        <canvas
            role="img"
          ref={canvas}
          width={data.width}
          height={data.height}
          aria-label="五通道张量热图"
          onClick={(e) => {
            const b = e.currentTarget.getBoundingClientRect(),
              x = Math.min(
                data.width - 1,
                Math.floor(((e.clientX - b.left) / b.width) * data.width),
              ),
              y = Math.min(
                data.height - 1,
                Math.floor(((e.clientY - b.top) / b.height) * data.height),
              );
            setCell(y * data.width + x);
          }}
        />
        <div className="heat-legend">
          <span>负值</span>
          <i />
          <span>0</span>
          <b />
          <span>正值</span>
        </div>
      </div>
      <div className="result-grid">
        <div>
          <span>全局 Absmax</span>
          <strong>{fmt(data.absmax)}</strong>
        </div>
        <div>
          <span>Q12 范围</span>
          <strong>
            {fmt(data.min)} … {fmt(data.max)}
          </strong>
        </div>
        <div>
          <span>非零元素</span>
          <strong>{fmt(data.nonzero)}</strong>
        </div>
        <div>
          <span>INT8 范围 / 非零</span>
          <strong>
            {data.int8Min} … {data.int8Max}
          </strong>
          <small>{fmt(data.int8Nonzero)} 个</small>
        </div>
      </div>
      <div className="selected-event">
        <strong>
          选中抽样元素：原始 ({xy[0]}, {xy[1]}, {bin})
        </strong>
        <span>
          Q12 = {data.layers[bin][index]}　INT8 = {data.quantLayers[bin][index]}
        </span>
        <code>Q12 HWC 偏移 = {((xy[1] * 800 + xy[0]) * 5 + bin) * 4} B</code>
      </div>
      <Notice>
        {data.sampling} 默认全张量为 600×800×5，预览为 {data.width}×
        {data.height}。点击热图查原始坐标和对应数值，未把抽样图当完整原始数据。
      </Notice>
    </>
  );
}
function APSView({ data }: { data: NonNullable<Preview["aps"]> }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const [zoom, setZoom] = useState(3);
  useEffect(() => {
    const ctx = ref.current?.getContext("2d");
    if (!ctx) return;
    const pixels = ctx.createImageData(data.width, data.height);
    for (let i = 0; i < data.rgb.length / 3; i++) {
      pixels.data.set(data.rgb.slice(i * 3, i * 3 + 3), i * 4);
      pixels.data[i * 4 + 3] = 255;
    }
    ctx.putImageData(pixels, 0, 0);
  }, [data]);
  return (
    <>
      <div className="toolbar">
        <span>
          {data.sourceWidth} × {data.sourceHeight} / {data.inputOrder} 输入，RGB
          显示
        </span>
        <select
          aria-label="APS 缩略图缩放"
          value={zoom}
          onChange={(e) => setZoom(Number(e.target.value))}
        >
          {[1, 2, 3, 4, 6].map((v) => (
            <option key={v} value={v}>
              {v}× 缩略图
            </option>
          ))}
        </select>
      </div>
      <div className="aps-scroll">
        <canvas
            role="img"
          ref={ref}
          width={data.width}
          height={data.height}
          style={{ width: data.width * zoom, height: data.height * zoom }}
          aria-label="实际 APS 图像缩略图"
        />
      </div>
      <Notice>
        {data.sampling}
        。本图来自交付二进制抽样；低分辨率颜色块也可能是测试夹具，不代表真实相机照片。
      </Notice>
      <p className="mono">{data.path}</p>
    </>
  );
}
function LocalLoader() {
  const [type, setType] = useState("event"),
    [info, setInfo] = useState(""),
    [localEvents, setEvents] = useState<EventPreview | null>(null),
    [x, setX] = useState(0),
    [y, setY] = useState(0),
    [c, setC] = useState(0),
    [buffer, setBuffer] = useState<ArrayBuffer | null>(null);
  const element = buffer
    ? ((y * 800 + x) * 5 + c) * (type === "q12" ? 4 : 1)
    : 0;
  let value: string | number = "—";
  if (buffer && element + (type === "q12" ? 4 : 1) <= buffer.byteLength) {
    const view = new DataView(buffer);
    value =
      type === "q12" ? view.getInt32(element, true) : view.getInt8(element);
  }
  return (
    <details className="local-loader">
      <summary>
        <Upload size={16} />
        手动加载本地二进制（浏览器内读取，不上传）
      </summary>
      <div className="toolbar">
        <select
          aria-label="本地数据格式"
          value={type}
          onChange={(e) => {
            setType(e.target.value);
            setBuffer(null);
            setEvents(null);
            setInfo("");
          }}
        >
          <option value="event">Event2D / 16B records</option>
          <option value="q12">600×800×5 INT32 LE</option>
          <option value="int8">600×800×5 INT8</option>
        </select>
        <input
          aria-label="选择本地二进制"
          type="file"
          accept=".bin,.raw"
          onChange={async (e) => {
            const file = e.target.files?.[0];
            if (!file) return;
            setEvents(null);
            setBuffer(null);
            if (type === "event") {
              if (file.size % 16) {
                setInfo("文件长度不是 16B 的倍数。");
                return;
              }
              const bytes = await file.slice(0, 16 * 3000).arrayBuffer(),
                v = new DataView(bytes),
                sample: [number, number, number, string][] = [];
              let pos = 0,
                neg = 0,
                ordered = true,
                last = 0n;
              for (let i = 0; i < bytes.byteLength; i += 16) {
                const t = v.getBigUint64(i + 8, true),
                  p = v.getUint8(i + 4);
                sample.push([
                  v.getUint16(i, true),
                  v.getUint16(i + 2, true),
                  p,
                  t.toString(),
                ]);
                pos += p > 0 ? 1 : 0;
                neg += p === 0 ? 1 : 0;
                if (i && t < last) ordered = false;
                last = t;
              }
              setEvents({
                path: file.name,
                count: file.size / 16,
                firstTimestamp: sample[0]?.[3] ?? "0",
                lastTimestamp: sample.at(-1)?.[3] ?? "0",
                ordered,
                positive: pos,
                negative: neg,
                sample,
                sampleMethod:
                  "手动文件：仅读取前 3000 条；正负统计及有序性仅对应已读前缀",
              });
              setInfo(
                `${file.name}：${fmt(file.size)} B，只读前缀 ${fmt(bytes.byteLength)} B`,
              );
            } else {
              const expected = type === "q12" ? 9600000 : 2400000;
              if (file.size !== expected) {
                setInfo(
                  `当前支持固定 HWC 600×800×5，要求 ${fmt(expected)} B，实际 ${fmt(file.size)} B。`,
                );
                return;
              }
              setBuffer(await file.arrayBuffer());
              setInfo(
                `${file.name}：已显式加载 ${mb(file.size)}，可按坐标精确查询。`,
              );
            }
          }}
        />
      </div>
      <p>{info}</p>
      {localEvents && <EventView data={localEvents} />}{" "}
      {buffer && (
        <>
          <div className="form-grid">
            <NumberField label="像素 x" value={x} onChange={setX} max={799} />
            <NumberField label="像素 y" value={y} onChange={setY} max={599} />
            <NumberField label="通道" value={c} onChange={setC} max={4} />
            <div className="calculated">
              <span>原始元素 / 偏移 {element} B</span>
              <strong>{value}</strong>
            </div>
          </div>
          <Notice>按实际文件中的 HWC 偏移直接读取，此处是精确元素查询。</Notice>
        </>
      )}
    </details>
  );
}
export function DataExplorer() {
  const { datasets, sources } = useProject();
  const [params, setParams] = useSearchParams();
  const selected =
    params.get("dataset") ??
    datasets.find((d) => d.name === "out_golden_real/frame_w0")?.id ??
    datasets[0]?.id;
  const dataset = datasets.find((d) => d.id === selected) ?? datasets[0];
  const [preview, setPreview] = useState<Preview | null>(null),
    [error, setError] = useState(""),
    [tab, setTab] = useState("events");
  useEffect(() => {
    const c = new AbortController();
    setPreview(null);
    setError("");
    if (!dataset) return;
    fetch("/generated/" + dataset.preview, { signal: c.signal })
      .then((r) => r.json())
      .then(setPreview)
      .catch((e) => {
        if (e.name !== "AbortError") setError("预览加载失败");
      });
    return () => c.abort();
  }, [dataset]);
  return (
    <>
      <div className="page-intro">
        <div>
          <span className="eyebrow">DATA EXPLORER</span>
          <h1>实际数据浏览器</h1>
          <p>
            从交付二进制生成的有限预览与统计；按需加载，不把大型 Golden
            打入首页。
          </p>
        </div>
        <Badge tone="gray">本地数据 · 只读</Badge>
      </div>
      <div className="toolbar">
        <label>
          数据集{" "}
          <select
            aria-label="选择数据集"
            value={dataset?.id}
            onChange={(e) => setParams({ dataset: e.target.value })}
          >
            {datasets.map((d) => (
              <option key={d.id} value={d.id}>
                {d.name}
              </option>
            ))}
          </select>
        </label>
        <span>{dataset?.files.length} 个二进制文件</span>
        {sources.some((s) => s.path === dataset?.path + "/manifest.json") && (
          <SourceLink path={dataset.path + "/manifest.json"}>
            查看 Manifest
          </SourceLink>
        )}
      </div>
      <div className="tabs">
        {[
          ["events", "DVS 事件"],
          ["aps", "APS 图像"],
          ["tensor", "Voxel / INT8"],
          ["files", "文件与校验"],
        ].map(([id, name]) => (
          <button
            key={id}
            className={tab === id ? "active" : ""}
            onClick={() => setTab(id)}
          >
            {name}
          </button>
        ))}
      </div>
      {preview?.manifestChecks.some(
        (c) => c.sizeMatch === false || c.sha256Match === false,
      ) && (
        <Notice>
          此数据集的 Manifest
          与交付资产存在不一致。预览统计来自当前实际文件；请查看“文件与校验”，不要直接把它当成已匹配当前配置的
          Golden。
        </Notice>
      )}
      <Section title={dataset?.name ?? "数据集"}>
        {error ? (
          <Notice>{error}</Notice>
        ) : !preview ? (
          <p>按需加载预览…</p>
        ) : tab === "events" ? (
          preview.events ? (
            <EventView key={dataset.id} data={preview.events} />
          ) : (
            <Notice>
              该目录未包含可解码的 Event2D
              文件；请查看文件清单或选择其他数据集。
            </Notice>
          )
        ) : tab === "aps" ? (
          preview.aps ? (
            <APSView data={preview.aps} />
          ) : (
            <Notice>
              该目录没有符合已知尺寸的 APS / LDR 图像资产；可在 out_golden 或
              gold_4k 中查看。
            </Notice>
          )
        ) : tab === "tensor" ? (
          preview.tensor ? (
            <TensorView data={preview.tensor} />
          ) : (
            <Notice>
              该目录没有成对的完整 Q12 / INT8 HWC 张量；不对未知尺寸猜测形状。
            </Notice>
          )
        ) : (
          <>
            <table>
              <thead>
                <tr>
                  <th>文件</th>
                  <th>字节</th>
                  <th>大小</th>
                </tr>
              </thead>
              <tbody>
                {dataset.files.map((f) => (
                  <tr key={f.path}>
                    <td>{f.name}</td>
                    <td>{fmt(f.size)}</td>
                    <td>{mb(f.size)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <h3>Manifest 与实际资产校验</h3>
            {preview.manifestChecks.length ? (
              <table>
                <thead>
                  <tr>
                    <th>文件</th>
                    <th>Manifest B</th>
                    <th>实际 B</th>
                    <th>字节 / SHA256</th>
                  </tr>
                </thead>
                <tbody>
                  {preview.manifestChecks.map((c) => (
                    <tr key={c.name}>
                      <td>{c.name}</td>
                      <td>{c.expectedBytes ?? "未声明"}</td>
                      <td>{c.actualBytes ?? "缺失"}</td>
                      <td>
                        <Badge
                          tone={
                            c.sizeMatch === false || c.sha256Match === false
                              ? "amber"
                              : "teal"
                          }
                        >
                          {c.sizeMatch === null
                            ? "未声明大小"
                            : c.sizeMatch
                              ? "大小一致"
                              : "大小不符"}{" "}
                          /{" "}
                          {c.sha256Match === null
                            ? "未声明哈希"
                            : c.sha256Match
                              ? "哈希一致"
                              : "哈希不符"}
                        </Badge>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            ) : (
              <Notice>
                该目录没有可核对的 Manifest；文件存在不能代替 Golden
                正确性验证。
              </Notice>
            )}
          </>
        )}
      </Section>
      <LocalLoader />
    </>
  );
}
