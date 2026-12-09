import SwiftUI
import UIKit
import GalaxyIme
import GalaxyKit

/// 远程桌面的内置悬浮键盘（iOS 不允许第三方键盘悬浮，所以画在 App 里）。
/// 整屏可拖（左上把手）、可调大小（右上把手）；中文全拼 / 九宫格 / 双拼，英文，日文罗马字 / 12 键假名；
/// 空格长按说话（结果进确认卡片）；工具条上一键切到系统键盘。
struct FloatingKeyboard: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var ime: ImeController
    @ObservedObject var voice: VoiceInput
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.loc) private var loc
    let onHide: () -> Void
    let onSystemKeyboard: () -> Void

    @State private var dragStart: CGPoint?
    @State private var pos: CGPoint?
    @State private var scaleStart: Double?
    @State private var liveScale: Double?

    static let baseWidth: CGFloat = 400
    static let scaleRange: ClosedRange<Double> = 0.7...1.5

    private var scale: CGFloat { CGFloat(liveScale ?? settings.imeScale) }
    private var keyH: CGFloat { 40 * scale }
    private var gap: CGFloat { 5 * scale }
    private var headerH: CGFloat { 38 * scale }
    private var width: CGFloat { Self.baseWidth * scale }
    private var height: CGFloat { headerH + 4 * keyH + 5 * gap + 6 * scale }

    var body: some View {
        GeometryReader { geo in
            let w = min(width, geo.size.width)
            let maxX = max(geo.size.width - w, 0)
            let maxY = max(geo.size.height - height, 0)
            let p = pos ?? CGPoint(x: settings.imeX, y: settings.imeY)
            panel(w: w, maxX: maxX, maxY: maxY, p: p)
                .offset(x: p.x * maxX, y: p.y * maxY)
        }
        .padding(RemoteScreen.floatMargin)
        .ignoresSafeArea(.container)
        .onAppear { ime.warmUp() }
    }

    private func panel(w: CGFloat, maxX: CGFloat, maxY: CGFloat, p: CGPoint) -> some View {
        VStack(spacing: gap) {
            header(maxX: maxX, maxY: maxY, p: p)
            Group {
                if ime.expanded {
                    candidateGrid
                } else if ime.layer == .symbols {
                    SymbolKeys(ime: ime, keyH: keyH, gap: gap, scale: scale, bottom: bottomRow)
                } else if ime.kana12 {
                    KanaKeys(ime: ime, keyH: keyH, gap: gap, scale: scale, bottom: bottomRow)
                } else if ime.t9 {
                    T9Keys(ime: ime, keyH: keyH, gap: gap, scale: scale, bottom: bottomRow)
                } else {
                    LetterKeys(ime: ime, keyH: keyH, gap: gap, scale: scale, semicolon: semicolon, bottom: bottomRow)
                }
            }
            .frame(height: 4 * keyH + 3 * gap)
        }
        .padding(.horizontal, gap)
        .padding(.bottom, gap + 2 * scale)
        .frame(width: w, height: height)
        .galaxyGlass(in: RoundedRectangle(cornerRadius: 16 * scale, style: .continuous), dark: true)
        .accessibilityIdentifier("ime-keyboard")
    }

    /// 微软、搜狗双拼的 ing 在分号键上
    private var semicolon: Bool {
        ime.language == .zh && ime.rimeSchema == .mspy || ime.language == .zh && ime.rimeSchema == .sogou
    }

    // MARK: 顶部：拖动把手 · 候选 / 工具 · 调大小

    private func header(maxX: CGFloat, maxY: CGFloat, p: CGPoint) -> some View {
        HStack(spacing: 2 * scale) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 13 * scale, weight: .semibold))
                .foregroundStyle(DockColors.dim)
                .frame(width: 30 * scale, height: headerH)
                .contentShape(Rectangle())
                .gesture(moveGesture(maxX: maxX, maxY: maxY, p: p))
                .accessibilityLabel(loc("ime.move"))
            if voice.phase != .idle || voice.preparingModel {
                voiceLine
            } else if ime.state.composing {
                candidateBar
            } else {
                toolbar
            }
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12 * scale, weight: .semibold))
                .foregroundStyle(DockColors.dim)
                .frame(width: 30 * scale, height: headerH)
                .contentShape(Rectangle())
                .gesture(resizeGesture)
                .accessibilityLabel(loc("ime.resize"))
        }
        .frame(height: headerH)
    }

    private func moveGesture(maxX: CGFloat, maxY: CGFloat, p: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let start = dragStart ?? p
                if dragStart == nil { dragStart = p }
                let nx = maxX > 0 ? min(max(start.x * maxX + g.translation.width, 0), maxX) / maxX : 0.5
                let ny = maxY > 0 ? min(max(start.y * maxY + g.translation.height, 0), maxY) / maxY : 1
                pos = CGPoint(x: nx, y: ny)
            }
            .onEnded { _ in
                dragStart = nil
                if let pos {
                    settings.imeX = pos.x
                    settings.imeY = pos.y
                }
            }
    }

    /// 右上把手往右上拖变大、往左下拖变小
    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let start = scaleStart ?? settings.imeScale
                if scaleStart == nil { scaleStart = start }
                let delta = (g.translation.width - g.translation.height) / (Self.baseWidth * 1.2)
                liveScale = min(max(start + delta, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
            }
            .onEnded { _ in
                if let liveScale { settings.imeScale = liveScale }
                scaleStart = nil
                liveScale = nil
            }
    }

    /// 不在输入时的顶部工具条：收起、切到系统键盘（内置键盘自己的），后面是特殊键条——
    /// 键与顺序同系统键盘上方的键条 / 安卓远程键盘：esc tab ctrl alt win ⇧ 方向 del 退格 回车 ｜ home end pgup pgdn F1–F12。
    /// 修饰键是粘滞的（按一次高亮，下一个键带上它后松开），和系统键盘上方那份共用状态
    private var toolbar: some View {
        HStack(spacing: 0) {
            tool("keyboard.chevron.compact.down", loc("ime.hide"), onHide)
            tool("keyboard", loc("ime.systemKeyboard"), onSystemKeyboard)
            Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 20 * scale).padding(.horizontal, 2 * scale)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3 * scale) {
                    ForEach(Self.specialKeys(mac: session.platform == .macos), id: \.id) { k in
                        if k.id == "|" {
                            Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 20 * scale).padding(.horizontal, 2 * scale)
                        } else {
                            specialKey(k)
                        }
                    }
                }
                .padding(.trailing, 4 * scale)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func tool(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15 * scale, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 34 * scale, height: headerH)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(corner: 8 * scale))
        .accessibilityLabel(label)
    }

    /// 特殊键条的一个键：title 或 symbol；modifier 为真时是粘滞修饰键
    struct SpecialKey {
        let id: String
        var title: String?
        var symbol: String?
        var modifier = false
    }

    static func specialKeys(mac: Bool) -> [SpecialKey] {
        var keys: [SpecialKey] = [
            SpecialKey(id: "esc", title: "esc"),
            SpecialKey(id: "tab", title: "tab"),
            SpecialKey(id: "ctrl", title: mac ? "⌃" : "ctrl", modifier: true),
            SpecialKey(id: "alt", title: mac ? "⌥" : "alt", modifier: true),
            SpecialKey(id: "gui", title: mac ? "⌘" : "win", modifier: true),
            SpecialKey(id: "shift", title: "⇧", modifier: true),
            SpecialKey(id: "left", symbol: "arrow.left"),
            SpecialKey(id: "up", symbol: "arrow.up"),
            SpecialKey(id: "down", symbol: "arrow.down"),
            SpecialKey(id: "right", symbol: "arrow.right"),
            SpecialKey(id: "delete", title: "del"),
            SpecialKey(id: "backspace", symbol: "delete.left"),
            SpecialKey(id: "enter", symbol: "return"),
            SpecialKey(id: "|"),
            SpecialKey(id: "home", title: "home"),
            SpecialKey(id: "end", title: "end"),
            SpecialKey(id: "pageUp", title: "pgup"),
            SpecialKey(id: "pageDown", title: "pgdn"),
        ]
        for n in 1...12 { keys.append(SpecialKey(id: "f\(n)", title: "F\(n)")) }
        return keys
    }

    private func specialKey(_ k: SpecialKey) -> some View {
        let on = k.modifier && (session.keyMods[k.id] ?? false)
        return Button {
            if k.modifier {
                session.canvas.toggleModifier(k.id)
            } else {
                // 工具条只在没有正在输入的拼音 / 假名时显示，直接发功能键（带上按着的修饰键）
                session.canvas.pressKey(k.id)
            }
        } label: {
            Group {
                if let symbol = k.symbol {
                    Image(systemName: symbol).font(.system(size: 13 * scale, weight: .medium))
                } else {
                    Text(k.title ?? "").font(.system(size: 13 * scale, weight: .medium, design: .monospaced))
                }
            }
            .foregroundStyle(on ? DockColors.onAccent : .white.opacity(0.9))
            .padding(.horizontal, 7 * scale)
            .frame(minWidth: 32 * scale, minHeight: headerH - 10 * scale)
            .background(RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
                .fill(on ? DockColors.accent : Color.white.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(corner: 7 * scale))
        .accessibilityLabel(k.title ?? Self.symbolLabel(k.id, loc))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private static func symbolLabel(_ id: String, _ loc: Strings) -> String {
        switch id {
        case "left": return loc("ime.left")
        case "up": return loc("ime.up")
        case "down": return loc("ime.down")
        case "right": return loc("ime.right")
        case "enter": return loc("ime.enter")
        case "backspace": return loc("ime.backspace")
        default: return id
        }
    }

    private var voiceLine: some View {
        let text = voice.text
        return Group {
            if text.isEmpty {
                Text(loc(voice.preparingModel ? "remote.voicePreparing" : (voice.phase == .finishing ? "remote.voiceRecognizing" : "remote.voiceListening")))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                Text(voice.finalized).foregroundColor(.white) + Text(voice.volatile).foregroundColor(.white.opacity(0.6))
            }
        }
        .font(.system(size: 15 * scale))
        .lineLimit(1)
        .truncationMode(.head)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 候选

    private var candidateBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ime.state.preedit)
                .font(.system(size: 11 * scale))
                .foregroundStyle(DockColors.dim)
                .lineLimit(1)
                .padding(.leading, 6 * scale)
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(ime.state.candidates.enumerated()), id: \.offset) { i, c in
                            Button { ime.select(i) } label: {
                                Text(c)
                                    .font(.system(size: 17 * scale, weight: i == 0 ? .semibold : .regular))
                                    .foregroundStyle(i == 0 ? DockColors.accent : .white)
                                    .padding(.horizontal, 8 * scale)
                                    .frame(minWidth: 30 * scale, minHeight: headerH - 14 * scale)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(KeyPressStyle(corner: 6 * scale))
                        }
                    }
                }
                Button { ime.expanded.toggle() } label: {
                    Image(systemName: ime.expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13 * scale, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 30 * scale, height: headerH - 14 * scale)
                        .contentShape(Rectangle())
                }
                .buttonStyle(KeyPressStyle(corner: 6 * scale))
                .accessibilityLabel(loc("ime.moreCandidates"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var candidateGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56 * scale), spacing: gap)], spacing: gap) {
                ForEach(Array(ime.state.candidates.enumerated()), id: \.offset) { i, c in
                    Button { ime.select(i) } label: {
                        Text(c)
                            .font(.system(size: 17 * scale))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: keyH)
                            .background(RoundedRectangle(cornerRadius: 7 * scale).fill(Color.white.opacity(0.1)))
                    }
                    .buttonStyle(KeyPressStyle(corner: 7 * scale))
                }
            }
        }
    }

    // MARK: 底行：123 · 地球 · 标点 · 空格（长按说话）· 标点 · 回车

    private var bottomRow: AnyView {
        AnyView(HStack(spacing: gap) {
            KeyCap(label: ime.layer == .symbols ? langLabel : "123", style: .function, scale: scale) { ime.toggleLayer() }
                .frame(width: 52 * scale)
            KeyCap(symbol: "globe", style: .function, scale: scale) { ime.nextLanguage() }
                .frame(width: 42 * scale)
                .accessibilityLabel(loc("ime.switchLanguage"))
            if ime.layer == .letters && !ime.t9 && !ime.kana12 {
                KeyCap(label: commaLabel, style: .normal, scale: scale) { ime.punct(",") }
                    .frame(width: 34 * scale)
            }
            SpaceKey(ime: ime, session: session, voice: voice, scale: scale, label: spaceLabel)
            if ime.layer == .letters && !ime.t9 && !ime.kana12 {
                KeyCap(label: periodLabel, style: .normal, scale: scale) { ime.punct(".") }
                    .frame(width: 34 * scale)
            }
            KeyCap(symbol: "return", style: .accent, scale: scale) { ime.enter() }
                .frame(width: 58 * scale)
                .accessibilityLabel(loc("ime.enter"))
        }
        .frame(height: keyH))
    }

    private var langLabel: String {
        switch ime.language { case .zh: return "中"; case .en: return "ABC"; case .ja: return "あ" }
    }
    private var spaceLabel: String {
        switch ime.language { case .zh: return "中文"; case .en: return "English"; case .ja: return "日本語" }
    }
    private var commaLabel: String { ime.language == .zh ? "，" : (ime.language == .ja ? "、" : ",") }
    private var periodLabel: String { ime.language == .zh ? "。" : (ime.language == .ja ? "。" : ".") }
}

