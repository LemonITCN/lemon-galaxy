import SwiftUI
import GalaxyKit

/// 二级面板：从菜单左侧弹出。内容按网格排，常规屏幕上一屏放得下；极矮的屏幕才滚动（面板不承担切换显示器手势）。
struct DockPanelView: View {
    let panel: RemotePanel
    @ObservedObject var session: RemoteSession
    let actions: DockActions
    let portrait: Bool
    let onPanel: (RemotePanel) -> Void
    let onClose: () -> Void
    @Environment(\.loc) private var loc
    /// 被控是 Mac 时快捷键、工具是从「更多」进来的：标题左边带返回
    private var fromMore: Bool { session.platform == .macos && (panel == .shortcuts || panel == .tools) }
    /// 显示器面板里展开的加屏表单（nil 为屏幕卡片视图）。放在这里而不是 DisplayPanel：面板内容在 ViewThatFits 里有两份，状态只能有一份
    @State private var vdForm: VirtualDisplayForm?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if panel == .display, vdForm != nil {
                VirtualDisplayFormHeader(session: session) { vdForm = nil }
                // 表单里有输入框：始终放在滚动区里，键盘弹出、可用高度变小时不换视图，输入框不丢焦点
                HuggingScrollView { vdFormContent }
            } else {
                header
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView(.vertical, showsIndicators: false) { content }
                }
            }
        }
        .galaxyGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), dark: true)
        // 吃掉面板内空白处的点按，不穿透到下面的收起层
        .contentShape(Rectangle())
        .onTapGesture {}
        // 换到别的面板、会话断开（入口收起）时表单也收起
        .onChange(of: panel) { _ in vdForm = nil }
        .onChange(of: session.virtualQuota.available) { available in
            if !available { vdForm = nil }
        }
    }

    private var title: String {
        switch panel {
        case .display: return loc("remote.display")
        case .shortcuts: return loc("remote.shortcuts")
        case .tools: return loc("remote.tools")
        case .more: return loc("remote.more")
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if fromMore {
                Button { onPanel(.more) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DockColors.dim)
                        .frame(width: 32, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("common.back"))
            }
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer(minLength: 4)
            if panel == .tools { InfoButton(text: loc("remote.modeInfo")) }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DockColors.dim)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("common.close"))
        }
        .padding(.leading, fromMore ? 4 : 16)
        .padding(.trailing, 4)
        .padding(.top, 4)
    }

    private var vdFormContent: some View {
        VirtualDisplayFormView(
            session: session,
            form: Binding(get: { vdForm ?? VirtualDisplayForm() }, set: { if vdForm != nil { vdForm = $0 } }),
            onAdded: { vdForm = nil }
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch panel {
            case .display:
                DisplayPanel(session: session, actions: actions, portrait: portrait) {
                    vdForm = VirtualDisplayForm(local: LocalScreen.virtualDisplaySize)
                }
            case .shortcuts: ShortcutsPanel(session: session)
            case .tools: ToolsPanel(session: session, actions: actions)
            case .more: MorePanel(session: session, actions: actions, onPanel: onPanel)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}

struct PanelSectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(DockColors.dim).padding(.top, 10).padding(.bottom, 6)
    }
}

/// 面板里的小按钮（画质、视图、快捷键）
struct DockChip: View {
    let label: String
    var icon: String?
    var selected = false
    var enabled = true
    /// 文字放不下时换成两行（快捷键的完整文案；与安卓一致），同一行的格子跟着一样高
    var multiline = false
    let action: () -> Void

    private var fg: Color {
        if !enabled { return DockColors.disabled }
        return selected ? DockColors.onAccent : .white
    }

    var body: some View {
        Button(action: action) { face }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var face: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .medium)) }
            if multiline {
                Text(label).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(label).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, multiline ? 8 : 4)
        .padding(.vertical, multiline ? 6 : 0)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 36, maxHeight: multiline ? .infinity : 36)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(selected && enabled ? DockColors.accent : DockColors.chip))
        .contentShape(Rectangle())
    }
}

