import SwiftUI
import GalaxyKit

// 凭据、片段、已知主机：主机页「更多」里进入的三个独立页面（压进主机页的导航栈）。
// 列表、搜索、编辑、删除与原来主机页的分段子页面一样；添加凭据 / 片段在各自页面的右上角。

struct CredentialsPage: View {
    @Environment(\.loc) private var loc
    @State private var query = ""
    @EnvironmentObject var app: AppModel
    @State private var confirm: HostsView.ConfirmAction?

    var body: some View {
        List { CredentialsSection(query: query, confirm: $confirm) }
            .modifier(VaultPage(title: loc("hosts.page.credentials"), prompt: loc("credentials.search"), query: $query, confirm: $confirm))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { app.openEditor(.credential(nil)) } label: { Image(systemName: "plus") }
                        .accessibilityLabel(loc("add.credential"))
                }
            }
    }
}

struct SnippetsPage: View {
    @Environment(\.loc) private var loc
    @State private var query = ""
    @EnvironmentObject var app: AppModel
    @State private var confirm: HostsView.ConfirmAction?

    var body: some View {
        List { SnippetsSection(query: query, confirm: $confirm) }
            .modifier(VaultPage(title: loc("hosts.page.snippets"), prompt: loc("snippets.search"), query: $query, confirm: $confirm))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { app.openEditor(.snippet(nil)) } label: { Image(systemName: "plus") }
                        .accessibilityLabel(loc("add.snippet"))
                }
            }
    }
}

struct KnownHostsPage: View {
    @Environment(\.loc) private var loc
    @State private var query = ""
    @State private var confirm: HostsView.ConfirmAction?

    var body: some View {
        List { KnownHostsSection(query: query, confirm: $confirm) }
            .modifier(VaultPage(title: loc("hosts.page.knownHosts"), prompt: loc("knownHosts.search"), query: $query, confirm: $confirm))
    }
}

/// 三个页面共用：分组列表、行内标题、搜索、下拉刷新、编辑面板与删除确认（与主机页同一套）
private struct VaultPage: ViewModifier {
    let title: String
    let prompt: String
    @Binding var query: String
    @Binding var confirm: HostsView.ConfirmAction?
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.loc) private var loc

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .galaxyList()
            .searchable(text: $query, prompt: prompt)
            .refreshable { do { try await account.refreshDevices() } catch { app.showError(error) } }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .alert(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { c in
                Button(c.button, role: .destructive) { c.action() }
                Button(loc("common.cancel"), role: .cancel) {}
            } message: { c in Text(c.message) }
    }
}

struct CredentialsSection: View {
    let query: String
    @Binding var confirm: HostsView.ConfirmAction?
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let list = account.hosts.credentials.filter { e in
            guard case .credential(let label, let user, _, _, _) = e.data else { return true }
            return VaultSearch.matches(label + " " + user, query)
        }
        if list.isEmpty {
            VaultSearch.empty(query, icon: "key", title: loc("credentials.empty"), loc: loc).listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(list, id: \.id) { e in
                    if case .credential(let label, let user, let pw, let key, _) = e.data {
                        HStack(spacing: 12) {
                            PlatformBadge(symbol: key != nil ? "key.horizontal" : "lock", tint: p.warning)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(label).font(.body.weight(.medium)).foregroundStyle(p.text)
                                Text([user.isEmpty ? nil : user, key != nil ? loc("credential.hasKey") : nil, pw != nil ? loc("credential.hasPassword") : nil]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(p.secondaryText)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { app.openEditor(.credential(e)) }
                        .swipeActions {
                            Button(role: .destructive) {
                                confirm = .init(title: loc("common.delete"), message: loc("vault.deleteMessage", label), button: loc("common.delete")) {
                                    Task { do { try await account.delete(e.id) } catch { app.showError(error) } }
                                }
                            } label: { Label(loc("common.delete"), systemImage: "trash") }
                        }
                        .galaxyRow()
                    }
                }
            } footer: {
                HStack { Spacer(); InfoButton(text: loc("credentials.info"), size: 13) }
            }
        }
    }
}

