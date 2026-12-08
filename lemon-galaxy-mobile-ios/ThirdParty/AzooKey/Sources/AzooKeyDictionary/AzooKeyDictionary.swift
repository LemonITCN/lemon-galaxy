// 随包带的 azooKey 默认词典（azooKey_dictionary_storage，Apache-2.0）
public import Foundation
@_exported public import KanaKanjiConverterModule

public extension KanaKanjiConverter {
    static func withBundledDictionary(preloadDictionary: Bool = false) -> KanaKanjiConverter {
        let base = Bundle.module.resourceURL ?? Bundle.module.bundleURL
        let url = base.appendingPathComponent("Dictionary", isDirectory: true)
        return KanaKanjiConverter(dicdataStore: DicdataStore(dictionaryURL: url, preloadDictionary: preloadDictionary))
    }
}