// MARK: 键帽

struct KeyCap: View {
    enum Style { case normal, function, accent }
    var label: String? = nil
    var sub: String? = nil
    var symbol: String? = nil
    var style: Style = .normal
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
            action()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 7 * scale, style: .continuous).fill(fill)
                VStack(spacing: 0) {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 16 * scale, weight: .medium))
                    } else if let label {
                        Text(label).font(.system(size: (label.count > 2 ? 14 : 19) * scale))
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    if let sub {
                        Text(sub).font(.system(size: 9 * scale)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                .foregroundStyle(style == .accent ? DockColors.onAccent : .white)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(corner: 7 * scale))
    }

    private var fill: Color {
        switch style {
        case .normal: return Color.white.opacity(0.16)
        case .function: return Color.white.opacity(0.07)
        case .accent: return DockColors.accent
        }
    }
}

/// 按下立刻变亮（不等抬手）
struct KeyPressStyle: ButtonStyle {
    let corner: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0)))
    }
}

/// 空格：点一下是空格（正在输入时选第一个候选），按住 0.3 秒开始说话，上滑取消
struct SpaceKey: View {
    @ObservedObject var ime: ImeController
    @ObservedObject var session: RemoteSession
    @ObservedObject var voice: VoiceInput
    let scale: CGFloat
    let label: String
    @Environment(\.loc) private var loc
    @State private var down = false
    @State private var holdTask: Task<Void, Never>?
    @State private var talking = false
    @State private var cancelArmed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
                .fill(cancelArmed ? DockColors.danger : (talking ? DockColors.accent : Color.white.opacity(down ? 0.32 : 0.16)))
            if talking {
                HStack(spacing: 6 * scale) {
                    Image(systemName: cancelArmed ? "xmark" : "mic.fill")
                    Text(loc(cancelArmed ? "remote.voiceReleaseCancel" : "remote.voiceReleaseDone")).lineLimit(1).minimumScaleFactor(0.6)
                }
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundStyle(cancelArmed ? .white : DockColors.onAccent)
            } else {
                HStack(spacing: 4 * scale) {
                    Text(label).font(.system(size: 13 * scale))
                    Image(systemName: "mic").font(.system(size: 10 * scale)).opacity(0.6)
                }
                .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { g in
                    if !down {
                        down = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            guard !Task.isCancelled, down else { return }
                            talking = true
                            VoiceHold.press(session: session)
                        }
                    }
                    if talking {
                        let armed = g.translation.height < -40
                        if armed != cancelArmed {
                            cancelArmed = armed
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                }
                .onEnded { _ in
                    holdTask?.cancel()
                    holdTask = nil
                    if talking {
                        VoiceHold.release(session: session, cancel: cancelArmed)
                    } else {
                        ime.space()
                    }
                    down = false
                    talking = false
                    cancelArmed = false
                }
        )
        .accessibilityLabel(loc("ime.spaceHint"))
    }
}

