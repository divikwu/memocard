import type { BridgeRequest, BridgeResponse, PropertyChange } from "@memocard/contracts";
import { createId, parseId } from "./uuid";
import { isBrowserVault, isLocalWeb } from "./client-mode";
import { localWebReconnected } from "./web-connection";
import { browserTransport } from "./browser-runtime";
import { externalUrl } from "./urls";

export { isBrowserVault, isLocalWeb } from "./client-mode";

type Transport = (request: BridgeRequest, signal?: AbortSignal) => Promise<unknown>;
// Pickers wait for the user. Writes can still commit after a UI timeout, so keep
// the queue waiting for the actual reply.
const untimedOperations = new Set([
  "selectVault", "reauthorizeVault", "pickImage",
  "reviewProposal", "restoreRevision", "saveDraft", "saveNote", "updateNoteProperty", "setNoteCreatedAt", "renamePropertyLabel",
  "setPropertyLayout", "setPropertyIcon", "deleteNote", "restoreNote", "permanentlyDeleteNote",
]);

export class BridgeFailure extends Error {
  constructor(public code: string, message: string, public retryable = false) {
    super(message);
    this.name = "BridgeFailure";
  }
}

function readReply<T>(reply: unknown): T {
  if (reply && typeof reply === "object" && "ok" in reply) {
    const response = reply as BridgeResponse<T>;
    if (response.ok === true && "data" in response) return response.data;
    if (response.ok === false && typeof response.error?.code === "string" && typeof response.error.message === "string") {
      throw new BridgeFailure(response.error.code, response.error.message, response.error.retryable === true);
    }
  }
  throw new BridgeFailure("INVALID_RESPONSE", "操作响应无效，请保留编辑内容后重试。");
}

function openBrowserLink(value: unknown) {
  const url = typeof value === "string" ? externalUrl(value) : null;
  if (!url) throw new BridgeFailure("INVALID_ARGUMENT", "这个链接无法打开。");
  window.open(url, "_blank", "noopener,noreferrer");
  return { ok: true, data: {} };
}

export function createBridge(transport?: Transport, timeoutMs = 15_000) {
  return async function request<T>(operation: string, params: Record<string, unknown> = {}, signal?: AbortSignal): Promise<T> {
    if (!transport) throw new BridgeFailure("NATIVE_REQUIRED", "请通过 MemoCard 本机服务打开本机 Web，连接笔记文件夹。");
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      // Invoke within the click's user activation, before any asynchronous initialization.
      const pendingReply = transport({ version: 1, requestId: createId(), operation, params }, signal);
      const reply = untimedOperations.has(operation) || timeoutMs === 0 ? await pendingReply : await Promise.race([
        pendingReply,
        new Promise<never>((_, reject) => {
          timer = setTimeout(() => reject(new BridgeFailure("TIMEOUT", "操作暂未完成。内容仍保留在编辑器中，请稍后重试。", true)), timeoutMs);
        }),
      ]);
      return readReply<T>(reply);
    } catch (error) {
      if (error instanceof BridgeFailure) throw error;
      throw new BridgeFailure("BRIDGE_UNAVAILABLE", "连接暂时中断，请保留编辑内容后重试。", true);
    } finally {
      if (timer) clearTimeout(timer);
    }
  };
}

export const isConnectedClient = isLocalWeb || isBrowserVault;
// A browser file write must report its actual close result, not time out while it can still commit.
export const request = createBridge(isLocalWeb ? createWebTransport() : isBrowserVault ? createBrowserFileTransport() : undefined, isBrowserVault ? 0 : 15_000);

export function createBrowserFileTransport(transport: Transport = browserTransport!): Transport {
  return async (message) => {
    if (message.operation === "openExternal") return openBrowserLink(message.params.url);
    if (message.operation === "pickImage") {
      return pickWebImages(message.params.multiple === true, async file => {
        const payload = /\.dng$/i.test(file.name) ? { file } : { base64: await imageBase64(file) };
        return transport({ ...message, operation: "importAttachment", params: { ...message.params, name: file.name, ...payload } });
      });
    }
    return transport(message);
  };
}

