import { useEffect, useRef, useState } from "react";
import type {
  CSSProperties,
  ReactNode,
  PointerEvent,
  KeyboardEvent,
} from "react";
import {
  Columns3,
  Focus,
  PanelLeftClose,
  PanelLeftOpen,
  PanelRight,
  RotateCcw,
  BookOpen,
  Maximize2,
} from "lucide-react";

type NavState = "open" | "icons" | "hidden";
type Mode = "default" | "focus" | "source" | "custom";
interface Layout {
  left: number;
  right: number;
  nav: NavState;
  details: boolean;
  mode: Mode;
  maximized: boolean;
}
const defaults: Layout = {
  left: 240,
  right: 340,
  nav: "open",
  details: true,
  mode: "default",
  maximized: false,
};
const key = "eventhdr-workspace-v2";
const clamp = (n: number, min: number, max: number) =>
  Math.max(min, Math.min(max, n));
function restore(): Layout {
  try {
    const v = JSON.parse(localStorage.getItem(key) || "{}");
    return {
      ...defaults,
      ...v,
      left: clamp(Number(v.left) || 240, 180, 360),
      right: clamp(Number(v.right) || 340, 260, 700),
      nav: ["open", "icons", "hidden"].includes(v.nav) ? v.nav : "open",
      mode: ["default", "focus", "source", "custom"].includes(v.mode)
        ? v.mode
        : "default",
      maximized: false,
    };
  } catch {
    return defaults;
  }
}
export function useWorkspace() {
  const [layout, set] = useState<Layout>(restore);
  const [width, setWidth] = useState(window.innerWidth);
  const [dragging, setDragging] = useState(false);
  const beforeFocus = useRef<Layout | null>(null);
  useEffect(() => {
    localStorage.setItem(key, JSON.stringify(layout));
  }, [layout]);
  useEffect(() => {
    const resize = () => setWidth(window.innerWidth);
    window.addEventListener("resize", resize);
    return () => window.removeEventListener("resize", resize);
  }, []);
  const update = (patch: Partial<Layout>) => set((v) => ({ ...v, ...patch }));
  const mode = (value: Mode) => {
    if (value === "focus") {
      beforeFocus.current = layout;
      update({ mode: value, nav: "hidden", details: false, maximized: false });
    } else if (value === "source")
      update({
        mode: value,
        nav: "icons",
        details: true,
        right: Math.min(560, Math.floor(width * 0.36)),
        maximized: false,
      });
    else if (value === "default") set({ ...defaults });
    else update({ mode: value, maximized: false });
  };
  const focus = () => {
    if (layout.mode === "focus") set(beforeFocus.current ?? defaults);
    else mode("focus");
  };
  // Narrow windows retain their saved preferences; only the rendered widths adapt.
  const nav: NavState = layout.maximized
    ? "hidden"
    : width < 900 && layout.nav === "open"
      ? "icons"
      : layout.nav;
  const left =
    nav === "open"
      ? clamp(layout.left, 180, Math.min(360, width * 0.26))
      : nav === "icons"
        ? 60
        : 0;
  const showDetails = layout.details && (width >= 1050 || layout.maximized);
  const right = showDetails
    ? layout.maximized
      ? width
      : clamp(
          layout.right,
          260,
          Math.min(700, Math.max(260, width - left - 400)),
        )
    : 0;
  const resize = (side: "left" | "right", delta: number, start: Layout) => {
    set({
      ...start,
      mode: "custom",
      [side]: clamp(
        start[side] + delta,
        side === "left" ? 180 : 260,
        side === "left"
          ? Math.min(360, width - 660)
          : Math.min(700, width - left - 400),
      ),
    });
  };
  const separator = (side: "left" | "right") => {
    const label = side === "left" ? "调整导航宽度" : "调整详情宽度";
    const startDrag = (e: PointerEvent<HTMLDivElement>) => {
      if (e.button !== 0) return;
      e.preventDefault();
      e.currentTarget.setPointerCapture(e.pointerId);
      const origin = e.clientX,
        initial = { ...layout },
        target = e.currentTarget;
      setDragging(true);
      document.body.classList.add("workspace-resizing");
      const move = (ev: globalThis.PointerEvent) =>
        resize(
          side,
          (ev.clientX - origin) * (side === "left" ? 1 : -1),
          initial,
        );
      const end = () => {
        setDragging(false);
        document.body.classList.remove("workspace-resizing");
        target.removeEventListener("pointermove", move);
        target.removeEventListener("pointerup", end);
        target.removeEventListener("pointercancel", end);
      };
      target.addEventListener("pointermove", move);
      target.addEventListener("pointerup", end);
      target.addEventListener("pointercancel", end);
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (["ArrowLeft", "ArrowRight", "Home", "End"].includes(e.key)) {
        e.preventDefault();
        const delta =
          (e.key === "ArrowRight" ? 1 : -1) *
          (e.shiftKey ? 40 : 10) *
          (side === "left" ? 1 : -1);
        if (e.key === "Home")
          update({ [side]: side === "left" ? 180 : 260, mode: "custom" });
        else if (e.key === "End")
          update({ [side]: side === "left" ? 360 : 700, mode: "custom" });
        else resize(side, delta, layout);
      }
    };
    return (
      <div
        className="workspace-separator"
        data-side={side}
        role="separator"
        tabIndex={0}
        aria-label={label}
        aria-orientation="vertical"
        aria-valuemin={side === "left" ? 180 : 260}
        aria-valuemax={side === "left" ? 360 : 700}
        aria-valuenow={Math.round(side === "left" ? left : right)}
        onPointerDown={startDrag}
        onKeyDown={onKeyDown}
      >
        <span />
      </div>
    );
  };
  return {
    layout,
    nav,
    left,
    right,
    showDetails,
    dragging,
    update,
    mode,
    focus,
    separator,
    showInspector: (explicit = false) => {
      if (layout.mode === "focus" && !explicit) return;
      update({
        details: true,
        ...(width < 1050 && explicit ? { maximized: true } : {}),
        ...(layout.mode === "focus" ? { mode: "custom" as Mode } : {}),
      });
    },
    controls: (
      <div className="workspace-controls">
        <button
          title={
            nav === "open"
              ? "导航收为图标"
              : nav === "icons"
                ? "隐藏导航"
                : "恢复导航"
          }
          aria-label="切换导航面板"
          onClick={() =>
            update({
              nav:
                nav === "open" ? "icons" : nav === "icons" ? "hidden" : "open",
              mode: "custom",
              maximized: false,
            })
          }
        >
          {nav === "hidden" ? (
            <PanelLeftOpen size={17} />
          ) : (
            <PanelLeftClose size={17} />
          )}
        </button>
        <select
          aria-label="工作区模式"
          value={layout.mode}
          onChange={(e) => mode(e.target.value as Mode)}
        >
          <option value="default">默认工作区</option>
          <option value="focus">架构专注</option>
          <option value="source">源码阅读</option>
          <option value="custom">自定义布局</option>
        </select>
        <button
          title="架构专注 / 恢复布局"
          aria-label="切换架构专注模式"
          className={layout.mode === "focus" ? "on" : ""}
          onClick={focus}
        >
          <Focus size={17} />
        </button>
        <button
          title="重置工作区布局"
          aria-label="重置布局"
          onClick={() => mode("default")}
        >
          <RotateCcw size={16} />
        </button>
        <button
          title="显示 / 隐藏详情"
          aria-label="切换详情面板"
          className={showDetails ? "on" : ""}
          onClick={() =>
            update({
              details: !showDetails,
              maximized: width < 1050 && !showDetails,
              mode: "custom",
            })
          }
        >
          <PanelRight size={17} />
        </button>
      </div>
    ),
    detailsControls: (
      <div className="inspector-controls">
        <button
          aria-label="最大化详情"
          title="最大化 / 恢复详情"
          onClick={() =>
            update({ maximized: !layout.maximized, details: true })
          }
        >
          <Maximize2 size={15} />
        </button>
        <button
          aria-label="关闭详情"
          title="隐藏详情"
          onClick={() => update({ details: false, maximized: false })}
        >
          <PanelRight size={15} />
        </button>
      </div>
    ),
  };
}
export function WorkspaceBody({
  workspace: w,
  navigation,
  children,
  inspector,
}: {
  workspace: ReturnType<typeof useWorkspace>;
  navigation: ReactNode;
  children: ReactNode;
  inspector: ReactNode;
}) {
  const maximized = w.layout.maximized;
  const style = {
    "--nav-width": `${w.left}px`,
    "--inspector-width": `${w.right}px`,
    gridTemplateColumns: maximized
      ? "minmax(0,1fr)"
      : `${w.left}px ${w.left ? 6 : 0}px minmax(0,1fr) ${w.right ? 6 : 0}px ${w.right}px`,
  } as CSSProperties;
  return (
    <div
      className={`workspace-body nav-${w.nav} ${maximized ? "inspector-maximized" : ""} ${w.dragging ? "is-resizing" : ""}`}
      style={style}
    >
      <div className="navigation-pane" hidden={maximized || !w.left}>
        {navigation}
      </div>
      {!maximized &&
        (w.left ? w.separator("left") : <div style={{ gridColumn: 2 }} />)}
      <div className="content-pane" hidden={maximized}>
        {children}
      </div>
      {!maximized &&
        (w.right ? w.separator("right") : <div style={{ gridColumn: 4 }} />)}
      {w.showDetails && <div className="inspector-pane">{inspector}</div>}
    </div>
  );
}
