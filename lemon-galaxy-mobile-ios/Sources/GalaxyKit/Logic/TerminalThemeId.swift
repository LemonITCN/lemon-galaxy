import Foundation

/// 终端配色 ID 迁移：galaxy-dark / galaxy-light 已删（与安卓 15 套一致），旧设置与主机条目读到时按 lemon-dark / lemon-light 显示，
/// 下次保存写新 ID；加密库里的主机条目不批量改。
public enum TerminalThemeId {
    public static func migrate(_ id: String) -> String {
        switch id {
        case "galaxy-dark": return "lemon-dark"
        case "galaxy-light": return "lemon-light"
        default: return id
        }
    }

    public static func migrate(_ id: String?) -> String? { id.map { migrate($0) } }
}
