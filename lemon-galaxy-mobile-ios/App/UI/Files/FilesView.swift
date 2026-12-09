import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import GalaxyKit

/// 一台设备 / 一个 SSH 主机的文件浏览页（从主机的「文件」进入）：就地压栈（iPhone 压在主机页或会话上面，iPad 在右栏）。
/// 浏览模型跟着页面走；页面关掉后由 AppModel 断开不再使用的连接。
struct FileBrowserPage: View {
    @StateObject private var model: FileBrowserModel

    init(app: AppModel, target: RemoteTarget) {
        _model = StateObject(wrappedValue: FileBrowserModel(app: app, target: target))
    }

    var body: some View {
        FileBrowserView(model: model)
    }
}

/// 文件页（结构与安卓 FilesScreens 一致）：导航栏 [上传][传输][⋯]；面包屑「上一级」「主目录」+ 根目录起的各段；
/// 列表底部是项目个数；出错时整页提示 + 重试；点文本文件推入编辑器整页，其他文件弹带信息头的操作面板。
struct FileBrowserView: View {
    @ObservedObject var model: FileBrowserModel
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var transfers: TransferCenter
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var selected: FileEntry?
    @State private var prompt: NamePrompt?
    @State private var deleting: FileEntry?
    @State private var chmodTarget: FileEntry?
    @State private var editing: FileEntry?
    @State private var importing = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var photoPicker = false
    @State private var query = ""
    @State private var searchContent = false
    @State private var shareURL: URL?
    @State private var exportURL: URL?

    struct NamePrompt: Identifiable {
        let id = UUID()
        let title: String
        let initial: String
        let entry: FileEntry?
    }

    // 修饰符按用途分几段写：一整条长链在较慢的机器上类型检查会超时
    var body: some View {
        withSheets(withDialogs(withNavigation(content)))
    }

    private var content: some View {
        VStack(spacing: 0) {
            breadcrumb
            list
                .listStyle(.plain)
                .galaxyList()
                .refreshable { await model.refresh() }
        }
        .background(p.background)
    }