// MARK: 26 键（中文全拼 / 双拼、英文、日文罗马字）

private struct LetterKeys: View {
    @ObservedObject var ime: ImeController
    let keyH: CGFloat, gap: CGFloat, scale: CGFloat
    let semicolon: Bool
    let bottom: AnyView

    private let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]

    var body: some View {
        VStack(spacing: gap) {
            row(rows[0])
            HStack(spacing: gap) {
                Spacer(minLength: 0).frame(width: semicolon ? 0 : 14 * scale)
                ForEach(Array(rows[1]), id: \.self) { c in letter(String(c)) }
                if semicolon { KeyCap(label: ";", scale: scale) { ime.letter(";") } }
                Spacer(minLength: 0).frame(width: semicolon ? 0 : 14 * scale)
            }
            .frame(height: keyH)
            HStack(spacing: gap) {
                KeyCap(symbol: ime.shift ? "shift.fill" : "shift", style: ime.shift ? .accent : .function, scale: scale) { ime.shift.toggle() }
                    .frame(width: 46 * scale)
                ForEach(Array(rows[2]), id: \.self) { c in letter(String(c)) }
                KeyCap(symbol: "delete.left", style: .function, scale: scale) { ime.backspace() }
                    .frame(width: 46 * scale)
            }
            .frame(height: keyH)
            bottom
        }
    }

    private func row(_ s: String) -> some View {
        HStack(spacing: gap) { ForEach(Array(s), id: \.self) { c in letter(String(c)) } }.frame(height: keyH)
    }

    private func letter(_ c: String) -> some View {
        KeyCap(label: ime.shift ? c.uppercased() : c, scale: scale) { ime.letter(c) }
    }
}

