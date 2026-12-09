import SwiftUI
import UIKit
import SwiftTerm
import GalaxyKit

/// 把会话里常驻的终端视图嵌进 SwiftUI（切换会话时换子视图，缓冲区不丢）。
struct TerminalHost: UIViewRepresentable {
    let session: TerminalSession

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = session.view.backgroundColor
        return v
    }

    func updateUIView(_ container: UIView, context: Context) {
        if session.view.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            session.view.frame = container.bounds
            session.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(session.view)
        }
        container.backgroundColor = session.view.backgroundColor
    }
}

struct TerminalScreen: View {
    @ObservedObject var session: TerminalSession
    @EnvironmentObject var app: AppModel
    @ObservedObject private var voice = VoiceInput.shared
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var showSnippets = false
    @State private var line = ""
    @State private var keyboardShown = false
    /// 这次语音是终端输入框发起的（远程桌面的悬浮话筒共用同一个识别器）
    @State private var voiceOwned = false

    var body: some View {
        let theme = session.theme
        VStack(spacing: 0) {
            ZStack {
                TerminalHost(session: session)
                    .padding(.horizontal, 4)
                    .background(Color(uiColor: session.view.backgroundColor ?? theme.uiBackground))
                statusOverlay
            }
            if session.inputBox { inputBox }
            // 键盘收起时底部也有快捷键条（键盘弹出时它挂在键盘上方）。
            // 终端在输入状态时键盘上方那份已经在显示（接外接键盘时它就贴在底部），不再重复一份
            if !keyboardShown && !session.editing {
                KeyBarHost(bar: session.dockedKeyBar).frame(height: 46)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
        .background(Color(uiColor: session.view.backgroundColor ?? theme.uiBackground).ignoresSafeArea())
        .sheet(isPresented: $showSnippets) {
            SnippetPicker { text, run in
                showSnippets = false
                session.send(text: run ? text + "\r" : text)
            }
            .environmentObject(app)
            .environmentObject(app.account)
        }
        .onAppear {
            session.onShowSnippets = { showSnippets = true }
            // 打开或连上时自动弹键盘（三端统一）
            if session.status == .connected { _ = session.view.becomeFirstResponder() }
            // 终端开着时屏幕常亮（与安卓一致）
            IdleTimerLock.acquire()
        }
        .onDisappear {
            IdleTimerLock.release()
            if voiceOwned { voice.cancel(); voiceOwned = false }
        }
        .onChange(of: session.status) { s in
            if s == .connected { _ = session.view.becomeFirstResponder() }
        }
        .onChange(of: app.settings.terminalTheme) { _ in session.applyTheme() }
    }

    /// 连接中 / 断开 / 已结束：浮在终端下方的玻璃胶囊（与安卓一致）。
    /// 进程已退出只给「新建会话」（新开一个标签）；失败或断开只给「重新连接」
    @ViewBuilder private var statusOverlay: some View {
        switch session.status {
        case .connected:
            EmptyView()
        case .connecting, .detached, .exited, .failed:
            VStack {
                Spacer()
                HStack(spacing: 10) {
                    if session.status == .connecting {
                        ProgressView()
                        Text(loc("terminal.connecting")).font(.subheadline).foregroundStyle(p.text)
                            .padding(.trailing, 10)
                    } else {
                        Text(message).font(.subheadline).foregroundStyle(p.text)
                            .lineLimit(2)
                            .frame(maxWidth: 220, alignment: .leading)
                        if case .exited = session.status {
                            Button(loc("terminal.newSession")) { app.openTerminal(session.target, ask: false) }
                                .buttonStyle(SecondaryButtonStyle(neutral: true, compact: true))
                        } else {
                            Button(loc("terminal.reconnect")) { session.reconnect() }
                                .buttonStyle(CompactProminentButtonStyle())
                        }
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.vertical, 8)
                .frame(minHeight: 52)
                .galaxyGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), elevated: true)
            }
            .padding(16)
        }
    }

    private var message: String {
        switch session.status {
        case .detached: return loc("terminal.disconnected")
        case .exited(let c): return c.map { loc("terminal.exitedCode", $0) } ?? loc("terminal.exited")
        case .failed(let m): return m.isEmpty ? loc("terminal.disconnected") : m
        default: return ""
        }
    }

    /// 输入框模式：多行（最多 4 行），语音按钮，发送（与安卓一致）；回车即发送
    private var inputBox: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(loc("terminal.inputHint"), text: $line, axis: .vertical)
                .lineLimit(1...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.subheadline, design: .monospaced))
                .submitLabel(.send)
                .onChange(of: line) { v in
                    // 多行输入框里回车键不触发提交：读到换行就当发送
                    if v.contains("\n") {
                        line = v.replacingOccurrences(of: "\n", with: "")
                        sendLine()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(p.elevated))
            Button(action: toggleVoice) {
                let listening = voiceOwned && voice.phase != .idle
                Image(systemName: listening ? "stop.fill" : "mic")
                    .font(.system(size: listening ? 14 : 17, weight: .medium))
                    .foregroundStyle(listening ? Color.white : p.text)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(listening ? p.danger : p.elevated))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("terminal.voice"))
            Button(action: sendLine) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(p.accentText)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(p.accent))
            }
            .buttonStyle(.plain)
            .disabled(!session.isLive)
            .opacity(session.isLive ? 1 : 0.5)
            .accessibilityLabel(loc("terminal.send"))
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func sendLine() {
        guard session.isLive else { return }
        session.send(text: line + "\r")
        line = ""
    }

    /// 语音输入：点一下开始听，再点一下结束，识别出的文字直接输入终端（不回车，与安卓一致）
    private func toggleVoice() {
        switch voice.phase {
        case .idle:
            voiceOwned = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            voice.begin { error in
                voiceOwned = false
                reportVoice(error)
            }
        case .listening:
            guard voiceOwned else { return }
            Task {
                defer { voiceOwned = false }
                do {
                    let text = try await voice.finish()
                    if text.isEmpty {
                        app.showToast(loc("remote.voiceEmpty"))
                    } else if session.isLive {
                        session.send(text: text)
                    }
                } catch {
                    reportVoice(error)
                }
            }
        case .finishing:
            break
        }
    }

    private func reportVoice(_ error: Error) {
        switch error as? VoiceInput.Failure {
        case .micDenied?: app.showToast(loc("remote.voiceMicDenied"), error: true)
        case .speechDenied?: app.showToast(loc("remote.voiceSpeechDenied"), error: true)
        case .unsupported?: app.showToast(loc("remote.voiceUnsupported"), error: true)
        default: app.showToast(loc("remote.voiceFailed") + " " + error.localizedDescription, error: true)
        }
    }
}

