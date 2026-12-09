import SwiftUI
import UIKit
import GalaxyKit

/// 远程桌面的语音输入：不弹半屏系统键盘也能往被控机打字。
/// 常驻一个悬浮话筒（与左侧悬浮鼠标按键同样式，默认在右侧菜单把手旁边）：顶部把手拖动换位置，按住话筒说话（本机识别），上滑取消。
/// 识别结果先进屏幕上方的确认卡片（VoiceDraftCard，内置键盘空格长按说话也用它）。
struct VoicePad: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var voice: VoiceInput
    @EnvironmentObject var app: AppModel
    @Environment(\.loc) private var loc
    @State private var dragStart: CGPoint?
    @State private var pos: CGPoint?
    @GestureState private var pressing = false
    /// 手指还按在话筒上（权限询问、准备识别器期间松手要能察觉）
    @State private var held = false
    /// 上滑超过阈值：松手取消
    @State private var cancelArmed = false

    static let width: CGFloat = 52
    static let keyHeight: CGFloat = 56
    static let handleHeight: CGFloat = 26
    static var height: CGFloat { handleHeight + keyHeight + 8 }

    var body: some View {
        ZStack(alignment: .top) {
            GeometryReader { geo in
                let maxX = max(geo.size.width - Self.width, 0)
                let maxY = max(geo.size.height - Self.height, 0)
                let p = pos ?? CGPoint(x: app.settings.voicePadX, y: app.settings.voicePadY)
                let bubbleRight = p.x < 0.5
                button(maxX: maxX, maxY: maxY, p: p)
                    .overlay(alignment: bubbleRight ? .topLeading : .topTrailing) {
                        if showBubble {
                            bubble
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(width: min(280, max(geo.size.width - Self.width - 24, 120)))
                                .offset(x: bubbleRight ? Self.width + 10 : -(Self.width + 10))
                                .allowsHitTesting(false)
                        }
                    }
                    .offset(x: p.x * maxX, y: p.y * maxY)
            }
            .padding(RemoteScreen.floatMargin)
            .ignoresSafeArea(.container)
        }
        .task { await voice.prepare() }
    }

    private var showBubble: Bool { voice.phase != .idle || voice.preparingModel }

    // MARK: 悬浮话筒

    private func button(maxX: CGFloat, maxY: CGFloat, p: CGPoint) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DockColors.dim)
                .frame(maxWidth: .infinity)
                .frame(height: Self.handleHeight)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { g in
                            let start = dragStart ?? p
                            if dragStart == nil { dragStart = p }
                            let nx = maxX > 0 ? min(max(start.x * maxX + g.translation.width, 0), maxX) / maxX : 0
                            let ny = maxY > 0 ? min(max(start.y * maxY + g.translation.height, 0), maxY) / maxY : 0
                            pos = CGPoint(x: nx, y: ny)
                        }
                        .onEnded { _ in
                            dragStart = nil
                            if let pos {
                                app.settings.voicePadX = pos.x
                                app.settings.voicePadY = pos.y
                            }
                        }
                )
                .accessibilityLabel(loc("remote.voicePadMove"))
            mic
                .padding(4)
                .frame(height: Self.keyHeight + 8)
        }
        .frame(width: Self.width, height: Self.height)
        .galaxyGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), dark: true)
        .accessibilityIdentifier("voice-pad")
    }

    private var mic: some View {
        // 手指一按下就高亮（与安卓一致），不等识别器开始听
        let listening = voice.phase == .listening || (pressing && voice.phase != .finishing)
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cancelArmed ? DockColors.danger : (listening ? DockColors.accent : Color.clear))
            // 说话时外框随音量放大
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(DockColors.accent.opacity(listening && !cancelArmed ? 0.55 : 0), lineWidth: 2)
                .scaleEffect(1 + CGFloat(voice.level) * 0.25)
                .animation(.easeOut(duration: 0.08), value: voice.level)
            if voice.phase == .finishing {
                ProgressView().tint(.white)
            } else {
                Image(systemName: cancelArmed ? "xmark" : "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(listening && !cancelArmed ? DockColors.onAccent : .white)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($pressing) { _, s, _ in s = true }
                .onChanged { g in
                    let armed = g.translation.height < -50
                    if armed != cancelArmed {
                        cancelArmed = armed
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }
        )
        .onChange(of: pressing) { p in
            if p { press() } else { release() }
        }
        .accessibilityLabel(loc("remote.voiceHold"))
    }

    private func press() {
        held = true
        cancelArmed = false
        VoiceHold.press(session: session)
    }

    private func release() {
        held = false
        let cancel = cancelArmed
        cancelArmed = false
        VoiceHold.release(session: session, cancel: cancel)
    }

    // MARK: 识别中的文字气泡

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            if voice.text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                (Text(voice.finalized).foregroundColor(.white) + Text(voice.volatile).foregroundColor(.white.opacity(0.6)))
                    .font(.system(size: 16))
                    .lineLimit(6)
                    .truncationMode(.head)
            }
            if voice.phase == .listening {
                Text(loc(cancelArmed ? "remote.voiceReleaseCancel" : "remote.voiceReleaseDone"))
                    .font(.system(size: 12))
                    .foregroundStyle(cancelArmed ? DockColors.danger : DockColors.dim)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .galaxyGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), dark: true)
    }

    private var placeholder: String {
        if voice.preparingModel { return loc("remote.voicePreparing") }
        if voice.phase == .finishing { return loc("remote.voiceRecognizing") }
        return loc("remote.voiceListening")
    }
}

