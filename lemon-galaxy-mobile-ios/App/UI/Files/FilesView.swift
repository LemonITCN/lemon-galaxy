import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import GalaxyKit

/// 一台设备 / 一个 SSH 主机的文件浏览页（从主机的「文件」进入）：iPhone 压在主机页的导航栈里，iPad 在三栏的右栏。
/// 浏览模型跟着页面走；页面关掉后由 AppModel 断开不再使用的连接。
struct FileBrowserPage: View {
    @StateObject private var model: FileBrowserModel
    /// iPad 右栏：左上角的关闭（iPhone 是导航栈自带的返回）
    var onClose: (() -> Void)?

    init(app: AppModel, target: RemoteTarget, onClose: (() -> Void)? = nil) {
        _model = StateObject(wrappedValue: FileBrowserModel(app: app, target: target))
        self.onClose = onClose
    }

    var body: some View {
        FileBrowserView(model: model, onClose: onClose)
    }
}

struct FileBrowserView: View {
    @ObservedObject var model: FileBrowserModel
    var onClose: (() -> Void)?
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
    @State private var showTransfers = false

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
                .overlay { if model.loading && model.entries.isEmpty { ProgressView() } }
                .refreshable { await model.refresh() }
        }
        .background(p.background)
    }

    private var list: some View {
        List {
            if let e = model.error {
                Section {
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(p.danger)
                    Button(loc("common.retry")) { Task { await model.refresh() } }
                }
                .galaxyRow()
            }
            let searching: Bool = model.searchResults != nil
            let rows: [FileEntry] = model.searchResults ?? model.sorted(settings)
            if rows.isEmpty && !model.loading && model.error == nil {
                emptyState(searching: searching)
            }
            ForEach(rows, id: \.path) { (e: FileEntry) in
                fileRow(e, searching: searching)
            }
        }
    }

    private func withNavigation<V: View>(_ v: V) -> some View {
        v.navigationTitle(model.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: loc("files.search"))
            .onSubmit(of: .search) { Task { await model.search(query, content: searchContent) } }
            .onChange(of: query) { (q: String) in if q.isEmpty { model.searchResults = nil } }
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(action: onClose) { Image(systemName: "xmark") }
                            .accessibilityLabel(loc("common.close"))
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    // 上传、传输直接放在导航栏，新建文件夹和其余的收进 ⋯（与安卓一致；按钮少了长主机名才放得下）
                    Menu {
                        Button { importing = true } label: { Label(loc("files.uploadFiles"), systemImage: "doc.badge.plus") }
                        Button { photoPicker = true } label: { Label(loc("files.uploadPhotos"), systemImage: "photo.badge.plus") }
                    } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(loc("files.upload"))
                    transfersButton
                    moreMenu
                }
            }
            // 全部传输（与设置里的「传输记录」同一页）
            .navigationDestination(isPresented: $showTransfers) { TransfersView(title: loc("files.transfers")) }
            .task { await model.start() }
    }

    private var selectedShown: Binding<Bool> { Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }) }
    private var promptShown: Binding<Bool> { Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }) }
    private var deletingShown: Binding<Bool> { Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }) }
    private var shareItem: Binding<ShareItem?> {
        Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { shareURL = nil } })
    }

    private func deleteMessage(_ e: FileEntry) -> Text {
        Text(loc(e.kind == .dir ? "files.deleteDirMessage" : "files.deleteFileMessage"))
    }

    private func withDialogs<V: View>(_ v: V) -> some View {
        let selectedName: String = selected?.name ?? ""
        let promptTitle: String = prompt?.title ?? ""
        let deleteTitle: String = loc("files.deleteTitle", deleting?.name ?? "")
        return v
            .confirmationDialog(selectedName, isPresented: selectedShown, titleVisibility: .visible, presenting: selected) { (e: FileEntry) in actions(e) }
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
        v.sheet(item: $chmodTarget) { (e: FileEntry) in
            ChmodSheet(entry: e) { mode in Task { await model.chmod(e, mode) } }
        }
        .sheet(item: $editing) { (e: FileEntry) in
            TextFileEditor(model: model, entry: e).environmentObject(app)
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

    private func emptyState(searching: Bool) -> some View {
        let icon: String = searching ? "magnifyingglass" : "folder"
        let title: String = loc(searching ? "search.empty" : "files.empty")
        return EmptyState(icon: icon, title: title)
            .listRowBackground(Color.clear)
    }

    private func fileRow(_ e: FileEntry, searching: Bool) -> some View {
        FileRow(entry: e, showPath: searching)
            .contentShape(Rectangle())
            .onTapGesture { open(e) }
            .contextMenu { actions(e) }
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

    private var breadcrumb: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Button { Task { await model.goUp() } } label: { Image(systemName: "arrow.up").font(.caption.weight(.semibold)) }
                        .disabled(!model.canGoUp)
                        .padding(.trailing, 6)
                    ForEach(Array(RemotePath.crumbs(model.path).enumerated()), id: \.offset) { i, c in
                        if i > 1 { Image(systemName: "chevron.compact.right").font(.caption2).foregroundStyle(p.tertiaryText) }
                        Button(c.name) { Task { await model.load(c.path) } }
                            .font(.caption.weight(i == RemotePath.crumbs(model.path).count - 1 ? .semibold : .regular))
                            .foregroundStyle(i == RemotePath.crumbs(model.path).count - 1 ? p.text : p.accent)
                            .id(i)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .onChange(of: model.path) { _ in withAnimation { proxy.scrollTo(RemotePath.crumbs(model.path).count - 1, anchor: .trailing) } }
        }
        .overlay(alignment: .trailing) {
            if !model.loading {
                Text(loc("files.count", model.sorted(settings).count))
                    .font(.caption.monospacedDigit()).foregroundStyle(p.tertiaryText)
                    .padding(.leading, 8).padding(.trailing, 14)
                    .background(p.card)
            }
        }
        .background(p.card)
        .overlay(Divider(), alignment: .bottom)
    }

    /// 全部传输；有进行中的（传输中、已暂停）时带个数角标
    private var transfersButton: some View {
        let n: Int = transfers.activeCount
        let value: String = n > 0 ? loc("transfers.active", n) : ""
        return Button { showTransfers = true } label: { TransfersIcon(count: n) }
            .accessibilityLabel(loc("files.transfers"))
            .accessibilityValue(value)
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button { prompt = NamePrompt(title: loc("files.newFolder"), initial: "", entry: nil) } label: { Label(loc("files.newFolder"), systemImage: "folder.badge.plus") }
            }
            Section {
                Picker(loc("files.sort"), selection: $settings.fileSort) {
                    Text(loc("sort.name")).tag(FileSort.name)
                    Text(loc("sort.size")).tag(FileSort.size)
                    Text(loc("sort.modified")).tag(FileSort.modified)
                }
                Toggle(loc("sort.descending"), isOn: $settings.fileSortDescending)
                Toggle(loc("files.showHidden"), isOn: $settings.showHiddenFiles)
                Toggle(loc("files.searchContent"), isOn: $searchContent)
            }
            Section {
                Button { Task { await model.refresh() } } label: { Label(loc("common.refresh"), systemImage: "arrow.clockwise") }
                if case .device(let d) = model.target {
                    Button { app.openTerminal(.device(d)) } label: { Label(loc("action.terminal"), systemImage: "terminal") }
                } else {
                    Button { app.openTerminal(model.target) } label: { Label(loc("action.terminal"), systemImage: "terminal") }
                }
            }
        } label: { Image(systemName: "ellipsis.circle") }
    }

    private func open(_ e: FileEntry) {
        if e.kind == .dir || (e.kind == .symlink && e.size == 0) {
            query = ""
            model.searchResults = nil
            Task { await model.load(e.path) }
        } else if TextFiles.looksText(e) && e.size <= 2 * 1024 * 1024 {
            editing = e
        } else {
            selected = e
        }
    }

    @ViewBuilder private func actions(_ e: FileEntry) -> some View {
        if e.kind != .dir {
            Button {
                Task {
                    guard let item = await model.download(e) else { return }
                    while item.isActive { try? await Task.sleep(nanoseconds: 200_000_000) }
                    if item.status == .done { exportURL = item.localURL }
                }
            } label: { Label(loc("files.download"), systemImage: "arrow.down.circle") }
            Button {
                Task {
                    guard let item = await model.download(e) else { return }
                    while item.isActive { try? await Task.sleep(nanoseconds: 200_000_000) }
                    if item.status == .done { shareURL = item.localURL }
                }
            } label: { Label(loc("common.share"), systemImage: "square.and.arrow.up") }
            if e.size <= 2 * 1024 * 1024 {
                Button { editing = e } label: { Label(loc("files.edit"), systemImage: "pencil.line") }
            }
        }
        Button { prompt = NamePrompt(title: loc("common.rename"), initial: e.name, entry: e) } label: { Label(loc("common.rename"), systemImage: "pencil") }
        Button { chmodTarget = e } label: { Label(loc("files.permissions"), systemImage: "lock.shield") }
        Button { UIPasteboard.general.string = e.path; app.showToast(loc("common.copied")) } label: { Label(loc("files.copyPath"), systemImage: "doc.on.doc") }
        Button(role: .destructive) { deleting = e } label: { Label(loc("common.delete"), systemImage: "trash") }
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
                Text(entry.name).foregroundStyle(entry.name.hasPrefix(".") ? p.secondaryText : p.text).lineLimit(1)
                HStack(spacing: 8) {
                    if showPath { Text(RemotePath.parent(entry.path)) } else {
                        if entry.kind != .dir { Text(Fmt.bytes(entry.size)) }
                        Text(Fmt.fileDate(entry.modifiedAt))
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(p.tertiaryText)
                .lineLimit(1)
            }
            Spacer()
            Text(Fmt.mode(entry.mode, kind: entry.kind)).font(.caption2.monospaced()).foregroundStyle(p.tertiaryText)
        }
        .padding(.vertical, 2)
    }
}

