import XCTest
@testable import GalaxyIme

final class KanaEngineTests: XCTestCase {
    let kana = KanaEngine.shared

    func testRomaji() {
        let s = kana.queue.sync { () -> ImeState in
            _ = kana.clearSync()
            var s = ImeState()
            for c in "nihongo" { s = kana.inputSync(String(c), roman: true) }
            return s
        }
        XCTAssertEqual(s.preedit, "にほんご")
        XCTAssertTrue(s.candidates.prefix(3).contains("日本語"), "\(s.candidates.prefix(9))")
    }

    func testPartialSelect() {
        // 「きょうはいいてんき」：选第一段后剩下的接着转换
        let (first, after) = kana.queue.sync { () -> (ImeState, ImeState) in
            _ = kana.clearSync()
            var s = ImeState()
            for c in "kyouhaiitenki" { s = kana.inputSync(String(c), roman: true) }
            return (s, kana.selectSync(0))
        }
        XCTAssertEqual(first.preedit, "きょうはいいてんき")
        XCTAssertFalse(after.commit.isEmpty)
        print("候选", first.candidates.prefix(5), "上屏", after.commit, "剩下", after.preedit)
    }

    func testKana12() {
        let s = kana.queue.sync { () -> ImeState in
            _ = kana.clearSync()
            _ = kana.inputSync("か", roman: false)
            _ = kana.replaceLastSync(with: "き")
            _ = kana.inputSync("ょ", roman: false)
            _ = kana.inputSync("う", roman: false)
            return kana.toggleLastKanaSync()!
        }
        XCTAssertEqual(s.preedit, "きょぅ")
        XCTAssertEqual(Kana.cycle("は"), "ば")
        XCTAssertEqual(Kana.cycle("ば"), "ぱ")
        XCTAssertEqual(Kana.cycle("つ"), "っ")
    }

    func testBackspaceEmpty() {
        let r = kana.queue.sync { () -> ImeState? in
            _ = kana.clearSync()
            return kana.backspaceSync()
        }
        XCTAssertNil(r)
    }
}
