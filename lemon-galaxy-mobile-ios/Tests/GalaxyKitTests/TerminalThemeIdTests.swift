import XCTest
@testable import GalaxyKit

/// 终端配色 ID 迁移（Logic/TerminalThemeId.swift）：已删的 galaxy-dark / galaxy-light 迁到 lemon-dark / lemon-light，主题文件与安卓同为 15 套
final class TerminalThemeIdTests: XCTestCase {
    func testMigrate() {
        XCTAssertEqual(TerminalThemeId.migrate("galaxy-dark"), "lemon-dark")
        XCTAssertEqual(TerminalThemeId.migrate("galaxy-light"), "lemon-light")
        XCTAssertEqual(TerminalThemeId.migrate("nord"), "nord")
        XCTAssertNil(TerminalThemeId.migrate(nil as String?))
        XCTAssertEqual(TerminalThemeId.migrate("galaxy-dark" as String?), "lemon-dark")
    }

    func testThemeFilesMatchAndroid() throws {
        // 本文件在 lemon-galaxy-mobile-ios/Tests/GalaxyKitTests/，往上四级是仓库根目录
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        func ids(_ rel: String) throws -> Set<String> {
            let dir = root.appendingPathComponent(rel, isDirectory: true)
            return Set(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") })
        }
        let ios = try ids("lemon-galaxy-mobile-ios/Resources/TerminalThemes")
        let android = try ids("lemon-galaxy-mobile-android/app/src/main/assets/terminal-themes")
        XCTAssertEqual(ios, android)
        XCTAssertEqual(ios.count, 15)
    }
}
