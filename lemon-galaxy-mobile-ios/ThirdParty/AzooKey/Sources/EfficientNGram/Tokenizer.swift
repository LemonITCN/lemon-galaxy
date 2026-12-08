// LemonGalaxy 精简版：分词器只给 Zenzai 用，这里不带 Zenzai，换成空壳（原版依赖 swift-tokenizers）
import Foundation

public struct ZenzTokenizer {
    public init() {}
    func encode(text _: String) -> [Int] { [] }
    func decode(tokens _: [Int]) -> String { "" }
    var startTokenID: Int { 0 }
    var endTokenID: Int { 0 }
    var vocabSize: Int { 6000 }
}
