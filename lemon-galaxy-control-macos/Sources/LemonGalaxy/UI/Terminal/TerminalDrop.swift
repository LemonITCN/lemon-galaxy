import SwiftUI
import AppKit

// 把本机文件 / 文件夹拖进终端，直接传到终端现在所在的目录（protocol.md 8.2.1）。设备终端与 SSH 终端一样用；
// 目录由内核去问（TerminalChannel.current_dir），不会往终端里输入任何东西。

/// 一次拖拽上传在界面上的状态
struct TerminalDrop: Equatable {
    enum State: Equatable {
        /// 拖着还没松手（目录还没问到时 dir 为空）
        case hovering
        /// 松手了，正在问目录、查同名
        case checking
        /// 目录里已有这些同名的，等用户选
        case asking([String])
        case running, done, failed(String)
    }

    let id = UUID()
    /// 顶层文件 / 文件夹名
    let names: [String]
    var dir: String?
    var done: UInt64 = 0
    var total: UInt64 = 0
    var state: State = .hovering

    var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
    var percent: Int { Int((fraction * 100).rounded(.down)) }

    /// 给用户看的目录：Windows 的 /C:/Users/x 显示成 C:\Users\x
    static func displayDir(_ dir: String) -> String {
        let c = Array(dir.prefix(3))
        guard c.count == 3, c[0] == "/", c[1].isASCII, c[1].isLetter, c[2] == ":" else { return dir }
        let p = dir.dropFirst().replacingOccurrences(of: "/", with: "\\")
        return p.count == 2 ? p + "\\" : p
    }
}

@MainActor
final class TerminalDropModel: ObservableObject {
    @Published private(set) var drop: TerminalDrop?
    /// 问终端现在的目录 / 拿文件通道（没连上时抛错或为空）
    var currentDir: () async throws -> String = { throw GalaxyError.Cancelled }
    var files: () -> FileClient? = { nil }
    var isRunning: () -> Bool = { false }
    /// 提示几秒后自动收起（selftest 不收，便于截图）
    var autoDismiss = true

    private var dirTask: Task<String, Error>?
    private var paths: [String] = []
    private var transfer: ClipboardTransfer?
    private var listener: ClipTransferListener?
    /// 每次新的拖入、取消加一：之前那次迟到的结果丢弃
    private var gen = 0

    /// 上一批还没处理完时不接新的
    private var busy: Bool {
        switch drop?.state {
        case .checking, .asking, .running: return true
        default: return false
        }
    }

    /// 文件拖到终端上：能接就显示会传到哪
    func hover(_ paths: [String]) -> Bool {
        guard !paths.isEmpty, !busy, isRunning(), files() != nil else { return false }
        if drop?.state == .hovering, self.paths == paths { return true }
        gen += 1
        let g = gen
        self.paths = paths
        drop = TerminalDrop(names: paths.map { ($0 as NSString).lastPathComponent })
        let ask = currentDir
        let task = Task { try await ask() }
        dirTask = task
        Task {
            guard let dir = try? await task.value, g == gen else { return }
            drop?.dir = dir
        }
        return true
    }

    func hoverEnded() {
        guard drop?.state == .hovering else { return }
        gen += 1
        drop = nil
    }

    /// 松手：问到目录、没有同名的就直接传
    @discardableResult
    func perform(_ paths: [String]) -> Bool {
        guard hover(paths), let dirTask, let client = files() else { return false }
        let g = gen
        drop?.state = .checking
        Task {
            do {
                let dir = try await dirTask.value
                guard g == gen, let names = drop?.names else { return }
                drop?.dir = dir
                let same = try await client.existing(dir: dir, names: names)
                guard g == gen else { return }
                if same.isEmpty { upload(overwrite: false) } else { drop?.state = .asking(same) }
            } catch {
                guard g == gen else { return }
                finish(.failed(AppModel.describe(error)))
            }
        }
        return true
    }

    /// 开始传。同名的：overwrite 时覆盖（文件夹合并），否则另起名字，两份都留
    func upload(overwrite: Bool) {
        guard let dir = drop?.dir, let client = files() else { return }
        let g = gen
        drop?.state = .running
        let l = ClipTransferListener(progress: { [weak self] done, total in
            guard let self, g == self.gen, self.drop?.state == .running else { return }
            self.drop?.done = done
            self.drop?.total = total
        }, finished: { [weak self] error in
            guard let self, g == self.gen else { return }
            self.finish(error.map { .failed($0) } ?? .done)
        })
        listener = l
        transfer = client.uploadInto(localPaths: paths, dir: dir, overwrite: overwrite, listener: l)
    }

    /// 取消或收起
    func cancel() {
        gen += 1
        transfer?.cancel()
        transfer = nil
        listener = nil
        drop = nil
    }

