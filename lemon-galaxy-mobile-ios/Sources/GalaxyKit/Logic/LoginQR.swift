import Foundation

/// 扫码登录（docs/security.md 3.4）的手机端：认出登录二维码、把内核的错误与设备信息整理成界面要的样子。
/// 二维码内容 `lemongalaxy://login?v=1&s=<服务器地址>&t=<票据>&k=<一次性密钥>`；真正的校验在内核（qr_scan）。
/// 管理后台的服务器地址码 `lemongalaxy://login?server=<地址>` 前缀相同，但不是登录二维码（见 ServerAddress.parseScanned）。
public enum LoginQR {
    public static let prefix = "lemongalaxy://login?"

    /// 是登录二维码就返回交给内核的文字（去掉首尾空白，前缀统一成小写），否则返回 nil
    public static func normalized(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > prefix.count, t.prefix(prefix.count).lowercased() == prefix else { return nil }
        let text = prefix + t.dropFirst(prefix.count)
        let keys = Set(query(text).filter { !$0.value.isEmpty }.map(\.key))
        return keys.isSuperset(of: ["s", "t", "k"]) ? text : nil
    }

    public static func isLoginCode(_ raw: String) -> Bool { normalized(raw) != nil }

    /// 查询参数（不解码；登录二维码里的票据与密钥本来就只有 URL 安全字符）
    public static func param(_ text: String, _ name: String) -> String? {
        query(text).first { $0.key == name }?.value
    }

    private static func query(_ text: String) -> [(key: String, value: String)] {
        guard let q = text.split(separator: "?", maxSplits: 1).dropFirst().first else { return [] }
        return q.split(separator: "&").compactMap { (kv: Substring) -> (key: String, value: String)? in
            let parts = kv.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            return (String(parts[0]), String(parts[1]))
        }
    }

    /// 扫码相关的错误码（换一张码可能就好了：扫码页提示后接着扫）
    public static func errorCode(_ error: Error) -> String? {
        guard let g = error as? GalaxyError, case let .Auth(code, _) = g, code.hasPrefix("qr_") else { return nil }
        return code
    }

    /// 错误 → 给用户看的文字。qr_invalid / qr_other_server 在手机本地判断，内核只给中文，英文界面用自己的文字；
    /// 其余（过期、已用过）是服务器按语言给的。
    public static func errorText(_ error: Error) -> String {
        if let g = error as? GalaxyError, case let .Auth(code, detail) = g {
            switch code {
            case "qr_invalid": return L("qr.notLoginCode")
            case "qr_other_server": return L.isChinese && !detail.isEmpty ? detail : L("qr.otherServer")
            default: break
            }
        }
        return describeError(error)
    }

    /// 内核给的平台字符串（windows / macos / linux / android / ios / harmonyos）
    public static func platform(_ s: String) -> Platform? {
        switch s.lowercased() {
        case "windows": return .windows
        case "macos": return .macos
        case "linux": return .linux
        case "android": return .android
        case "ios": return .ios
        case "harmonyos": return .harmonyos
        default: return nil
        }
    }

    /// 设备类型（control / worker / mobile）对应的文字键，与设备详情一致
    public static func kindKey(_ kind: String) -> String? {
        switch kind.lowercased() {
        case "control", "worker", "mobile": return "kind." + kind.lowercased()
        default: return nil
        }
    }
}