struct SnippetsSection: View {
    let query: String
    @Binding var confirm: HostsView.ConfirmAction?
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let list = account.hosts.snippets.filter { e in
            guard case .snippet(let label, let cmd, let tags) = e.data else { return true }
            return VaultSearch.matches(([label, cmd] + tags).joined(separator: " "), query)
        }
        if list.isEmpty {
            VaultSearch.empty(query, icon: "chevron.left.forwardslash.chevron.right", title: loc("snippets.empty"), loc: loc).listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(list, id: \.id) { e in
                    if case .snippet(let label, let cmd, let tags) = e.data {
                        HStack(alignment: .top, spacing: 12) {
                            PlatformBadge(symbol: "chevron.left.forwardslash.chevron.right", tint: p.info)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(label).font(.body.weight(.medium)).foregroundStyle(p.text)
                                    Spacer()
                                    if !tags.isEmpty { Text(tags.joined(separator: " · ")).font(.caption2).foregroundStyle(p.tertiaryText) }
                                }
                                Text(cmd).font(.caption.monospaced()).foregroundStyle(p.secondaryText).lineLimit(3)
                            }
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                        .onTapGesture { app.openEditor(.snippet(e)) }
                        .contextMenu {
                            Button { UIPasteboard.general.string = cmd; app.showToast(loc("common.copied")) } label: { Label(loc("common.copy"), systemImage: "doc.on.doc") }
                            Button { app.openEditor(.snippet(e)) } label: { Label(loc("common.edit"), systemImage: "pencil") }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                confirm = .init(title: loc("common.delete"), message: loc("vault.deleteMessage", label), button: loc("common.delete")) {
                                    Task { do { try await account.delete(e.id) } catch { app.showError(error) } }
                                }
                            } label: { Label(loc("common.delete"), systemImage: "trash") }
                        }
                        .galaxyRow()
                    }
                }
            } footer: {
                HStack { Spacer(); InfoButton(text: loc("snippets.info"), size: 13) }
            }
        }
    }
}

struct KnownHostsSection: View {
    let query: String
    @Binding var confirm: HostsView.ConfirmAction?
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let list = account.hosts.knownHosts.filter { e in
            guard case .knownHost(let h, _, _, let fp) = e.data else { return true }
            return VaultSearch.matches(h + " " + fp, query)
        }
        if list.isEmpty {
            VaultSearch.empty(query, icon: "checkmark.shield", title: loc("knownHosts.empty"), loc: loc).listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(list, id: \.id) { e in
                    if case .knownHost(let h, let port, let type, let fp) = e.data {
                        HStack(alignment: .top, spacing: 12) {
                            PlatformBadge(symbol: "checkmark.shield", tint: p.success)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(port == 22 ? h : "\(h):\(port)").font(.body.weight(.medium)).foregroundStyle(p.text)
                                Text(type).font(.caption).foregroundStyle(p.secondaryText)
                                Text(fp).font(.caption2.monospaced()).foregroundStyle(p.tertiaryText).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions {
                            Button(role: .destructive) {
                                confirm = .init(title: loc("knownHosts.forget"), message: loc("knownHosts.forgetMessage", h), button: loc("knownHosts.forget")) {
                                    Task { do { try await account.delete(e.id) } catch { app.showError(error) } }
                                }
                            } label: { Label(loc("knownHosts.forget"), systemImage: "trash") }
                        }
                        .galaxyRow()
                    }
                }
            } footer: {
                HStack { Spacer(); InfoButton(text: loc("knownHosts.info"), size: 13) }
            }
        }
    }
}

/// 保管库页的搜索（与安卓一致）：按空格分词，每个词都要出现；有搜索词却没结果时显示「没有匹配的结果」
enum VaultSearch {
    static func matches(_ text: String, _ query: String) -> Bool {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return true }
        let t = text.lowercased()
        return words.allSatisfy { t.contains($0) }
    }

    static func empty(_ query: String, icon: String, title: String, loc: Strings) -> some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        return EmptyState(icon: searching ? "magnifyingglass" : icon, title: searching ? loc("search.empty") : title)
    }
}
