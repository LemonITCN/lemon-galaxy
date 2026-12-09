import SwiftUI
import GalaxyKit

private struct StringsKey: EnvironmentKey {
    static let defaultValue: Strings = Localization.shared.strings
}

extension EnvironmentValues {
    /// 当前语言的文字：`loc("key")`
    var loc: Strings {
        get { self[StringsKey.self] }
        set { self[StringsKey.self] = newValue }
    }
}

/// 说明文字一律收进 i 图标：点一下弹出，不在界面上堆小字。
struct InfoButton: View {
    let text: String
    var size: CGFloat = 15
    @State private var shown = false
    @Environment(\.palette) private var p

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle")
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(p.tertiaryText)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $shown) {
            ScrollView {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(p.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .frame(idealWidth: 320, maxWidth: 360, maxHeight: 420)
            .modifier(CompactPopover())
        }
    }
}

/// iPhone 上弹出框默认变成整页：iOS 16.4 起保持气泡
struct CompactPopover: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCompactAdaptation(.popover)
        } else {
            content
        }
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

enum Icons {
    static func platform(_ p: Platform) -> String {
        switch p {
        case .macos: return "laptopcomputer"
        case .windows: return "pc"
        case .linux: return "server.rack"
        case .android: return "candybarphone"
        case .ios: return "iphone"
        case .harmonyos: return "smartphone"
        }
    }

    static func tool(_ tool: String) -> String {
        switch tool {
        case "run_command": return "terminal"
        case let t where t.hasPrefix("terminal"): return "apple.terminal"
        case "read_file": return "doc.text"
        case "write_file": return "square.and.pencil"
        case "edit_file": return "pencil.line"
        case "list_dir": return "folder"
        case "search_files": return "magnifyingglass"
        case "upload_file", "download_file": return "arrow.up.arrow.down"
        case "screenshot": return "camera.viewfinder"
        case "ui_tree": return "list.bullet.indent"
        case "mouse": return "cursorarrow.click"
        case "keyboard": return "keyboard"
        case "wait": return "hourglass"
        case "use_target": return "link"
        case "list_devices": return "desktopcomputer"
        case "list_snippets": return "chevron.left.forwardslash.chevron.right"
        case "list_port_forwards": return "arrow.left.arrow.right"
        case "recent_activity": return "clock.arrow.circlepath"
        case "use_app": return "macwindow"
        case let t where t.hasPrefix("app_"): return "macwindow"
        case "web_fetch": return "globe"
        case "system_info": return "cpu"
        case "update_plan": return "checklist"
        default: return "wrench.and.screwdriver"
        }
    }

    static func file(_ e: FileEntry) -> String {
        switch e.kind {
        case .dir: return "folder.fill"
        case .symlink: return "arrow.turn.up.right"
        case .other: return "doc"
        case .file:
            let ext = (e.name as NSString).pathExtension.lowercased()
            switch ext {
            case "png", "jpg", "jpeg", "gif", "heic", "webp", "bmp", "svg": return "photo"
            case "mp4", "mov", "mkv", "avi", "webm": return "film"
            case "mp3", "wav", "flac", "aac", "m4a", "ogg": return "waveform"
            case "zip", "gz", "tgz", "xz", "bz2", "7z", "rar", "tar", "zst": return "doc.zipper"
            case "sh", "bash", "zsh", "py", "rb", "js", "ts", "go", "rs", "swift", "kt", "java", "c", "h", "cpp", "json", "yaml", "yml", "toml", "xml", "html", "css": return "chevron.left.forwardslash.chevron.right"
            case "pdf": return "doc.richtext"
            case "log", "txt", "md", "conf", "ini", "cfg", "env": return "doc.plaintext"
            default: return "doc"
            }
        }
    }
}

/// 平台图标放在圆角方块里（主机列表、AI 目标）
struct PlatformBadge: View {
    let symbol: String
    var tint: Color
    var size: CGFloat = 34
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(tint.opacity(0.14))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.46, weight: .medium)).foregroundStyle(tint))
    }
}

struct TagChip: View {
    let text: String
    var selected = false
    var icon: String? = nil
    /// 没选中时图标的颜色（如收藏的橙色星）；选中时跟文字同色
    var iconColor: Color? = nil
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? p.accentText : (iconColor ?? p.text))
            }
            Text(text).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 13)
        .frame(height: 32)
        .background(Capsule().fill(selected ? p.accent : p.elevated))
        .foregroundStyle(selected ? p.accentText : p.text)
    }
}