// MARK: 中文九宫格

private struct T9Keys: View {
    @ObservedObject var ime: ImeController
    @Environment(\.loc) private var loc
    let keyH: CGFloat, gap: CGFloat, scale: CGFloat
    let bottom: AnyView

    private let digits: [(String, String)] = [("'", "分词"), ("2", "ABC"), ("3", "DEF"), ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
                                               ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")]
    private let puncts = ["，", "。", "？"]

    var body: some View {
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: gap) {
                    KeyCap(label: puncts[r], style: .function, scale: scale) { ime.punct([",", ".", "?"][r]) }
                        .frame(width: 52 * scale)
                    ForEach(0..<3, id: \.self) { c in
                        let d = digits[r * 3 + c]
                        KeyCap(label: d.1, sub: d.0 == "'" ? nil : d.0, scale: scale) { ime.t9Key(d.0) }
                    }
                    side(r).frame(width: 58 * scale)
                }
                .frame(height: keyH)
            }
            bottom
        }
    }

    @ViewBuilder private func side(_ r: Int) -> some View {
        switch r {
        case 0: KeyCap(symbol: "delete.left", style: .function, scale: scale) { ime.backspace() }
        case 1: KeyCap(label: loc("ime.reset"), style: .function, scale: scale) { ime.resetInput() }
        default: KeyCap(label: "！", style: .function, scale: scale) { ime.punct("!") }
        }
    }
}

