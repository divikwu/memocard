import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { getBrowserVaultBinding, readBrowserAsset } from "../../src/browser-runtime";
import { isBrowserVault } from "../../src/client-mode";
import { ZoomablePhoto } from './ZoomablePhoto';
import { bodyAssets, releaseImageURL, retainImageURL } from '../../src/body-image';
import { Button } from "../components/button";
import { bindNoteImage } from "../../src/note-image";
import { ActionGroup, useMobileActionGroup } from "../components/action-group";
import { CloseIcon } from "../icons";
import { Dialog, DialogClose, DialogContent, DialogTitle } from "../components/dialog";

import { HugeiconsIcon } from '@hugeicons/react';
import InformationCircleIcon from '@hugeicons/core-free-icons/InformationCircleIcon';
import { useTagVaultBinding } from '../../src/TagColorProvider';
import { PhotoInfoPanel } from './PhotoInfoPanel';
import { useIsMobile } from '../../src/hooks/use-mobile';
import { Drawer, DrawerClose, DrawerContent, DrawerHeader, DrawerTitle } from '../components/drawer';
import "./note-viewer.css";

function ViewerActions({ label, children }: { label: string; children?: ReactNode }) {
  const grouped = useMobileActionGroup();
  const close = <DialogClose render={<Button variant={grouped ? "ghost" : "outline"} size={grouped ? "icon" : "icon-lg"} aria-label={label} />}><CloseIcon aria-hidden="true" /></DialogClose>;
  return grouped
    ? <ActionGroup className="note-viewer-actions" aria-label="查看器操作">{children}{close}</ActionGroup>
    : <div className="note-viewer-actions">{children}{close}</div>;
}

export default function NoteMediaViewer({ source, origin, alt, closeLabel, onClose, children }: {
  source?: string; origin?: HTMLImageElement | null; alt: string; closeLabel: string; onClose: () => void; children?: ReactNode;
}) {
  return <Dialog open onOpenChange={open => { if (!open) onClose(); }}>
    <DialogContent className="ui-note-viewer" data-photo={source ? '' : undefined} aria-describedby={undefined} showCloseButton={false}
      onClick={event => { if (event.target === event.currentTarget) onClose(); }}>
      <DialogTitle className="sr-only">{alt}</DialogTitle>
      {source ? <PhotoStage source={source} origin={origin} alt={alt} closeLabel={closeLabel} onClose={onClose} />
        : <><ViewerActions label={closeLabel} />{children}</>}
    </DialogContent>
  </Dialog>;
}

function PhotoStage({ source, origin, alt, closeLabel, onClose }: {
  source: string; origin?: HTMLImageElement | null; alt: string; closeLabel: string; onClose: () => void;
}) {
  const binding = useTagVaultBinding() ?? getBrowserVaultBinding() ?? undefined;
  const mobile = useIsMobile();
  const grouped = useMobileActionGroup();
  const closeInfo = <DrawerClose render={<Button variant="ghost" size="icon" aria-label="关闭照片信息" />}>
    <CloseIcon aria-hidden="true" />
  </DrawerClose>;
  const [showInfo, setShowInfo] = useState(false);
  const stage = useRef<HTMLDivElement>(null);
  const version = origin ? bodyAssets.get(origin)?.version : undefined;
  const photoKey = JSON.stringify([binding, source, version]);
  const [thumbnail, setThumbnail] = useState<{ key: string; url: string }>();
  function syncThumbnail() {
    const preview = stage.current?.querySelector<HTMLImageElement | HTMLVideoElement>('.note-viewer-image');
    const url = preview instanceof HTMLVideoElement ? preview.poster : preview?.currentSrc;
    setThumbnail(url ? { key: photoKey, url } : undefined);
  }
  function openInfo() {
    syncThumbnail();
    setShowInfo(true);
  }
  const toggle = useRef<HTMLButtonElement>(null);
  const touch = useRef<{x: number; y: number} | null>(null);
  let content: ReactNode;
  if (origin !== undefined) {
    const asset = origin && bodyAssets.get(origin);
    if (origin && asset && origin.complete && origin.naturalWidth && asset.source === source) {
      content = source.endsWith('.livephoto/cover.jpg')
        ? <LivePhotoPlayer key={source} cover={source} poster={origin.currentSrc} alt={alt} />
        : <ZoomablePhoto key={source + asset.version} origin={origin} alt={alt} />;
    } else content = <p role="status">{origin?.closest('[data-image-state="failed"]') ? '图片暂时无法读取，请关闭后重试。' : '正在读取图片…'}</p>;
  } else content = <ExpandedImage key={source} source={source} alt={alt} />;
  return <>
    <div ref={stage} className="photo-stage"
      onLoadCapture={showInfo ? syncThumbnail : undefined}
      onLoadedMetadata={showInfo ? syncThumbnail : undefined}
      onTouchStart={event => {
        const target = event.target as HTMLElement;
        touch.current = event.touches.length === 1 && !target.closest('button,video,[data-zoomed]')
          ? { x: event.touches[0].clientX, y: event.touches[0].clientY } : null;
      }}
      onTouchEnd={event => {
        if (!touch.current) return;
        const { clientX, clientY } = event.changedTouches[0];
        const dy = touch.current.y - clientY, dx = clientX - touch.current.x;
        touch.current = null;
        if (dy >= Math.max(60, 1.5 * Math.abs(dx))) openInfo();
      }}
      onClick={event => { if (event.target === event.currentTarget) onClose(); }}>
      <ViewerActions label={closeLabel}>
        <Button ref={toggle} className="photo-info-toggle" variant={grouped ? "ghost" : "outline"} size={grouped ? "icon" : "icon-lg"}
          aria-label="照片信息" aria-haspopup="dialog" aria-expanded={showInfo} onClick={openInfo}>
          <HugeiconsIcon icon={InformationCircleIcon} aria-hidden="true" />
        </Button>
      </ViewerActions>
      {content}
    </div>
    <Drawer open={showInfo} onOpenChange={setShowInfo} swipeDirection={mobile ? "down" : "right"} showSwipeHandle={mobile}>
      <DrawerContent className="photo-info-dialog" finalFocus={() => toggle.current} aria-describedby={undefined}>
        <DrawerHeader className="flex-row items-center justify-between gap-2 px-4 py-1 text-start md:pl-6 md:pr-3.5 md:pt-4 md:pb-0">
          <DrawerTitle className="min-w-0 text-base font-semibold md:text-xl md:font-medium">照片信息</DrawerTitle>
          {grouped ? <ActionGroup>{closeInfo}</ActionGroup> : closeInfo}
        </DrawerHeader>
        <PhotoInfoPanel thumbnail={thumbnail?.key === photoKey ? thumbnail.url : undefined} key={photoKey} binding={binding} source={source} version={version} />
      </DrawerContent>
    </Drawer>
  </>;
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
