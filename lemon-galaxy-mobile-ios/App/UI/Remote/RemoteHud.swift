import SwiftUI
import GalaxyKit

/// 画面上方居中的短暂提示（缩放倍数、切换显示器、操作方式）。单独成一个对象：捏合时每帧更新提示文字，只刷新提示本身。
@MainActor
final class RemoteHud: ObservableObject {
    struct Notice: Equatable {
        let title: String
        let subtitle: String?
    }

    @Published private(set) var notice: Notice?
    private var hideTask: Task<Void, Never>?

    func show(_ title: String, _ subtitle: String? = nil) {
        let n = Notice(title: title, subtitle: subtitle)
        if n != notice { notice = n }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}

/// 提示层：不挡触控
struct RemoteNoticeLayer: View {
    @ObservedObject var hud: RemoteHud

    var body: some View {
        ZStack {
            if let n = hud.notice {
                RemoteNoticeView(title: n.title, subtitle: n.subtitle)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hud.notice == nil)
        .allowsHitTesting(false)
    }
}

struct RemoteNoticeView: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(DockColors.dim)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .galaxyGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), dark: true)
        .accessibilityElement(children: .combine)
    }
}

/// 菜单收起时左上角的录像标记（红点 + 计时，不挡触控）
struct RecordingBadge: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { ctx in
            badge(RecordingClock.text(since: start, now: ctx.date))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func badge(_ text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(DockColors.record).frame(width: 8, height: 8)
            Text(text).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .galaxyGlass(in: Capsule(), dark: true)
    }
}

enum RecordingClock {
    static func text(since start: Date, now: Date) -> String {
        Fmt.elapsed(Int(now.timeIntervalSince(start)))
    }
}

/// 远程桌面深色浮层的配色（与安卓端 DockColors 相同）
/// 远程桌面浮层（永远深色）的颜色。浮层本身是深色液态玻璃（galaxyGlass dark），
/// 选中 / 开启态用用户配色的深色值（RemoteScreen 打开时设定），与安卓一致。
enum DockColors {
    static let bg = Color(hex: "#202022").opacity(0.72)
    static let handle = Color(hex: "#202022").opacity(0.72)
    static let notice = Color(hex: "#202022").opacity(0.72)
    static let line = Color.white.opacity(0.16)
    static let chip = Color.white.opacity(0.10)
    static var accent = Palettes.accentOnDark("galaxy").accent
    static var onAccent = Palettes.accentOnDark("galaxy").text
    static let danger = Color(hex: "#FF4245")
    static let record = Color(hex: "#FF4D4F")
    static let dim = Color.white.opacity(0.62)
    static let disabled = Color.white.opacity(0.35)
}
