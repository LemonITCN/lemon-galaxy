import SwiftUI
import AppKit

/// 设置 → 账号 → 两步验证：一个账号可以有多个验证器（每台手机上的验证器 App 各扫一个二维码），登录时任一个的验证码都认；
/// 丢了一台手机只删那一台。添加第二个起要带上任一个已有验证器的验证码，删除也要验证码。
struct TwoFactorSection: View {
    enum Mode: Equatable { case list, add, remove(Int64), disable }

    @EnvironmentObject var app: AppModel
    @Environment(\.palette) var p
    @Environment(\.loc) var loc
    @Binding var enabled: Bool
    @State private var mode: Mode
    @State private var items: [TotpAuthenticator]
    @State private var setup: TotpSetup?
    @State private var loadError: String?
    @State private var name = ""
    @State private var newCode = ""
    @State private var currentCode = ""
    @State private var busy = false
    @State private var error: String?
    /// 自测截图直接给出状态，不去问内核
    private let preset: Bool

    init(enabled: Binding<Bool>, mode: Mode = .list, items: [TotpAuthenticator]? = nil, setup: TotpSetup? = nil) {
        _enabled = enabled
        _mode = State(initialValue: mode)
        _items = State(initialValue: items ?? [])
        _setup = State(initialValue: setup)
        preset = items != nil
    }

