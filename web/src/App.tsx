import { GraphPreviewProvider } from "./components/GraphPreview";
import { Component, useEffect, useMemo, useRef, useState } from "react";
import type { ReactNode } from "react";
import {
  BrowserRouter,
  Link,
  NavLink,
  Route,
  Routes,
  useLocation,
  useNavigate,
} from "react-router-dom";
import {
  Activity,
  ArrowRightLeft,
  BookOpen,
  Box,
  CheckCheck,
  ChevronRight,
  CircuitBoard,
  Cpu,
  Database,
  FlaskConical,
  FolderTree,
  Gauge,
  GitBranch,
  Layers3,
  Menu,
  Moon,
  PanelRight,
  Search,
  Sun,
  X,
} from "lucide-react";
import { Context, useProject } from "./context";
import { algorithms } from "./data/catalog";
import type { ProjectData } from "./types";
import { Badge, SourceViewer } from "./components/common";
import { ModuleDetails } from "./components/ModuleDetails";
import { useWorkspace, WorkspaceBody } from "./components/Workspace";
import type { GraphItem, GraphLink } from "./types";
import {
  Overview,
  DataFlow,
  IPArchitecture,
  RTLExplorer,
} from "./pages/CorePages";
import { AlgorithmLab } from "./pages/AlgorithmLab";
import { DataExplorer } from "./pages/DataExplorer";
import { SystemArchitecture, MemoryArchitecture } from "./pages/SystemMemory";
import {
  Verification,
  Performance,
  ProjectMap,
} from "./pages/EngineeringPages";

const navigation = [
  { label: "项目总览", en: "Overview", path: "/", icon: Box },
  {
    label: "数据流可视化",
    en: "Data Flow",
    path: "/flow",
    icon: ArrowRightLeft,
  },
  {
    label: "PS / PL 系统架构",
    en: "System Architecture",
    path: "/system",
    icon: CircuitBoard,
  },
  {
    label: "FPGA IP 内部架构",
    en: "IP Architecture",
    path: "/ip",
    icon: Layers3,
  },
  {
    label: "RTL Explorer",
    en: "Modules & Source",
    path: "/rtl",
    icon: GitBranch,
  },
  {
    label: "算法实验室",
    en: "Algorithm Lab",
    path: "/algorithms",
    icon: FlaskConical,
  },
  {
    label: "实际数据浏览器",
    en: "Data Explorer",
    path: "/data",
    icon: Database,
  },
  { label: "AXI / DMA / DDR", en: "Memory & Bus", path: "/memory", icon: Cpu },
  {
    label: "仿真与验证",
    en: "Verification",
    path: "/verification",
    icon: CheckCheck,
  },
  { label: "性能分析", en: "Performance", path: "/performance", icon: Gauge },
  {
    label: "项目目录与文档",
    en: "Project Map",
    path: "/project",
    icon: FolderTree,
  },
];
class ErrorBoundary extends Component<
  { children: ReactNode },
  { error: string }