    private var list: some View {
        List {
            if model.searching {
                HStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                    Text(loc("files.searching")).font(.subheadline).foregroundStyle(p.secondaryText)
                    Spacer()
                }
                .padding(.vertical, 24)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if let results = model.searchResults {
                if results.isEmpty {
                    EmptyState(icon: "magnifyingglass", title: loc("search.empty")).listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(results, id: \.path) { (e: FileEntry) in fileRow(e, searching: true) }
                    } header: {
                        Text(loc("files.searchResults"))
                    } footer: {
                        countFooter(results.count)
                    }
                }
            } else if model.loading && model.entries.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .frame(height: 240)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if let e = model.error {
                // 出错：整页提示 + 重试，替换掉列表（与安卓一致）
                VStack(spacing: 14) {
                    EmptyState(icon: "folder.badge.questionmark", title: e)
                    Button(loc("common.retry")) { Task { await model.refresh() } }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                let rows: [FileEntry] = model.sorted(settings)
                if rows.isEmpty {
                    EmptyState(icon: "folder", title: loc("files.empty")).listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(rows, id: \.path) { (e: FileEntry) in fileRow(e, searching: false) }
                    } footer: {
                        countFooter(rows.count)
                    }
                }
            }
        }
    }

    private func countFooter(_ n: Int) -> some View {
        Text(loc("files.count", n))
            .font(.footnote.monospacedDigit())
            .foregroundStyle(p.tertiaryText)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 8)
    }

    private func withNavigation<V: View>(_ v: V) -> some View {
        v.navigationTitle(model.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: loc("files.search"))
            .onSubmit(of: .search) { Task { await model.search(query, content: searchContent) } }
            .onChange(of: query) { (q: String) in if q.isEmpty { model.searchResults = nil } }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    // [上传][传输][⋯]（与安卓一致）：上传直接选文件，传照片在 ⋯ 里
                    Button { importing = true } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel(loc("files.upload"))
                    transfersButton
                    moreMenu
                }
            }
            // 文本编辑器：推入整页（与安卓一致）
            .navigationDestination(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let e = editing {
                    TextFileEditor(model: model, entry: e).toolbar(.hidden, for: .tabBar)
                }
            }
            .task { await model.start() }
    }

    private var promptShown: Binding<Bool> { Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }) }
    private var deletingShown: Binding<Bool> { Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }) }
    private var shareItem: Binding<ShareItem?> {
        Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { shareURL = nil } })
    }

    private func deleteMessage(_ e: FileEntry) -> Text {
        Text(loc(e.kind == .dir ? "files.deleteDirMessage" : "files.deleteFileMessage"))
    }

    private func withDialogs<V: View>(_ v: V) -> some View {
        let promptTitle: String = prompt?.title ?? ""
        let deleteTitle: String = loc("files.deleteTitle", deleting?.name ?? "")
        return v
            .alert(promptTitle, isPresented: promptShown, presenting: prompt) { (pr: NamePrompt) in
                NamePromptActions(prompt: pr) { name in
                    Task {
                        if let e = pr.entry { await model.rename(e, to: name) } else { await model.mkdir(name) }
                    }
                }
            }
            .alert(deleteTitle, isPresented: deletingShown, presenting: deleting) { (e: FileEntry) in
                Button(loc("common.delete"), role: .destructive) { Task { await model.delete(e) } }
                Button(loc("common.cancel"), role: .cancel) {}
            } message: { (e: FileEntry) in deleteMessage(e) }
    }

    private func withSheets<V: View>(_ v: V) -> some View {
        v.sheet(item: $selected) { (e: FileEntry) in
            FileActionsSheet(entry: e) { a in
                selected = nil
                // 面板收起后再做（可能还要弹别的）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { perform(a, e) }
            }
            .environment(\.loc, loc)
            .environment(\.palette, p)
        }
        .sheet(item: $chmodTarget) { (e: FileEntry) in
            ChmodSheet(entry: e) { mode in Task { await model.chmod(e, mode) } }
        }
        .sheet(item: shareItem) { (item: ShareItem) in
            ShareSheet(items: [item.url])
        }
        .sheet(item: Binding(get: { exportURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { exportURL = nil } })) { (item: ShareItem) in
            DocumentExporter(url: item.url)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { Task { await model.upload(urls) } }
        }
        .photosPicker(isPresented: $photoPicker, selection: $photos, matching: .any(of: [.images, .videos]))
        .onChange(of: photos) { (items: [PhotosPickerItem]) in uploadPicked(items) }
    }

    private func uploadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let picked = items
        photos = []
        Task {
            for (i, item) in picked.enumerated() {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let stamp = Int(Date().timeIntervalSince1970)
                await model.upload(data: data, name: "IMG_\(stamp)_\(i + 1).\(ext)")
            }
        }
    }

    private func fileRow(_ e: FileEntry, searching: Bool) -> some View {
        FileRow(entry: e, showPath: searching)
            .contentShape(Rectangle())
            .onTapGesture { open(e) }
            .contextMenu { menuItems(e) }
            .swipeActions { swipeButtons(e) }
            .galaxyRow()
    }

    @ViewBuilder private func swipeButtons(_ e: FileEntry) -> some View {
        Button(role: .destructive) { deleting = e } label: { Label(loc("common.delete"), systemImage: "trash") }
        Button {
            prompt = NamePrompt(title: loc("common.rename"), initial: e.name, entry: e)
        } label: { Label(loc("common.rename"), systemImage: "pencil") }
            .tint(p.accent)
    }

    /// 面包屑（与安卓一致）：「上一级」「主目录」两个圆按钮，然后从「根目录」起每一段可点，段与段之间都有箭头；当前目录加粗
    private var breadcrumb: some View {
        let crumbs = RemotePath.crumbs(model.path)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    circleButton("arrow.up", label: loc("files.up"), enabled: model.canGoUp) { Task { await model.goUp() } }
                    circleButton("house", label: loc("files.home"), enabled: !model.home.isEmpty && model.path != model.home) { Task { await model.goHome() } }
                        .padding(.trailing, 6)
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { i, c in
                        let last = i == crumbs.count - 1
                        if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(p.tertiaryText) }
                        Button(i == 0 ? loc("files.root") : c.name) { Task { await model.load(c.path) } }
                            .font(.subheadline.weight(last ? .semibold : .regular))
                            .foregroundStyle(last ? p.text : p.accent)
                            .disabled(last)
                            .id(i)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .onChange(of: model.path) { _ in withAnimation { proxy.scrollTo(RemotePath.crumbs(model.path).count - 1, anchor: .trailing) } }
        }
        .background(p.card)
        .overlay(Divider(), alignment: .bottom)
    }

    private func circleButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.accent)
                .frame(width: 30, height: 30)
                .background(Circle().fill(p.elevated))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }

    /// 全部传输；有进行中的（传输中、已暂停）时带个数角标。压在当前这一摞上（返回回到文件页）
    private var transfersButton: some View {
        let n: Int = transfers.activeCount
        let value: String = n > 0 ? loc("transfers.active", n) : ""
        return NavigationLink(value: AppRoute.transfers) { TransfersIcon(count: n) }
            .accessibilityLabel(loc("files.transfers"))
            .accessibilityValue(value)
    }

    /// ⋯（与安卓一致）：上传文件、上传照片、新建文件夹 ｜ 排序（打勾）、降序 ｜ 显示隐藏文件、搜索文件内容 ｜ 刷新、在此打开终端
    private var moreMenu: some View {
        Menu {
            Section {
                Button { importing = true } label: { Label(loc("files.uploadFiles"), systemImage: "doc.badge.plus") }
                Button { photoPicker = true } label: { Label(loc("files.uploadPhotos"), systemImage: "photo.badge.plus") }
                Button { prompt = NamePrompt(title: loc("files.newFolder"), initial: "", entry: nil) } label: { Label(loc("files.newFolder"), systemImage: "folder.badge.plus") }
            }
            Section(loc("files.sort")) {
                Picker(loc("files.sort"), selection: sortBinding) {
                    Text(loc("sort.name")).tag(FileSort.name)
                    Text(loc("sort.size")).tag(FileSort.size)
                    Text(loc("sort.modified")).tag(FileSort.modified)
                }
                .pickerStyle(.inline)
                Toggle(loc("sort.descending"), isOn: $settings.fileSortDescending)
            }
            Section {
                Toggle(loc("files.showHidden"), isOn: $settings.showHiddenFiles)
                Toggle(loc("files.searchContent"), isOn: $searchContent)
            }
            Section {
                Button { Task { await model.refresh() } } label: { Label(loc("common.refresh"), systemImage: "arrow.clockwise") }
                Button { app.openTerminal(model.target) } label: { Label(loc("files.openTerminal"), systemImage: "terminal") }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel(loc("common.more"))
    }

    /// 换排序方式时联动升降序（与安卓一致）：换到大小、修改时间时降序，换回名称时升序
    private var sortBinding: Binding<FileSort> {
        Binding(get: { settings.fileSort }, set: { k in
            guard k != settings.fileSort else { return }
            settings.fileSort = k
            settings.fileSortDescending = k != .name
        })
    }

    /// 点一下（与安卓一致）：文件夹进入；符号链接按指向进入；看起来是文本的文件推入编辑器；其他文件弹操作面板
    private func open(_ e: FileEntry) {
        switch e.kind {
        case .dir:
            enter(e.path)
        case .symlink:
            enter(FileBrowserModel.linkDestination(e))
        default:
            if TextFiles.looksText(e) { editing = e } else { selected = e }
        }
    }

    private func enter(_ path: String) {
        query = ""
        model.searchResults = nil
        Task { await model.load(path) }
    }

    /// 长按菜单（与安卓一致）：普通文件才有编辑、下载、分享 ─ 复制路径 ─ 重命名、权限 ─ 删除
    @ViewBuilder private func menuItems(_ e: FileEntry) -> some View {
        if e.kind == .file {
            Button { perform(.edit, e) } label: { Label(loc("files.edit"), systemImage: "pencil") }
            Button { perform(.download, e) } label: { Label(loc("files.download"), systemImage: "arrow.down.circle") }
            Button { perform(.share, e) } label: { Label(loc("common.share"), systemImage: "square.and.arrow.up") }
        }
        Button { perform(.copyPath, e) } label: { Label(loc("files.copyPath"), systemImage: "doc.on.doc") }
        Divider()
        Button { perform(.rename, e) } label: { Label(loc("common.rename"), systemImage: "pencil.line") }
        Button { perform(.permissions, e) } label: { Label(loc("files.permissions"), systemImage: "lock") }
        Divider()
        Button(role: .destructive) { perform(.delete, e) } label: { Label(loc("common.delete"), systemImage: "trash") }
    }

    enum FileAction { case edit, download, share, copyPath, rename, permissions, delete }

    private func perform(_ a: FileAction, _ e: FileEntry) {
        switch a {
        case .edit: editing = e
        case .download:
            // 先下到 App 里（「文件」App 能看到），下完再让用户选存到哪里（拍板：下载保持先下到 App 再导出）
            Task {
                guard let item = await model.download(e) else { return }
                while item.isActive { try? await Task.sleep(nanoseconds: 200_000_000) }
                if item.status == .done { exportURL = item.localURL }
            }
        case .share:
            Task {
                guard let item = await model.download(e) else { return }
                while item.isActive { try? await Task.sleep(nanoseconds: 200_000_000) }
                if item.status == .done { shareURL = item.localURL }
            }
        case .copyPath:
            UIPasteboard.general.string = e.path
            app.showToast(loc("common.copied"))
        case .rename: prompt = NamePrompt(title: loc("common.rename"), initial: e.name, entry: e)
        case .permissions: chmodTarget = e
        case .delete: deleting = e
        }
    }
}

/// 非文本文件的操作面板（与安卓 FileMenuContent 一致）：信息头（大图标、名称、权限串、属主:属组、大小）+
/// 〔编辑、下载、分享〕〔复制路径、重命名、权限〕〔删除〕
private struct FileActionsSheet: View {
    let entry: FileEntry
    let onAction: (FileBrowserView.FileAction) -> Void
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: Icons.file(entry))
                        .font(.system(size: 30))
                        .foregroundStyle(entry.kind == .dir ? p.accent : p.secondaryText)
                        .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name).font(.headline).foregroundStyle(p.text).lineLimit(2).truncationMode(.middle)
                        Text(info).font(.footnote.monospaced()).foregroundStyle(p.secondaryText).lineLimit(1)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            }
            if entry.kind == .file {
                Section {
                    row(.edit, "files.edit", "pencil")
                    row(.download, "files.download", "arrow.down.circle")
                    row(.share, "common.share", "square.and.arrow.up")
                }
                .galaxyRow()
            }
            Section {
                row(.copyPath, "files.copyPath", "doc.on.doc")
                row(.rename, "common.rename", "pencil.line")
                row(.permissions, "files.permissions", "lock")
            }
            .galaxyRow()
            Section {
                Button(role: .destructive) { onAction(.delete) } label: { Label(loc("common.delete"), systemImage: "trash") }
            }
            .galaxyRow()
        }
        .listStyle(.insetGrouped)
        .galaxyList()
        .compactSheetList()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var info: String {
        var s = Fmt.mode(entry.mode, kind: entry.kind) + "  " + entry.owner + ":" + entry.group
        if entry.kind == .file { s += "  ·  " + Fmt.bytes(entry.size) }
        return s
    }

    private func row(_ a: FileBrowserView.FileAction, _ key: String, _ symbol: String) -> some View {
        Button { onAction(a) } label: { Label(loc(key), systemImage: symbol).foregroundStyle(p.text) }
    }
}

