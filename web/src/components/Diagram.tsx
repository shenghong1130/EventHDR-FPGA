import { memo, useEffect, useMemo, useRef, useState } from "react";
import {
  ReactFlow,
  ReactFlowProvider,
  Handle,
  Position,
  Background,
  Controls,
  MiniMap,
  MarkerType,
  useReactFlow,
} from "@xyflow/react";
import type { NodeProps } from "@xyflow/react";
import { Maximize2, Scan, ChevronRight } from "lucide-react";
import "@xyflow/react/dist/style.css";
import { useProject } from "../context";
import type { GraphItem, GraphLink } from "../types";

const Block = memo(function Block({ data, selected }: NodeProps) {
  return (
    <div
      className={`diagram-block ${data.kind ?? "event"} ${data.group ? "diagram-group" : ""} ${selected ? "selected" : ""}`}
      style={{ height: "100%" }}
    >
      {!data.group && (
        <>
          <Handle type="target" position={Position.Left} />
          <Handle type="target" position={Position.Left} id="left-in" />
          <Handle type="source" position={Position.Right} />
          <Handle type="target" position={Position.Top} id="top" />
          <Handle type="source" position={Position.Bottom} id="bottom" />
          <Handle type="source" position={Position.Left} id="left" />
          <Handle type="target" position={Position.Right} id="right" />
          <Handle type="source" position={Position.Top} id="top-out" />
          <Handle type="target" position={Position.Bottom} id="bottom-in" />
        </>
      )}
      <div className="node-tag">{String(data.tag ?? "RTL MODULE")}</div>
      <strong>{String(data.title)}</strong>
      {!!data.subtitle && <small>{String(data.subtitle)}</small>}
      {!!data.expand && (
        <div className="node-expand">
          点击查看 · 双击展开 <ChevronRight size={12} />
        </div>
      )}
    </div>
  );
});
const nodeTypes = { block: Block };
function Canvas({
  items,
  links,
  onPick,
  onExpand,
  height = 500,
  caption = "逻辑数据流",
  active,
}: {
  items: GraphItem[];
  links: GraphLink[];
  onPick?: (id: string) => void;
  onExpand?: (id: string) => void;
  height?: number;
  caption?: string;
  active?: string;
}) {
  const { select, selected, theme } = useProject();
  const flow = useReactFlow();
  const wrapper = useRef<HTMLDivElement>(null);
  const [filter, setFilter] = useState("all");
  const [pickedNode, setPickedNode] = useState<string | null>(null);
  const [pickedEdge, setPickedEdge] = useState<GraphLink | null>(null);
  useEffect(() => {
    setPickedNode(null);
    setPickedEdge(null);
    setFilter("all");
  }, [items.map((i) => i.id).join(",")]);
  useEffect(() => {
    if (!wrapper.current) return;
    let timer: ReturnType<typeof setTimeout>;
    const observer = new ResizeObserver(() => {
      clearTimeout(timer);
      timer = setTimeout(
        () => flow.fitView({ padding: 0.12, duration: 180 }),
        100,
      );
    });
    observer.observe(wrapper.current);
    return () => {
      observer.disconnect();
      clearTimeout(timer);
    };
  }, [flow, items.map((i) => i.id).join(",")]);
  const categories = [
    ...new Set(items.filter((v) => !v.group).map((v) => v.kind ?? "event")),
  ];
  const visible = new Set(
    items
      .filter((i) => filter === "all" || i.kind === filter || i.group)
      .map((i) => i.id),
  );
  const focusId =
    pickedNode ??
    items.find((i) => i.id === selected || i.module === selected)?.id ??
    null;
  const related = new Set([
    focusId,
    ...links
      .filter((l) => l.source === focusId || l.target === focusId)
      .flatMap((l) => [l.source, l.target]),
  ]);
  const nodes = useMemo(
    () =>
      items.map((i) => ({
        id: i.id,
        type: "block",
        position: { x: i.x, y: i.y },
        data: { ...i, expand: !!onExpand },
        style: {
          width: i.width ?? 240,
          height: i.height ?? 160,
          opacity: !visible.has(i.id)
            ? 0.15
            : active
              ? active === i.id
                ? 1
                : 0.82
              : focusId && !related.has(i.id)
                ? 0.75
                : 1,
          zIndex: i.group ? -1 : 1,
        },
        selectable: !i.group,
        selected: focusId === i.id || active === i.id,
        draggable: false,
      })),
    [items, selected, active, filter, pickedNode],
  );
  const edges = links.map((l, i) => ({
    id: "edge" + i,
    source: l.source,
    target: l.target,
    label: l.label ?? "",
    markerEnd: {
      type: MarkerType.ArrowClosed,
      width: 16,
      height: 16,
      color: "#719b99",
    },
    type: "smoothstep",
    sourceHandle: l.sourceHandle,
    targetHandle: l.targetHandle,
    animated: active === l.source || active === l.target,
    style: {
      stroke:
        l.kind === "control"
          ? "#a171dd"
          : l.kind === "aps"
            ? "#e49940"
            : l.kind === "scratch"
              ? "#5e79b9"
              : "#199d98",
      strokeWidth: 2,
      strokeDasharray:
        l.kind === "control" ? "6 4" : l.kind === "clock" ? "2 5" : undefined,
      opacity: visible.has(l.source) && visible.has(l.target) ? 1 : 0.1,
    },
    labelStyle: {
      fill: theme === "dark" ? "#e2e8f0" : "#48566a",
      fontSize: 12,
    },
    labelBgStyle: { fill: theme === "dark" ? "#172333" : "#fff" },
    labelBgPadding: [6, 4] as [number, number],
    selected: selected === l.source || selected === l.target,
  }));
  return (
    <div className="diagram-shell" ref={wrapper}>
      <div className="diagram-toolbar">
        <span>
          <span className="diagram-dot" />
          {caption}
        </span>
        <div>
          <select
            aria-label="图形分类筛选"
            value={filter}
            onChange={(e) => setFilter(e.target.value)}
          >
            <option value="all">全部通路</option>
            {categories.map((c) => (
              <option value={c} key={c}>
                {(
                  {
                    event: "事件 / DVS",
                    aps: "图像 / APS",
                    control: "控制 / IRQ",
                    scratch: "Scratch / DDR",
                    clock: "时钟 / CDC",
                    output: "输出 / NPU",
                  } as Record<string, string>
                )[c] ?? c}
              </option>
            ))}
          </select>
          <button
            aria-label="适应视图"
            onClick={() => flow.fitView({ padding: 0.14, duration: 250 })}
          >
            <Scan size={16} />
            适应
          </button>
          <button
            aria-label="全屏框图"
            onClick={() => {
              if (document.fullscreenElement) document.exitFullscreen();
              else wrapper.current?.requestFullscreen();
            }}
          >
            <Maximize2 size={16} />
          </button>
        </div>
      </div>
      <div className="flow-canvas" style={{ height }}>
        <ReactFlow
          key={items.map((i) => i.id).join(",")}
          nodes={nodes}
          edges={edges}
          nodeTypes={nodeTypes}
          fitView
          fitViewOptions={{ padding: 0.14 }}
          minZoom={0.12}
          maxZoom={2}
          colorMode={theme === "dark" ? "dark" : "light"}
          nodesConnectable={false}
          zoomOnScroll={false}
          zoomActivationKeyCode="Control"
          preventScrolling={false}
          onNodeClick={(_, n) => {
            setPickedNode(n.id);
            setPickedEdge(null);
            select((n.data.module as string) ?? n.id);
            onPick?.(n.id);
          }}
          onNodeDoubleClick={(_, n) => onExpand?.(n.id)}
          onEdgeClick={(_, e) => {
            setPickedEdge(links[Number(e.id.slice(4))]);
            onPick?.("edge:" + e.id.split("edge")[1]);
          }}
          proOptions={{ hideAttribution: true }}
        >
          <Background gap={22} size={1} />
          <Controls showInteractive={false} />
          <MiniMap
            pannable
            zoomable
            nodeColor={(n) =>
              n.data.kind === "aps"
                ? "#e4a652"
                : n.data.kind === "control"
                  ? "#a88ac9"
                  : "#53aaa7"
            }
            maskColor={
              theme === "dark" ? "rgba(12,20,30,.55)" : "rgba(236,241,246,.65)"
            }
          />
        </ReactFlow>
      </div>
      <div className="diagram-footer">
        {pickedEdge && (
          <strong className="edge-explanation">
            {items.find((i) => i.id === pickedEdge.source)?.title} →{" "}
            {items.find((i) => i.id === pickedEdge.target)?.title}：
            {pickedEdge.label ?? "数据连接"}（
            {pickedEdge.kind === "control"
              ? "控制虚线"
              : pickedEdge.kind === "clock"
                ? "时钟点线"
                : "数据实线"}
            ）
          </strong>
        )}
        <span>拖动平移 · Ctrl+滚轮缩放 · 点击节点查看详情</span>
        <span>实线：数据　虚线：控制　点线：时钟</span>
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
