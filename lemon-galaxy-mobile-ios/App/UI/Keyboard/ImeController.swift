import SwiftUI
import UIKit
import GalaxyIme

/// 内置悬浮键盘的输入逻辑：按键交给中文（Rime）/ 日文（azooKey）引擎，上屏的文字和引擎不要的键发给被控机。
/// 「有没有在输入」在引擎队列里判断（快速连按时界面状态可能慢半拍，不能拿它决定退格发不发远端）。
@MainActor
final class ImeController: ObservableObject {
    enum Language: String, CaseIterable { case zh, en, ja }
    enum Layer { case letters, symbols }

    @Published private(set) var state = ImeState()
    @Published var layer: Layer = .letters
    @Published var shift = false
    /// 候选展开成整块
    @Published var expanded = false

    private let settings: AppSettings
    /// 文字、功能键怎么发给被控机（远程画面的 canvas）
    private let sendText: (String) -> Void
    private let sendKey: (String) -> Void

    /// 特殊键条上是否按着修饰键（Ctrl / Alt / Win / Shift）：按着时按键直接发组合键，不进输入法
    var modifiersActive: () -> Bool = { false }

    /// 12 键连按同一个键：轮换上一个假名
    private var kanaCycle: (key: Int, index: Int, at: Date)?

    init(settings: AppSettings, sendText: @escaping (String) -> Void, sendKey: @escaping (String) -> Void) {
        self.settings = settings
        self.sendText = sendText
        self.sendKey = sendKey
    }

    var language: Language { Language(rawValue: settings.imeLanguage) ?? .zh }

    var rimeSchema: RimeSchema {
        switch settings.imeZhLayout {
        case "t9": return .t9
        case "double": return RimeSchema(rawValue: settings.imeDoubleScheme) ?? .ziranma
        default: return .pinyin
        }
    }

    var kana12: Bool { language == .ja && settings.imeJaLayout == "kana" }
    var t9: Bool { language == .zh && settings.imeZhLayout == "t9" }

    func warmUp() {
        RimeEngine.shared.warmUp(rimeSchema)
        KanaEngine.shared.queue.async { KanaEngine.shared.warmUpSync() }
    }

    // MARK: 切换

    func nextLanguage() {
        clearComposition()
        let all = Language.allCases
        let i = all.firstIndex(of: language) ?? 0
        settings.imeLanguage = all[(i + 1) % all.count].rawValue
        layer = .letters
        shift = false
        expanded = false
    }

    func toggleLayer() {
        commitFirstIfComposing {}
        layer = layer == .letters ? .symbols : .letters
    }

