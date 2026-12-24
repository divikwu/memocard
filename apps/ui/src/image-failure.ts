import { isLocalWeb } from './client-mode';
import { vaultReadReady } from './web-connection';

// Only expose known codes. File errors and bridge messages can include private paths.
const knownCodes = [
  'LINK_NOT_FOUND', 'AMBIGUOUS_LINK', 'SCAN_INCOMPLETE', 'FILE_NOT_FOUND', 'FILE_PENDING',
  'UNAUTHORIZED', 'WEB_UNAUTHORIZED', 'VAULT_CHANGED', 'BRIDGE_UNAVAILABLE', 'WEB_UNAVAILABLE',
  'TIMEOUT', 'PREVIEW_LIMIT', 'INVALID_RESPONSE', 'INVALID_ATTACHMENT', 'PATH_NOT_ALLOWED',
] as const;

export type ImageFailure = {
  message?: string;
  onRecovery?: (retry: () => void) => () => void;
  stage: 'resolve' | 'dimensions' | 'preview' | 'decode';
  code: typeof knownCodes[number] | `HTTP_${number}` | 'UNKNOWN';
};

function failureCode(error: unknown): ImageFailure['code'] {
  if (error instanceof DOMException) {
    if (error.name === 'NotFoundError') return 'FILE_NOT_FOUND';
    if (error.name === 'NotAllowedError' || error.name === 'SecurityError') return 'UNAUTHORIZED';
    if (error.name === 'NotReadableError') return 'FILE_PENDING';
  }
  const code = error && typeof error === 'object' && 'code' in error ? error.code : undefined;
  return knownCodes.find(value => value === code) ?? 'UNKNOWN';
}

export function imageFailure(stage: ImageFailure['stage'], error?: unknown): ImageFailure {
  return describeFailure(stage, failureCode(error));
}

function onRecovery(retry: () => void) {
  window.addEventListener(vaultReadReady, retry, { once: true });
  return () => window.removeEventListener(vaultReadReady, retry);
}

export function describeFailure(stage: ImageFailure['stage'], code: ImageFailure['code']): ImageFailure {
  const recoverable = ['BRIDGE_UNAVAILABLE', 'SCAN_INCOMPLETE', 'UNAUTHORIZED', 'WEB_UNAUTHORIZED'].includes(code);
  return { stage, code, message: message(code), onRecovery: recoverable ? onRecovery : undefined };
}

function message(code: ImageFailure['code']) {
  switch (code) {
    case 'PREVIEW_LIMIT': return '当前设备暂时无法预览此图片';
    case 'LINK_NOT_FOUND': case 'FILE_NOT_FOUND': return '未找到对应图片，请检查链接';
    case 'AMBIGUOUS_LINK': return '有多张同名图片，请使用完整路径';
    case 'SCAN_INCOMPLETE': return '笔记库仍在读取';
    case 'FILE_PENDING': return isLocalWeb ? 'iCloud 图片正在下载，完成后可重试' : '图片尚不可读，请确认文件已下载';
    case 'WEB_UNAUTHORIZED': return '授权已失效，请重新打开本机 Web';
    case 'UNAUTHORIZED': return '请重新授权笔记文件夹';
    case 'BRIDGE_UNAVAILABLE': return '连接中断，请稍后重试';
    default: return '图片暂时无法显示';
  }
}