/// 固定列数的网格（不足一行的格子留空，保证每格等宽）
struct DockGrid<Item, Cell: View>: View {
    let items: [Item]
    let columns: Int
    let cell: (Item) -> Cell

    var body: some View {
        VStack(spacing: 6) {
            ForEach(0..<rowCount, id: \.self) { r in
                HStack(spacing: 6) {
                    ForEach(0..<columns, id: \.self) { c in
                        slot(r * columns + c)
                    }
                }
                // 同一行等高（有格子换成两行时，其他格子跟着一样高）
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var rowCount: Int { (items.count + columns - 1) / columns }

    @ViewBuilder private func slot(_ i: Int) -> some View {
        if i < items.count {
            cell(items[i]).frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
        }
    }
}

// MARK: 显示器

/// 显示器：屏幕卡片（被控端支持时最后一张是「加虚拟屏」）、画质五档、视图（适应屏幕 / 原始像素 / 横竖屏）、连接路径与分辨率
struct DisplayPanel: View {
    @ObservedObject var session: RemoteSession
    let actions: DockActions
    let portrait: Bool
    /// 点「加虚拟屏」卡片：在同一面板内展开加屏表单
    let onAddVirtual: () -> Void
    @Environment(\.loc) private var loc

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !session.displays.isEmpty || session.virtualQuota.available { displays }
            PanelSectionTitle(text: loc("remote.quality"))
            qualityRow
            PanelSectionTitle(text: loc("remote.view"))
            viewRow
            if let peer = session.peer {
                DisplayPathLine(peer: peer, display: session.display, fps: session.status == .streaming ? session.fps : nil)
                    .padding(.top, 10)
            }
        }
    }

    private var displays: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(session.displays.enumerated()), id: \.element.id) { i, d in
                            let mine = session.myVirtual.contains(d.id)
                            DisplayCard(index: i, display: d, selected: d.id == session.displayId, mine: mine,
                                        removing: session.virtualRemoving.contains(d.id),
                                        onRemove: mine ? { session.removeVirtualDisplay(d.id) } : nil) { actions.pickDisplay(d.id) }
                                .id(d.id)
                        }
                        let quota = session.virtualQuota
                        if quota.available {
                            AddVirtualDisplayCard(quota: quota, enabled: !quota.full && !session.virtualAdding, action: onAddVirtual)
                                .id(Self.addCardId)
                        }
                    }
                    .padding(.top, 4)
                }
                // 当前屏幕的卡片滚进可见范围（如刚加好的虚拟屏在横排最右边）；看的是最后一块时连「加虚拟屏」卡片一起露出来（与安卓一致）
                .onAppear { revealCurrent(proxy) }
                .onChange(of: session.displayId) { _ in revealCurrent(proxy) }
                .onChange(of: session.displays.count) { _ in revealCurrent(proxy) }
            }
            if session.displays.count > 1 {
                Text(loc("remote.swipeHint")).font(.system(size: 11)).foregroundStyle(DockColors.dim)
            }
        }
    }

    private static let addCardId = "add-virtual-display"

    private func revealCurrent(_ proxy: ScrollViewProxy) {
        guard let current = session.displayId else { return }
        let revealAdd = session.virtualQuota.available && session.displays.last?.id == current
        // 等这一帧排好版再滚
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) {
                if revealAdd { proxy.scrollTo(Self.addCardId) } else { proxy.scrollTo(current) }
            }
        }
    }

    private var qualityRow: some View {
        HStack(spacing: 6) {
            ForEach(VideoQuality.allCases) { q in
                DockChip(label: loc("quality." + q.rawValue), selected: q == session.quality) { session.setQuality(q) }
            }
        }
    }

    private var viewRow: some View {
        let flags = session.viewFlags
        return HStack(spacing: 6) {
            DockChip(label: loc("remote.fit"), icon: "arrow.down.right.and.arrow.up.left", selected: !flags.zoomed, action: actions.fit)
            DockChip(label: loc("remote.actualSize"), icon: "1.magnifyingglass", selected: flags.atActualSize,
                     enabled: flags.canActualSize, action: actions.actualSize)
            if let rotate = actions.rotate {
                DockChip(label: loc(portrait ? "remote.toLandscape" : "remote.toPortrait"), icon: "rotate.right") { rotate(portrait) }
            }
        }
    }
}