    /// 切方案、切语言、收键盘时丢掉正在输入的
    func clearComposition() {
        kanaCycle = nil
        expanded = false
        RimeEngine.shared.clear { [weak self] s in self?.apply(s) }
        KanaEngine.shared.queue.async {
            let s = KanaEngine.shared.clearSync()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(s) } }
        }
    }

    // MARK: 按键

    /// 字母键（26 键）
    func letter(_ c: String) {
        kanaCycle = nil
        if modifiersActive() {
            // 组合键（如 Ctrl+C）：先把正在输入的上屏，再发小写字母，由远程画面带上修饰键
            shift = false
            commitFirstIfComposing { self.sendText(c.lowercased()) }
            return
        }
        switch language {
        case .en:
            sendText(shift ? c.uppercased() : c)
            shift = false
        case .zh:
            if shift {
                // 中文里按着 Shift 打大写字母：先把正在输入的按第一个候选上屏，再直接发
                shift = false
                commitFirstIfComposing { self.sendText(c.uppercased()) }
                return
            }
            rime(Int32(c.unicodeScalars.first!.value), fallback: c)
        case .ja:
            kana { $0.inputSync(c, roman: true) }
        }
    }

    /// 九宫格数字键（2~9）、分词键（'）
    func t9Key(_ c: String) {
        rime(Int32(c.unicodeScalars.first!.value), fallback: nil)
    }

    /// 标点：中文交给 Rime（会先上屏正在输入的再出全角标点），日文正在输入时并进读音，其余直接发
    func punct(_ c: String) {
        kanaCycle = nil
        if modifiersActive() {
            commitFirstIfComposing { self.sendText(c) }
            return
        }
        switch language {
        case .zh where c.unicodeScalars.count == 1 && c.unicodeScalars.first!.isASCII:
            rime(Int32(c.unicodeScalars.first!.value), fallback: c)
        case .ja:
            let s = c
            KanaEngine.shared.queue.async {
                let e = KanaEngine.shared
                let r: ImeState? = e.isComposing ? e.inputSync(s, roman: false) : nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let r { self.apply(r) } else { self.sendText(s) }
                    }
                }
            }
        default:
            commitFirstIfComposing { self.sendText(c) }
        }
    }

    /// 符号层的键：先把正在输入的上屏
    func symbol(_ c: String) {
        commitFirstIfComposing { self.sendText(c) }
    }

    func space() {
        kanaCycle = nil
        if modifiersActive() {
            commitFirstIfComposing { self.sendText(" ") }
            return
        }
        switch language {
        case .en: sendText(" ")
        case .zh: rime(RimeKey.space, fallback: " ")
        case .ja:
            KanaEngine.shared.queue.async {
                let e = KanaEngine.shared
                let r: ImeState? = e.isComposing ? e.selectSync(0) : nil
                DispatchQueue.main.async { MainActor.assumeIsolated { if let r { self.apply(r) } else { self.sendText(" ") } } }
            }
        }
    }

    func backspace() {
        kanaCycle = nil
        if modifiersActive() {
            sendKey("backspace")
            return
        }
        switch language {
        case .en: sendKey("backspace")
        case .zh: rime(RimeKey.backspace, key: "backspace")
        case .ja:
            KanaEngine.shared.queue.async {
                let r = KanaEngine.shared.backspaceSync()
                DispatchQueue.main.async { MainActor.assumeIsolated { if let r { self.apply(r) } else { self.sendKey("backspace") } } }
            }
        }
    }

    /// 回车：正在输入时按原样（拼音字母 / 假名）上屏，否则发回车
    func enter() {
        kanaCycle = nil
        if modifiersActive() {
            commitFirstIfComposing { self.sendKey("enter") }
            return
        }
        switch language {
        case .en: sendKey("enter")
        case .zh: rime(RimeKey.enter, key: "enter")
        case .ja:
            KanaEngine.shared.queue.async {
                let e = KanaEngine.shared
                let r: ImeState? = e.isComposing ? e.commitRawSync() : nil
                DispatchQueue.main.async { MainActor.assumeIsolated { if let r { self.apply(r) } else { self.sendKey("enter") } } }
            }
        }
    }

    /// 九宫格「重输」
    func resetInput() { clearComposition() }

    func select(_ index: Int, then: (() -> Void)? = nil) {
        kanaCycle = nil
        expanded = false
        if language == .ja {
            KanaEngine.shared.queue.async {
                let s = KanaEngine.shared.selectSync(index)
                DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(s); then?() } }
            }
        } else {
            RimeEngine.shared.select(index) { [weak self] s in self?.apply(s); then?() }
        }
    }

    // MARK: 日文 12 键

    /// 点按：同一个键 1 秒内再按就轮换（あ→い→う），否则输入第一个
    func kanaTap(_ key: Int) {
        let row = Kana.rows[key]
        if let c = kanaCycle, c.key == key, Date().timeIntervalSince(c.at) < 1.0 {
            let next = (c.index + 1) % row.count
            kanaCycle = (key, next, Date())
            let text = row[next]
            kana { $0.replaceLastSync(with: text) }
        } else {
            kanaCycle = (key, 0, Date())
            let text = row[0]
            kana { $0.inputSync(text, roman: false) }
        }
    }

    /// 滑动：方向 0 中 1 左 2 上 3 右 4 下
    func kanaFlick(_ key: Int, direction: Int) {
        kanaCycle = nil
        let text = Kana.rows[key][direction]
        kana { $0.inputSync(text, roman: false) }
    }

    /// ゛゜小
    func kanaToggle() {
        kanaCycle = nil
        KanaEngine.shared.queue.async {
            let r = KanaEngine.shared.toggleLastKanaSync()
            DispatchQueue.main.async { MainActor.assumeIsolated { if let r { self.apply(r) } } }
        }
    }

    /// 「→」：结束连按轮换，下一下同一个键是新的字
    func kanaBreak() { kanaCycle = nil }

    // MARK: 内部

    private func rime(_ key: Int32, fallback text: String? = nil, key remoteKey: String? = nil) {
        let schema = rimeSchema
        RimeEngine.shared.processKey(key, schema: schema) { [weak self] handled, s in
            guard let self else { return }
            if handled {
                self.apply(s)
            } else if let text {
                self.sendText(text)
            } else if let remoteKey {
                self.sendKey(remoteKey)
            }
        }
    }

    private func kana(_ op: @escaping @Sendable (KanaEngine) -> ImeState) {
        KanaEngine.shared.queue.async {
            let s = op(KanaEngine.shared)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.apply(s) } }
        }
    }

    /// 正在输入就按第一个候选上屏，上屏之后再做 then（保证先后顺序）
    private func commitFirstIfComposing(then: @escaping () -> Void) {
        guard state.composing, !state.candidates.isEmpty else { return then() }
        select(0, then: then)
    }

    private func apply(_ s: ImeState) {
        if !s.commit.isEmpty { sendText(s.commit) }
        var shown = s
        shown.commit = ""
        if shown != state { state = shown }
        if !shown.composing { expanded = false }
    }
}