// MARK: 日文 12 键（点按轮换、滑动直选）

private struct KanaKeys: View {
    @ObservedObject var ime: ImeController
    let keyH: CGFloat, gap: CGFloat, scale: CGFloat
    let bottom: AnyView

    var body: some View {
        VStack(spacing: gap) {
            HStack(spacing: gap) {
                KeyCap(symbol: "arrow.right", style: .function, scale: scale) { ime.kanaBreak() }.frame(width: 52 * scale)
                flick(0); flick(1); flick(2)
                KeyCap(symbol: "delete.left", style: .function, scale: scale) { ime.backspace() }.frame(width: 58 * scale)
            }
            .frame(height: keyH)
            HStack(spacing: gap) {
                KeyCap(label: "゛゜小", style: .function, scale: scale) { ime.kanaToggle() }.frame(width: 52 * scale)
                flick(3); flick(4); flick(5)
                flick(10).frame(width: 58 * scale)
            }
            .frame(height: keyH)
            HStack(spacing: gap) {
                KeyCap(label: "ー", style: .function, scale: scale) { ime.punct("ー") }.frame(width: 52 * scale)
                flick(6); flick(7); flick(8)
                flick(9).frame(width: 58 * scale)
            }
            .frame(height: keyH)
            bottom
        }
    }

