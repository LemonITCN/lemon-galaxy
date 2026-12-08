import XCTest
@testable import GalaxyIme

final class RimeEngineTests: XCTestCase {
    let rime = RimeEngine.shared

    private func type(_ keys: String, _ schema: RimeSchema) -> ImeState {
        rime.queue.sync {
            _ = rime.clearSync()
            var s = ImeState()
            for c in keys.unicodeScalars { s = rime.processKeySync(Int32(c.value), schema: schema).state }
            return s
        }
    }

    func testPinyin() {
        let s = type("nihao", .pinyin)
        XCTAssertEqual(s.preedit, "ni hao")
        XCTAssertTrue(s.candidates.prefix(3).contains("你好"), "\(s.candidates.prefix(9))")
        let abbr = type("zhrmgh", .pinyin)
        XCTAssertTrue(abbr.candidates.prefix(5).contains("中华人民共和国"), "\(abbr.candidates.prefix(9))")
    }

    func testSimplified() {
        let s = type("guojia", .pinyin)
        XCTAssertEqual(s.candidates.first, "国家", "\(s.candidates.prefix(9))")
    }

    func testT9() {
        let s = type("64426", .t9)  // nihao
        XCTAssertTrue(s.candidates.prefix(5).contains("你好"), "\(s.candidates.prefix(9))")
    }

    func testDoublePinyin() {
        // 你好 = ni hao：自然码 ni hk，小鹤 ni hc，微软 ni hk，搜狗 ni hk
        for (schema, keys) in [(RimeSchema.ziranma, "nihk"), (.flypy, "nihc"), (.mspy, "nihk"), (.sogou, "nihk"),
                               (.abc, "nihk"), (.pyjj, "nihd")] {
            let s = type(keys, schema)
            XCTAssertTrue(s.candidates.prefix(5).contains("你好"), "\(schema) \(s.candidates.prefix(9))")
        }
    }

    func testCommit() {
        let s = rime.queue.sync { () -> ImeState in
            _ = rime.clearSync()
            for c in "zhongwen".unicodeScalars { _ = rime.processKeySync(Int32(c.value), schema: .pinyin) }
            return rime.processKeySync(RimeKey.space, schema: .pinyin).state
        }
        XCTAssertEqual(s.commit, "中文")
        XCTAssertFalse(s.composing)
    }
}