    private func finish(_ state: TerminalDrop.State) {
        transfer = nil
        listener = nil
        drop?.state = state
        guard autoDismiss, let id = drop?.id else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (state == .done ? 4 : 8)) { [weak self] in
            MainActor.assumeIsolated {
                // 又拖了新的（id 不同）就不动它
                if self?.drop?.id == id { self?.drop = nil }
            }
        }
    }
}

/// 终端的容器视图：接收从访达拖进来的文件（SwiftTerm 自己不接拖放，落到这里）
final class TerminalDropView: NSView {
    weak var drop: TerminalDropModel?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func paths(_ info: NSDraggingInfo) -> [String] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls ?? []).map(\.path)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.copy), drop?.hover(paths(sender)) == true else { return [] }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        drop?.drop?.state == .hovering ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { drop?.hoverEnded() }
    override func draggingEnded(_ sender: NSDraggingInfo) { drop?.hoverEnded() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop?.perform(paths(sender)) ?? false }
}

/// 终端上方的提示：会传到哪 → 同名怎么办 → 进度（可取消）→ 完成 / 失败原因；拖着时终端外圈描边
struct TerminalDropOverlay: View {
    @ObservedObject var model: TerminalDropModel
    @Environment(\.palette) var p
    @Environment(\.loc) var loc

    var body: some View {
        if let d = model.drop {
            ZStack(alignment: .top) {
                if d.state == .hovering {
                    RoundedRectangle(cornerRadius: 4).stroke(p.accent, lineWidth: 2).padding(2).allowsHitTesting(false)
                }
                pill(d).frame(maxWidth: 560).padding(.top, 12).padding(.horizontal, 16)
                    .allowsHitTesting(d.state != .hovering)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func pill(_ d: TerminalDrop) -> some View {
        HStack(spacing: 10) {
            icon(d).frame(width: 18)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(title(d))
                        .font(.system(size: 12.5, weight: d.state == .running ? .regular : .medium))
                        .foregroundStyle(p.text)
                        .lineLimit(d.state == .running ? 1 : 3)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    if d.state == .running {
                        Spacer(minLength: 0)
                        Text(verbatim: "\(d.percent)%")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(p.secondaryText)
                    }
                }
                if d.state == .running { bar(d) }
            }
            if case .asking = d.state {
                Button(loc("terminal.drop.keepBoth")) { model.upload(overwrite: false) }.buttonStyle(SecondaryButtonStyle())
                Button(loc("terminal.drop.overwrite")) { model.upload(overwrite: true) }.buttonStyle(SecondaryButtonStyle(destructive: true))
            }
            if d.state != .hovering {
                Button { model.cancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(p.tertiaryText)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(p.hover.opacity(2)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(loc(closes(d) ? "common.close" : "common.cancel"))
            }
        }
        .padding(.leading, 12).padding(.trailing, d.state == .hovering ? 14 : 9).padding(.vertical, 9)
        .frame(width: d.state == .running ? 380 : nil)
        .background(RoundedRectangle(cornerRadius: 10).fill(p.elevated).shadow(color: .black.opacity(0.28), radius: 12, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 0.5))
    }

    private func closes(_ d: TerminalDrop) -> Bool {
        switch d.state {
        case .done, .failed: return true
        default: return false
        }
    }

    private func title(_ d: TerminalDrop) -> String {
        let dir = d.dir.map(TerminalDrop.displayDir) ?? ""
        switch d.state {
        case .hovering: return d.dir == nil ? loc("terminal.drop.hoverAny") : loc("terminal.drop.hover", dir)
        case .checking: return loc("terminal.drop.checking")
        case .asking(let same): return same.count == 1 ? loc("terminal.drop.existsOne", dir, same[0]) : loc("terminal.drop.existsMany", dir, same.count)
        case .running: return d.names.count == 1 ? loc("terminal.drop.runningOne", d.names[0], dir) : loc("terminal.drop.runningMany", d.names.count, dir)
        case .done: return d.names.count == 1 ? loc("terminal.drop.doneOne", d.names[0], dir) : loc("terminal.drop.doneMany", d.names.count, dir)
        case .failed(let e): return loc("terminal.drop.failed", e)
        }
    }

    @ViewBuilder private func icon(_ d: TerminalDrop) -> some View {
        switch d.state {
        case .checking: ProgressView().controlSize(.small)
        case .hovering, .running: Image(systemName: "arrow.up.doc").font(.system(size: 14, weight: .medium)).foregroundStyle(p.accent)
        case .asking: Image(systemName: "doc.on.doc").font(.system(size: 14, weight: .medium)).foregroundStyle(p.warning)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(p.success)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(p.danger)
        }
    }

    private func bar(_ d: TerminalDrop) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(p.hover.opacity(3))
                Capsule().fill(p.accent).frame(width: max(4, g.size.width * d.fraction))
            }
        }
        .frame(height: 4)
    }
}
