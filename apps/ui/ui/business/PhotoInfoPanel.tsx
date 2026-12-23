import { useEffect, useState } from 'react';
import type { PhotoInfo } from '@memocard/contracts';
import { loadPhotoInfo, photoError, photoRows } from '../../src/photo-info';
import { request } from '../../src/bridge';
import { StaleBodyImage, verifyViewerAsset } from '../../src/body-image';
import { isBrowserVault } from '../../src/client-mode';
import { Button } from '../components/button';

function LocationCard({ info: { place, latitude, longitude } }: { info: PhotoInfo }) {
  if (latitude === undefined || longitude === undefined) {
    return place ? <div className="photo-info-card"><div>{place}</div></div> : null;
  }
  const coordinates = latitude.toFixed(6) + ', ' + longitude.toFixed(6);
  return <div className="photo-info-card">
    <details>
      <summary>{place ?? '查看拍摄坐标'}</summary>
      <div>{coordinates}</div>
      <p>打开地图会将此坐标发送给 Apple 地图。</p>
      <Button variant="outline" onClick={() => void request('openExternal', {
        url: 'https://maps.apple.com/?ll=' + latitude + ',' + longitude + '&q=' + encodeURIComponent('拍摄地点'),
      })}>在地图中查看</Button>
    </details>
  </div>;
}

function PhotoCards({ info, retry }: { info: PhotoInfo; retry: () => void }) {
  const { camera, date, lens, file, exposure, paired, message } = photoRows(info);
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
      {(lens || file || paired) && <div>
        {info.focalLength ? <details><summary>{lens}</summary>实际焦距 {Number(info.focalLength.toFixed(3))} mm</details> : lens && <p>{lens}</p>}
        {file && <p>{file}</p>}{paired && <p>{paired}</p>}
      </div>}
      {!!exposure.length && <div className="photo-exposure">{exposure.map(value => <span key={String(value)}>{value}</span>)}</div>}
      {message && <div><p>{message}</p>{info.issue === 'unreadable' && <Button onClick={retry}>重试</Button>}</div>}
    </div>
    {info.supplementHash && <div className="photo-info-card"><div>
      <p>已从系统相册补全</p>{info.originalFilename && <p>原文件名 {info.originalFilename}</p>}
    </div></div>}
    {info.supplementUnavailable && <div className="photo-info-card"><div>
      <p>暂时无法应用补全记录，当前仅显示附件信息。</p><Button onClick={retry}>重试</Button>
    </div></div>}
    <LocationCard info={info} />
  </>;
}

export function PhotoInfoPanel({ source, binding, version }: { source: string; binding?: string; version?: string | number }) {
  const [result, setResult] = useState<PhotoInfo | string | StaleBodyImage>();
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
      : typeof result === 'object' ? <PhotoCards info={result} retry={retry} />
      : <div className="photo-info-card"><div role="status">{result ?? '正在读取照片信息…'}
          {result && <Button variant="outline" onClick={retry}>重试</Button>}
        </div></div>}
  </div>;
}
