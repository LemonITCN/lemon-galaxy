import { DeviceJs, DeviceUpdateJs } from 'libgalaxy.so';
import { t } from '../core/I18n';

// 远程升级被控端（与安卓 DeviceUpgrades.kt 的 RemoteUpgrade、Mac DeviceUpgrade.swift 同一套规则）：
// 被控端经服务器报的 updateState（谁发起的都有，关页面、重开程序都还在）优先，没有时用本机发起后自己跟踪的状态。

export enum UpStage {
  REQUESTING = 0,
  INSTALLING = 1,
  RESTARTING = 2,
  DONE = 3,
  FAILED = 4
}

/** 本机跟踪的完成（已升级 / 已是最新）显示多久：和服务器、内核一致，一分钟后收起；失败不限时 */
export const UPGRADE_DONE_SHOWN_MS: number = 60000;

/** 本机跟踪的一轮升级（内核 upgradeDevice 回调）。 */
export class LocalUpgrade {
  stage: UpStage;
  version: string;
  detail: string;
  error: string;
  alreadyLatest: boolean;
  /** 这条状态生成的时刻（毫秒），用来认出是不是同一条 */
  at: number = Date.now();

  constructor(stage: UpStage, version: string = '', detail: string = '', error: string = '', alreadyLatest: boolean = false) {
    this.stage = stage;
    this.version = version;
    this.detail = detail;
    this.error = error;
    this.alreadyLatest = alreadyLatest;
  }

  get running(): boolean {
    return this.stage === UpStage.REQUESTING || this.stage === UpStage.INSTALLING || this.stage === UpStage.RESTARTING;
  }
}

export interface UpgradeEvent {
  type: string;
  version?: string;
  text?: string;
  error?: string;
}

/** 能被控的设备：纯被控端，或带本机被控的 macOS 客户端；本机、手机不算。 */
export function upgradable(d: DeviceJs): boolean {
  return !d.isSelf && (d.kind === 'worker' || (d.kind === 'control' && d.platform === 'macos'));
}

function active(s: DeviceUpdateJs): boolean {
  return s.stage === 'checking' || s.stage === 'downloading' || s.stage === 'installing';
}

/** 给界面看的升级状态。 */
export function shownUpgrade(d: DeviceJs, local: LocalUpgrade | undefined): LocalUpgrade | undefined {
  const s = d.updateState;
  if (s === undefined || s === null) {
    return local;
  }
  if (active(s)) {
    return new LocalUpgrade(UpStage.INSTALLING, s.version);
  }
  if (s.stage === 'restarting') {
    return new LocalUpgrade(UpStage.RESTARTING, s.version);
  }
  if (local !== undefined && local.running) {
    return local;
  }
  if (s.stage === 'done') {
    // 升级完成后服务器又有更新的版本：按「有新版本」显示
    return d.updateVersion.length > 0 && d.updateVersion !== s.version ? undefined : new LocalUpgrade(UpStage.DONE, s.version);
  }
  return new LocalUpgrade(UpStage.FAILED, s.version, '', s.error.length > 0 ? s.error : s.text);
}

/** 下载进度 0~1（服务器报下载中且知道总大小），否则 -1。 */
export function upgradeProgress(d: DeviceJs): number {
  const s = d.updateState;
  if (s === undefined || s === null || s.stage !== 'downloading' || s.total <= 0) {
    return -1;
  }
  return Math.min(s.done, s.total) / s.total;
}

export class Badge {
  text: string;
  /** accent / green / red */
  tone: string;

  constructor(text: string, tone: string) {
    this.text = text;
    this.tone = tone;
  }
}

/** 列表上的小标记；没有时为 null。 */
export function upgradeBadge(d: DeviceJs, shown: LocalUpgrade | undefined): Badge | null {
  if (shown !== undefined) {
    if (shown.stage === UpStage.REQUESTING || shown.stage === UpStage.INSTALLING) {
      const p = upgradeProgress(d);
      return new Badge(p >= 0 ? t('upgrade_badge_percent', Math.round(p * 100)) : t('upgrade_badge_running'), 'accent');
    }
    if (shown.stage === UpStage.RESTARTING) {
      return new Badge(t('upgrade_badge_restarting'), 'accent');
    }
    if (shown.stage === UpStage.DONE && !shown.alreadyLatest) {
      return new Badge(t('upgrade_badge_done'), 'green');
    }
    if (shown.stage === UpStage.FAILED) {
      return new Badge(t('upgrade_badge_failed'), 'red');
    }
  }
  if (upgradable(d) && d.updateVersion.length > 0) {
    return new Badge(t('upgrade_badge'), 'accent');
  }
  return null;
}

/** 四步里到第几步（0 下载、1 安装、2 重启、3 以新版本上线；4 全部做完）。 */
export function upgradeStep(d: DeviceJs, shown: LocalUpgrade | undefined): number {
  const s = d.updateState;
  if (s !== undefined && s !== null && (active(s) || s.stage === 'restarting')) {
    return s.stage === 'installing' ? 1 : (s.stage === 'restarting' ? 2 : 0);
  }
  if (shown === undefined) {
    return 0;
  }
  return shown.stage === UpStage.RESTARTING ? 2 : (shown.stage === UpStage.DONE ? 4 : 0);
}

/** 进度那一行：「升级到 x · 内核给的一行 · 约剩 9 秒」。 */
export function upgradeLine(d: DeviceJs, shown: LocalUpgrade): string {
  const parts: string[] = [];
  const version = shown.version.length > 0 ? shown.version : d.updateVersion;
  if (version.length > 0) {
    parts.push(t('upgrade_installing_to', version));
  }
  const s = d.updateState;
  if (s !== undefined && s !== null && active(s)) {
    if (s.text.length > 0) {
      parts.push(s.text);
    }
    if (s.etaSecs > 0) {
      parts.push(t('upgrade_eta', s.etaSecs < 60 ? t('upgrade_eta_seconds', s.etaSecs) : t('upgrade_eta_minutes', Math.ceil(s.etaSecs / 60))));
    }
  } else if (shown.stage === UpStage.RESTARTING) {
    parts.push(t('upgrade_restarting_detail'));
  } else if (shown.detail.length > 0) {
    parts.push(shown.detail);
  } else if (shown.stage === UpStage.REQUESTING) {
    parts.push(t('upgrade_requesting'));
  }
  return parts.join(' · ');
}

/** 「检查更新」能不能点：能被控、在线、不在进行中（不管谁发起的）。不看服务器有没有镜像到新版本：对方自己会同时问服务器与官网。 */
export function canStartUpgrade(d: DeviceJs, local: LocalUpgrade | undefined): boolean {
  const s = shownUpgrade(d, local);
  const running = s !== undefined && s.running;
  return upgradable(d) && d.online && !running;
}