/// 设置页那种彩色圆角方块里的白色图标（与安卓 IconTile 同尺寸：30pt，圆角 26%）。
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.52, weight: .medium)).foregroundStyle(.white))
    }
}

/// 列表行标题前带彩色图标块（Label 的样式）。
struct TileLabel: View {
    let title: String
    let symbol: String
    let color: Color
    var titleColor: Color? = nil
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: symbol, color: color)
            Text(title).foregroundStyle(titleColor ?? p.text)
        }
    }
}

/// 连接路径的简称与颜色（局域网 / 直连为绿，中转为黄）
enum PathStyle {
    static func label(_ kind: PathKind, _ loc: Strings) -> String {
        switch kind {
        case .lan: return loc("path.lan")
        case .direct: return loc("path.direct")
        case .relayUdp: return loc("path.relay")
        case .relayTcp: return loc("path.relayTcp")
        case .connecting: return loc("path.connecting")
        case .closed: return loc("path.closed")
        }
    }

    static func color(_ kind: PathKind, _ p: Palette) -> Color {
        switch kind {
        case .lan, .direct: return p.success
        case .relayUdp, .relayTcp: return p.warning
        case .connecting, .closed: return p.offline
        }
    }
}

/// 连接路径：局域网 / 直连 / 中转 + 往返时延
struct PathBadge: View {
    let path: PathInfo
    var light = false
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(color: color, size: 6)
            Text(label + (path.kind == .connecting || path.kind == .closed ? "" : " · \(path.rttMs) ms"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(light ? Color.white.opacity(0.75) : p.secondaryText)
        }
    }

    var label: String { PathStyle.label(path.kind, loc) }

    var color: Color { PathStyle.color(path.kind, p) }
}

/// 长按连接路径标记：弹轻提示说明具体怎么走（经主服务器 / 经哪台中转节点中转、TCP 中转、局域网、直连；GalaxyKit PathHint）
struct PathHintPress: ViewModifier {
    @ObservedObject var peer: PeerConnection
    @EnvironmentObject private var app: AppModel
    @Environment(\.loc) private var loc

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.4) {
                guard let h = PathHint.text(peer.path.kind, relayNode: peer.relayNode) else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                app.showHint(loc.format(h.key, h.args))
            }
    }
}

extension View {
    func pathHintOnLongPress(_ peer: PeerConnection) -> some View { modifier(PathHintPress(peer: peer)) }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var detail: String?
    @Environment(\.palette) private var p
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36, weight: .light)).foregroundStyle(p.tertiaryText)
            Text(title).font(.headline).foregroundStyle(p.secondaryText)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(p.tertiaryText).multilineTextAlignment(.center) }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
    /// 说明类提示（如长按路径标记）：信息图标，不是对勾
    var isInfo = false
}

struct ToastView: View {
    let toast: Toast
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : toast.isInfo ? "info.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(toast.isError ? p.danger : toast.isInfo ? p.accent : p.success)
            Text(toast.text).font(.subheadline.weight(.medium)).foregroundStyle(p.text).lineLimit(3)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .galaxyGlass(in: Capsule(), elevated: true)
        .padding(.horizontal, 24)
    }
}

/// 列表统一外观：自定义底色与行色
struct GalaxyList: ViewModifier {
    @Environment(\.palette) private var p
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(p.background.ignoresSafeArea())
    }
}

struct GalaxyRow: ViewModifier {
    @Environment(\.palette) private var p
    func body(content: Content) -> some View { content.listRowBackground(p.card) }
}

extension View {
    func galaxyList() -> some View { modifier(GalaxyList()) }
    func galaxyRow() -> some View { modifier(GalaxyRow()) }

    /// 列表顶部的控件组（分段、筛选胶囊）和下面内容之间只留小间距；iOS 17 以下保持系统默认
    @ViewBuilder func tightSectionSpacing(_ spacing: CGFloat = 8) -> some View {
        if #available(iOS 17.0, *) { listSectionSpacing(spacing) } else { self }
    }

    /// 弹层里的列表：分组间距收紧、顶部不留大段空白（导航栏下面直接是内容）
    @ViewBuilder func compactSheetList() -> some View {
        if #available(iOS 17.0, *) {
            listSectionSpacing(.compact).contentMargins(.top, 4, for: .scrollContent)
        } else { self }
    }
}