/// 按住说话的公共流程（悬浮话筒、内置键盘空格长按共用）：按下立刻开始，松手把结果接到确认卡片里
@MainActor
enum VoiceHold {
    static func press(session: RemoteSession) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        VoiceInput.shared.begin { error in report(error, session: session) }
    }

    static func release(session: RemoteSession, cancel: Bool) {
        let voice = VoiceInput.shared
        guard voice.phase == .listening else { return }
        if cancel {
            voice.cancel()
            return
        }
        Task {
            do {
                let text = try await voice.finish()
                if text.isEmpty {
                    if session.voiceDraft == nil { session.hud.show(Localization.shared.strings("remote.voiceEmpty"), "") }
                } else {
                    // 卡片已经打开：接在后面
                    session.voiceDraft = (session.voiceDraft ?? "") + text
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } catch {
                report(error, session: session)
            }
        }
    }

    static func report(_ error: Error, session: RemoteSession) {
        let L = Localization.shared.strings
        switch error as? VoiceInput.Failure {
        case .micDenied?: session.hud.show(L("remote.voiceMicDenied"), L("remote.voiceOpenSettings"))
        case .speechDenied?: session.hud.show(L("remote.voiceSpeechDenied"), L("remote.voiceOpenSettings"))
        case .unsupported?: session.hud.show(L("remote.voiceUnsupported"), "")
        default: session.hud.show(L("remote.voiceFailed"), error.localizedDescription)
        }
    }
}

/// 识别结果的确认卡片：屏幕上方，可以改字，再按住说话会接在后面；点「发送」才输入到被控机
struct VoiceDraftCard: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.loc) private var loc
    @FocusState private var editing: Bool

    private var binding: Binding<String> {
        Binding(get: { session.voiceDraft ?? "" }, set: { session.voiceDraft = $0 })
    }

    var body: some View {
        let empty = (session.voiceDraft ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: binding)
                .focused($editing)
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .tint(DockColors.accent)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 64, maxHeight: 120)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                .accessibilityLabel(loc("remote.voiceDraft"))
            HStack(spacing: 10) {
                Button {
                    editing = false
                    session.voiceDraft = nil
                } label: {
                    Text(loc("common.cancel"))
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .frame(height: 36)
                        .padding(.horizontal, 16)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: send) {
                    Text(loc("remote.voiceSend"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DockColors.onAccent)
                        .frame(height: 36)
                        .padding(.horizontal, 22)
                        .background(Capsule().fill(DockColors.accent))
                        .opacity(empty ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .disabled(empty)
            }
        }
        .padding(12)
        .galaxyGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), dark: true)
        .frame(maxWidth: 440)
        .onChange(of: VoiceInput.shared.phase) { p in
            // 说话前收起编辑键盘，免得挡住画面
            if p == .listening { editing = false }
        }
        .accessibilityIdentifier("voice-draft")
    }

    private func send() {
        guard let text = session.voiceDraft, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editing = false
        session.voiceDraft = nil
        session.send([.text(text: text)])
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
