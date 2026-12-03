// 服务器地址与扫码登录链接（与安卓 AccountController / QrLink 同一套规则）。

const SERVER_RE: RegExp = new RegExp('^(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9.-]+):(\\d{1,5})#sha256-[A-Za-z0-9+/_=-]{8,}$');
const LOGIN_PREFIX: string = 'lemongalaxy://login?';

export function isValidServer(s: string): boolean {
  const m = SERVER_RE.exec(s.trim());
  if (m === null) {
    return false;
  }
  const port = Number(m[2]);
  return port >= 1 && port <= 65535;
}

function params(text: string): Map<string, string> {
  const out: Map<string, string> = new Map();
  const q = text.indexOf('?');
  if (q < 0) {
    return out;
  }
  for (const part of text.substring(q + 1).split('&')) {
    const eq = part.indexOf('=');
    if (eq > 0) {
      out.set(part.substring(0, eq), part.substring(eq + 1));
    }
  }
  return out;
}

/** 扫到的码：直接是服务器地址，或 lemongalaxy://login?server=<地址> / 扫码登录码里的 s=<地址>。 */
export function parseScannedServer(raw: string): string | null {
  const t = raw.trim();
  if (isValidServer(t)) {
    return t;
  }
  if (t.toLowerCase().startsWith('lemongalaxy://')) {
    const p = params(t);
    const v = p.get('server') ?? p.get('s');
    if (v !== undefined) {
      try {
        const s = decodeURIComponent(v);
        if (isValidServer(s)) {
          return s;
        }
      } catch (e) {
        return null;
      }
    }
  }
  return null;
}

/** 扫码登录（其他设备上显示的登录二维码）：s、t、k 都有值才算，返回交给内核的文字。 */
export function normalizedLoginCode(raw: string): string | null {
  const t = raw.trim();
  if (t.length < LOGIN_PREFIX.length || t.substring(0, LOGIN_PREFIX.length).toLowerCase() !== LOGIN_PREFIX) {
    return null;
  }
  const text = LOGIN_PREFIX + t.substring(LOGIN_PREFIX.length);
  const p = params(text);
  const ok = (p.get('s') ?? '').length > 0 && (p.get('t') ?? '').length > 0 && (p.get('k') ?? '').length > 0;
  return ok ? text : null;
}