    private func flick(_ key: Int) -> some View {
        FlickKey(row: Kana.rows[key], scale: scale) { dir in
            if dir == 0 { ime.kanaTap(key) } else { ime.kanaFlick(key, direction: dir) }
        }
    }
}

/// 一个假名键：点按 = 0，滑动 左 1 上 2 右 3 下 4；按着时显示将要输入的假名
private struct FlickKey: View {
    let row: [String]
    let scale: CGFloat
    let action: (Int) -> Void
    @State private var dir: Int?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
                .fill(Color.white.opacity(dir == nil ? 0.16 : 0.32))
            Text(dir.map { row[$0] } ?? row[0])
                .font(.system(size: 19 * scale))
                .foregroundStyle(dir.map { $0 == 0 } ?? true ? .white : DockColors.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let d = Self.direction(g.translation, threshold: 18 * scale)
                    if d != dir {
                        if dir == nil { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5) }
                        dir = d
                    }
                }
                .onEnded { g in
                    action(Self.direction(g.translation, threshold: 18 * scale))
                    dir = nil
                }
        )
    }

    static func direction(_ t: CGSize, threshold: CGFloat) -> Int {
        guard hypot(t.width, t.height) >= threshold else { return 0 }
        if abs(t.width) > abs(t.height) { return t.width < 0 ? 1 : 3 }
        return t.height < 0 ? 2 : 4
    }
}

// MARK: 数字符号

private struct SymbolKeys: View {
    @ObservedObject var ime: ImeController
    let keyH: CGFloat, gap: CGFloat, scale: CGFloat
    let bottom: AnyView

    private var rows: [[String]] {
        [Array("1234567890").map(String.init),
         ["-", "/", ":", ";", "(", ")", "@", "&", "\"", "'"],
         ime.language == .en ? [".", ",", "?", "!", "#", "%", "*", "+", "="] : ["。", "，", "？", "！", "、", "%", "*", "+", "="]]
    }

    var body: some View {
        VStack(spacing: gap) {
            keys(rows[0])
            keys(rows[1])
            HStack(spacing: gap) {
                ForEach(rows[2], id: \.self) { s in KeyCap(label: s, scale: scale) { ime.symbol(s) } }
                KeyCap(symbol: "delete.left", style: .function, scale: scale) { ime.backspace() }
                    .frame(width: 46 * scale)
            }
            .frame(height: keyH)
            bottom
        }
    }

    private func keys(_ r: [String]) -> some View {
        HStack(spacing: gap) { ForEach(r, id: \.self) { s in KeyCap(label: s, scale: scale) { ime.symbol(s) } } }
            .frame(height: keyH)
    }
}
