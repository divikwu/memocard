import type { ReactElement } from "react";
import type { Components } from "react-markdown";
import { MarkdownContent, type MarkdownContentProps } from "../../src/markdown-content";
import { MermaidContent, VaultImage } from "./NoteMedia";

export { MermaidContent, VaultImage, ImageViewer } from "./NoteMedia";
export type { VaultImageProps } from "./NoteMedia";

function renderImage(interactive: boolean, body = true): Components["img"] {
  return ({ node, src, alt, width, height }) => {
    const image = typeof src === "string" && src ? <VaultImage body={body} source={src} alt={alt ?? "笔记图片"} loading="lazy" width={width} height={height} interactive={interactive} /> : <span className="blocked-image">{alt || "图片"} · 仅显示笔记库中的图片</span>;
    const caption = String(node?.properties.dataImageCaption ?? "").trim();
    return caption ? <span className="note-captioned-image">{image}<span className="note-image-caption">{caption}</span></span> : image;
  };
}
const imageRenderer = renderImage(true);
const readonlyImageRenderer = renderImage(false);
const compactImageRenderer = renderImage(false, false);
function renderPre(interactive: boolean): Components["pre"] {
  return ({ children }) => {
    const code = children as ReactElement<{ className?: string; children?: string }>;
    return code?.props?.className === "language-mermaid" ? <MermaidContent interactive={interactive} source={String(code.props.children ?? "").replace(/\n$/, "")}><pre>{children}</pre></MermaidContent> : <pre>{children}</pre>;
  };
}
const preRenderer = renderPre(true);
const previewPreRenderer = renderPre(false);
const compactTableRenderer: Components["table"] = ({ children }) => <div className="typeset-scroll" tabIndex={-1}><table>{children}</table></div>;
const compactPreRenderer: Components["pre"] = ({ children }) => <pre tabIndex={-1}>{children}</pre>;
const compactTaskRenderer: Components["input"] = ({ checked }) => <span className="note-task-indicator" aria-hidden="true" data-checked={checked === true} />;

export function NoteMarkdown({ compact = false, interactive = true, ...props }: Pick<MarkdownContentProps, "body" | "notePath" | "onError" | "omitImages"> & { compact?: boolean; interactive?: boolean }) {
  return <div className="markdown typeset typeset-memocard ui-note-markdown" data-compact={compact || undefined}>
    <MarkdownContent {...props} interactive={interactive} components={interactive ? { img: imageRenderer, pre: preRenderer } : { img: compact ? compactImageRenderer : readonlyImageRenderer, pre: compact ? compactPreRenderer : previewPreRenderer, table: compactTableRenderer, ...(compact && {input: compactTaskRenderer}) }} />
  </div>;
}
