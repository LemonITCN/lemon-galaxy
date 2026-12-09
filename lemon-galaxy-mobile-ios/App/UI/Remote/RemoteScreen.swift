import SwiftUI
import UIKit
import GalaxyKit

struct RemoteCanvasHost: UIViewRepresentable {
    let session: RemoteSession
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        return v
    }
    func updateUIView(_ container: UIView, context: Context) {
        if session.canvas.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            session.canvas.frame = container.bounds
            session.canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(session.canvas)
        }
    }
}

/// 右侧菜单的二级面板
enum RemotePanel: Equatable {
    /// more：被控是 Mac 时的「更多」（操作方式、快捷键、工具、断开）
    case display, shortcuts, tools, more
}

/// 右侧菜单里要由画面层处理的操作（其余直接调 RemoteSession）
struct DockActions {
    let switchDisplay: (Int) -> Void
    let pickDisplay: (UInt32) -> Void
    let keyboard: () -> Void
    let mouseMode: () -> Void
    let fit: () -> Void
    let actualSize: () -> Void
    /// 只有 iPhone 有（横屏 / 竖屏切换）
    let rotate: ((_ portraitNow: Bool) -> Void)?
    let files: () -> Void
    let disconnect: () -> Void
    /// iPhone 全屏层：收起画面回到列表（会话照常运行）
    let minimize: (() -> Void)?
}

