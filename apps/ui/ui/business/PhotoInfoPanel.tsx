import { useEffect, useState } from 'react';
import { PhotoLocation } from './PhotoLocation';
import { loadPhotoInfo, photoError, photoRows, type ViewerPhotoInfo } from '../../src/photo-info';
import { StaleBodyImage, verifyViewerAsset } from '../../src/body-image';
import { isBrowserVault } from '../../src/client-mode';
import { Button } from '../components/button';

function PhotoCards({ info, thumbnail, retry }: { info: ViewerPhotoInfo; thumbnail?: string; retry: () => void }) {
  const { camera, date, lens, originalLens, file, exposure, still, paired, message } = photoRows(info);
  const badges = <>{info.format && <small>{info.format}</small>}{info.live && <small>实况</small>}</>;
  const hasIdentity = date || info.filename;
  return <>
    <div className="photo-info-card">
      {hasIdentity && <div className="photo-info-heading">
        <div>
          {date && <time title={[info.capturedAt, info.offset].filter(Boolean).join(' ')}>{date}</time>}
          {info.filename && <div>{info.filename}</div>}
        </div>
        {!camera && badges}
      </div>}
      {(camera || (!hasIdentity && (info.format || info.live))) && <div className="photo-info-heading">
        {camera && <div>{camera}</div>}{badges}
      </div>}
      {(lens || file || still || paired) && <div className="photo-specs">
        {originalLens || info.focalLength ? <details>
          <summary>{lens}</summary>
          {originalLens && <p>{originalLens}</p>}
          {!!info.focalLength && <p>实际焦距 {Number(info.focalLength.toFixed(3))} mm</p>}
        </details> : lens && <p>{lens}</p>}
        {file && <p>{file}</p>}
        {(still || paired) && <p className="photo-resources">
          {still && <span>{still}</span>}{still && paired && ' · '}{paired && <span>{paired}</span>}
        </p>}
      </div>}
      {!!exposure.length && <div className="photo-exposure">{exposure.map(value => <span key={String(value)}>{value}</span>)}</div>}
      {message && <div><p>{message}</p>{info.issue === 'unreadable' && <Button onClick={retry}>重试</Button>}</div>}
    </div>
    <PhotoLocation info={info} thumbnail={thumbnail} />
    {info.supplementHash && <div className="photo-info-card"><div>
      <p>已从系统相册补全</p>{info.originalFilename && <p>原文件名 {info.originalFilename}</p>}
    </div></div>}
    {info.supplementUnavailable && <div className="photo-info-card"><div>
      <p>暂时无法应用补全记录，当前仅显示附件信息。</p><Button onClick={retry}>重试</Button>
    </div></div>}
  </>;
}

export function PhotoInfoPanel({ source, binding, version, thumbnail }: { source: string; thumbnail?: string; binding?: string; version?: string | number }) {
  const [result, setResult] = useState<ViewerPhotoInfo | string | StaleBodyImage>();
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    async function read() {
      const info = await loadPhotoInfo(source, binding, version);
      // Metadata is read by path. Check the displayed snapshot again before showing it.
      if (version !== undefined && binding && !signal.aborted) {
        await verifyViewerAsset({ source, version, binding: isBrowserVault ? binding : null }, signal);
      }
      if (!signal.aborted) setResult(info);
    }
    void read().catch(error => {
      if (!signal.aborted) setResult(error instanceof StaleBodyImage ? error : photoError(error));
    });
    return () => controller.abort();
  }, [source, binding, version, attempt]);
  function retry() {
    setResult(undefined);
    setAttempt(value => value + 1);
  }
  return <div className="photo-info" aria-live="polite">
    {result instanceof StaleBodyImage ? <div className="photo-info-card"><div role="status">图片或笔记库授权已变更，请关闭后重新打开。</div></div>
      : typeof result === 'object' ? <PhotoCards info={result} thumbnail={thumbnail} retry={retry} />
      : <div className="photo-info-card"><div role="status">{result ?? '正在读取照片信息…'}
          {result && <Button variant="outline" onClick={retry}>重试</Button>}
        </div></div>}
  </div>;
}