/// 主按钮：强调色胶囊；iOS 26 起叠一层液态玻璃（按下有回弹），老系统是实心胶囊。
struct PrimaryButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let fill = enabled ? (destructive ? p.danger : p.accent) : Color(uiColor: .tertiarySystemFill)
        let label = configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(enabled ? (destructive ? .white : p.accentText) : Color(uiColor: .tertiaryLabel))
            .contentShape(Capsule())
        if #available(iOS 26.0, *) {
            label
                .glassEffect(.regular.tint(fill).interactive(), in: Capsule())
                .opacity(configuration.isPressed ? 0.85 : 1)
        } else {
            label
                .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.8 : 1)))
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
        }
    }
}

/// 次要按钮：灰底胶囊，文字用强调色（[neutral] 为真时用正文色，[destructive] 为真时红字）。
struct SecondaryButtonStyle: ButtonStyle {
    var neutral = false
    var destructive = false
    var compact = false
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let fg: Color = !enabled ? Color(uiColor: .tertiaryLabel) : destructive ? p.danger : neutral ? p.text : p.accent
        let label = configuration.label
            .font(compact ? .footnote.weight(.semibold) : .body.weight(.semibold))
            .padding(.horizontal, compact ? 14 : 18)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 32 : 50)
            .foregroundStyle(fg)
            .contentShape(Capsule())
        if #available(iOS 26.0, *) {
            label.glassEffect(.regular.interactive(), in: Capsule())
                .opacity(configuration.isPressed ? 0.8 : 1)
        } else {
            label.background(Capsule().fill(p.elevated))
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// 小号强调色实心胶囊按钮（行尾的「允许」「升级」等）。
struct CompactProminentButtonStyle: ButtonStyle {
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .foregroundStyle(enabled ? p.accentText : Color(uiColor: .tertiaryLabel))
            .background(Capsule().fill(enabled ? p.accent : Color(uiColor: .tertiarySystemFill)))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

// MARK: 液态玻璃

extension View {
    /// 玻璃背景：iOS 26 起是系统液态玻璃（可带颜色、可交互回弹），老系统退化为系统毛玻璃 + 细描边。
    /// [elevated] 为真时老系统用更厚的材质（提示条、菜单）。[dark] 为真时强制深色玻璃（远程桌面浮层）。
    @ViewBuilder
    func galaxyGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false, elevated: Bool = false, dark: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            if dark {
                // 深色玻璃：这块自己按深色渲染（远程画面上不随系统浅色变白）
                self.glassEffect(interactive ? base.interactive() : base, in: shape)
                    .environment(\.colorScheme, .dark)
            } else {
                self.glassEffect(interactive ? base.interactive() : base, in: shape)
            }
        } else {
            self.background {
                ZStack {
                    if dark {
                        shape.fill(Color(white: 0.12).opacity(0.78))
                    } else {
                        shape.fill(elevated ? AnyShapeStyle(.thickMaterial) : AnyShapeStyle(.regularMaterial))
                    }
                    if let tint { shape.fill(tint.opacity(0.85)) }
                }
            }
            .overlay(shape.stroke(dark ? Color.white.opacity(0.16) : Color.primary.opacity(0.08), lineWidth: 0.6))
            .shadow(color: .black.opacity(dark ? 0.3 : 0.12), radius: 10, y: 3)
        }
    }
}

/// 风险级别标签
struct RiskBadge: View {
    let risk: RiskLevel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    var body: some View {
        Text(loc("risk." + key))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }
    var key: String {
        switch risk {
        case .read: return "read"
        case .normal: return "normal"
        case .dangerous: return "dangerous"
        case .unknown: return "unknown"
        case .forbidden: return "forbidden"
        }
    }
    var color: Color {
        switch risk {
        case .read: return p.success
        case .normal: return p.info
        case .dangerous: return p.danger
        case .unknown: return p.warning
        case .forbidden: return p.danger
        }
    }
}

/// 密码输入框：可以切换明文
struct SecretField: View {
    let title: String
    @Binding var text: String
    var contentType: UITextContentType? = .password
    @State private var reveal = false
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    var body: some View {
        HStack {
            Group {
                if reveal {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textContentType(contentType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button { reveal.toggle() } label: {
                Image(systemName: reveal ? "eye.slash" : "eye").foregroundStyle(p.tertiaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reveal ? loc("login.hidePassword") : loc("login.showPassword"))
        }
    }
}

extension View {
    /// 条件修饰
    @ViewBuilder func `if`<T: View>(_ cond: Bool, _ transform: (Self) -> T) -> some View {
        if cond { transform(self) } else { self }
    }
}