    var body: some View {
        SettingsSection(title: loc("account.totp"), info: loc("account.totp.multiInfo")) {
            statusRow
            if let loadError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(p.warning)
                    Text(loadError).font(.system(size: 12.5)).foregroundStyle(p.secondaryText)
                    Spacer()
                    Button(loc("common.retry")) { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                }
            }
            if enabled, !items.isEmpty, mode != .add { list }
            switch mode {
            case .add: addPanel
            case .disable: disablePanel
            default: EmptyView()
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle.fill").font(.system(size: 12.5)).foregroundStyle(p.danger)
            }
        }
        .task { if !preset { await load() } }
    }

    // MARK: 视图

    private var statusRow: some View {
        HStack(spacing: 10) {
            Label(enabled ? (items.isEmpty ? loc("account.totp.on") : loc("account.totp.onCount", items.count)) : loc("account.totp.off"),
                  systemImage: enabled ? "checkmark.shield.fill" : "shield")
                .foregroundStyle(enabled ? p.success : p.secondaryText).font(.system(size: 13))
            Spacer()
            if mode == .list {
                if enabled {
                    Button(loc("account.totp.disable")) { go(.disable) }.buttonStyle(SecondaryButtonStyle(destructive: true))
                    Button(loc("account.totp.add")) { startAdd() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button(loc("account.totp.enable")) { startAdd() }.buttonStyle(PrimaryButtonStyle())
                }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, a in
                if i > 0 { Rectangle().fill(p.border).frame(height: 0.5) }
                row(a)
                if mode == .remove(a.id) { removePanel(a) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(p.elevated))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 0.5))
    }

    private func row(_ a: TotpAuthenticator) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "iphone")
                .font(.system(size: 14))
                .foregroundStyle(p.secondaryText)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(p.hover.opacity(2)))
            VStack(alignment: .leading, spacing: 2) {
                Text(label(a)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(meta(a)).font(.system(size: 11.5)).foregroundStyle(p.secondaryText).lineLimit(1)
            }
            Spacer()
            if mode == .list {
                IconButton(icon: "trash", help: loc("account.totp.remove")) { go(.remove(a.id)) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func removePanel(_ a: TotpAuthenticator) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(items.count <= 1 ? loc("account.totp.removeLast") : loc("account.totp.removeInfo"))
                .font(.system(size: 12)).foregroundStyle(p.secondaryText)
            HStack(spacing: 8) {
                codeField(loc("account.totp.anyCode"), text: $currentCode, width: 230)
                Button(loc("account.totp.removeConfirm")) { Task { await remove(a) } }
                    .buttonStyle(SecondaryButtonStyle(destructive: true)).disabled(currentCode.count != 6 || busy)
                Button(loc("common.cancel")) { go(.list) }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 10).padding(.leading, 38)
    }

    private var addPanel: some View {
        HStack(alignment: .top, spacing: 18) {
            Group {
                if let setup, let qr = QRCode.image(setup.otpauthUri) {
                    Image(nsImage: qr).interpolation(.none).resizable().frame(width: 132, height: 132)
                } else {
                    ProgressView().controlSize(.small).frame(width: 132, height: 132)
                }
            }
            .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(.white))
            VStack(alignment: .leading, spacing: 10) {
                Text(enabled ? loc("account.totp.scanNew") : loc("account.totp.scan")).font(.system(size: 12.5)).foregroundStyle(p.secondaryText)
                if let setup {
                    Text(grouped(setup.secret)).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                }
                FormRow(label: loc("account.totp.name"), labelWidth: 150) {
                    TextField(loc("account.totp.namePlaceholder"), text: $name).fieldStyle().frame(width: 200)
                }
                FormRow(label: loc("account.totp.newCode"), labelWidth: 150) { codeField("000000", text: $newCode, width: 110) }
                if enabled {
                    FormRow(label: loc("account.totp.currentCode"), labelWidth: 150) { codeField("000000", text: $currentCode, width: 110) }
                }
                HStack(spacing: 8) {
                    Spacer().frame(width: 156)
                    Button(enabled ? loc("account.totp.finishAdd") : loc("account.totp.confirm")) { Task { await finishAdd() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(busy || setup == nil || newCode.count != 6 || (enabled && currentCode.count != 6))
                    Button(loc("common.cancel")) { go(.list) }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private var disablePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(loc("account.totp.disableInfo")).font(.system(size: 12)).foregroundStyle(p.secondaryText)
            HStack(spacing: 8) {
                codeField(loc("account.totp.anyCode"), text: $currentCode, width: 230)
                Button(loc("account.totp.disable")) { Task { await disable() } }
                    .buttonStyle(SecondaryButtonStyle(destructive: true)).disabled(currentCode.count != 6 || busy)
                Button(loc("common.cancel")) { go(.list) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func codeField(_ placeholder: String, text: Binding<String>, width: CGFloat) -> some View {
        TextField(placeholder, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.filter(\.isNumber).prefix(6)) }))
            .fieldStyle().frame(width: width).font(.system(size: 13.5, design: .monospaced))
    }

    private func label(_ a: TotpAuthenticator) -> String { a.name.isEmpty ? loc("account.totp.unnamed") : a.name }

    private func meta(_ a: TotpAuthenticator) -> String {
        var parts: [String] = []
        if a.createdAtMs > 0 { parts.append(loc("account.totp.added", Fmt.date(a.createdAtMs, zh: loc.isChinese))) }
        parts.append(a.lastUsedAtMs > 0 ? loc("account.totp.lastUsed", Fmt.relative(a.lastUsedAtMs, now: Clock.nowMs, loc: loc)) : loc("account.totp.neverUsed"))
        return parts.joined(separator: " · ")
    }

    /// 密钥每 4 位一组显示（复制时空格不影响验证器识别）
    private func grouped(_ s: String) -> String {
        stride(from: 0, to: s.count, by: 4).map { i in
            let a = s.index(s.startIndex, offsetBy: i)
            return String(s[a..<s.index(a, offsetBy: min(4, s.count - i))])
        }.joined(separator: " ")
    }

    // MARK: 动作

    private func go(_ m: Mode) {
        mode = m
        error = nil
        currentCode = ""
        newCode = ""
    }

    private func load() async {
        do {
            let list = try await app.client.totpList()
            items = list
            enabled = !list.isEmpty
            loadError = nil
        } catch {
            loadError = AppModel.describe(error)
        }
    }

    private func startAdd() {
        go(.add)
        name = ""
        setup = nil
        Task {
            do { setup = try await app.client.totpSetup() } catch { self.error = AppModel.describe(error) }
        }
    }

    private func finishAdd() async {
        busy = true
        defer { busy = false }
        do {
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
            try await app.client.totpAdd(code: newCode, name: n.isEmpty ? nil : n, currentCode: enabled ? currentCode : nil)
            enabled = true
            setup = nil
            go(.list)
            app.showToast(loc("account.totp.addedToast"))
            await load()
        } catch {
            if case .Auth(let code, _)? = error as? GalaxyError, code == "totp_current_invalid" { currentCode = "" } else { newCode = "" }
            self.error = AppModel.describe(error)
        }
    }

    private func remove(_ a: TotpAuthenticator) async {
        busy = true
        defer { busy = false }
        do {
            try await app.client.totpRemove(id: a.id, code: currentCode)
            go(.list)
            app.showToast(loc("account.totp.removedToast"))
            await load()
        } catch {
            currentCode = ""
            self.error = AppModel.describe(error)
        }
    }

    private func disable() async {
        busy = true
        defer { busy = false }
        do {
            try await app.client.totpDisable(code: currentCode)
            enabled = false
            items = []
            go(.list)
        } catch {
            currentCode = ""
            self.error = AppModel.describe(error)
        }
    }
}