/// 改权限：九个开关 + 八进制
struct ChmodSheet: View {
    let entry: FileEntry
    let apply: (UInt32) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.loc) private var loc
    @State private var mode: UInt32 = 0
    @State private var octal = ""

    var body: some View {
        NavigationStack {
            Form {
                ForEach([("chmod.owner", 6), ("chmod.group", 3), ("chmod.others", 0)], id: \.1) { title, shift in
                    Section(loc(title)) {
                        bit(loc("chmod.read"), UInt32(4 << shift))
                        bit(loc("chmod.write"), UInt32(2 << shift))
                        bit(loc("chmod.exec"), UInt32(1 << shift))
                    }
                }
                Section(loc("chmod.octal")) {
                    TextField("755", text: $octal)
                        .keyboardType(.numberPad)
                        .font(.body.monospaced())
                        .onChange(of: octal) { v in if let m = Fmt.parseOctal(v) { mode = (mode & ~0o777) | (m & 0o777) } }
                    Text(Fmt.mode(mode, kind: entry.kind)).font(.body.monospaced())
                }
            }
            .navigationTitle(loc("files.permissions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(loc("common.save")) { apply(mode & 0o7777); dismiss() }.fontWeight(.semibold) }
            }
            .onAppear {
                mode = entry.mode & 0o7777
                octal = Fmt.octal(mode)
            }
        }
        .presentationDetents([.large])
    }

    private func bit(_ title: String, _ b: UInt32) -> some View {
        Toggle(title, isOn: Binding(get: { mode & b != 0 }, set: { on in
            mode = on ? mode | b : mode & ~b
            octal = Fmt.octal(mode & 0o777)
        }))
    }
}

/// 在线编辑文本文件（2 MB 以内）
struct TextFileEditor: View {
    @ObservedObject var model: FileBrowserModel
    let entry: FileEntry
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.loc) private var loc
    @State private var text = ""
    @State private var original = ""
    @State private var loading = true
    @State private var saving = false
    @State private var confirmDiscard = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                } else if let error {
                    EmptyState(icon: "exclamationmark.triangle", title: error)
                } else {
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(entry.name).font(.headline).lineLimit(1)
                        Text(entry.path).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(loc("common.close")) { if text != original { confirmDiscard = true } else { dismiss() } }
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
                        .disabled(text == original || loading)
                        .fontWeight(.semibold)
                    }
                }
            }
            .confirmationDialog(loc("editor.discardTitle"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(loc("editor.discard"), role: .destructive) { dismiss() }
            }
            .task {
                do {
                    text = try await model.readText(entry)
                    original = text
                } catch { self.error = describeError(error) }
                loading = false
            }
        }
        .interactiveDismissDisabled(text != original)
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
