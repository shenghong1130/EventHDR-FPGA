import { useEffect, useId, useRef, useState } from "react";
import type { ReactNode } from "react";
import { ArrowUpRight, Code2, Copy, FileCode2, X, Search } from "lucide-react";
import { Link } from "react-router-dom";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import remarkMath from "remark-math";
import rehypeKatex from "rehype-katex";
import Prism from "prismjs";
import "prismjs/components/prism-python";
import "prismjs/components/prism-verilog";
import "prismjs/components/prism-tcl";
import "katex/dist/katex.min.css";
import { useProject } from "../context";
import { algorithmRoute } from "../data/catalog";

export function Badge({
  children,
  tone = "teal",
}: {
  children: ReactNode;
  tone?: string;
}) {
  return <span className={`badge ${tone}`}>{children}</span>;
}
export function Notice({ children }: { children: ReactNode }) {
  return <div className="notice">{children}</div>;
}
export function Section({
  title,
  aside,
  children,
}: {
  title: string;
  aside?: ReactNode;
  children: ReactNode;
}) {
  return (
    <section className="section">
      <div className="section-heading">
        <h2>{title}</h2>
        {aside}
      </div>
      {children}
    </section>
  );
}
export function NumberField({
  label,
  value,
  onChange,
  min = 0,
  max = 1e9,
  step = 1,
}: {
  label: string;
  value: number;
  onChange: (n: number) => void;
  min?: number;
  max?: number;
  step?: number;
}) {
  return (
    <label className="field">
      <span>{label}</span>
      <input
        type="number"
        value={value}
        min={min}
        max={max}
        step={step}
        onChange={(e) => {
          const n = Number(e.target.value);
          if (Number.isFinite(n))
            onChange(
              Math.max(
                min,
                Math.min(max, step >= 1 ? Math.round(n / step) * step : n),
              ),
            );
        }}
      />
    </label>
  );
}
export function SourceLink({
  path,
  line = 1,
  children,
}: {
  path: string;
  line?: number;
  children?: ReactNode;
}) {
  const { openSource } = useProject();
  return (
    <button className="source-link" onClick={() => openSource(path, line)}>
      <FileCode2 size={14} />
      {children ?? `${path.split("/").at(-1)} : ${line}`}
    </button>
  );
}
export function AlgorithmLinks({ ids }: { ids: string[] }) {
  return (
    <div className="chips">
      {ids.map((id) => (
        <Link key={id} className="chip" to={algorithmRoute(id)}>
          {id}
          <ArrowUpRight size={12} />
        </Link>
      ))}
    </div>
  );
}
function Mermaid({ code }: { code: string }) {
  const id = useId().replace(/:/g, "");
  const [svg, setSvg] = useState("");
  const [error, setError] = useState(false);
  useEffect(() => {
    let active = true;
    import("mermaid").then(async ({ default: m }) => {
      m.initialize({
        startOnLoad: false,
        securityLevel: "strict",
        theme:
          document.documentElement.dataset.theme === "dark"
            ? "dark"
            : "default",
        fontFamily: "Microsoft YaHei, sans-serif",
      });
      try {
        const r = await m.render("mermaid" + id, code);
        if (active) setSvg(r.svg);
      } catch {
        if (active) setError(true);
      }
    });
    return () => {
      active = false;
    };
  }, [code, id]);
  return error ? (
    <pre>{code}</pre>
  ) : (
    <div className="mermaid" dangerouslySetInnerHTML={{ __html: svg }} />
  );
}
export function Markdown({ text, path }: { text: string; path: string }) {
  const { sources, openSource } = useProject();
  return (
    <article className="markdown">
      <ReactMarkdown
        remarkPlugins={[remarkGfm, remarkMath]}
        rehypePlugins={[rehypeKatex]}
        components={{
          code({ className, children, ...props }) {
            const content = String(children).replace(/\n$/, "");
            if (className === "language-mermaid")
              return <Mermaid code={content} />;
            return (
              <code className={className} {...props}>
                {children}
              </code>
            );
          },
          a({ href, children }) {
            if (!href) return <span>{children}</span>;
            if (href.startsWith("#"))
              return (
                <a
                  href={href}
                  onClick={(e) => {
                    e.preventDefault();
                    const title = decodeURIComponent(href.slice(1));
                    const candidates = [
                      ...document.querySelectorAll(
                        ".markdown h1,.markdown h2,.markdown h3,.markdown h4",
                      ),
                    ];
                    candidates
                      .find(
                        (v) =>
                          (v.textContent ?? "")
                            .toLowerCase()
                            .replace(/[^\p{L}\p{N}\s-]/gu, "")
                            .replace(/\s/g, "-") === title,
                      )
                      ?.scrollIntoView({ block: "start" });
                  }}
                >
                  {children}
                </a>
              );
            if (!/^https?:/i.test(href)) {
              const resolved = new URL(
                href,
                "http://local/" + path,
              ).pathname.slice(1);
              const file = sources.find(
                (s) => s.path === decodeURIComponent(resolved),
              );
              return file ? (
                <button
                  className="source-link"
                  onClick={() => openSource(file.path)}
                >
                  {children}
                </button>
              ) : (
                <span title="引用目标未包含在交付包">
                  {children}（外部资料）
                </span>
              );
            }
            return (
              <a href={href} target="_blank" rel="noreferrer">
                {children}
              </a>
            );
          },
        }}
      >
        {text}
      </ReactMarkdown>
    </article>
  );
}
export function SourceViewer({
  target,
  onClose,
}: {
  target: { path: string; line: number };
  onClose: () => void;
}) {
  const { sources } = useProject();
  const [text, setText] = useState(""),
    [error, setError] = useState(""),
    [query, setQuery] = useState(""),
    [line, setLine] = useState(target.line),
    [raw, setRaw] = useState(false),
    [copied, setCopied] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    setText("");
    setError("");
    setLine(target.line);
    setRaw(false);
    const controller = new AbortController();
    const file = sources.find((s) => s.path === target.path);
    if (!file?.snapshot) {
      setError("此资产没有前端文本快照；大型二进制请到数据浏览器查看预览。");
      return;
    }
    fetch("/generated/" + file.snapshot, { signal: controller.signal })
      .then((r) => r.json())
      .then((d) => setText(d.text))
      .catch((e) => {
        if (e.name !== "AbortError") setError("源码加载失败");
      });
    return () => controller.abort();
  }, [target, sources]);
  useEffect(() => {
    if (text && !raw && target.path.endsWith(".md")) return;
    box.current
      ?.querySelector(`[data-line="${line}"]`)
      ?.scrollIntoView({ block: "center" });
  }, [line, text, raw, target.path]);
  useEffect(() => {
    const listener = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    document.addEventListener("keydown", listener);
    return () => document.removeEventListener("keydown", listener);
  }, [onClose]);
  const lines = text.split("\n"),
    hits = query
      ? lines
          .map((s, i) =>
            s.toLowerCase().includes(query.toLowerCase()) ? i + 1 : 0,
          )
          .filter(Boolean)
      : [];
  const ext = target.path.split(".").at(-1);
  const lang =
    ext === "sv" || ext === "svh"
      ? "verilog"
      : ext === "py"
        ? "python"
        : ext === "tcl" || ext === "xdc"
          ? "tcl"
          : "javascript";
  return (
    <div
      className="modal-backdrop"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div
        className="source-modal"
        role="dialog"
        aria-modal="true"
        aria-label="只读源码浏览器"
      >
        <header>
          <div>
            <Badge tone="gray">READ ONLY</Badge>
            <h2>{target.path.split("/").at(-1)}</h2>
            <small>{target.path}</small>
          </div>
          <button
            className="icon-button"
            aria-label="关闭源码"
            onClick={onClose}
          >
            <X />
          </button>
        </header>
        <div className="source-toolbar">
          <label className="search-input">
            <Search size={16} />
            <input
              aria-label="源码搜索"
              placeholder="在文件中查找…"
              value={query}
              onChange={(e) => {
                setQuery(e.target.value);
                setRaw(true);
                const i = lines.findIndex((s) =>
                  s.toLowerCase().includes(e.target.value.toLowerCase()),
                );
                if (i >= 0) setLine(i + 1);
              }}
            />
          </label>
          <span>{hits.length} 处</span>
          <button
            disabled={!hits.length}
            onClick={() => setLine(hits.find((v) => v > line) ?? hits[0])}
          >
            下一处
          </button>
          <label>
            行号{" "}
            <input
              className="line-input"
              aria-label="跳转行号"
              type="number"
              min={1}
              max={lines.length}
              value={line}
              onChange={(e) => {
                setRaw(true);
                setLine(
                  Math.max(1, Math.min(lines.length, Number(e.target.value))),
                );
              }}
            />
          </label>
          <button
            onClick={() => {
              const i = lines.findIndex((s) => /\bmodule\s|^def\s/.test(s));
              setRaw(true);
              setLine(i + 1);
            }}
          >
            声明
          </button>
          <button
            onClick={() => {
              const i = lines.findIndex((s) =>
                /typedef enum|case\s*\(|localparam.*S_/.test(s),
              );
              setRaw(true);
              if (i >= 0) setLine(i + 1);
            }}
          >
            状态机
          </button>
          <button
            onClick={() => {
              navigator.clipboard
                .writeText(
                  lines.slice(Math.max(0, line - 3), line + 8).join("\n"),
                )
                .then(() => {
                  setCopied(true);
                  setTimeout(() => setCopied(false), 2000);
                })
                .catch(() => setError("剪贴板不可用，请选中源码复制。"));
            }}
          >
            <Copy size={14} />
            {copied ? "已复制附近代码" : "复制片段"}
          </button>
          {ext === "md" && (
            <button onClick={() => setRaw(!raw)}>
              {raw ? "阅读文档" : "查看原文"}
            </button>
          )}
        </div>
        <div className="source-body" ref={box}>
          {error ? (
            <Notice>{error}</Notice>
          ) : !text ? (
            <p>正在加载只读快照…</p>
          ) : ext === "md" && !raw ? (
            <Markdown text={text} path={target.path} />
          ) : (
            <div className="code-lines">
              {lines.map((v, i) => (
                <div
                  key={i}
                  data-line={i + 1}
                  className={`code-line ${line === i + 1 ? "active" : ""} ${query && v.toLowerCase().includes(query.toLowerCase()) ? "hit" : ""}`}
                >
                  <button onClick={() => setLine(i + 1)}>{i + 1}</button>
                  <code
                    dangerouslySetInnerHTML={{
                      __html: Prism.highlight(
                        v,
                        Prism.languages[lang] ?? Prism.languages.javascript,
                        lang,
                      ),
                    }}
                  />
                </div>
              ))}
            </div>
          )}
        </div>
        <footer>
          <Code2 size={14} />
          静态只读快照 · 行号对应原始文件 · {lines.length} 行
        </footer>
      </div>
    </div>
  );
}