export function createWebTransport(fetcher: typeof fetch = fetch): Transport {
  const connecting = window.location.hash.startsWith("#/connect?");
  const launch = connecting ? new URLSearchParams(window.location.hash.slice("#/connect?".length)) : null;
  let token = launch?.get("token") ?? null;
  const noteId = parseId(launch?.get("note") ?? null);
  // The one-time credential must not remain in browser history or in copied links.
  if (connecting) window.history.replaceState(null, "", `${window.location.pathname}${window.location.search}#/home`);
  let session: Promise<void> | undefined;
  let interrupted = false;

  async function post(path: string, value: unknown, raw?: File, signal?: AbortSignal): Promise<unknown> {
    let response: Response;
    try {
      const json = JSON.stringify(value);
      response = await fetcher(path, { method: "POST", credentials: "same-origin", cache: "no-store", headers: raw ? {
        "Content-Type": "application/octet-stream", "X-MemoCard-Import": encodeURIComponent(json),
      } : { "Content-Type": "application/json" }, body: raw ?? json, signal });
    } catch {
      // Closing a preview does not interrupt the shared Web session.
      signal?.throwIfAborted();
      interrupted = true;
      throw new BridgeFailure("BRIDGE_UNAVAILABLE", "正在等待本机服务恢复，编辑中的内容仍保留在此页面。");
    }
    if (response.status === 401 || response.status === 403) throw new BridgeFailure("WEB_UNAUTHORIZED", "此页面的本机 Web 授权已失效。请重新打开本机 Web；编辑中的内容仍保留在此页面。");
    if (raw && response.status === 413) throw new BridgeFailure("INVALID_ARGUMENT", "本机 Web 单张 DNG 不能超过 512 MiB。");
    if (!response.ok) throw new BridgeFailure("WEB_UNAVAILABLE", "本机 Web 暂时无法完成操作，请重试。", true);
    try { return await response.json(); }
    catch { throw new BridgeFailure("INVALID_RESPONSE", "无法识别本机 Web 的响应，请从 MemoCard 本机宿主重新打开。"); }
  }

  return async (message, signal) => {
    if (token) {
      const credential = token;
      token = null;
      session = post("/api/session", { token: credential }).then(() => {
        if (noteId && window.location.hash === "#/home") window.history.replaceState(null, "", `#/notes/${noteId}`);
      });
    }
    await session;
    if (message.operation === "openExternal") return openBrowserLink(message.params.url);
    if (message.operation === "pickImage") {
      return pickWebImages(message.params.multiple === true, async file => {
        if (/\.dng$/i.test(file.name)) return post("/api/dng", message.params, file);
        const params = { ...message.params, name: file.name, base64: await imageBase64(file) };
        return post("/api/bridge", { ...message, operation: "importAttachment", params });
      });
    }
    const response = await post("/api/bridge", message, undefined, signal);
    if (interrupted && message.operation === "getStatus" && (response as Partial<BridgeResponse> | null)?.ok === true) {
      interrupted = false;
      window.dispatchEvent(new Event(localWebReconnected));
    }
    return response;
  };
}

async function pickWebImages(multiple: boolean, importFile: (file: File) => Promise<unknown>) {
  const files = await new Promise<File[]>((resolve) => {
    const input = document.createElement("input");
    input.type = "file";
    input.multiple = multiple;
    input.accept = ".png,.jpg,.jpeg,.webp,.gif,.heic,.heif,.dng";
    input.addEventListener("change", () => resolve(Array.from(input.files ?? [])), { once: true });
    input.addEventListener("cancel", () => resolve([]), { once: true });
    input.click();
  });
  if (!multiple) return files[0] ? importFile(files[0]) : { ok: true, data: null };

  const attachments: Attachment[] = [];
  const errors: string[] = [];
  for (const file of files) {
    try { attachments.push(readReply<Attachment>(await importFile(file))); }
    catch (error) { errors.push(file.name + "：" + (error instanceof Error ? error.message : "导入失败")); }
  }
  return { ok: true, data: { attachments, errors } };
}

export async function imageBase64(file: File): Promise<string> {
  if (!/\.(png|jpe?g|webp|gif|heic|heif)$/i.test(file.name)) throw new BridgeFailure("INVALID_ARGUMENT", "请选择 PNG、JPEG、WebP、GIF、HEIC 或 HEIF 图片。");
  if (file.size > 20 * 1024 * 1024) throw new BridgeFailure("INVALID_ARGUMENT", "图片不能超过 20 MB。");
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.addEventListener("load", () => typeof reader.result === "string" ? resolve(reader.result.slice(reader.result.indexOf(",") + 1)) : reject(new BridgeFailure("INVALID_ARGUMENT", "无法读取这张图片。")), { once: true });
    reader.addEventListener("error", () => reject(new BridgeFailure("INVALID_ARGUMENT", "无法读取这张图片，请重新选择。")), { once: true });
    reader.readAsDataURL(file);
  });
}

export { errorMessage } from "./error-messages";

export type StorageMode = "native" | "local-web" | "browser";
export type SelectVaultResult = { cancelled: true; diagnostic?: string } | { reconnectUrl: string } | { vaultId: string; vaultBinding?: string };
export type RegisteredVault = { vaultId: string; name: string; active: boolean };
export type Environment = { platform: "ios" | "web"; phase: string; storage: StorageMode; mcpEnabled: boolean; mcpWritesEnabled?: boolean; webEnabled?: boolean; capabilities: string[]; vaultBinding?: string };
export function reconnectVault(url: string, location: Pick<Location, "replace" | "reload"> = window.location): void {
  location.replace(url);
  // A same-origin reconnect only changes the hash, so force a document reload to
  // construct a fresh transport that can redeem the new one-time credential.
  location.reload();
}
export type Draft = { id: string; title?: string; body: string; tags: string[]; inheritedTags?: string[]; pendingProperties?: PropertyChange[]; baseHash: string | null; relativePath?: string; updatedAt?: string; vaultBinding?: string; draftKey?: string; revision?:string; unscoped?:boolean; recoveryScope?:string; reminderDismissed?:boolean; recoveredFrom?:{draftKey:string;revision:string;unscoped?:boolean;scope?:string} };
export type Attachment = { relativePath: string; markdownPath: string; notePath?: string };

export type DraftIssue = {path?:string;code:string;message:string};
export type DraftList = {drafts:Draft[];unscopedDrafts?:Draft[];issues?:DraftIssue[]};
