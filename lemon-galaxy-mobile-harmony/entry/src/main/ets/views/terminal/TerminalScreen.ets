import { PathJs, TermSessionJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { Route, TargetRef } from '../../model/Navigator';
import { TerminalSession, SessionState, SessionItem } from '../../model/Sessions';
import { prefs } from '../../model/Prefs';
import { terminalThemeOf } from '../../model/TerminalThemes';
import { theme, Type } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { Icon } from '../../components/Icon';
import { GlassButton, GlassGroup, BarIcon } from '../../components/Bars';
import {
  ActivityIndicator, CircleIconButton, IosButton, ButtonStyle, ButtonSize, InfoButton, StatusDot
} from '../../components/Controls';
import {
  ConfirmDialog, IosMenu, IosMenuItem, IosMenuDivider, IosSheet, iosAlertOptions, iosMenuOptions, iosSheetOptions,
  IosMenuList, MenuEntry
} from '../../components/Dialogs';
import { TermInput, TerminalView } from './TerminalView';
import { SessionsPanel, SnippetsPanel, tabStatusColor } from './TerminalSheets';
import { loadSnippets, SnippetItem, sshHostTheme, sshViaText } from './TerminalData';
import { voiceInput } from '../../model/voice/VoiceInput';
import { openVoiceSheet } from '../voice/VoicePad';

const LINE_INPUT_ID = 'terminal_line_input';

/**
 * 语音输入接口位（终端输入框模式的话筒）：识别结果交给 onText。
 * available() 为假（设备不支持本机识别）时不显示话筒，同安卓「系统有语音识别才显示」。
 */
export interface TerminalVoiceInput {
  available(): boolean;
  start(onText: (text: string) => void): void;
}

/** 本机离线识别（sherpa-onnx，与安卓远程桌面语音输入同一套模型）：弹出语音面板，点「发送」后发进终端 */
class SherpaTerminalVoice implements TerminalVoiceInput {
  available(): boolean {
    return voiceInput.supported();
  }

  start(onText: (text: string) => void): void {
    openVoiceSheet(onText);
  }
}

export class TerminalVoice {
  static impl: TerminalVoiceInput | null = new SherpaTerminalVoice();
}

/** 终端深色时顶栏、键条用深色系统色（安卓 galaxyColors(dark = darkTerminal)）；强调色不变。 */
class Chrome {
  dark: boolean = true;
  label: string = '#FFFFFF';
  secondaryLabel: string = '#99EBEBF5';
  secondaryBackground: string = '#1C1C1E';
  separator: string = '#99545458';
  fill: string = '#5C787880';
  tertiaryFill: string = '#3D767680';
  quaternaryFill: string = '#2E767680';
}

function chromeOf(dark: boolean): Chrome {
  const c = new Chrome();
  if (!dark) {
    c.dark = false;
    c.label = '#000000';
    c.secondaryLabel = '#993C3C43';
    c.secondaryBackground = '#F2F2F7';
    c.separator = '#4A3C3C43';
    c.fill = '#33787880';
    c.tertiaryFill = '#1F767680';
    c.quaternaryFill = '#14747480';
  }
  return c;
}

/** 颜色亮度（0~1，'#RRGGBB'）。 */
function luminance(hex: string): number {
  const h = hex.startsWith('#') ? hex.substring(1) : hex;
  const rgb = h.length === 8 ? h.substring(2) : h;
  const lin = (v: number): number => {
    const x = v / 255;
    return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4);
  };
  const r = lin(parseInt(rgb.substring(0, 2), 16));
  const g = lin(parseInt(rgb.substring(2, 4), 16));
  const b = lin(parseInt(rgb.substring(4, 6), 16));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/** 特殊键条上的一个键（安卓 XKey）：code 特殊键、char 字符、mod 一次性修饰键、action 片段 / 粘贴、sep 分隔线。 */
class XKey {
  kind: string;
  id: string;
  label: string;
  icon: string;

  constructor(kind: string, id: string, label: string, icon: string = '') {
    this.kind = kind;
    this.id = id;
    this.label = label;
    this.icon = icon;
  }
}

/** 特殊键：esc tab ctrl alt 方向 片段 粘贴 | 19 个符号 | home end pgup pgdn del F1–F12（与安卓、iOS 同一组）。 */
function extraKeys(): XKey[] {
  const keys: XKey[] = [
    new XKey('code', 'esc', 'esc'),
    new XKey('code', 'tab', 'tab'),
    new XKey('mod', 'ctrl', 'ctrl'),
    new XKey('mod', 'alt', 'alt'),
    new XKey('code', 'left', '←', Lucide.arrowLeft),
    new XKey('code', 'up', '↑', Lucide.arrowUp),
    new XKey('code', 'down', '↓', Lucide.arrowDown),
    new XKey('code', 'right', '→', Lucide.arrowRight),
    new XKey('action', 'snippets', 'snippets', Lucide.code),
    new XKey('action', 'paste', 'paste', Lucide.clipboard),
    new XKey('sep', 'sep1', ''),
  ];
  const chars = ['|', '/', '-', '~', ':', '_', '*', '&', '$', '>', '<', '\\', '\'', '"', '`', '!', '#', '=', ';'];
  for (const ch of chars) {
    keys.push(new XKey('char', 'c' + ch, ch));
  }
  keys.push(new XKey('sep', 'sep2', ''));
  keys.push(new XKey('code', 'home', 'home'));
  keys.push(new XKey('code', 'end', 'end'));
  keys.push(new XKey('code', 'pgup', 'pgup'));
  keys.push(new XKey('code', 'pgdn', 'pgdn'));
  keys.push(new XKey('code', 'del', 'del'));
  for (let i = 1; i <= 12; i++) {
    keys.push(new XKey('code', 'f' + i, 'F' + i));
  }
  return keys;
}

const EXTRA_KEYS: XKey[] = extraKeys();

/**
 * 终端页（安卓 TerminalRoute + TerminalScreen）：顶栏（返回、标题与连接路径、会话、⋯）、多会话时的标签条、终端、
 * 底部常驻的特殊键条（可选输入框）。顶栏与键条的颜色跟终端配色的深浅走，和终端连成一体。
 * 显示 Sessions 的当前终端标签（全局多标签，可跨设备）。
 */
@ComponentV2
export struct TerminalScreen {
  @Param showBack: boolean = true;
  @Local input: TermInput = new TermInput();
  @Local menuOpen: boolean = false;
  /** 标题菜单：在打开中的终端与远程桌面之间切换（iOS TerminalTopBar） */
  @Local titleMenuOpen: boolean = false;
  @Local snippetsOpen: boolean = false;
  @Local sessionsOpen: boolean = false;
  /** 「结束会话」确认（标签 id，'' = 不在确认） */
  @Local killingId: string = '';
  @Local remote: TermSessionJs[] | null = null;
  @Local snippets: SnippetItem[] = [];
  @Local line: string = '';

  /** 系统键盘弹着（键条最左的键盘键变成「收起键盘」，iOS 键盘上方那份键栏） */
  @Local keyboardUp: boolean = false;
  private onKeyboardHeight: (h: number) => void = (h: number) => { this.keyboardUp = h > 0; };

  aboutToAppear(): void {
    // 输入框模式时打开就聚焦输入框（弹键盘）；否则终端视图自己弹
    if (prefs.terminalInputBox) {
      this.focusLine(350);
    }
    try {
      app.window?.on('keyboardHeightChange', this.onKeyboardHeight);
    } catch (e) {
      // 拿不到键盘高度时键盘键一直是「弹出键盘」
    }
  }

  aboutToDisappear(): void {
    try {
      app.window?.off('keyboardHeightChange', this.onKeyboardHeight);
    } catch (e) {
      // 窗口已经没了
    }
  }

  private hideKeyboard(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch (e) {
      // 页面已经不在了
    }
  }

  private focusLine(delay: number): void {
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus(LINE_INPUT_ID);
      } catch (e) {
        // 页面已经不在了
      }
    }, delay);
  }

  private active(): TerminalSession | null {
    return app.sessions.activeTerminal;
  }

  private themeId(s: TerminalSession): string {
    // SSH 主机可以单独指定终端配色
    const host = s.isSsh ? sshHostTheme(s.hostId) : '';
    return host.length > 0 ? host : prefs.terminalTheme;
  }

  private bgOf(s: TerminalSession): string {
    return terminalThemeOf(this.themeId(s)).background;
  }

  private chrome(s: TerminalSession): Chrome {
    return chromeOf(luminance(this.bgOf(s)) < 0.4);
  }

  private target(s: TerminalSession): TargetRef {
    return s.isSsh ? TargetRef.ssh(s.hostId) : TargetRef.device(s.deviceId);
  }

  // ---------------- 动作（安卓 TerminalActions） ----------------

  private fontScale(bigger: boolean): void {
    prefs.setTerminalFontSize(prefs.terminalFontSize + (bigger ? 1 : -1));
  }

  private newSession(s: TerminalSession): void {
    app.sessions.newSessionLike(s);
  }

  private showSessions(s: TerminalSession): void {
    this.sessionsOpen = true;
    this.remote = null;
    if (!s.isSsh) {
      app.sessions.remoteSessions(s.deviceId).then((list: TermSessionJs[]) => {
        this.remote = list;
      }).catch((e: Object) => {
        app.showToast(errorText(e), true);
        this.remote = [];
      });
    }
  }

  private killRemote(s: TerminalSession, sid: string): void {
    if (s.isSsh) {
      return;
    }
    const deviceId = s.deviceId;
    app.sessions.killRemote(deviceId, sid).catch(() => {}).finally(() => {
      app.sessions.remoteSessions(deviceId).then((list: TermSessionJs[]) => {
        this.remote = list;
      }).catch(() => {
        this.remote = [];
      });
    });
  }

  private openRemoteIds(): string[] {
    const out: string[] = [];
    for (const s of app.sessions.terminals) {
      if (s.state === SessionState.OPEN && s.remoteSessionId.length > 0) {
        out.push(s.remoteSessionId);
      }
    }
    return out;
  }

  private sendLine(): void {
    this.input.sendText(this.line + '\r');
    this.line = '';
  }

  private voice(): void {
    const v = TerminalVoice.impl;
    if (v !== null) {
      v.start((text: string) => this.input.sendText(text));
    }
  }

  // ---------------- 顶栏 ----------------

  @Builder
  pathLine(s: TerminalSession, ch: Chrome) {
    Row({ space: 5 }) {
      StatusDot({ color: this.pathColor(s), iconSize: 6 })
      Text(this.pathText(s))
        .fontSize(Type.caption1)
        .fontColor(ch.secondaryLabel)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .flexShrink(1)
      InfoButton({ text: t('path_info'), iconSize: 13, tint: ch.secondaryLabel })
    }
    .justifyContent(FlexAlign.Center)
  }

  private path(s: TerminalSession): PathJs | null {
    if (s.isSsh) {
      return null;
    }
    return app.paths.get(s.deviceId) ?? null;
  }

  private pathColor(s: TerminalSession): string {
    if (s.isSsh) {
      return theme.c.online;
    }
    const p = this.path(s);
    if (p === null) {
      return theme.c.offline;
    }
    if (p.kind === 'lan' || p.kind === 'direct') {
      return theme.c.online;
    }
    return theme.c.warning;
  }

  /** 连接路径：局域网 / 直连 / 中转（或 SSH 经由）+ 往返延迟 + 目标名（标题不是目标名时）。 */
  private pathText(s: TerminalSession): string {
    let label: string;
    const p = this.path(s);
    if (s.isSsh) {
      label = t('path_ssh') + '  ·  ' + sshViaText(s.hostId, s.sshVia);
    } else if (p === null) {
      label = '—';
    } else if (p.kind === 'lan') {
      label = t('path_lan');
    } else if (p.kind === 'direct') {
      label = t('path_direct');
    } else if (p.kind === 'relayUdp') {
      label = t('path_relay_udp');
    } else {
      label = t('path_relay_tcp');
    }
    const rtt = p !== null && p.kind !== 'connecting' && p.kind !== 'closed' ? '  ·  ' + t('path_rtt', Math.round(p.rttMs)) : '';
    const target = s.targetName !== s.title ? '  ·  ' + s.targetName : '';
    return label + rtt + target;
  }

  @Builder
  moreMenu(s: TerminalSession) {
    IosMenu() {
      IosMenuItem({ text: t('paste'), icon: Lucide.clipboard, onTap: () => {
        this.menuOpen = false;
        this.input.paste();
      } })
      IosMenuItem({ text: t('terminal_snippets'), icon: Lucide.code, onTap: () => {
        this.menuOpen = false;
        this.openSnippets();
      } })
      IosMenuItem({ text: t('terminal_font_bigger'), icon: Lucide.zoomIn, onTap: () => this.fontScale(true) })
      IosMenuItem({ text: t('terminal_font_smaller'), icon: Lucide.zoomOut, onTap: () => this.fontScale(false) })
      IosMenuItem({ text: t('terminal_input_box'), checkable: true, checked: prefs.terminalInputBox, onTap: () => {
        this.menuOpen = false;
        prefs.setTerminalInputBox(!prefs.terminalInputBox);
        if (prefs.terminalInputBox) {
          this.focusLine(300);
        }
      } })
      IosMenuDivider()
      IosMenuItem({ text: t('action_files'), icon: Lucide.folder, onTap: () => {
        this.menuOpen = false;
        app.nav.push(Route.files(this.target(s)));
      } })
      IosMenuDivider()
      IosMenuItem({ text: t('terminal_new_session'), icon: Glyphs.plus, onTap: () => {
        this.menuOpen = false;
        this.newSession(s);
      } })
      IosMenuItem({ text: t('terminal_reconnect'), icon: Lucide.rotateCw, active: s.state !== SessionState.CONNECTING, onTap: () => {
        this.menuOpen = false;
        s.reconnect();
      } })
      if (!s.isSsh) {
        IosMenuItem({ text: t('terminal_detach'), icon: Lucide.unlink, onTap: () => {
          this.menuOpen = false;
          app.sessions.closeTerminal(s.id, false);
        } })
      }
      IosMenuItem({ text: t('terminal_kill'), icon: Lucide.power, destructive: true, onTap: () => {
        this.menuOpen = false;
        this.killingId = s.id;
      } })
    }
  }

  @Builder
  barButtons(s: TerminalSession, ch: Chrome) {
    BarIcon({ icon: Lucide.list, tint: ch.label, onTap: () => this.showSessions(s) })
      .accessibilityText(t('terminal_sessions'))
    Stack() {
      BarIcon({ icon: Lucide.ellipsis, weight: 2.2, tint: ch.label, onTap: () => { this.menuOpen = true; } })
        .accessibilityText(t('more'))
    }
    .bindMenu(this.menuOpen, this.moreMenu(s), iosMenuOptions(() => { this.menuOpen = false; }))
  }

  /** 标题菜单的各项：所有打开中的会话（终端、远程桌面），当前这个打勾。 */
  private sessionEntries(s: TerminalSession): MenuEntry[] {
    return app.sessions.items.map((it: SessionItem) => {
      const current = it.terminal !== null && it.terminal.id === s.id;
      return MenuEntry.item(it.title, current ? Lucide.check : (it.isRemote ? Lucide.monitor : Lucide.squareTerminal), () => {
        if (current) {
          return;
        }
        if (it.terminal !== null) {
          app.sessions.selectTerminal(it.terminal.id);
        } else {
          app.nav.openSession(it.id);
        }
      });
    });
  }

  @Builder
  titleMenu(s: TerminalSession) {
    IosMenuList({ entries: this.sessionEntries(s), onClose: () => { this.titleMenuOpen = false; } })
  }

  @Builder
  titleRow(s: TerminalSession, ch: Chrome) {
    Row({ space: 6 }) {
      Text(s.title.trim().length > 0 ? s.title : t('terminal_title'))
        .fontSize(Type.headline)
        .fontWeight(FontWeight.Medium)
        .fontColor(ch.label)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .flexShrink(1)
      if (app.sessions.items.length > 1) {
        Text(String(app.sessions.items.length))
          .fontSize(Type.caption2)
          .fontWeight(FontWeight.Bold)
          .fontColor(ch.label)
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .borderRadius(100)
          .backgroundColor(ch.fill)
      }
      Icon({ d: Glyphs.chevronUpDown, weight: Glyphs.chevronUpDownWeight, iconSize: 11, color: ch.secondaryLabel })
    }
    .justifyContent(FlexAlign.Center)
    .onClick(() => { this.titleMenuOpen = true; })
    .accessibilityText(t('session_title'))
    .bindMenu(this.titleMenuOpen, this.titleMenu(s), iosMenuOptions(() => { this.titleMenuOpen = false; }, Placement.Bottom))
  }

  @Builder
  topBar(s: TerminalSession, ch: Chrome) {
    Row() {
      if (this.showBack) {
        GlassButton({
          icon: Glyphs.chevronLeft,
          weight: Glyphs.chevronLeftWeight,
          glyphSize: 20,
          dark: ch.dark,
          tint: ch.label,
          onTap: () => { app.nav.back(); }
        })
          .accessibilityText(t('back'))
          .margin({ right: 10 })
      }
      Column() {
        this.titleRow(s, ch)
        this.pathLine(s, ch)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Center)
      GlassGroup({ dark: ch.dark, content: () => { this.barButtons(s, ch); } })
        .margin({ left: 10 })
    }
    .width('100%')
    .height(56)
    .padding({ left: 12, right: 12 })
  }

  // ---------------- 标签条 ----------------

  @Builder
  tabStrip(active: TerminalSession, ch: Chrome) {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(app.sessions.terminals, (s: TerminalSession) => {
          Row() {
            StatusDot({ color: tabStatusColor(s.state), iconSize: 6 })
            Text(s.title.trim().length > 0 ? s.title : s.targetName)
              .fontSize(Type.footnote)
              .fontWeight(s.id === active.id ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(s.id === active.id ? ch.label : ch.secondaryLabel)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 160 })
              .margin({ left: 6, right: 2 })
            CircleIconButton({
              icon: Glyphs.xMark,
              weight: Glyphs.xMarkWeight,
              buttonSize: 24,
              glyphSize: 9,
              tint: ch.secondaryLabel,
              bgColor: Color.Transparent,
              onTap: () => app.sessions.closeTerminal(s.id, false)
            })
              .accessibilityText(t('close'))
          }
          .height(32)
          .borderRadius(16)
          .backgroundColor(s.id === active.id ? ch.fill : ch.quaternaryFill)
          .padding({ left: 12, right: 4 })
          .onClick(() => app.sessions.selectTerminal(s.id))
        }, (s: TerminalSession) => s.id)
        CircleIconButton({
          icon: Glyphs.plus,
          weight: Glyphs.plusWeight,
          buttonSize: 32,
          glyphSize: 14,
          tint: ch.label,
          bgColor: ch.tertiaryFill,
          onTap: () => this.newSession(active)
        })
          .accessibilityText(t('terminal_new_session'))
      }
      .padding({ left: 12, right: 12, bottom: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
    .width('100%')
  }

  // ---------------- 状态浮层 ----------------

  private statusText(s: TerminalSession): string {
    if (s.state === SessionState.FAILED) {
      return s.message.length > 0 ? s.message : t('terminal_disconnected');
    }
    if (s.state === SessionState.EXITED) {
      return s.exitCode >= 0 ? t('terminal_exited_code', s.exitCode) : t('terminal_exited');
    }
    return t('terminal_disconnected');
  }

  /** 连接中 / 断开 / 已结束时浮在终端下方的玻璃胶囊。 */
  @Builder
  statusOverlay(s: TerminalSession) {
    if (s.state !== SessionState.OPEN) {
      Row() {
        if (s.state === SessionState.CONNECTING) {
          ActivityIndicator({ indicatorSize: 18 })
          Text(t('terminal_connecting'))
            .fontSize(Type.subheadline)
            .fontColor(theme.c.label)
            .margin({ left: 10, right: 10 })
        } else {
          Text(this.statusText(s))
            .fontSize(Type.subheadline)
            .fontColor(theme.c.label)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 220 })
            .margin({ right: 12 })
          if (s.state === SessionState.EXITED) {
            IosButton({
              text: t('terminal_new_session'),
              buttonStyle: ButtonStyle.GRAY,
              buttonSize: ButtonSize.SMALL,
              fullWidth: 0,
              onTap: () => this.newSession(s)
            })
          } else {
            IosButton({
              text: t('terminal_reconnect'),
              buttonStyle: ButtonStyle.FILLED,
              buttonSize: ButtonSize.SMALL,
              fullWidth: 0,
              onTap: () => s.reconnect()
            })
          }
        }
      }
      .constraintSize({ minHeight: 52 })
      .padding({ left: 18, right: 8, top: 8, bottom: 8 })
      .borderRadius(26)
      .backgroundColor(theme.c.glassThick)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .shadow({ radius: 12, color: theme.c.glassShadow, offsetY: 4 })
      .margin(16)
    }
  }

  // ---------------- 底部：输入框 + 特殊键条 ----------------

  /** 输入框模式：整行编辑后再发送（适合中文、长命令），话筒语音输入。 */
  @Builder
  inputBoxRow(ch: Chrome) {
    Row({ space: 8 }) {
      TextArea({ text: this.line, placeholder: t('terminal_input_hint') })
        .id(LINE_INPUT_ID)
        .fontSize(Type.subheadline)
        .fontFamily('monospace')
        .fontColor(ch.label)
        .placeholderColor(ch.secondaryLabel)
        .caretColor(theme.c.accent)
        .backgroundColor(ch.tertiaryFill)
        .borderRadius(18)
        .maxLines(4)
        .constraintSize({ minHeight: 36 })
        .enterKeyType(EnterKeyType.Send)
        .layoutWeight(1)
        .onChange((v: string) => { this.line = v; })
        .onSubmit(() => this.sendLine())
      if (TerminalVoice.impl !== null && TerminalVoice.impl.available()) {
        CircleIconButton({
          icon: Lucide.mic,
          buttonSize: 36,
          glyphSize: 18,
          weight: 2,
          tint: ch.label,
          bgColor: ch.tertiaryFill,
          onTap: () => this.voice()
        })
          .accessibilityText(t('terminal_voice'))
      }
      CircleIconButton({
        icon: Glyphs.arrowUp,
        weight: Glyphs.arrowUpWeight,
        buttonSize: 36,
        glyphSize: 17,
        tint: theme.c.onAccent,
        bgColor: theme.c.accent,
        onTap: () => this.sendLine()
      })
        .accessibilityText(t('terminal_send'))
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 10, right: 10, top: 8 })
  }

  private keyActive(k: XKey): boolean {
    return k.kind === 'mod' && (k.id === 'ctrl' ? this.input.ctrl : this.input.alt);
  }

  private onKey(k: XKey): void {
    if (k.kind === 'code') {
      this.input.sendKey(k.id);
    } else if (k.kind === 'char') {
      this.input.sendChar(k.label);
    } else if (k.kind === 'mod') {
      if (k.id === 'ctrl') {
        this.input.ctrl = !this.input.ctrl;
      } else {
        this.input.alt = !this.input.alt;
      }
    } else if (k.kind === 'action') {
      if (k.id === 'snippets') {
        this.openSnippets();
      } else {
        this.input.paste();
      }
    }
  }

  @Builder
  keyCap(k: XKey, ch: Chrome) {
    Stack() {
      if (k.icon.length > 0) {
        Icon({ d: k.icon, iconSize: 17, weight: 2, color: this.keyActive(k) ? theme.c.onAccent : ch.label })
      } else {
        Text(k.label)
          .fontSize(k.label.length > 2 ? 13 : 15)
          .fontFamily('monospace')
          .fontWeight(FontWeight.Medium)
          .fontColor(this.keyActive(k) ? theme.c.onAccent : ch.label)
          .maxLines(1)
      }
    }
    .height(36)
    .constraintSize({ minWidth: 38 })
    .padding({ left: 10, right: 10 })
    .borderRadius(9)
    .backgroundColor(this.keyActive(k) ? theme.c.accent : ch.tertiaryFill)
    .stateStyles({ pressed: { .backgroundColor(this.keyActive(k) ? theme.c.accent : ch.fill) } })
    .accessibilityText(k.kind === 'action' ? t(k.id === 'snippets' ? 'terminal_snippets' : 'paste') : k.label)
    .onClick(() => this.onKey(k))
  }

  /** 底部特殊键条：常驻、横向滚动；Ctrl / Alt 是一次性修饰键（按下高亮）。最左是弹出键盘。 */
  @Builder
  extraKeysBar(ch: Chrome) {
    Row() {
      if (this.keyboardUp) {
        // 键盘弹着：收起键盘
        Column({ space: 1 }) {
          Icon({ d: Lucide.keyboard, iconSize: 18, weight: 2, color: ch.label })
          Icon({ d: Glyphs.chevronDown, weight: Glyphs.chevronDownWeight, iconSize: 9, color: ch.label })
        }
        .width(38)
        .height(38)
        .justifyContent(FlexAlign.Center)
        .borderRadius(19)
        .stateStyles({ pressed: { .backgroundColor(ch.fill) } })
        .accessibilityText(t('terminal_keyboard_hide'))
        .onClick(() => this.hideKeyboard())
        .margin({ left: 6 })
      } else {
        CircleIconButton({
          icon: Lucide.keyboard,
          buttonSize: 38,
          glyphSize: 20,
          weight: 2,
          tint: ch.label,
          bgColor: Color.Transparent,
          onTap: () => this.input.showKeyboard()
        })
          .accessibilityText(t('terminal_keyboard'))
          .margin({ left: 6 })
      }
      Scroll() {
        Row({ space: 6 }) {
          ForEach(EXTRA_KEYS, (k: XKey) => {
            if (k.kind === 'sep') {
              Row().width(1).height(22).backgroundColor(ch.separator).margin({ left: 2, right: 2 })
            } else {
              this.keyCap(k, ch)
            }
          }, (k: XKey) => k.id)
        }
        .padding({ left: 2, right: 10 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .height(50)
  }

  // ---------------- 面板 ----------------

  private openSnippets(): void {
    this.snippets = loadSnippets();
    this.snippetsOpen = true;
  }

  @Builder
  snippetsSheet() {
    IosSheet({
      sheetTitle: t('snippets_title'),
      onClose: () => { this.snippetsOpen = false; },
      content: () => { this.snippetsBody(); }
    })
  }

  @Builder
  snippetsBody() {
    SnippetsPanel({
      snippets: this.snippets,
      onInsert: (sn: SnippetItem) => {
        this.snippetsOpen = false;
        this.input.sendText(sn.command);
      },
      onRun: (sn: SnippetItem) => {
        this.snippetsOpen = false;
        this.input.sendText(sn.command + '\r');
      }
    })
  }

  @Builder
  sessionsSheet() {
    IosSheet({
      sheetTitle: t('terminal_sessions'),
      onClose: () => { this.sessionsOpen = false; },
      content: () => { this.sessionsBody(); }
    })
  }

  @Builder
  sessionsBody() {
    if (this.active() !== null) {
      SessionsPanel({
        tabs: app.sessions.terminals,
        activeId: this.active()!.id,
        remoteTitle: this.active()!.isSsh ? '' : t('terminal_remote_sessions', this.active()!.targetName),
        remote: this.remote,
        openRemoteIds: this.openRemoteIds(),
        onSelect: (id: string) => {
          app.sessions.selectTerminal(id);
          this.sessionsOpen = false;
        },
        onAttachSession: (sid: string) => {
          const s = this.active();
          this.sessionsOpen = false;
          if (s !== null && !s.isSsh) {
            app.sessions.openDeviceTerminal(s.deviceId, sid);
          }
        },
        onKillRemote: (sid: string) => {
          const s = this.active();
          if (s !== null) {
            this.killRemote(s, sid);
          }
        },
        onNew: () => {
          const s = this.active();
          this.sessionsOpen = false;
          if (s !== null) {
            this.newSession(s);
          }
        }
      })
    }
  }

  @Builder
  killDialog() {
    ConfirmDialog({
      alertTitle: t('terminal_kill_title'),
      message: t('terminal_kill_message'),
      confirmText: t('terminal_kill'),
      destructive: true,
      onConfirm: () => {
        if (this.killingId.length > 0) {
          app.sessions.closeTerminal(this.killingId, true);
        }
      },
      onDismiss: () => { this.killingId = ''; }
    })
  }

  // ---------------- 页面 ----------------

  @Builder
  page(s: TerminalSession) {
    Column() {
      this.topBar(s, this.chrome(s))
      if (app.sessions.terminals.length > 1) {
        this.tabStrip(s, this.chrome(s))
      }
      Stack({ alignContent: Alignment.Bottom }) {
        TerminalView({
          session: s,
          input: this.input,
          themeId: this.themeId(s),
          fontSize: prefs.terminalFontSize,
          autoKeyboard: !prefs.terminalInputBox,
          onFontSize: (n: number) => prefs.setTerminalFontSize(n)
        })
          .padding({ left: 4, right: 2, top: 2 })
        this.statusOverlay(s)
      }
      .layoutWeight(1)
      .width('100%')
      Column() {
        Divider().strokeWidth(0.5).color(this.chrome(s).separator)
        if (prefs.terminalInputBox) {
          this.inputBoxRow(this.chrome(s))
        }
        this.extraKeysBar(this.chrome(s))
      }
      .width('100%')
      .backgroundColor(this.chrome(s).secondaryBackground)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.bgOf(s))
  }

  build() {
    Stack() {
      if (this.active() !== null) {
        this.page(this.active()!)
      }
      // 面板挂点（不占位置；一个组件上每种弹层只能挂一个）
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindSheet(this.snippetsOpen, this.snippetsSheet(), iosSheetOptions(() => { this.snippetsOpen = false; }))
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindSheet(this.sessionsOpen, this.sessionsSheet(), iosSheetOptions(() => { this.sessionsOpen = false; }))
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindContentCover(this.killingId.length > 0, this.killDialog(), iosAlertOptions(() => { this.killingId = ''; }))
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Top)
  }
}