private struct NamePromptActions: View {
    let prompt: FileBrowserView.NamePrompt
    let done: (String) -> Void
    @State private var name: String
    @Environment(\.loc) private var loc

    init(prompt: FileBrowserView.NamePrompt, done: @escaping (String) -> Void) {
        self.prompt = prompt
        self.done = done
        _name = State(initialValue: prompt.initial)
    }

    var body: some View {
        TextField(loc("files.name"), text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
        Button(loc("common.ok")) { if RemotePath.isValidName(name) { done(name.trimmingCharacters(in: .whitespaces)) } }
        Button(loc("common.cancel"), role: .cancel) {}
    }
}

struct FileRow: View {
    let entry: FileEntry
    var showPath = false
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: Icons.file(entry))
                .font(.system(size: 20))
                .foregroundStyle(entry.kind == .dir ? p.accent : p.secondaryText)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                // 名称中间省略；符号链接带「→ 指向」（与安卓一致）
                Text(entry.name + (entry.linkTarget.map { " → " + $0 } ?? ""))
                    .foregroundStyle(entry.name.hasPrefix(".") ? p.secondaryText : p.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Group {
                    if showPath {
                        // 搜索结果显示完整路径（与安卓一致）
                        Text(entry.path).font(.caption.monospaced()).truncationMode(.head)
                    } else {
                        HStack(spacing: 8) {
                            if entry.kind != .dir { Text(Fmt.bytes(entry.size)) }
                            Text(Fmt.fileDate(entry.modifiedAt))
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
                .foregroundStyle(p.tertiaryText)
                .lineLimit(1)
            }
            Spacer()
            // 权限串是 iOS 独有，保留
            Text(Fmt.mode(entry.mode, kind: entry.kind)).font(.caption2.monospaced()).foregroundStyle(p.tertiaryText)
            if entry.kind == .dir {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(p.tertiaryText)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 改权限（与安卓 ChmodDialog 一致）：顶部预览（名称、rwx、八进制）+ 所有者 / 所属组 / 其他人 × 读 / 写 / 执行 的 3×3 勾选格子 + 八进制输入；
/// 左上取消、右上确认勾
struct ChmodSheet: View {
    let entry: FileEntry
    let apply: (UInt32) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var mode: UInt32 = 0
    @State private var octal = ""

    var body: some View {
        NavigationStack {
            Form {
                Section(loc("chmod.preview")) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).font(.footnote).foregroundStyle(p.secondaryText).lineLimit(1).truncationMode(.middle)
                            Text(Fmt.mode(mode, kind: entry.kind)).font(.title3.monospaced().weight(.medium)).foregroundStyle(p.text)
                        }
                        Spacer()
                        Text(octal3(mode)).font(.title2.monospaced()).foregroundStyle(p.accent)
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    HStack {
                        Spacer().frame(maxWidth: .infinity)
                        ForEach(["chmod.read", "chmod.write", "chmod.exec"], id: \.self) { k in
                            Text(loc(k)).font(.footnote.weight(.semibold)).foregroundStyle(p.secondaryText).frame(maxWidth: .infinity)
                        }
                    }
                    ForEach([("chmod.owner", 6), ("chmod.group", 3), ("chmod.others", 0)], id: \.1) { title, shift in
                        HStack {
                            Text(loc(title)).foregroundStyle(p.text).frame(maxWidth: .infinity, alignment: .leading)
                            ForEach([2, 1, 0], id: \.self) { b in cell(UInt32(1 << (shift + b))) }
                        }
                    }
                }
                Section {
                    HStack {
                        Text(loc("chmod.octal")).foregroundStyle(p.text)
                        Spacer()
                        TextField("755", text: $octal)
                            .keyboardType(.numberPad)
                            .font(.body.monospaced())
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 120)
                            .onChange(of: octal) { v in
                                let t = String(v.filter { ("0"..."7").contains($0) }.prefix(4))
                                if t != v { octal = t; return }
                                if let m = Fmt.parseOctal(t) { mode = m & 0o7777 }
                            }
                    }
                }
            }
            .galaxyList()
            .navigationTitle(loc("files.permissions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { apply(mode & 0o7777); dismiss() } label: { Image(systemName: "checkmark") }
                        .fontWeight(.semibold)
                        .disabled(Fmt.parseOctal(octal) == nil)
                        .accessibilityLabel(loc("common.save"))
                }
            }
            .onAppear {
                mode = entry.mode & 0o7777
                octal = octal3(mode)
            }
        }
        .presentationDetents([.large])
    }

    private func octal3(_ m: UInt32) -> String {
        let s = String(m & 0o777, radix: 8)
        return String(repeating: "0", count: max(0, 3 - s.count)) + s
    }

    private func cell(_ bit: UInt32) -> some View {
        let on = mode & bit != 0
        return Button {
            mode = on ? mode & ~bit : mode | bit
            octal = octal3(mode)
        } label: {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(on ? p.accent : p.tertiaryText)
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 文本文件编辑（与安卓 FileEditorScreen 一致）：推入整页，标题两行（名称 + 路径）；没改动时「保存」置灰；
/// 有未保存的修改时拦住返回，弹「继续编辑 / 放弃」带说明。读取上限 2 MB
struct TextFileEditor: View {
    @ObservedObject var model: FileBrowserModel
    let entry: FileEntry
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var text = ""
    @State private var original = ""
    @State private var loading = true
    @State private var saving = false
    @State private var confirmDiscard = false
    @State private var error: String?

    private var dirty: Bool { text != original }

    var body: some View {
        Group {
            if loading {
                ProgressView()
            } else if let error {
                EmptyState(icon: "doc.text", title: error)
            } else {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.background)
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        // 有改动时自己接管返回（系统返回手势拦不住）
        .navigationBarBackButtonHidden(dirty)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(entry.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(entry.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            if dirty {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { confirmDiscard = true } label: { Image(systemName: "chevron.left").fontWeight(.semibold) }
                        .accessibilityLabel(loc("common.back"))
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else {
                    Button(loc("common.save")) {
                        saving = true
                        Task {
                            do {
                                try await model.writeText(entry, text)
                                original = text
                                app.showToast(loc("editor.saved"))
                                await model.refresh()
                            } catch { app.showError(error) }
                            saving = false
                        }
                    }
                    .disabled(!dirty || loading)
                    .fontWeight(.semibold)
                }
            }
        }
        .alert(loc("editor.discardTitle"), isPresented: $confirmDiscard) {
            Button(loc("editor.keepEditing"), role: .cancel) {}
            Button(loc("editor.discard"), role: .destructive) { dismiss() }
        } message: {
            Text(loc("editor.unsavedMessage"))
        }
        .task {
            do {
                text = try await model.readText(entry)
                original = text
            } catch { self.error = describeError(error) }
            loading = false
        }
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// 下载完成后选保存位置（系统「存储到文件」，复制一份）
struct DocumentExporter: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
}

/// 看起来是文本的文件：点按直接打开编辑器（规则与安卓 FileBrowserController.looksText 一致）
enum TextFiles {
    static let extensions: Set<String> = [
        "txt", "md", "log", "conf", "cfg", "ini", "json", "yaml", "yml", "toml", "xml", "html", "css", "js", "ts", "kt", "java",
        "rs", "go", "py", "rb", "sh", "bash", "zsh", "c", "h", "cpp", "hpp", "sql", "env", "properties", "gradle", "csv", "service",
    ]

    static func looksText(_ e: FileEntry) -> Bool {
        guard e.kind == .file else { return false }
        let ext = (e.name as NSString).pathExtension.lowercased()
        return extensions.contains(ext) || (!e.name.contains(".") && e.size < 512 * 1024) || e.name.hasPrefix(".")
    }
}
