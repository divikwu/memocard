import { Suspense, useEffect, useRef, useState, type DragEventHandler } from "react";
import { recoverableLazy } from "../components/recoverable-lazy";
import { isBrowserVault, isLocalWeb } from "../../src/client-mode";
import { useNoteImage } from "../../src/use-note-image";
import { Button } from "../components/button";
import { ActionGroup, useMobileActionGroup } from "../components/action-group";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../components/tabs";
import { HugeiconsIcon } from "@hugeicons/react";
import SourceCodeIcon from "@hugeicons/core-free-icons/SourceCodeIcon";
import GitBranchIcon from "@hugeicons/core-free-icons/GitBranchIcon";
import Layout2RowIcon from "@hugeicons/core-free-icons/Layout2RowIcon";
import "./note-content.css";

export type VaultImageProps = { source: string; alt: string; body?: boolean; width?: string | number; height?: string | number; loading?: "lazy"; interactive?: boolean; onDragStart?: DragEventHandler<HTMLImageElement> };

export function VaultImage({ source, alt, body = false, width, height, loading, interactive = true, onDragStart }: VaultImageProps) {
  const responsive = body && (isLocalWeb || isBrowserVault) && /^(?:memocard-resolve:|memocard-asset:\/\/vault\/|\/api\/assets\/)/.test(source);
  const { ref: image, state, failure, resolvedSource, dimensions, onLoaded, onFailed, retry } = useNoteImage(source, responsive ? 'body' : loading === 'lazy');
  const [open, setOpen] = useState(false);
  const dragged = useRef(false);
  const live = (resolvedSource ?? source).endsWith(".livephoto/cover.jpg");
  const failed = body && state === "failed";
  const visual = <>
    <img ref={image} src={responsive || source.startsWith("memocard-resolve:") || isBrowserVault ? undefined : source} alt={alt} loading={dimensions ? undefined : loading} width={width ?? dimensions?.width} height={height ?? (width && dimensions ? Math.round(Number(width) * dimensions.height / dimensions.width) || undefined : dimensions?.height)} draggable={!failed && !!onDragStart} onPointerDown={() => { dragged.current = false; }} onDragStart={onDragStart ? event => { onDragStart(event); dragged.current = !event.defaultPrevented; } : undefined} onLoad={onLoaded} onError={onFailed} />
    {live && interactive && !failed && <span className="note-live-badge" aria-hidden="true">▶ 实况</span>}
    {state === "loading" && <span className="sr-only">正在读取图片…</span>}
    {!body && state === "failed" && <span className="note-image-message">图片暂时无法读取</span>}
  </>;
  const frame = {
    className: "ui-note-image", "data-image-state": state, "data-image-width": Boolean(width) || undefined,
    "data-image-sized": Boolean((width && height) || dimensions) || undefined, "aria-hidden": failed || undefined,
  };
  const picture = interactive
    ? <Button {...frame} variant="ghost" type="button" disabled={body && state !== "loaded"}
        aria-label={live ? `播放实况照片 ${alt}`.trim() : alt ? `查看大图 ${alt}` : "查看大图"} aria-busy={state === "loading"}
        onClick={event => { event.stopPropagation(); if (!dragged.current || event.detail === 0) setOpen(true); }}>{visual}</Button>
    : <span {...frame}>{visual}</span>;
  const retryButton = interactive && state === "failed" && failure?.code !== "PREVIEW_LIMIT" && <Button type="button" variant={body ? "outline" : "ghost"} size="sm"
    aria-label={`重试读取图片 ${alt}`.trim()} onClick={event => { event.stopPropagation(); retry(); }}>重试</Button>;
  return <>
    {body ? <span className="note-image-slot" data-image-error={failure?.code} data-image-stage={failure?.stage}>
      {picture}
      {failure && <span className="note-image-failure" contentEditable={false}>
        <span className="note-image-message" role="status">{failure.message ?? "图片暂时无法显示"}</span>
        {retryButton}
      </span>}
    </span> : <>{picture}{retryButton}</>}
    {open && <ImageViewer origin={responsive ? image.current : undefined} source={resolvedSource ?? source} alt={alt || "笔记图片"} onClose={() => setOpen(false)} />}
  </>;
}

const MediaViewer = recoverableLazy(() => import("./NoteMediaViewer"), "查看器");

