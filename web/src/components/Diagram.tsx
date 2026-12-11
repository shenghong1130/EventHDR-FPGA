import { memo, useEffect, useLayoutEffect, useMemo, useRef, useState, useId } from "react";
import {
  ReactFlow,
  ReactFlowProvider,
  Handle,
  Position,
  Background,
  Controls,
  MiniMap,
  useReactFlow,
  BaseEdge,
  EdgeLabelRenderer,
  useStore,
  useUpdateNodeInternals,
} from "@xyflow/react";
import type { NodeProps, EdgeProps } from "@xyflow/react";
import type {CSSProperties} from "react";
import { Maximize2, Scan, Map, ChevronRight, Focus } from "lucide-react";
import "@xyflow/react/dist/style.css";
import { useProject } from "../context";
import type { GraphItem, GraphLink } from "../types";
import { MathText } from "./Math";
import { useGraphPreview } from "./GraphPreview";
import {EdgeMarkers} from "./EdgeMarkers";
import {bindGraphPorts} from "../utils/graphPorts";
import {routeGraph} from "../utils/graphRouting";
import type {GraphGeometry,MeasuredNode} from "../utils/graphRouting";
import {measuredGraphSnapshot,hasCurrentGeometry} from "../utils/measuredGraph";
import {edgeColors as colors,edgeStyle,edgeDash,markerId} from "../utils/edgeStyle";

