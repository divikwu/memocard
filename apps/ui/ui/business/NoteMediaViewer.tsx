import { useEffect, useLayoutEffect, useState, type ReactNode } from "react";
import { getBrowserVaultBinding, readBrowserAsset } from "../../src/browser-runtime";
import { isBrowserVault } from "../../src/client-mode";
import { ZoomablePhoto } from './ZoomablePhoto';
import { bodyAssets, releaseImageURL, retainImageURL } from '../../src/body-image';
import { Button } from "../components/button";
import { bindNoteImage } from "../../src/note-image";
import { ActionGroup, useMobileActionGroup } from "../components/action-group";
import { CloseIcon } from "../icons";
import { Dialog, DialogClose, DialogContent, DialogTitle } from "../components/dialog";

import "./note-viewer.css";

function ViewerClose({ label }: { label: string }) {
  const grouped = useMobileActionGroup();
  const close = <DialogClose render={<Button variant={grouped ? "ghost" : "outline"} size={grouped ? "icon" : "icon-lg"} className={grouped ? undefined : "note-viewer-close"} aria-label={label} />}><CloseIcon aria-hidden="true" /></DialogClose>;
  return grouped ? <ActionGroup className="note-viewer-close" aria-label="查看器操作">{close}</ActionGroup> : close;
}

export default function NoteMediaViewer({ source, origin, alt, closeLabel, onClose, children }: {
  source?: string; origin?: HTMLImageElement | null; alt: string; closeLabel: string; onClose: () => void; children?: ReactNode;
}) {
  let content = children;
  if (origin !== undefined) {
    const asset = origin && bodyAssets.get(origin);
    if (origin && asset && origin.complete && origin.naturalWidth && asset.source === source) {
      content = source.endsWith('.livephoto/cover.jpg')
        ? <LivePhotoPlayer key={source} cover={source} poster={origin.currentSrc} alt={alt} />
        : <ZoomablePhoto key={source + asset.version} origin={origin} alt={alt} />;
    } else content = <p role="status">{origin?.closest('[data-image-state="failed"]') ? '图片暂时无法读取，请关闭后重试。' : '正在读取图片…'}</p>;
  } else if (source) content = <ExpandedImage key={source} source={source} alt={alt} />;
  return <Dialog open onOpenChange={open => { if (!open) onClose(); }}>
    <DialogContent className="ui-note-viewer" aria-describedby={undefined} showCloseButton={false} onClick={event => { if (event.target === event.currentTarget) onClose(); }}>
      <DialogTitle className="sr-only">{alt}</DialogTitle>
      <ViewerClose label={closeLabel} />
      {content}
    </DialogContent>
  </Dialog>;
}

function ExpandedImage({ source, alt }: { source: string; alt: string }) {
  const [result, setResult] = useState<{ url?: string; resolved?: string; failed?: boolean }>();
  useEffect(() => {
    const image = new Image();
    let resolved = source;
    image.onload = () => setResult({ url: image.src, resolved });
    image.onerror = () => setResult({ failed: true });
    const dispose = bindNoteImage(image, source, () => setResult({ failed: true }), { onResolved: url => { resolved = url; } });
    return () => { image.onload = null; image.onerror = null; dispose(); };
  }, [source]);
  if (!result?.url) return <p role={result?.failed ? "alert" : "status"}>{result?.failed ? "图片暂时无法读取，请检查文件是否可用。" : "正在读取图片…"}</p>;
  if (result.resolved?.endsWith(".livephoto/cover.jpg")) return <LivePhotoPlayer cover={result.resolved} poster={result.url} alt={alt} />;
  return <img className="note-viewer-image" src={result.url} alt={alt} />;
}

function LivePhotoPlayer({ cover, poster, alt }: { cover: string; poster: string; alt: string }) {
  useLayoutEffect(() => {
    retainImageURL(poster);
    return () => releaseImageURL(poster);
  }, [poster]);
  const [video, setVideo] = useState<string>();
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    const motion = cover.slice(0, -"cover.jpg".length) + "motion.mp4";
    let ownedURL: string | undefined;
    async function load() {
      let blob: Blob;
      if (isBrowserVault) {
        const prefix = "memocard-asset://vault/";
        const binding = getBrowserVaultBinding();
        if (!motion.startsWith(prefix) || !binding) throw new Error();
        const path = motion.slice(prefix.length).split("/").map(decodeURIComponent).join("/");
        blob = await readBrowserAsset(path, binding);
        if (getBrowserVaultBinding() !== binding) return;
      } else {
        if (!motion.startsWith("/api/assets/")) throw new Error();
        const response = await fetch(motion, { signal: controller.signal });
        if (!response.ok) throw new Error();
        blob = await response.blob();
      }
      if (!controller.signal.aborted) {
        ownedURL = URL.createObjectURL(blob);
        setVideo(ownedURL);
      }
    }
    void load().catch(() => { if (!controller.signal.aborted) setFailed(true); });
    return () => { controller.abort(); if (ownedURL) URL.revokeObjectURL(ownedURL); };
  }, [cover, attempt]);

  if (failed) return <>
    <img className="note-viewer-image" src={poster} alt={alt} />
    <div className="note-live-status"><span role="alert">实况视频暂时无法播放</span>
      <Button onClick={() => { setVideo(undefined); setFailed(false); setAttempt(value => value + 1); }}>重试</Button></div>
  </>;
  return <video className="note-viewer-image" aria-label={`实况照片 ${alt}`} poster={poster} src={video}
    controls playsInline onLoadedData={event => {
      const player = event.currentTarget;
      void player.play().catch(async error => {
        if (error.name === "NotAllowedError" && player.isConnected) {
          player.muted = true;
          await player.play().catch(() => { /* Native controls remain available. */ });
        }
      });
    }} onError={() => setFailed(true)} />;
}