export function ImageViewer(props: { origin?: HTMLImageElement | null; source: string; alt: string; onClose: () => void }) {
  const [Viewer, setViewer] = useState<typeof MediaViewer>();
  useEffect(() => {
    let active = true;
    void import("./NoteMediaViewer").then(module => {
      if (active) setViewer(() => module.default);
    }, () => { if (active) setViewer(() => MediaViewer); });
    return () => { active = false; };
  }, []);
  return Viewer && <Suspense fallback={null}><Viewer {...props} closeLabel="关闭图片" /></Suspense>;
}

function Diagram({ svg, enlarged = false }: { svg: string; enlarged?: boolean }) {
  const element = useRef<HTMLSpanElement>(null);
  useEffect(() => {
    const host = element.current!;
    const root = host.shadowRoot ?? host.attachShadow({ mode: "open" });
    root.innerHTML = `<style>:host{display:block}svg{display:block;width:auto;height:auto;max-width:none;max-height:${enlarged ? "70dvh" : "420px"}}</style>${svg}`;
  }, [svg, enlarged]);
  return <span ref={element} role="img" aria-label="Mermaid 图表" />;
}

function MermaidDiagram({ source, interactive = true }: { source: string; interactive?: boolean }) {
  const [result, setResult] = useState<{ source: string; svg?: string; failed?: boolean }>();
  const [open, setOpen] = useState(false);
  useEffect(() => {
    let disposed = false;
    const timer = window.setTimeout(() => {
      void import("../../src/render-note-diagram").then(({ renderNoteDiagram }) => {
        if (!disposed) setResult({ source, svg: renderNoteDiagram(source) });
      }).catch(() => { if (!disposed) setResult({ source, failed: true }); });
    }, 180);
    return () => { disposed = true; window.clearTimeout(timer); };
  }, [source]);
  const current = result?.source === source ? result : undefined;
  return <div className="note-mermaid-diagram">
    {current?.svg ? <div className="note-diagram-scroll" role="region" aria-label="Mermaid 图形预览，可横向滚动" tabIndex={interactive ? 0 : -1}>
      {interactive ? <Button variant="ghost" className="note-diagram-trigger" aria-label="放大 Mermaid 图表" onClick={() => setOpen(true)}><Diagram svg={current.svg} /></Button> : <Diagram svg={current.svg} />}
    </div> : <p className="text-sm text-secondary" role={current?.failed ? "alert" : "status"}>{current?.failed ? "暂时无法预览，请检查语法或图表类型。源码已保留。" : "正在生成图表预览…"}</p>}
    {open && current?.svg && <Suspense fallback={null}>
      <MediaViewer alt="Mermaid 图表" closeLabel="关闭图表" onClose={() => setOpen(false)}>
        <div className="note-diagram-enlarged" role="region" aria-label="Mermaid 大图，可滚动" tabIndex={0}><Diagram svg={current.svg} enlarged /></div>
      </MediaViewer>
    </Suspense>}
  </div>;
}

const mermaidModes = [
  { value: "source", label: "仅源码", icon: SourceCodeIcon },
  { value: "preview", label: "仅图形", icon: GitBranchIcon },
  { value: "both", label: "源码与图形", icon: Layout2RowIcon },
] as const;

export function MermaidContent({ source, children, interactive = true }: { source: string; children: React.ReactNode; interactive?: boolean }) {
  const [mode, setMode] = useState("both");
  const grouped = useMobileActionGroup();
  if (!interactive) return <div className="ui-note-mermaid">{children}<MermaidDiagram source={source} interactive={false} /></div>;
  const modes = <TabsList contentEditable={false} aria-label="Mermaid 显示模式">
    {mermaidModes.map(({ value, label, icon }) => <TabsTrigger key={value} value={value} aria-label={label} data-ui-tooltip={label}><HugeiconsIcon icon={icon} strokeWidth={2} aria-hidden="true" /></TabsTrigger>)}
  </TabsList>;
  return <Tabs className="ui-note-mermaid" value={mode} onValueChange={setMode}>
    <div className="note-mermaid-toolbar" contentEditable={false}>
      <ActionGroup size={grouped ? "default" : "compact"} aria-label="Mermaid 操作">{modes}</ActionGroup>
    </div>
    <TabsContent className="note-mermaid-panel" value={mode} keepMounted>
      <div className="note-mermaid-source" hidden={mode === "preview"}>{children}</div>
      <div contentEditable={false} hidden={mode === "source"}><MermaidDiagram source={source} /></div>
    </TabsContent>
  </Tabs>;
}
