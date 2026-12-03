// 内核（libgalaxy.so）的事件类型与错误解析。接口本身见 cpp/types/libgalaxy/index.d.ts。

/** 内核错误：kind 为 network / auth / permission / notFound / protocol / cancelled / other，auth 时 code 是服务器给的错误码。 */
export class CoreError {
  kind: string = 'other';
  code: string = '';
  message: string = '';

  constructor(kind: string, code: string, message: string) {
    this.kind = kind;
    this.code = code;
    this.message = message;
  }
}

interface CoreErrorJson {
  kind: string;
  code: string;
  message: string;
}

/** 内核抛出的 Error（message 是 JSON）或任何其他异常 → CoreError。 */
export function coreError(e: Object | undefined | null): CoreError {
  const msg = (e as Error)?.message ?? String(e);
  if (msg.startsWith('{')) {
    try {
      const j = JSON.parse(msg) as CoreErrorJson;
      return new CoreError(j.kind ?? 'other', j.code ?? '', j.message ?? msg);
    } catch (_) {
      // 不是 JSON：原样显示
    }
  }
  return new CoreError('other', '', msg);
}

export function errorText(e: Object | undefined | null): string {
  return coreError(e).message;
}

export interface ClientEvent {
  type: string;
  state?: string;
}

export interface PeerEvent {
  type: string;
  kind?: string;
  rttMs?: number;
  remoteAddr?: string;
  reason?: string;
}

export interface TermEvent {
  type: string;
  code?: number;
}

export interface DisplayEvent {
  type: string;
  width?: number;
  height?: number;
  codec?: string;
  reason?: string;
}

export interface PromptEvent {
  kind: string;
  id: number;
  title?: string;
  prompt?: string;
  echo?: boolean;
  host?: string;
  port?: number;
  keyType?: string;
  fingerprint?: string;
  changed?: boolean;
}
