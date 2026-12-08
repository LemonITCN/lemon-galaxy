// 日文输入引擎：azooKey 假名汉字转换（MIT，词典 Apache-2.0）。
//
// 26 键是罗马字（roman2kana），12 键是直接输入假名（direct）。选一个候选只消掉它对应的那一段读音，剩下的接着转换（分段选词）。
// 学习数据写在 Application Support/LemonGalaxy/Kana。转换器不是线程安全的：调用都在 queue 上。
import Foundation
import AzooKeyDictionary

public final class KanaEngine: @unchecked Sendable {
    public static let shared = KanaEngine()
    public let queue = DispatchQueue(label: "cn.lemonit.galaxy.kana", qos: .userInitiated)

    private lazy var converter = KanaKanjiConverter.withBundledDictionary()
    private var composing = ComposingText()
    private var results: [Candidate] = []
    public var limit = 60

    private init() {}

    public static var memoryDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LemonGalaxy/Kana", isDirectory: true)
    }

    private lazy var options: ConvertRequestOptions = {
        let dir = Self.memoryDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return ConvertRequestOptions(
            N_best: 10,
            requireJapanesePrediction: true,
            requireEnglishPrediction: false,
            keyboardLanguage: .ja_JP,
            learningType: .inputAndOutput,
            memoryDirectoryURL: dir,
            sharedContainerURL: dir,
            textReplacer: .empty,
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            metadata: .init(versionString: "LemonGalaxy")
        )
    }()

    // MARK: 同步接口（只在 queue 上调用）

    /// 预热：加载词典（第一次转换前调用，免得第一个字卡）
    public func warmUpSync() {
        var c = ComposingText()
        c.insertAtCursorPosition("あ", inputStyle: .direct)
        _ = converter.requestCandidates(c, options: options)
        converter.stopComposition()
    }

    /// 输入：罗马字（roman = true）或假名
    public func inputSync(_ text: String, roman: Bool) -> ImeState {
        composing.insertAtCursorPosition(text, inputStyle: roman ? .roman2kana : .direct)
        return convert()
    }

    /// 退格：有输入时删一个字（罗马字未成假名的部分按字母删）；没有输入返回 nil，交给调用方发给远端
    public func backspaceSync() -> ImeState? {
        guard !composing.isEmpty else { return nil }
        composing.deleteBackwardFromCursorPosition(count: 1)
        return convert()
    }

    /// 12 键的「゛゜小」：把最后一个假名在 清音→浊音→半浊音→小写 之间轮换
    public func toggleLastKanaSync() -> ImeState? {
        guard let last = composing.convertTarget.last, let next = Kana.cycle(last) else { return nil }
        composing.deleteBackwardFromCursorPosition(count: 1)
        composing.insertAtCursorPosition(String(next), inputStyle: .direct)
        return convert()
    }

    /// 12 键同一个键连按：把最后一个假名换成 replacement（あ→い→う…）
    public func replaceLastSync(with replacement: String) -> ImeState {
        if !composing.isEmpty { composing.deleteBackwardFromCursorPosition(count: 1) }
        composing.insertAtCursorPosition(replacement, inputStyle: .direct)
        return convert()
    }

    /// 选第 index 个候选：上屏它，剩下的读音接着转换
    public func selectSync(_ index: Int) -> ImeState {
        guard results.indices.contains(index) else { return state() }
        let c = results[index]
        converter.setCompletedData(c)
        converter.updateLearningData(c)
        composing.prefixComplete(composingCount: c.composingCount)
        var s = composing.isEmpty ? finish() : convert()
        s.commit = c.text
        return s
    }

    /// 回车：按原样（假名）上屏
    public func commitRawSync() -> ImeState {
        let text = composing.convertTarget
        var s = finish()
        s.commit = text
        return s
    }

    public func clearSync() -> ImeState { finish() }

    public var isComposing: Bool { !composing.isEmpty }

    private func finish() -> ImeState {
        composing = ComposingText()
        results = []
        converter.commitUpdateLearningData()
        converter.stopComposition()
        return ImeState()
    }

    private func convert() -> ImeState {
        guard !composing.isEmpty else { return finish() }
        results = Array(converter.requestCandidates(composing, options: options).mainResults.prefix(limit))
        return state()
    }

    private func state() -> ImeState {
        var s = ImeState()
        s.preedit = composing.convertTarget
        s.candidates = results.map(\.text)
        s.comments = Array(repeating: "", count: results.count)
        return s
    }
}

/// 假名小工具（12 键用）
public enum Kana {
    /// 12 键每个键的假名（按一下是第一个，再按依次往后；滑动按 中 左 上 右 下 取）
    public static let rows: [[String]] = [
        ["あ", "い", "う", "え", "お"], ["か", "き", "く", "け", "こ"], ["さ", "し", "す", "せ", "そ"],
        ["た", "ち", "つ", "て", "と"], ["な", "に", "ぬ", "ね", "の"], ["は", "ひ", "ふ", "へ", "ほ"],
        ["ま", "み", "む", "め", "も"], ["や", "（", "ゆ", "）", "よ"], ["ら", "り", "る", "れ", "ろ"],
        ["わ", "を", "ん", "ー", "〜"], ["、", "。", "？", "！", "…"],
    ]

    private static let groups: [[Character]] = [
        ["か", "が"], ["き", "ぎ"], ["く", "ぐ"], ["け", "げ"], ["こ", "ご"],
        ["さ", "ざ"], ["し", "じ"], ["す", "ず"], ["せ", "ぜ"], ["そ", "ぞ"],
        ["た", "だ"], ["ち", "ぢ"], ["つ", "っ", "づ"], ["て", "で"], ["と", "ど"],
        ["は", "ば", "ぱ"], ["ひ", "び", "ぴ"], ["ふ", "ぶ", "ぷ"], ["へ", "べ", "ぺ"], ["ほ", "ぼ", "ぽ"],
        ["あ", "ぁ"], ["い", "ぃ"], ["う", "ぅ", "ゔ"], ["え", "ぇ"], ["お", "ぉ"],
        ["や", "ゃ"], ["ゆ", "ゅ"], ["よ", "ょ"], ["わ", "ゎ"],
    ]

    /// 清音→浊音→半浊音→小写 轮换的下一个；不能变返回 nil
    public static func cycle(_ c: Character) -> Character? {
        for g in groups {
            if let i = g.firstIndex(of: c) { return g[(i + 1) % g.count] }
        }
        return nil
    }
}