export function nodeVisual(
  i: Pick<GraphItem, "id" | "title" | "module" | "kind" | "visual" | "group">,
): string {
  if (i.visual) return i.visual;
  if (i.group) return "container";
  const name = (i.module || i.id) + " " + i.title;
  if (/npu|network/i.test(name)) return "npu";
  if (/tensor|^event |^ldr /i.test(name)) return "tensor";
  if (/datamover|dmreads|dmev|dmaps/i.test(name)) return "dma";
  if (/ddr|scratch.*[AB]|buffer|memory/i.test(name)) return "memory";
  if (/fifo|bridge|cdc/i.test(name)) return "fifo";
  if (/mux|smartconnect|interconnect|hpm|hp0/i.test(name)) return "bus";
  if (/aps$|aps image|bgr888/i.test(name)) return "image";
  if (/^dvs|event2d/i.test(name)) return "events";
  if (
    /q12|quant_core|absmax|arithmetic|round|satur|resize|average|sum/i.test(
      name,
    )
  )
    return "arithmetic";
  return i.module ? "rtl" : "ip";
}
function NodeDrawing({
  type,
  kind,
  id,
}: {
  type: string;
  kind: string;
  id: string;
}) {
  if (type === "events")
    return (
      <svg
        viewBox="0 0 210 64"
        className="node-drawing event-drawing"
        aria-label="时空事件散点示意"
      >
        <path d="M8 4V57H202 M8 57L55 9 M8 57L160 57" />
        <text x="194" y="52">
          x
        </text>
        <text x="40" y="13">
          t
        </text>
        {Array.from({ length: 37 }, (_, i) => (
          <circle
            key={i}
            cx={22 + ((i * 41) % 173)}
            cy={9 + ((i * 23) % 43)}
            r={i % 4 === 0 ? 2.6 : 1.6}
            fill={i % 3 ? "#20b8aa" : "#eea052"}
          />
        ))}
      </svg>
    );
  if (type === "image" && /ldr_path-principle-1/.test(id))
    return (
      <svg
        viewBox="0 0 210 64"
        className="node-drawing"
        aria-label="3×3 像素抽头"
      >
        {Array.from({ length: 9 }, (_, i) => (
          <g key={i}>
            <rect
              x={35 + (i % 3) * 21}
              y={1 + Math.floor(i / 3) * 21}
              width="19"
              height="19"
              fill="var(--amber-soft)"
              stroke="currentColor"
            />
            <text
              x={44 + (i % 3) * 21}
              y={14 + Math.floor(i / 3) * 21}
              textAnchor="middle"
            >
              {i}
            </text>
          </g>
        ))}
        <path d="M106 32H145" stroke="currentColor" />
        <text x="156" y="39" fontSize="25">
          ∑
        </text>
      </svg>
    );
  if (type === "image")
    return (
      <svg
        viewBox="0 0 210 64"
        className="node-drawing"
        aria-label="APS 像素矩阵示意"
      >
        {Array.from({ length: 70 }, (_, i) => (
          <rect
            key={i}
            x={28 + (i % 14) * 11}
            y={4 + Math.floor(i / 14) * 11}
            width="10"
            height="10"
            fill={`hsl(${180 + (i % 14) * 5},${30 + Math.floor(i / 14) * 10}%,${22 + (i % 9) * 5}%)`}
          />
        ))}
        <path
          d="M21 3H16V60H21M186 3H191V60H186"
          fill="none"
          stroke="currentColor"
        />
      </svg>
    );
  if (type === "tensor") {
    const count = kind === "aps" || id === "ldr" ? 3 : 5;
    return (
      <svg
        viewBox="0 0 210 70"
        className="node-drawing tensor-drawing"
        aria-label={`${count} 通道张量示意`}
      >
        {Array.from({ length: count }, (_, i) => (
          <g key={i} transform={`translate(${30 + i * 12},${22 - i * 4})`}>
            <path
              d="M0 0L64 -13L106 8L42 22Z"
              fill={
                count === 3
                  ? ["#ea6f6a", "#54bda4", "#619fdb"][i]
                  : "var(--teal-soft)"
              }
              stroke="currentColor"
            />
            <path
              d="M0 0V8L42 30V22M42 30L106 16V8"
              fill="none"
              stroke="currentColor"
            />
            {[1, 2, 3].map((n) => (
              <path
                key={n}
                d={`M${n * 16} ${-n * 3.25}l42 22 M${n * 10.5} ${n * 5.5}l64 -13`}
                stroke="currentColor"
                opacity=".3"
              />
            ))}
          </g>
        ))}
      </svg>
    );
  }
  if (type === "npu")
    return (
      <svg
        viewBox="0 0 210 64"
        className="node-drawing"
        aria-label="下游神经网络示意"
      >
        {[0, 1, 2].flatMap((layer) =>
          [0, 1, 2, 3].flatMap((a) =>
            [0, 1, 2, 3].map((b) => (
              <line
                key={`${layer}-${a}-${b}`}
                x1={37 + layer * 45}
                y1={8 + a * 16}
                x2={82 + layer * 45}
                y2={8 + b * 16}
                stroke="currentColor"
                opacity=".15"
              />
            )),
          ),
        )}
        {[0, 1, 2, 3].flatMap((layer) =>
          [0, 1, 2, 3].map((i) => (
            <circle
              key={`${layer}-${i}`}
              cx={37 + layer * 45}
              cy={8 + i * 16}
              r="4"
              fill="var(--surface)"
              stroke="currentColor"
            />
          )),
        )}
      </svg>
    );
  if (type === "memory")
    return (
      <div className="memory-drawing">
        {["BANK / ADDRESS", "████ ░░░░ ████", "████ ████ ░░░░"].map((v, i) => (
          <div key={i}>{v}</div>
        ))}
      </div>
    );
  if (type === "fifo")
    return (
      <div className="fifo-drawing">
        <span>WR</span>
        {Array.from({ length: 6 }, (_, i) => (
          <i key={i} className={i < 4 ? "filled" : ""} />
        ))}
        <span>RD</span>
      </div>
    );
  if (type === "bus")
    return (
      <svg viewBox="0 0 210 55" className="node-drawing bus-drawing">
        {[0, 1, 2].map((i) => (
          <g key={i}>
            <path
              d={`M8 ${10 + i * 17}H${72 + i * 23}V27H200`}
              fill="none"
              stroke="currentColor"
              strokeWidth="3"
            />
            <circle cx="200" cy="27" r="3" fill="currentColor" />
          </g>
        ))}
      </svg>
    );
  if (type === "dma")
    return (
      <div className="dma-drawing">
        <span>MM</span>
        <svg viewBox="0 0 120 38">
          <path
            d="M4 19H106L94 7M106 19L94 31"
            fill="none"
            stroke="currentColor"
            strokeWidth="3"
          />
        </svg>
        <span>AXIS</span>
      </div>
    );
  if (type === "arithmetic") {
    const labels = /q12_weight-principle-0/.test(id)
      ? ["Δt", "×", "KQ"]
      : /q12_weight-principle-1/.test(id)
        ? ["+2²⁷", "≫", "28"]
        : /q12_weight-principle-2/.test(id)
          ? ["[14:12]", "│", "[11:0]"]
          : /q12_weight-principle-3/.test(id)
            ? ["4096", "−", "wR"]
            : /absmax_quant-principle-1/.test(id)
              ? ["V", "|x|", "|V|"]
              : /absmax_quant-principle-2|max-reduction/.test(id)
                ? ["|Vᵢ|", "MAX", "M"]
                : /quant_core-principle-2/.test(id)
                  ? ["127|V|", "−", "q₀M"]
                  : /quant_core-principle-3/.test(id)
                    ? ["round", "clip", "INT8"]
                    : /ldr_path-principle-2/.test(id)
                      ? ["∑9", "×1821", "≫14"]
                      : ["×", "∑", "≫"];
    return (
      <div className="arithmetic-drawing">
        {labels.map((label, i) => (
          <i key={i}>{label}</i>
        ))}
      </div>
    );
  }
  return (
    <svg viewBox="0 0 210 50" className="node-drawing chip-drawing">
      <rect
        x="56"
        y="6"
        width="98"
        height="38"
        rx="2"
        fill="var(--surface2)"
        stroke="currentColor"
      />
      {[0, 1, 2, 3, 4].map((i) => (
        <path
          key={i}
          d={`M${66 + i * 19} 0V6M${66 + i * 19} 44V50M46 ${12 + i * 7}H56M154 ${12 + i * 7}H164`}
          stroke="currentColor"
        />
      ))}
      <text x="105" y="31" textAnchor="middle">
        {type === "rtl" ? "RTL" : "IP"}
      </text>
    </svg>
  );
}
const HardwareNode = memo(function HardwareNode({ id, data, selected }: NodeProps) {
  const { modules } = useProject();
  const preview = useGraphPreview();
  const i = data as unknown as GraphItem & { expand?: boolean; expandNode?: (id:string)=>void };
  const root=useRef<HTMLDivElement>(null),update=useUpdateNodeInternals();
  const [size,setSize]=useState({w:i.width??250,h:i.height??220});
  const portSignature=JSON.stringify([i.width,i.height,i.ports]);
  useLayoutEffect(()=>{
    let alive=true;update(id);
    const observer=new ResizeObserver(entries=>{const r=entries[0]?.borderBoxSize?.[0];if(r)setSize(old=>Math.abs(old.w-r.inlineSize)<.01&&Math.abs(old.h-r.blockSize)<.01?old:{w:r.inlineSize,h:r.blockSize});update(id);});if(root.current)observer.observe(root.current);
    document.fonts.ready.then(()=>{if(alive)update(id);});
    return()=>{alive=false;observer.disconnect();};
  },[id,portSignature,size.w,size.h,update]);
  const type = nodeVisual(i),
    mod = modules.find((m) => m.id === i.module);
  const input =
    mod?.ports
      .filter((p) => p.direction === "input" && !/clk|reset/.test(p.name))
      .slice(0, 2) ?? [];
  const output =
    mod?.ports
      .filter((p) => p.direction === "output" && !/clk|reset/.test(p.name))
      .slice(0, 2) ?? [];
  return (
    <div
      ref={root}
      data-parent={i.parentId || ""}
      data-compact={i.compact ? "true" : "false"}
      tabIndex={0}
      onMouseEnter={(e) => preview.show(i, e.currentTarget.getBoundingClientRect())}
      onMouseLeave={() => preview.leave()}
      onFocus={(e) => preview.show(i, e.currentTarget.getBoundingClientRect())}
      onBlur={() => preview.leave()}
      onKeyDown={e=>{if(e.key.toLowerCase()==="p"){e.preventDefault();preview.show(i,e.currentTarget.getBoundingClientRect(),true);}if(e.key==="Enter"){e.preventDefault();i.expandNode?.(i.id);}}}
      className={`hardware-node visual-${type} ${i.kind || "event"} ${selected ? "selected" : ""} ${i.group ? "hardware-container diagram-group" : ""}`}
    >
      {i.ports?.map(port=><Handle key={port.id} id={port.id} type={port.direction==="input"?"target":"source"} position={({left:Position.Left,right:Position.Right,top:Position.Top,bottom:Position.Bottom})[port.side]}
        title={port.label??port.id} aria-label={port.label??port.id} data-port-side={port.side} data-port-offset={port.offset??.5}
        style={{...(port.side==="left"||port.side==="right"?{top:Math.round(size.h*(port.offset??.5))}:{left:Math.round(size.w*(port.offset??.5))}),background:colors[port.kind??"event"]??colors.event}} />)}
      <div className="hardware-node-heading">
        <span className="node-tag">
          {i.tag || (i.module ? "RTL MODULE" : "功能 / 数据对象")}
        </span>
        <strong className={i.module ? "mono" : ""}>{i.title}</strong>
      </div>
      {!i.group && (
        <>
          <NodeDrawing type={type} kind={i.kind || "event"} id={i.id} />
          {i.math && (
            <div className="node-math">
              <MathText tex={i.math} />
            </div>
          )}
          {i.subtitle && <small>{i.subtitle}</small>}
          {i.partitions && (
            <div className="node-partitions">
              {i.partitions.map((p) => (
                <div key={p}>{p}</div>
              ))}
            </div>
          )}
          {type === "rtl" && mod && (
            <div className="node-port-list">
              <span>
                {input.map((p) => (
                  <code
                    key={p.name}
                    title={`${p.direction} ${p.width} ${p.name}`}
                  >
                    ▷ {p.name}
                  </code>
                ))}
              </span>
              <span>
                {output.map((p) => (
                  <code
                    key={p.name}
                    title={`${p.direction} ${p.width} ${p.name}`}
                  >
                    {p.name} ▷
                  </code>
                ))}
              </span>
            </div>
          )}
          {i.expand && (
            <button className="node-expand nodrag nopan" onClick={e=>{e.stopPropagation();i.expandNode?.(i.id);}}>
              展开原理 <ChevronRight size={12} />
            </button>
          )}
        </>
      )}
      {i.group && i.subtitle && (
        <small className="container-subtitle">{i.subtitle}</small>
      )}
    </div>
  );
});
const nodeTypes = Object.fromEntries(
  [
    "events",
    "image",
    "tensor",
    "npu",
    "memory",
    "fifo",
    "bus",
    "dma",
    "arithmetic",
    "rtl",
    "ip",
    "container",
    "soc",
    "ps",
    "pl",
  ].map((t) => [t, HardwareNode]),
);
function EngineeringEdge(props: EdgeProps) {
  const d = props.data as unknown as GraphLink & { title: string };
  const { inspect } = useProject();
  const points=d.routePoints;
  if(!points?.length)return null;
  const start=points[0],end=points.at(-1)!;
  // Do not splice guessed model corners onto measured React Flow endpoints.
  // Geometry subscribers reroute after Handle measurement, before showing it.
  if(Math.abs(start.x-props.sourceX)>.02||Math.abs(start.y-props.sourceY)>.02||Math.abs(end.x-props.targetX)>.02||Math.abs(end.y-props.targetY)>.02)return null;
  const path=points.map((p,index)=>(index?"L":"M")+p.x+","+p.y).join(" ");
  return (
    <>
      <g className="port-routed-edge" data-edge-id={props.id} data-source-handle={props.sourceHandleId} data-target-handle={props.targetHandleId}>
      <title>{d.label} · {d.description??d.title}</title>
      <BaseEdge
        path={path}
        markerStart={props.markerStart}
        markerEnd={props.markerEnd}
        style={props.style}
        interactionWidth={18}
      />
      </g>
      {props.label && !d.labelHidden && (
        <EdgeLabelRenderer>
          <button
            aria-label={`查看连线：${String(props.label).replaceAll("\n", " ")}`}
            onClick={() => inspect(d)}
            className="engineering-edge-label nodrag nopan"
            title={String(props.label)} data-edge-label={props.id}
            style={{width:d.labelWidth,height:d.labelHeight,
              transform: `translate(-50%, -50%) translate(${d.labelX}px,${d.labelY}px)`,
            }}
          >
            {d.labelText}
          </button>
        </EdgeLabelRenderer>
      )}
    </>
  );
}
const edgeTypes = { engineering: EngineeringEdge };
function Canvas({
  items: inputItems,
  links: inputLinks,
  onPick,
  onExpand,
  height = 540,
  caption = "工程架构",
  active,
  focus,
  emphasis,
}: {
  items: GraphItem[];
  links: GraphLink[];
  onPick?: (id: string) => void;
  onExpand?: (id: string) => void;
  height?: number;
  caption?: string;
  active?: string;
  focus?: string;
  emphasis?: string[];
}) {
  const graphSignature=JSON.stringify([inputItems,inputLinks]);
  const bound=useMemo(()=>bindGraphPorts(inputItems,inputLinks),[graphSignature]);
  const {items,links}=bound;
  const measured=useStore(measuredGraphSnapshot);
  const geometry=useMemo<GraphGeometry>(()=>new globalThis.Map(JSON.parse(measured) as [string,MeasuredNode][]),[measured]);
  const [fontVersion,setFontVersion]=useState(0);
  useEffect(()=>{let alive=true;document.fonts.ready.then(()=>{if(alive)setFontVersion(1);});return()=>{alive=false;};},[]);
  const routed=useMemo(()=>hasCurrentGeometry(items,geometry)?routeGraph(items,links,geometry):[],[bound,geometry,fontVersion]);
  const markerPrefix="edge-marker-"+useId().replace(/[^a-zA-Z0-9-]/g,"");
  const { select, selected, theme, inspect } = useProject();
  const flow = useReactFlow();
  const wrapper = useRef<HTMLDivElement>(null);
  const preview = useGraphPreview();
  const savedViewport = useRef(flow.getViewport());
  const ownFullscreen = useRef(false);
  const [engaged, setEngaged] = useState(false);
  const [zoom, setZoom] = useState(1);
  useEffect(() => {
    const changed = () => { if (!document.fullscreenElement && ownFullscreen.current) {flow.setViewport(savedViewport.current);ownFullscreen.current=false;} };
    document.addEventListener("fullscreenchange", changed);
    return () => document.removeEventListener("fullscreenchange", changed);
  }, []);
  useEffect(() => {
    if (!focus) return;
    const node = items.find(n => n.id === focus);
    if (!node) return;
    const pos = (n: GraphItem): {x:number;y:number} => {
      const parent = items.find(p => p.id === n.parentId);
      const p = parent ? pos(parent) : {x:0,y:0};
      return {x:p.x+n.x,y:p.y+n.y};
    };
    const p = pos(node);
    flow.setCenter(p.x+(node.width??250)/2,p.y+(node.height??220)/2,{zoom:Math.min(flow.getZoom(),.9),duration:300});
    setPickedNode(node.id);
  }, [focus]);
  const [filter, setFilter] = useState("all"),
    [pickedNode, setPickedNode] = useState<string | null>(null),
    [pickedEdge, setPickedEdge] = useState<GraphLink | null>(null),
    [map, setMap] = useState(false);
  const signature = items
    .map((i) => `${i.id}:${i.x}:${i.y}:${i.parentId || ""}`)
    .join(",");
  const absoluteY = (i: GraphItem): number =>
    i.y + (i.parentId ? absoluteY(items.find((p) => p.id === i.parentId)!) : 0);
  const graphHeight =
    Math.max(...items.map((i) => absoluteY(i) + (i.height ?? 220))) -
    Math.min(...items.map(absoluteY));
  useEffect(() => {
    const timer = setTimeout(() => {
      const box = wrapper.current
        ?.querySelector(".flow-canvas")
        ?.getBoundingClientRect();
      if (!box) return;
      const absoluteX = (i: GraphItem): number =>
        i.x +
        (i.parentId ? absoluteX(items.find((p) => p.id === i.parentId)!) : 0);
      const x = Math.min(...items.map(absoluteX)),
        y = Math.min(...items.map(absoluteY));
      const width =
        Math.max(...items.map((i) => absoluteX(i) + (i.width ?? 250))) - x;
      const zoom = 1;
      flow.setViewport({
        zoom,
        x:
          width * zoom > box.width - 48
            ? 24 - x * zoom
            : (box.width - width * zoom) / 2 - x * zoom,
        y:
          graphHeight * zoom > box.height - 48
            ? 24 - y * zoom
            : (box.height - graphHeight * zoom) / 2 - y * zoom,
      });
    }, 150);
    return () => clearTimeout(timer);
  }, [signature]);
  useEffect(() => {
    if (!active) return;
    const timer = setTimeout(() => {
      const i = items.find((n) => n.id === active),
        box = wrapper.current
          ?.querySelector(".flow-canvas")
          ?.getBoundingClientRect();
      if (!i || !box) return;
      const absoluteX = (n: GraphItem): number =>
        n.x +
        (n.parentId ? absoluteX(items.find((p) => p.id === n.parentId)!) : 0);
      const v = flow.getViewport(),
        x = absoluteX(i),
        y = absoluteY(i),
        w = i.width ?? 250,
        h = i.height ?? 220;
      if (
        x * v.zoom + v.x < 16 ||
        (x + w) * v.zoom + v.x > box.width - 16 ||
        y * v.zoom + v.y < 16 ||
        (y + h) * v.zoom + v.y > box.height - 16
      )
        flow.setCenter(x + w / 2, y + h / 2, { zoom: v.zoom, duration: 250 });
    }, 200);
    return () => clearTimeout(timer);
  }, [active, signature]);
  useEffect(() => {
    setPickedNode(null);
    setPickedEdge(null);
    setFilter("all");
  }, [signature]);
  const categories = [
    ...new Set(items.filter((i) => !i.group).map((i) => i.kind || "event")),
  ];
  const visible = new Set(
    items
      .filter((i) => i.group || ((filter === "all" || i.kind === filter) && (!emphasis || emphasis.includes(i.id))))
      .map((i) => i.id),
  );
  const focusId =
    pickedNode ??
    items.find((i) => i.id === selected || i.module === selected)?.id;
  const nodes = useMemo(
    () =>
      items.map((i) => ({
        id: i.id,
        type: nodeVisual(i),
        parentId: i.parentId,
        extent: i.parentId ? ("parent" as const) : undefined,
        position: { x: i.x, y: i.y },
        data: { ...i, expand: !!onExpand, expandNode:onExpand },
        style: {
          width: i.width ?? 250,
          height: i.height ?? 220,
          opacity: !visible.has(i.id) ? 0.18 : 1,
          zIndex: i.group ? 0 : 2,
        },
        selectable: true,
        selected: focusId === i.id || active === i.id,
        draggable: false,
      })),
    [items, selected, active, filter, pickedNode, emphasis],
  );
  const edges = routed.map((l, i) => ({
    id: "edge" + i,
    source: l.source,
    target: l.target,
    label: l.label || "",
    type: "engineering",
    data: {
      ...l,
      title: `${items.find((n) => n.id === l.source)?.title} → ${items.find((n) => n.id === l.target)?.title}`,
    },
    sourceHandle: l.sourceHandle,
    targetHandle: l.targetHandle,
    markerStart: l.bidirectional ? markerId(markerPrefix,l.kind) : undefined,
    markerEnd: markerId(markerPrefix,l.kind),
    animated: active === l.source || active === l.target,
    style: {
      stroke: colors[l.kind || "event"] || colors.event,
      strokeWidth: [l.source,l.target].includes(pickedNode??focus??"") ? edgeStyle.highlightWidth : edgeStyle.width,
      strokeLinejoin: "round" as const,strokeLinecap: "round" as const,
      strokeDasharray: edgeDash(l.kind),
      opacity: visible.has(l.source) && visible.has(l.target) ? 1 : 0.1,
    },
    zIndex: 4,
  }));
  return (
    <div className="diagram-shell engineering-diagram" ref={wrapper} tabIndex={0} style={{'--edge-hover-width':edgeStyle.highlightWidth} as CSSProperties}
      onPointerDown={() => {setEngaged(true); wrapper.current?.focus({preventScroll:true});}}
      onBlur={(e) => {if(!e.currentTarget.contains(e.relatedTarget))setEngaged(false);}}>
      <svg className="engineering-marker-defs" aria-hidden="true"><EdgeMarkers prefix={markerPrefix}/></svg>
      <div className="diagram-toolbar">
        <span>{caption}</span>
        <div>
          <select aria-label="缩放比例" value={Math.round(zoom*100)} onChange={(e)=>flow.zoomTo(Number(e.target.value)/100)}>
            {![50,75,100,125,150,200].includes(Math.round(zoom*100)) && <option value={Math.round(zoom*100)}>{Math.round(zoom*100)}%</option>}
            {[50,75,100,125,150,200].map(z=><option key={z} value={z}>{z}%</option>)}
          </select>
          <select
            aria-label="图形分类筛选"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          >
            <option value="all">全部通路</option>
            {categories.map((c) => (
              <option key={c} value={c}>
                {(
                  {
                    event: "DVS",
                    aps: "APS",
                    control: "控制",
                    scratch: "Scratch",
                    clock: "时钟",
                    output: "输出",
                    axi: "AXI",
                    irq: "IRQ",
                  } as Record<string, string>
                )[c] || c}
              </option>
            ))}
          </select>
          <button
            aria-label="适应视图"
            title="显示完整图形"
            onClick={() =>
              flow.fitView({
                padding: 0.08,
                duration: 250,
                minZoom: 0.12,
                maxZoom: 1,
              })
            }
          >
            <Scan size={16} />
            全图
          </button>
          <button
            aria-label="可读视图"
            title="恢复可读比例，长图可平移"
            onClick={() =>
              flow.fitView({
                padding: 0.08,
                duration: 250,
                minZoom: 0.65,
                maxZoom: 1,
              })
            }
          >
            <Focus size={16} />
          </button>
          <button
            aria-label="切换缩略图"
            title="缩略图"
            className={map ? "on" : ""}
            onClick={() => setMap(!map)}
          >
            <Map size={16} />
          </button>
          <button
            aria-label="全屏框图"
            onClick={() => {
              if (document.fullscreenElement) document.exitFullscreen();
              else {savedViewport.current=flow.getViewport();ownFullscreen.current=true;wrapper.current?.requestFullscreen();}
            }}
          >
            <Maximize2 size={16} />
          </button>
        </div>
      </div>
      <div
        className="flow-canvas"
        style={{
          height: `min(max(260px, calc(100dvh - 250px)), ${Math.max(260, graphHeight * 0.85 + 70)}px)`,
        }}
      >
        <ReactFlow
          key={signature}
          nodes={nodes}
          edges={edges}
          nodeTypes={nodeTypes}
          edgeTypes={edgeTypes}
          minZoom={0.12}
          maxZoom={2}
          colorMode={theme === "dark" ? "dark" : "light"}
          nodesConnectable={false}
          zoomOnScroll={engaged}
          zoomOnPinch={true}
          onMove={(_,v)=>{setZoom(v.zoom);preview.pan();}}
          zoomActivationKeyCode="Control"
          preventScrolling={engaged}
          onNodeClick={(_, n) => {
            setPickedNode(n.id);
            setPickedEdge(null);
            const item = items.find((i) => i.id === n.id)!;
            select(item.module ?? item.id);
            inspect(item);
            onPick?.(n.id);
          }}
          onNodeDoubleClick={(_, n) => onExpand?.(n.id)}
          onEdgeClick={(_, e) => {
            const l = links[Number(e.id.slice(4))];
            setPickedEdge(l);
            inspect({
              ...l,
              title: `${items.find((i) => i.id === l.source)?.title} → ${items.find((i) => i.id === l.target)?.title}`,
            });
          }}
          proOptions={{ hideAttribution: true }}
        >
          <Background
            gap={24}
            size={0.7}
            color={theme === "dark" ? "#304252" : "#d8e3e9"}
          />
          <Controls
            showInteractive={false}
            position={map ? "bottom-left" : "bottom-right"}
          />
          {map && (
            <MiniMap
              pannable
              zoomable
              nodeColor={(n) => colors[String(n.data.kind)] || colors.event}
              maskColor={theme === "dark" ? "#0c141e88" : "#ecf1f6aa"}
            />
          )}
        </ReactFlow>
      </div>
      <div className="diagram-footer">
        {pickedEdge && (
          <strong className="edge-explanation">
            {pickedEdge.label} ·{" "}
            {pickedEdge.description || "点击右侧详情查看接口信息"}
          </strong>
        )}
        <span>点击画布后滚轮缩放 · 拖动平移 · Ctrl+滚轮辅助 · 双击展开</span>
        <span className="edge-legend">
          <i style={{ background: colors.event }} />
          DVS <i style={{ background: colors.aps }} />
          APS <i style={{ background: colors.scratch }} />
          Scratch <i style={{ background: colors.control }} />
          控制
        </span>
      </div>
    </div>
  );
}
export function Diagram(props: Parameters<typeof Canvas>[0]) {
  return (
    <ReactFlowProvider>
      <Canvas {...props} />
    </ReactFlowProvider>
  );
}