/// 远程桌面：画面占满（始终保持被控屏幕比例）+ 手势 + 右侧贴边菜单（与安卓端一致）。
/// 收起时是贴右边缘的把手：轻点展开，上下滑动切换显示器，长按后拖动改位置；
/// 展开是右侧竖排菜单，二级面板（显示器、快捷键、工具）从菜单左侧弹出。
struct RemoteScreen: View {
    @ObservedObject var session: RemoteSession
    var onMinimize: (() -> Void)?
    @EnvironmentObject var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.loc) private var loc
    @State private var expanded = false
    @State private var panel: RemotePanel?
    /// 悬浮条离屏幕边缘的距离（不贴死屏幕圆角）
    static let floatMargin: CGFloat = 6

    var body: some View {
        ZStack {
            // 只铺满容器安全区以外的区域：弹出键盘时画面让出键盘的位置（保持倍数与中心）
            RemoteCanvasHost(session: session)
                .ignoresSafeArea(.container)
            statusOverlay
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            recordingBadge
            if session.mouseMode && session.mouseKeysOn && session.status == .streaming {
                // 整块屏幕都能拖（灵动岛两侧、右侧菜单旁、画面外的黑边），不必压在画面上；只离屏幕边缘留一点
                MouseKeysBar(keys: session.mouseKeys)
                    .padding(Self.floatMargin)
                    .ignoresSafeArea(.container)
            }
            if session.voicePadOn && session.status == .streaming && !session.viewOnly {
                // 话筒同样整屏可拖（默认在右侧菜单把手旁边）；确认卡片在 VoicePad 里自己避开安全区
                VoicePad(session: session, voice: VoiceInput.shared)
            }
            if session.keyboardShown && settings.imeBuiltin && session.status == .streaming {
                FloatingKeyboard(session: session, ime: session.ime, voice: VoiceInput.shared,
                                 onHide: { setKeyboard(false) },
                                 onSystemKeyboard: { useBuiltinKeyboard(false) })
            }
            if session.voiceDraft != nil {
                VoiceDraftCard(session: session)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            RemoteNoticeLayer(hud: session.hud)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 16)
            RemoteDock(session: session, actions: dockActions, expanded: $expanded, panel: $panel)
        }
        .background(Color.black.ignoresSafeArea())
        // 外壳把会话放进导航栈（从远程桌面进文件就地压栈）时不显示导航栏
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.palette, Palettes.make(app.settings.palette, dark: true))
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            session.canvas.onHideKeyboard = { setKeyboard(false) }
            session.canvas.onBuiltinKeyboard = { useBuiltinKeyboard(true) }
            OrientationLock.enterRemote()
            // 浮层的选中色跟用户配色走（取深色值）
            let a = Palettes.accentOnDark(app.settings.palette)
            DockColors.accent = a.accent
            DockColors.onAccent = a.text
        }
        .onDisappear {
            // 离开画面（收起、切到别的会话）就停止录像（存下来，回到画面再弹「已保存」），并解除方向锁定
            session.stopRecording(.left)
            // 按着的鼠标键抬起（与安卓一致）
            session.mouseKeys.cancel()
            OrientationLock.release()
        }
        .onChange(of: session.status) { _ in noticeViewOnly() }
        .onAppear { noticeViewOnly() }
        .modifier(RecordingSavedAlert(session: session))
    }

    /// 没有控制权限：出画面后提示一次「只能查看」（与安卓一致）
    private func noticeViewOnly() {
        guard session.status == .streaming, session.viewOnly, !session.viewOnlyNoticeShown else { return }
        session.viewOnlyNoticeShown = true
        session.hud.show(loc("remote.viewOnly"), "")
    }

    private func setKeyboard(_ on: Bool) {
        session.keyboardShown = on
        session.canvas.builtinKeyboard = app.settings.imeBuiltin
        if !on { session.ime.clearComposition() }
        if on { _ = session.canvas.becomeFirstResponder() } else { _ = session.canvas.resignFirstResponder() }
    }

    /// 内置键盘 ↔ 系统键盘（两边键盘上都有切换键；记住选择，下次弹出就是它）
    private func useBuiltinKeyboard(_ on: Bool) {
        session.ime.clearComposition()
        app.settings.imeBuiltin = on
        session.canvas.builtinKeyboard = on
        if session.keyboardShown { _ = session.canvas.becomeFirstResponder() }
    }

    /// 菜单收起时左上角一直显示录像中（红点 + 计时）
    @ViewBuilder private var recordingBadge: some View {
        if let start = session.recordingStartedAt, !expanded {
            RecordingBadge(start: start)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)
        }
    }

    @ViewBuilder private var statusOverlay: some View {
        switch session.status {
        case .streaming:
            EmptyView()
        case .connecting:
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text(loc("remote.connecting")).font(.subheadline).foregroundStyle(.white.opacity(0.8))
            }
        case .reconnecting:
            // 最后一帧留着、压暗；不拦触摸（输入在会话里丢弃，右侧菜单照常可用）
            ZStack {
                dimmer
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text(loc("remote.reconnecting")).font(.subheadline).foregroundStyle(.white.opacity(0.9))
                }
            }
            .allowsHitTesting(false)
        case .failed(let m):
            // 同样压暗，白字不会压在桌面画面上看不清（与安卓一致）
            ZStack {
                dimmer.allowsHitTesting(false)
                failedView(m)
            }
        }
    }

    private var dimmer: some View { Color.black.opacity(0.55).ignoresSafeArea() }

    private func failedView(_ m: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "display.trianglebadge.exclamationmark").font(.system(size: 34)).foregroundStyle(.white.opacity(0.8))
            Text(m.isEmpty ? loc("remote.failed") : m).font(.subheadline).foregroundStyle(.white).multilineTextAlignment(.center)
            HStack {
                Button(loc("common.retry")) { session.retry() }.buttonStyle(.borderedProminent)
                Button(loc("remote.disconnect")) { app.sessions.close(session.id) }.buttonStyle(.bordered).tint(.white)
            }
        }
        .padding(24)
        .frame(maxWidth: 340)
    }

    // MARK: 菜单操作

    private var dockActions: DockActions {
        DockActions(
            switchDisplay: switchDisplay,
            pickDisplay: pickDisplay,
            keyboard: toggleKeyboard,
            mouseMode: toggleMouseMode,
            fit: { session.canvas.fitToScreen() },
            actualSize: { session.canvas.actualSize() },
            rotate: OrientationLock.supported ? { OrientationLock.toggle(portraitNow: $0) } : nil,
            files: { app.openFiles(.device(session.deviceId)) },
            disconnect: { app.sessions.close(session.id) },
            minimize: onMinimize
        )
    }

    /// 循环切换：两块屏时上滑下滑都能换过去
    private func switchDisplay(_ step: Int) {
        let ids = session.displays.map(\.id)
        guard let next = DisplayCycle.next(after: session.displayId, in: ids, step: step) else { return }
        pickDisplay(next)
    }

    private func pickDisplay(_ id: UInt32) {
        // 重连中不切屏（重连按原来那块屏）
        guard session.status != .reconnecting else { return }
        if let d = session.displays.first(where: { $0.id == id }) { showDisplay(d) }
        session.switchDisplay(id)
    }

    /// 「显示器 2 / 3」+「名称 · 分辨率 · 主屏」
    private func showDisplay(_ d: DisplayInfo) {
        let ids = session.displays.map(\.id)
        let i = DisplayCycle.index(of: d.id, in: ids)
        var sub: String = d.name + " · \(d.width)×\(d.height)"
        if d.primary { sub += " · " + loc("remote.primary") }
        session.hud.show(loc("remote.displayN", i + 1, ids.count), sub)
    }

    private func toggleKeyboard() {
        setKeyboard(!session.keyboardShown)
        expanded = false
        panel = nil
    }

    private func toggleMouseMode() {
        let on = !session.mouseMode
        session.mouseMode = on
        app.settings.remoteMouseMode = on
        session.hud.show(loc(on ? "remote.modeMouse" : "remote.modeTouch"), loc(on ? "remote.modeMouseHint" : "remote.modeTouchHint"))
    }
}