/// 屏幕卡片：序号、名称、「分辨率 · 主屏 · 虚拟屏 · 我加的」；我加的虚拟屏右上角有删除按钮
private struct DisplayCard: View {
    let index: Int
    let display: DisplayInfo
    let selected: Bool
    var mine = false
    var removing = false
    /// 只给本会话加的虚拟屏
    var onRemove: (() -> Void)?
    let action: () -> Void
    @Environment(\.loc) private var loc

    /// 放不下时只在标识之间换行，标识本身不拆开（「我加的」不会断成「我 / 加的」；与安卓一致）
    private var detail: String {
        var s: String = "\(display.width)×\(display.height)"
        if display.primary { s += " · " + Self.unbreakable(loc("remote.primary")) }
        if display.isVirtual { s += " · " + Self.unbreakable(loc("remote.virtual")) }
        if mine { s += " · " + Self.unbreakable(loc("remote.vdMine")) }
        return s
    }

    /// 空格换成不换行空格，字与字之间加零宽连接符（中文默认每个字之间都能换行）
    static func unbreakable(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}").map(String.init).joined(separator: "\u{2060}")
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: action) { face }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            if let onRemove { removeButton(onRemove) }
        }
    }

    /// 右上角的小删除按钮（看得见的是 18 点的圆，触控区 32 点）；删除中转圈
    private func removeButton(_ remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            ZStack {
                Circle().fill(Color.white.opacity(0.16)).frame(width: 18, height: 18)
                if removing {
                    ProgressView().tint(.white).scaleEffect(0.55)
                } else {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(removing)
        .accessibilityLabel(loc("remote.vdRemove"))
    }

    private var face: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? DockColors.onAccent : .white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? DockColors.accent : Color.white.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(display.name).font(.caption).foregroundStyle(.white).lineLimit(1)
                Text(detail).font(.system(size: 11).monospacedDigit()).foregroundStyle(DockColors.dim).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 10)
        // 右上角的删除按钮不压住文字
        .padding(.trailing, onRemove == nil ? 10 : 26)
        .padding(.vertical, 8)
        // 虚拟屏的副标题多两个标识，卡片放宽一些
        .frame(minWidth: 128, maxWidth: display.isVirtual ? 220 : 180, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? DockColors.accent.opacity(0.18) : DockColors.chip))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(selected ? DockColors.accent : .clear, lineWidth: 1))
    }
}

/// 连接路径 · 往返延迟 · 分辨率 · 帧率，旁边是路径说明
private struct DisplayPathLine: View {
    @ObservedObject var peer: PeerConnection
    let display: DisplayInfo?
    /// 只在出画面时显示帧率（与安卓一致）
    let fps: Int?
    @Environment(\.loc) private var loc
    @Environment(\.palette) private var p

    private var text: String {
        let path = peer.path
        var s = PathStyle.label(path.kind, loc)
        if path.kind != .connecting && path.kind != .closed { s += " · " + loc("path.rtt", path.rttMs) }
        if let d = display { s += " · \(d.width)×\(d.height)" }
        if let fps { s += " · \(fps) fps" }
        return s
    }

