import { QrScanJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { t } from '../../core/I18n';
import { coreError } from '../../core/Core';
import { normalizedLoginCode } from '../../core/Links';

/*
 * 扫码登录，手机一侧（安卓 app/QrLoginController.kt）：扫到登录二维码后查是哪台设备要登录，用户确认或取消。
 * 离开确认页没有点确认就当作取消（那台设备显示「已在手机上取消」）。
 */

export enum QrPhase {
  IDLE = 0,
  /** 正在向服务器查是哪台设备要登录 */
  CHECKING = 1,
  READY = 2,
  APPROVING = 3,
  FAILED = 4
}

/** 出错原因（已按当前语言转成文字）；badCode：码本身有问题（不是登录码、过期、别的服务器），扫码页记下不再问服务器。 */
export class QrProblem {
  text: string;
  badCode: boolean;

  constructor(text: string, badCode: boolean) {
    this.text = text;
    this.badCode = badCode;
  }
}

/** 二维码里的服务器地址（s 参数，host:port#sha256-指纹）。 */
function serverOf(text: string): string {
  const q = text.indexOf('?');
  if (q < 0) {
    return '';
  }
  for (const part of text.substring(q + 1).split('&')) {
    const eq = part.indexOf('=');
    if (eq > 0 && part.substring(0, eq) === 's') {
      try {
        return decodeURIComponent(part.substring(eq + 1));
      } catch (e) {
        return '';
      }
    }
  }
  return '';
}

/** 服务器地址去掉证书指纹，给人看。 */
function hostPort(address: string): string {
  const i = address.indexOf('#');
  return i < 0 ? address : address.substring(0, i);
}

@ObservedV2
export class QrController {
  @Trace phase: QrPhase = QrPhase.IDLE;
  @Trace info: QrScanJs | null = null;
  @Trace problem: QrProblem | null = null;
  /** 每次扫码或离开加一：晚到的结果不再改界面。 */
  private generation: number = 0;

  private problemOf(e: Object, text: string | null): QrProblem {
    const ce = coreError(e);
    switch (ce.code) {
      case 'qr_invalid':
        return new QrProblem(t('qr_scan_not_ours'), true);
      case 'qr_expired':
        return new QrProblem(t('qr_expired'), true);
      case 'qr_other_server': {
        const qr = text !== null ? hostPort(serverOf(text)) : '';
        const mine = hostPort(app.server?.address ?? '');
        if (qr.length > 0 && mine.length > 0) {
          return new QrProblem(t('qr_other_server', qr, mine), true);
        }
        return new QrProblem(ce.message, true);
      }
      default:
        return new QrProblem(ce.message, ce.code.startsWith('qr_'));
    }
  }

  /**
   * 查是哪台设备要登录（那台设备随即显示「已扫码」）。返回这次查询的标记（给 leave 用）；
   * 有结果时（仍是当前这次）回调 onResult。
   */
  inspect(text: string, onResult?: () => void): number {
    const gen = ++this.generation;
    this.phase = QrPhase.CHECKING;
    this.info = null;
    this.problem = null;
    const code = normalizedLoginCode(text) ?? text.trim();
    const c = app.client;
    if (c === null) {
      this.phase = QrPhase.FAILED;
      this.problem = new QrProblem(t('error_generic'), false);
      setTimeout(() => onResult?.(), 0);
      return gen;
    }
    c.qrScan(code).then((info: QrScanJs) => {
      if (gen !== this.generation) {
        // 查的时候用户已经离开：那台设备已显示「已扫码」，替用户取消（期间没有扫新的码才取消）
        if (this.phase === QrPhase.IDLE) {
          c.qrReject().catch(() => {});
        }
        return;
      }
      this.info = info;
      this.phase = QrPhase.READY;
      onResult?.();
    }).catch((e: Object) => {
      if (gen !== this.generation) {
        return;
      }
      this.problem = this.problemOf(e, text);
      this.phase = QrPhase.FAILED;
      onResult?.();
    });
    return gen;
  }

  /** 确认登录；成功后 onDone（提示并返回）。 */
  approve(onDone: () => void): void {
    const c = app.client;
    if (this.phase !== QrPhase.READY || c === null) {
      return;
    }
    const gen = ++this.generation;
    this.phase = QrPhase.APPROVING;
    c.qrApprove().then(() => {
      if (gen !== this.generation) {
        return;
      }
      this.phase = QrPhase.IDLE;
      this.info = null;
      onDone();
    }).catch((e: Object) => {
      if (gen !== this.generation) {
        return;
      }
      this.problem = this.problemOf(e, null);
      this.phase = QrPhase.FAILED;
    });
  }

  /**
   * 点「取消」或离开确认页：还没确认的请求告诉服务器取消。正在确认时不打断。
   * 带 token（inspect 的返回值）时只在那次查询仍是当前这次时才离开。
   */
  leave(token: number = -1): void {
    if (token >= 0 && token !== this.generation) {
      return;
    }
    if (this.phase === QrPhase.APPROVING) {
      return;
    }
    const wasReady = this.phase === QrPhase.READY;
    this.generation++;
    this.phase = QrPhase.IDLE;
    this.info = null;
    this.problem = null;
    const c = app.client;
    if (wasReady && c !== null) {
      c.qrReject().catch(() => {});
    }
  }

  /** 退出登录 / 会话被撤销时清掉。 */
  reset(): void {
    this.generation++;
    this.phase = QrPhase.IDLE;
    this.info = null;
    this.problem = null;
  }
}

export const qr: QrController = new QrController();
app.signOutHooks.push(() => qr.reset());