> {
  state = { error: "" };
  static getDerivedStateFromError(e: Error) {
    return { error: e.message };
  }
  render() {
    return this.state.error ? (
      <main className="boot">
        <h1>页面遇到错误</h1>
        <p>{this.state.error}</p>
        <button
          onClick={() => {
            location.href = "/";
          }}
        >
          返回项目总览
        </button>
      </main>
    ) : (
      this.props.children
    );
  }
}
function GlobalSearch({ close }: { close: () => void }) {
  const { modules, functions, registers, sources, openSource, select } =
    useProject();
  const [query, setQuery] = useState("");
  const navigate = useNavigate();
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => {
    input.current?.focus();
  }, []);
  const records = useMemo(
    () => [
      ...algorithms.map((a) => ({
        title: a.name,
        sub: a.summary + " " + a.id,
        kind: "算法",
        action: () => navigate("/algorithms?lab=" + a.id),
      })),
      ...modules.map((m) => ({
        title: m.name,
        sub: "RTL module · " + m.sourcePath,
        kind: "RTL",
        action: () => {
          select(m.id);
          navigate("/rtl?module=" + m.id);
        },
      })),
      ...functions.map((f) => ({
        title: f.name + "()",
        sub: f.path + ":" + f.line,
        kind: "Python",
        action: () => openSource(f.path, f.line),
      })),
      ...registers.map((r) => ({
        title: r.name + " " + r.offset,
        sub: r.description,
        kind: "寄存器",
        action: () => openSource(r.path, r.line),
      })),
      ...modules.flatMap((m) =>
        m.ports.map((p) => ({
          title: p.name,
          sub: m.name + " · " + p.direction + " " + p.width,
          kind: "信号",
          action: () => openSource(m.sourcePath, p.line),
        })),
      ),
      ...sources
        .filter((s) => s.snapshot)
        .map((s) => ({
          title: s.name,
          sub: s.path,
          kind:
            s.extension === ".md"
              ? "文档"
              : s.name.startsWith("tb_")
                ? "TB"
                : "文件",
          action: () => openSource(s.path),
        })),
    ],
    [modules, functions, registers, sources],
  );
  const results = query.trim()
    ? records
        .filter((r) =>
          (r.title + " " + r.sub).toLowerCase().includes(query.toLowerCase()),
        )
        .slice(0, 60)
    : records.slice(0, 8);
  return (
    <div
      className="modal-backdrop search-backdrop"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) close();
      }}
    >
      <div
        className="search-modal"
        role="dialog"
        aria-modal="true"
        aria-label="全局工程搜索"
      >
        <div className="search-header">
          <Search size={22} />
          <input
            ref={input}
            aria-label="全局搜索内容"
            placeholder="搜索 module、函数、信号、寄存器或文档…"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Escape") close();
              if (e.key === "Enter" && results[0]) {
                results[0].action();
                close();
              }
            }}
          />
          <button aria-label="关闭搜索" className="icon-button" onClick={close}>
            <X size={18} />
          </button>
        </div>
        <div className="search-results">
          {results.map((r, i) => (
            <button
              key={i}
              onClick={() => {
                r.action();
                close();
              }}
            >
              <Badge tone="gray">{r.kind}</Badge>
              <div>
                <strong>{r.title}</strong>
                <small>{r.sub}</small>
              </div>
              <ChevronRight size={15} />
            </button>
          ))}
          {!results.length && <p className="empty">没有找到匹配项</p>}
        </div>
        <footer>Enter 打开首项 · Esc 关闭 · 最多显示 60 项</footer>
      </div>
    </div>
  );
}
function Shell({ data }: { data: ProjectData }) {
  const [selected, setSelected] = useState<string | null>(null);
  const [inspected, setInspected] = useState<
    GraphItem | (GraphLink & { title: string }) | null
  >(null);
  const [locked, setLocked] = useState(false);
  const [source, setSource] = useState<{ path: string; line: number } | null>(
    null,
  );
  const [search, setSearch] = useState(false);
  const [theme, setTheme] = useState(
    localStorage.getItem("eventhdr-theme") ?? "light",
  );
  const workspace = useWorkspace();
  const location = useLocation();
  const main = useRef<HTMLElement>(null);
  const previousRoute = useRef(location.pathname + location.search);
  const current =
    navigation.find((n) => n.path === location.pathname) ?? navigation[0];
  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    localStorage.setItem("eventhdr-theme", theme);
  }, [theme]);
  useEffect(() => {
    main.current?.scrollTo({ top: 0 });
    if (
      previousRoute.current !== location.pathname + location.search &&
      !locked
    ) {
      setSelected(null);
      setInspected(null);
    }
    previousRoute.current = location.pathname + location.search;
  }, [location.pathname, location.search, locked]);
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        setSearch((v) => !v);
      }
      if (e.key === "Escape") setSearch(false);
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, []);
  const select = (id: string | null) => {
    if (locked) return;
    setSelected(id);
    setInspected(null);
    if (id) workspace.showInspector();
  };
  const inspect = (
    object: GraphItem | (GraphLink & { title: string }) | null,
  ) => {
    if (locked) return;
    setInspected(object);
    if (object) {
      setSelected("source" in object ? null : (object.module ?? object.id));
      workspace.showInspector(true);
    }
  };
  const value = {
    ...data,
    selected,
    select,
    inspected,
    inspect,
    locked,
    toggleLock: () => setLocked((v) => !v),
    openSource: (path: string, line = 1) => setSource({ path, line }),
    theme,
  };
  return (
    <Context.Provider value={value}><GraphPreviewProvider>
      <div
        className={`app-shell workspace-v2 ${workspace.layout.mode === "focus" ? "focus-mode" : ""}`}
      >
        <header className="topbar">
          <div className="topbar-crumb">
            <span>EventHDR-FPGA</span>
            <ChevronRight size={14} />
            <strong>{current.label}</strong>
          </div>
          <div className="topbar-actions">
            <button
              className="global-search-button"
              onClick={() => setSearch(true)}
            >
              <Search size={16} />
              <span>搜索工程…</span>
              <kbd>Ctrl K</kbd>
            </button>
            <button
              aria-label="切换主题"
              title="切换深浅主题"
              className="icon-button"
              onClick={() => setTheme(theme === "dark" ? "light" : "dark")}
            >
              {theme === "dark" ? <Sun size={19} /> : <Moon size={19} />}
            </button>
            {workspace.controls}
          </div>
        </header>
        <WorkspaceBody
          workspace={workspace}
          navigation={
            <aside className="sidebar">
              <Link to="/" className="brand">
                <div className="brand-mark">
                  <CircuitBoard size={24} />
                </div>
                <div>
                  <strong>
                    EventHDR<span>-FPGA</span>
                  </strong>
                  <small>ENGINEERING EXPLORER</small>
                </div>
              </Link>
              <div className="workspace-label">
                <span>工程工作区</span>
                <Badge tone="gray">LOCAL</Badge>
              </div>
              <nav>
                {navigation.map((n, i) => (
                  <div key={n.path}>
                    {[5, 8].includes(i) && <div className="nav-divider" />}
                    <NavLink
                      to={n.path}
                      end={n.path === "/"}
                      title={n.label}
                      aria-label={n.label}
                    >
                      <n.icon size={18} />
                      <div>
                        <strong>{n.label}</strong>
                        <small>{n.en}</small>
                      </div>
                    </NavLink>
                  </div>
                ))}
              </nav>
            </aside>
          }
          inspector={
            <>
              <div className="inspector-workspace-bar">
                {workspace.detailsControls}
              </div>
              <ModuleDetails />
            </>
          }
        >
          <main className="main-content" ref={main}>
            <ErrorBoundary key={location.pathname}>
              <Routes>
                <Route path="/" element={<Overview />} />
                <Route path="/flow" element={<DataFlow />} />
                <Route path="/system" element={<SystemArchitecture />} />
                <Route path="/ip" element={<IPArchitecture />} />
                <Route path="/rtl" element={<RTLExplorer />} />
                <Route
                  path="/details/:id"
                  element={
                    <div className="standalone-details">
                      <ModuleDetails standalone />
                    </div>
                  }
                />
                <Route path="/algorithms" element={<AlgorithmLab />} />
                <Route path="/data" element={<DataExplorer />} />
                <Route path="/memory" element={<MemoryArchitecture />} />
                <Route path="/verification" element={<Verification />} />
                <Route path="/performance" element={<Performance />} />
                <Route path="/project" element={<ProjectMap />} />
                <Route
                  path="*"
                  element={
                    <div className="empty">
                      <h1>页面未找到</h1>
                      <Link to="/">返回项目总览</Link>
                    </div>
                  }
                />
              </Routes>
            </ErrorBoundary>
            <div className="page-footer">
              <BookOpen size={14} />
              <span>
                EventHDR-FPGA Explorer · 实际源码 / 教学模型 / 历史记录分别标注
              </span>
            </div>
          </main>
        </WorkspaceBody>
      </div>
      {search && <GlobalSearch close={() => setSearch(false)} />}
      {source && (
        <SourceViewer target={source} onClose={() => setSource(null)} />
      )}
    </GraphPreviewProvider></Context.Provider>
  );
}
export default function App() {
  const [data, setData] = useState<ProjectData | null>(null),
    [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    const names = [
      "project",
      "modules",
      "source-index",
      "functions",
      "registers",
      "testbenches",
      "preview-index",
      "datasets",
    ];
    Promise.all(
      names.map((n) =>
        fetch("/generated/" + n + ".json").then((r) => {
          if (!r.ok)
            throw new Error(n + " 加载失败；请先运行 npm run refresh-data");
          return r.json();
        }),
      ),
    )
      .then(
        ([
          project,
          modules,
          sources,
          functions,
          registers,
          testbenches,
          datasets,
          manifests,
        ]) => {
          if (active)
            setData({
              project,
              modules,
              sources,
              functions,
              registers,
              testbenches,
              datasets,
              manifests,
            });
        },
      )
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, []);
  return error ? (
    <div className="boot">
      <CircuitBoard size={40} />
      <h1>工程数据未就绪</h1>
      <p>{error}</p>
      <code>npm run refresh-data</code>
    </div>
  ) : data ? (
    <BrowserRouter>
      <Shell data={data} />
    </BrowserRouter>
  ) : (
    <div className="boot">
      <CircuitBoard size={42} />
      <h1>EventHDR-FPGA Explorer</h1>
      <p>加载工程索引…</p>
    </div>
  );
}