    var body: some View {
        HStack(spacing: 6) {
            // 长按圆点与文字弹出具体怎么走（经主服务器 / 经哪台中转节点中转等）
            HStack(spacing: 6) {
                Circle().fill(PathStyle.color(peer.path.kind, p)).frame(width: 7, height: 7)
                Text(text).font(.caption.monospacedDigit()).foregroundStyle(DockColors.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            .pathHintOnLongPress(peer)
            InfoButton(text: loc("path.info"))
        }
    }
}

// MARK: 快捷键

/// 快捷键：系统组合键一组、编辑常用键一组，三列网格
struct ShortcutsPanel: View {
    @ObservedObject var session: RemoteSession
    @Environment(\.loc) private var loc

    var body: some View {
        let list = RemoteShortcuts.list(for: session.platform)
        VStack(spacing: 0) {
            grid(list.filter { $0.group == 0 })
                .padding(.top, 4)
            Rectangle().fill(DockColors.line).frame(height: 1).padding(.vertical, 10)
            grid(list.filter { $0.group == 1 })
        }
    }

    private func grid(_ items: [RemoteShortcut]) -> some View {
        DockGrid(items: items, columns: 3) { s in
            // 完整文案，放不下时换两行（与安卓一致）
            DockChip(label: loc("combo." + s.id), multiline: true) { session.send(s.events) }
        }
    }
}

// MARK: 工具

private struct ToolItem: Identifiable {
    let id: String
    let icon: String
    let label: String
    var active = false
    var enabled = true
    var recordingSince: Date?
    /// 文字换成从这个时刻起的计时（底色照常，用于 Mac「更多」里录像中的「工具」格子；与安卓一致）
    var clockSince: Date?
    var a11y: String?
    /// 断开这类：红字，底色照常
    var destructive = false
    /// 图标右上角的小点（录像中）
    var badge: Color?
    let action: () -> Void
}

/// 「更多」（被控是 Mac 时）：操作方式、快捷键、工具、断开，两列方块
struct MorePanel: View {
    @ObservedObject var session: RemoteSession
    let actions: DockActions
    let onPanel: (RemotePanel) -> Void
    @Environment(\.loc) private var loc

    var body: some View {
        DockGrid(items: items, columns: 2) { t in ToolTile(tool: t) }
            .padding(.top, 4)
    }

    private var items: [ToolItem] {
        let mouse = session.mouseMode
        return [
            ToolItem(id: "mode", icon: mouse ? "cursorarrow" : "hand.tap", label: loc(mouse ? "remote.modeMouse" : "remote.modeTouch"),
                     active: mouse, action: actions.mouseMode),
            ToolItem(id: "shortcuts", icon: "command", label: loc("remote.shortcuts")) { onPanel(.shortcuts) },
            ToolItem(id: "tools", icon: "square.grid.2x2", label: loc("remote.tools"),
                     clockSince: session.isRecording ? session.recordingStartedAt : nil,
                     a11y: loc("remote.tools"), badge: session.isRecording ? DockColors.record : nil) { onPanel(.tools) },
            ToolItem(id: "disconnect", icon: "xmark.circle", label: loc("remote.disconnect"), destructive: true, action: actions.disconnect),
        ]
    }
}

/// 工具：声音、隐私屏、录像、剪贴板、文件（iPhone 上还有收起画面），三列方块，开启时高亮
struct ToolsPanel: View {
    @ObservedObject var session: RemoteSession
    let actions: DockActions
    @Environment(\.loc) private var loc

    var body: some View {
        DockGrid(items: tools, columns: 3) { t in ToolTile(tool: t) }
            .padding(.top, 4)
    }

    private var tools: [ToolItem] {
        var list: [ToolItem] = []
        if session.supportsAudio { list.append(sound) }
        if session.supportsPrivacy { list.append(privacy) }
        list.append(record)
        list.append(mouseKeys)
        // 只能查看时也显示（与安卓一致）
        list.append(voicePad)
        list.append(ToolItem(id: "send", icon: "arrow.up.doc.on.clipboard", label: loc("remote.sendClipboard")) { session.sendClipboard() })
        list.append(ToolItem(id: "get", icon: "arrow.down.doc", label: loc("remote.getClipboard")) { session.fetchClipboard() })
        list.append(ToolItem(id: "files", icon: "folder", label: loc("remote.files"), action: actions.files))
        if let minimize = actions.minimize {
            list.append(ToolItem(id: "minimize", icon: "rectangle.bottomhalf.inset.filled", label: loc("remote.minimize"), action: minimize))
        }
        return list
    }

    private var mouseKeys: ToolItem {
        let on = session.mouseMode && session.mouseKeysOn
        return ToolItem(id: "mouseKeys", icon: "computermouse", label: loc("remote.mouseKeys"),
                        active: on, enabled: session.mouseMode) {
            session.mouseKeysOn.toggle()
            session.app?.settings.remoteMouseKeys = session.mouseKeysOn
        }
    }

    private var voicePad: ToolItem {
        let on = session.voicePadOn
        return ToolItem(id: "voicePad", icon: on ? "mic.fill" : "mic", label: loc("remote.voicePad"), active: on) {
            session.voicePadOn.toggle()
            session.app?.settings.voicePad = session.voicePadOn
            if !session.voicePadOn { VoiceInput.shared.cancel() }
        }
    }

    private var sound: ToolItem {
        let on = session.audioOn
        return ToolItem(id: "sound", icon: on ? "speaker.wave.2.fill" : "speaker.slash", label: loc("remote.sound"),
                        active: on, enabled: !session.audioBusy) { session.setAudio(!on) }
    }

    private var privacy: ToolItem {
        let on = session.privacyOn
        return ToolItem(id: "privacy", icon: on ? "eye.slash.fill" : "eye.slash", label: loc(on ? "remote.privacyOnLabel" : "remote.privacy"),
                        active: on, enabled: session.privacyAllowed && !session.privacyBusy) { session.setPrivacy(!on) }
    }

    private var record: ToolItem {
        let recording = session.isRecording
        let enabled = !session.recordingBusy && (recording || session.status == .streaming)
        return ToolItem(id: "record", icon: recording ? "stop.fill" : "record.circle", label: loc("remote.record"),
                        enabled: enabled, recordingSince: session.recordingStartedAt,
                        a11y: loc(recording ? "remote.recordStop" : "remote.record")) { session.toggleRecording() }
    }
}

private struct ToolTile: View {
    let tool: ToolItem

    private var danger: Bool { tool.recordingSince != nil }

    private var fg: Color {
        if !tool.enabled { return DockColors.disabled }
        if tool.destructive { return DockColors.danger }
        if danger { return .white }
        return tool.active ? DockColors.onAccent : .white
    }

    private var bg: Color {
        if danger { return DockColors.record.opacity(0.85) }
        return tool.active && tool.enabled ? DockColors.accent : DockColors.chip
    }

    var body: some View {
        Button(action: tool.action) { face }
            .buttonStyle(.plain)
            .disabled(!tool.enabled)
            .accessibilityLabel(tool.a11y ?? tool.label)
            .accessibilityAddTraits(tool.active ? .isSelected : [])
    }

    private var face: some View {
        VStack(spacing: 4) {
            Image(systemName: tool.icon).font(.system(size: 19)).frame(height: 22)
                .overlay(alignment: .topTrailing) {
                    if let badge = tool.badge {
                        Circle().fill(badge).frame(width: 7, height: 7).offset(x: 4, y: -1)
                    }
                }
            label
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 68)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(bg))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var label: some View {
        if let start = tool.recordingSince ?? tool.clockSince {
            TimelineView(.periodic(from: start, by: 1)) { ctx in
                Text(RecordingClock.text(since: start, now: ctx.date)).font(.system(size: 11).monospacedDigit())
            }
        } else {
            Text(tool.label)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)
        }
    }
}