/// 屏幕常亮：有终端页显示着就不自动锁屏（切换标签时新旧页面出现 / 消失的先后不定，所以计数）
@MainActor
enum IdleTimerLock {
    private static var count = 0
    static func acquire() {
        count += 1
        UIApplication.shared.isIdleTimerDisabled = true
    }
    static func release() {
        count = max(0, count - 1)
        if count == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

/// 代码片段：点一下直接执行，「插入」只放进命令行不回车
struct SnippetPicker: View {
    let onPick: (String, Bool) -> Void
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                let items = account.hosts.snippets.filter { e in
                    guard !query.isEmpty, case .snippet(let label, let cmd, let tags) = e.data else { return true }
                    let q = query.lowercased()
                    return label.lowercased().contains(q) || cmd.lowercased().contains(q) || tags.contains { $0.lowercased().contains(q) }
                }
                if items.isEmpty {
                    // 一个片段都没有 / 有片段但没搜到，两种提示（与安卓一致）
                    EmptyState(icon: "chevron.left.forwardslash.chevron.right",
                               title: loc(account.hosts.snippets.isEmpty ? "snippets.empty" : "search.empty"))
                        .listRowBackground(Color.clear)
                }
                ForEach(items, id: \.id) { e in
                    if case .snippet(let label, let cmd, _) = e.data {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(label).font(.body.weight(.medium)).foregroundStyle(p.text)
                                Text(cmd).font(.caption.monospaced()).foregroundStyle(p.secondaryText).lineLimit(2)
                            }
                            Spacer()
                            Button(loc("snippets.insert")) { onPick(cmd, false) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button { onPick(cmd, true) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .accessibilityLabel(loc("snippets.run"))
                        }
                        .galaxyRow()
                    }
                }
            }
            .galaxyList()
            .searchable(text: $query)
            .navigationTitle(loc("terminal.snippets"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(loc("common.close")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 把快捷键条（UIInputView）放进 SwiftUI 布局里
struct KeyBarHost: UIViewRepresentable {
    let bar: KeyBarView
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.addSubview(bar)
        bar.frame = v.bounds
        bar.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return v
    }
    func updateUIView(_ v: UIView, context: Context) {
        if bar.superview !== v {
            v.subviews.forEach { $0.removeFromSuperview() }
            v.addSubview(bar)
            bar.frame = v.bounds
            bar.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
    }
}
