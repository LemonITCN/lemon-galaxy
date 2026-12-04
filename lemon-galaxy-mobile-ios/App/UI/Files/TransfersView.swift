import SwiftUI
import GalaxyKit

/// 全部传输（上传、下载）：暂停、继续、取消、重试、清除已结束，下载完的可以分享。
/// 两个入口压进同一页：文件页导航栏的「传输」、设置首页的「传输记录」。
struct TransfersView: View {
    /// 导航栏标题（跟入口的名字一致）
    let title: String
    @EnvironmentObject var transfers: TransferCenter
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var share: URL?

    var body: some View {
        List {
            if transfers.items.isEmpty {
                EmptyState(icon: "arrow.up.arrow.down", title: loc("transfers.empty")).listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(transfers.items) { item in
                        TransferRow(item: item, share: { share = $0 })
                            .galaxyRow()
                    }
                } footer: {
                    HStack { Spacer(); InfoButton(text: loc("transfers.info"), size: 13) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .galaxyList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(loc("transfer.clearFinished")) { transfers.clearFinished() }
                    .disabled(!transfers.items.contains { !$0.isActive })
            }
        }
        .sheet(item: Binding(get: { share.map { ShareItem(url: $0) } }, set: { if $0 == nil { share = nil } })) { s in
            ShareSheet(items: [s.url])
        }
    }
}

/// 文件页导航栏的「传输」图标：有进行中的传输时右上角带个数角标
struct TransfersIcon: View {
    let count: Int
    @Environment(\.palette) private var p

    var body: some View {
        Image(systemName: "arrow.up.arrow.down")
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(p.accentText)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(p.accent))
                        .fixedSize()
                        .offset(x: 10, y: -8)
                        .accessibilityHidden(true)
                }
            }
    }
}

struct TransferRow: View {
    @ObservedObject var item: TransferItem
    let share: (URL) -> Void
    @EnvironmentObject var transfers: TransferCenter
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                .font(.system(size: 22))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).foregroundStyle(p.text)
                if item.isActive {
                    ProgressView(value: item.fraction).tint(p.accent)
                }
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(p.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 6)
            controls
        }
        .padding(.vertical, 4)
    }

    private var color: Color {
        switch item.status {
        case .done: return p.success
        case .failed: return p.danger
        case .cancelled: return p.offline
        default: return p.accent
        }
    }

    private var detail: String {
        let peer = item.direction == .upload ? loc("transfer.to", item.deviceName) : loc("transfer.from", item.deviceName)
        switch item.status {
        case .running:
            return "\(Fmt.bytes(item.done)) / \(Fmt.bytes(item.total)) · \(Fmt.rate(item.bytesPerSecond)) · \(peer)"
        case .paused: return loc("transfer.paused") + " · " + "\(Fmt.bytes(item.done)) / \(Fmt.bytes(item.total))"
        case .done: return loc("transfer.done") + " · " + Fmt.bytes(item.total) + " · " + peer
        case .failed(let e): return loc("transfer.failed", e)
        case .cancelled: return loc("transfer.cancelled")
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 14) {
            switch item.status {
            case .running:
                Button { item.pause() } label: { Image(systemName: "pause.fill") }.accessibilityLabel(loc("transfer.pause"))
                Button { item.cancel() } label: { Image(systemName: "xmark") }.accessibilityLabel(loc("transfer.cancel"))
            case .paused:
                Button { item.resume() } label: { Image(systemName: "play.fill") }.accessibilityLabel(loc("transfer.resume"))
                Button { item.cancel() } label: { Image(systemName: "xmark") }.accessibilityLabel(loc("transfer.cancel"))
            case .failed, .cancelled:
                Button { transfers.retry(item) } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(loc("transfer.retry"))
            case .done:
                if item.direction == .download {
                    Button { share(item.localURL) } label: { Image(systemName: "square.and.arrow.up") }.accessibilityLabel(loc("common.share"))
                }
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(p.accent)
    }
}
