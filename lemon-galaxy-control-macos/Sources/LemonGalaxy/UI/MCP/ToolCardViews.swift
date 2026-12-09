import SwiftUI

// MCP 工具调用卡片与操作记录共用的小组件：审批状态、工具图标、命令框、理由与风险、权限档位选择、目标显示名

/// 工具调用的审批结果
enum ToolDecision: Equatable {
    case none, pending, approved, approvedSimilar, denied(String?), edited(String), auto

    var editedCommand: String? { if case .edited(let c) = self { return c }; return nil }
}

/// 工具调用的执行阶段
enum ToolPhase: Equatable { case proposed, running, finished }

enum ToolUI {
    static func icon(_ tool: String) -> String {
        switch tool {
        case "run_command", "terminal_open", "terminal_send", "terminal_read", "terminal_close": return "terminal"
        case "screenshot": return "camera.viewfinder"
        case "mouse": return "cursorarrow.click"
        case "keyboard": return "keyboard"
        case "read_file", "list_dir", "search_files": return "doc.text.magnifyingglass"
        case "write_file", "edit_file": return "square.and.pencil"
        case "upload_file", "download_file": return "arrow.up.arrow.down"
        case "ui_tree": return "list.bullet.indent"
        case "use_target": return "link"
        case "use_app", "app_list", "app_state", "app_click", "app_set_value", "app_type", "app_key", "app_scroll", "app_action", "app_open":
            return "macwindow"
        case "system_info": return "cpu"
        case "list_devices": return "server.rack"
        case "list_snippets": return "chevron.left.forwardslash.chevron.right"
        case "list_port_forwards": return "arrow.left.arrow.right"
        case "recent_activity": return "clock.arrow.circlepath"
        case "wait": return "hourglass"
        case "request_secret": return "key.horizontal"
        case "list_displays": return "display.2"
        case "wake_device": return "power"
        default: return "wrench.and.screwdriver"
        }
    }

    static func looksLikeDiff(_ tool: String, _ s: String) -> Bool {
        guard tool == "edit_file" || tool == "write_file" || s.hasPrefix("--- ") || s.contains("\n@@ ") else { return false }
        return s.split(separator: "\n").contains { $0.hasPrefix("+") || $0.hasPrefix("-") }
    }
}

/// 命令或文件改动（diff 按行着色）
struct CommandBlock: View {
    let text: String
    var diff = false
    @Environment(\.palette) var p

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Group {
                if diff { diffText } else { Text(text) }
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(p.text)
            .textSelection(.enabled)
            .fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(p.isDark ? Color.black.opacity(0.25) : Color.black.opacity(0.04)))
    }

    private var diffText: Text {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var out = Text("")
        for (i, l) in lines.enumerated() {
            let s = String(l) + (i < lines.count - 1 ? "\n" : "")
            let color: Color = l.hasPrefix("+") && !l.hasPrefix("+++") ? p.success
                : l.hasPrefix("-") && !l.hasPrefix("---") ? p.danger
                : l.hasPrefix("@@") ? p.info : p.text
            out = out + Text(s).foregroundColor(color)
        }
        return out
    }
}

struct ReasonLine: View {
    let text: String
    @Environment(\.palette) var p
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "text.bubble").font(.system(size: 11)).foregroundStyle(p.tertiaryText).padding(.top, 1)
            Text(text).font(.system(size: 12)).foregroundStyle(p.secondaryText).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RiskReasons: View {
    let risk: RiskLevel
    let reasons: [String]
    @Environment(\.palette) var p
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(reasons, id: \.self) { r in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: risk.icon).font(.system(size: 10)).foregroundStyle(risk.color(p)).padding(.top, 2)
                    Text(r).font(.system(size: 12)).foregroundStyle(p.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct RiskChip: View {
    let risk: RiskLevel
    @Environment(\.palette) var p
    @Environment(\.loc) var loc
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: risk.icon).font(.system(size: 9.5))
            Text(loc("ai.risk." + risk.key)).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(risk.color(p))
        .padding(.horizontal, 7).padding(.vertical, 2.5)
        .background(Capsule().fill(risk.color(p).opacity(0.13)))
    }
}

/// 权限档位分段选择；超过上限的档位置灰
struct ModePicker: View {
    @Binding var mode: AiMode
    var max: AiMode = .fullTrust
    @Environment(\.palette) var p
    @Environment(\.loc) var loc
    var body: some View {
        HStack(spacing: 0) {
            ForEach(AiMode.selectable, id: \.self) { m in
                let sel = mode == m
                let allowed = m.rank <= max.rank
                Button { mode = m } label: {
                    VStack(spacing: 3) {
                        Image(systemName: m.icon).font(.system(size: 13))
                        Text(loc(m.labelKey)).font(.system(size: 11.5, weight: sel ? .semibold : .regular)).lineLimit(1)
                    }
                    .foregroundStyle(sel ? p.accentText : (allowed ? p.text : p.tertiaryText))
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 7).fill(sel ? (m == .fullTrust ? p.danger : p.accent) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!allowed)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(p.border, lineWidth: 0.6))
        .frame(maxWidth: 560)
    }
}

extension RiskLevel {
    var key: String {
        switch self {
        case .read: return "read"
        case .normal: return "normal"
        case .dangerous: return "dangerous"
        case .unknown: return "unknown"
        case .forbidden: return "forbidden"
        }
    }
    func color(_ p: Palette) -> Color {
        switch self {
        case .read: return p.success
        case .normal: return p.info
        case .dangerous: return p.danger
        case .unknown: return p.warning
        case .forbidden: return p.danger
        }
    }
    var icon: String {
        switch self {
        case .read: return "eye"
        case .normal: return "pencil"
        case .dangerous: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.diamond"
        case .forbidden: return "nosign"
        }
    }
}

extension AiMode {
    var icon: String {
        switch self {
        case .readOnly: return "eye"
        case .confirmAll: return "hand.raised"
        case .confirmDangerous: return "exclamationmark.shield"
        case .fullTrust: return "bolt"
        case .off: return "nosign"
        }
    }
}

extension AppModel {
    /// 本机这个目标的 ID：MCP 直接操作这台电脑，固定为 "local"，不用添加设备
    static let localTargetId = "local"

    /// 「本机（电脑名）」：有本机设备记录时用它的显示名（可能设了别名），否则用系统里的电脑名
    var localTargetLabel: String {
        let name = devices.first(where: { $0.isSelf }).map { deviceName($0.id) } ?? AppInfo.computerName
        return L("ai.ref.local", name)
    }

    /// 设备 ID 或 SSH 主机条目 ID → 显示名
    func targetName(_ id: String) -> String {
        if id == Self.localTargetId { return localTargetLabel }
        if device(id) != nil { return deviceName(id) }
        if entry(id) != nil { return sshLabel(id) }
        return id
    }
}
