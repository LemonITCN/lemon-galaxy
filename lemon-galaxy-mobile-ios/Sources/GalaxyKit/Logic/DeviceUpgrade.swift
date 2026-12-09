import Foundation

/// 主控端远程升级一台被控端的进度（设备详情里的「升级被控端」，不用先开远程桌面；docs/ffi.md 5.0）。
/// 点了直接开始，不再弹确认；对方自己走完整个升级（下载、核对、替换、以新版本重新启动），全程不用人操作。
/// 进度存在 GalaxyAccount.upgrades 里，离开详情再回来还能看到。
public enum DeviceUpgrade: Equatable {
    /// 已发出请求，等对方开始（参数是服务器报的新版本）
    case requesting(String)
    /// 对方开始升级到这个版本
    case installing(String)
    /// 对方已断开，正在替换、重启
    case restarting(String)
    /// 已以新版本重新上线
    case done(String)
    /// 对方本来就是最新（列表里的「可升级」已过时）；参数是对方现在的版本，可能为空
    case upToDate(String)
    /// 失败原因（对方版本太旧不支持远程升级、没有控制权限、超时没以新版本上线等）
    case failed(String)

    public var inProgress: Bool {
        switch self {
        case .requesting, .installing, .restarting: return true
        default: return false
        }
    }

    /// 对方已经开始升级（之后的「结束」才算升级成功，否则是本来就最新）
    public var started: Bool {
        switch self {
        case .installing, .restarting: return true
        default: return false
        }
    }

    public var targetVersion: String? {
        switch self {
        case .requesting(let v), .installing(let v), .restarting(let v): return v.isEmpty ? nil : v
        default: return nil
        }
    }

    /// 能远程升级的设备：被控端，或带「本机被控」的 Mac 客户端；不含本机自己与手机
    public static func supported(_ d: DeviceInfo) -> Bool {
        guard !d.isSelf else { return false }
        return d.kind == .worker || (d.kind == .control && d.platform == .macos)
    }
}

// MARK: - 界面上显示的升级状态（与安卓 RemoteUpgrade、Mac shownUpgrade 同一套规则）

/// 设备列表里标题旁的小标记（DeviceUpgrade.badge）
public enum UpgradeBadgeKind: Equatable {
    /// 升级中；下载中且知道总大小时带百分比（「升级中 40%」）
    case busy(percent: Int?)
    case restarting
    case done
    case failed
    /// 有新版本（「可升级」）
    case available
}

/// 升级进度那一行的补充文字（DeviceUpgrade.detail）：etaSecs 不为 0 时界面再接「约剩 x」
public struct UpgradeDetail: Equatable {
    public let text: String
    public let etaSecs: UInt32
    public init(text: String, etaSecs: UInt32 = 0) {
        self.text = text
        self.etaSecs = etaSecs
    }
}

extension DeviceUpdateInfo {
    /// 还在检查、下载、安装（不含重启：那时只显示「正在重启」）
    var downloadingOrInstalling: Bool { stage == .checking || stage == .downloading || stage == .installing }
}

extension DeviceUpgrade {
    /// 升级的几步：下载 → 安装 → 重启 → 以新版本上线（step 为 4 时全部做完）
    public static let steps = 4

    /// 「已升级」只显示这么久（秒）：内核对服务器报的已完成状态只给界面 60 秒（之后 updateState 为空），
    /// 本机自己跟踪的完成也一样（GalaxyAccount 到时清掉），不然服务器状态为空时会一直退回显示本机的完成。失败不限时
    public static let doneShownSecs: TimeInterval = 60

    /// 给界面看的升级状态：被控端经服务器报的 updateState（谁发起的都有，关掉页面、重开程序都还在）优先，
    /// 没有时用本机发起后自己跟踪的 local（老服务器 / 老被控端没有服务器状态时就靠它）。
    /// 服务器报的是已完成 / 失败、本机这一轮还在进行中时照本机的（服务器那条是上一轮的结果）；
    /// 升级完成后服务器又报了更新的版本时按「有新版本」显示（返回空）。
    public static func shown(_ d: DeviceInfo, local: DeviceUpgrade?) -> DeviceUpgrade? {
        let merged: DeviceUpgrade?
        if let s = d.updateState {
            switch s.stage {
            case .checking, .downloading, .installing: merged = .installing(s.version)
            case .restarting: merged = .restarting(s.version)
            case .done, .failed:
                if local?.inProgress == true {
                    merged = local
                } else {
                    merged = s.stage == .done ? .done(s.version) : .failed(s.error.isEmpty ? s.text : s.error)
                }
            }
        } else {
            merged = local
        }
        if case .done(let v)? = merged, !d.updateVersion.isEmpty, d.updateVersion != v { return nil }
        return merged
    }

    /// 列表上的小标记：下载中且知道总大小「升级中 40%」，其他进行中「升级中」，重启中「正在重启」，
    /// 完成「已升级」，失败「升级失败」，否则有新版本「可升级」；都不是时为空。shown 是 shown(_:local:) 的结果
    public static func badge(_ d: DeviceInfo, shown: DeviceUpgrade?) -> UpgradeBadgeKind? {
        switch shown {
        case .requesting?, .installing?: return .busy(percent: percent(d))
        case .restarting?: return .restarting
        case .done?: return .done
        case .failed?: return .failed
        case .upToDate?, nil: return supported(d) && !d.updateVersion.isEmpty ? .available : nil
        }
    }

    /// 下载进度 0~1（服务器报的下载中且知道总大小时，详情里画进度条），否则为空
    public static func progress(_ d: DeviceInfo) -> Double? {
        guard let s = d.updateState, s.stage == .downloading, s.total > 0 else { return nil }
        return Double(min(s.done, s.total)) / Double(s.total)
    }

    /// 下载进度百分比（同 progress），否则为空
    public static func percent(_ d: DeviceInfo) -> Int? {
        progress(d).map { max(0, min(100, Int($0 * 100))) }
    }

    /// 四步里当前到第几步（0 起：0 下载、1 安装、2 重启、3 以新版本上线；4 全部做完）。
    /// 服务器状态在进行中时按它（检查、下载 = 第 1 步，安装 = 第 2 步，重启 = 第 3 步），否则按 shown
    public static func step(_ d: DeviceInfo, shown: DeviceUpgrade?) -> Int {
        if let s = d.updateState, s.downloadingOrInstalling || s.stage == .restarting {
            switch s.stage {
            case .installing: return 1
            case .restarting: return 2
            default: return 0
            }
        }
        switch shown {
        case .restarting?: return 2
        case .done?: return steps
        default: return 0
        }
    }

    /// 进度那一行的补充（下载多少、速度、剩余时间）：服务器状态在下载、安装时用它给的一行文字与剩余秒数，
    /// 否则在进行中时用本机跟踪时对方报的 local（GalaxyAccount.upgradeDetail）
    public static func detail(_ d: DeviceInfo, shown: DeviceUpgrade?, local: String?) -> UpgradeDetail? {
        if let s = d.updateState, s.downloadingOrInstalling {
            return s.text.isEmpty ? nil : UpgradeDetail(text: s.text, etaSecs: s.etaSecs)
        }
        switch shown {
        case .requesting?, .installing?:
            guard let local, !local.isEmpty else { return nil }
            return UpgradeDetail(text: local)
        default: return nil
        }
    }

    /// 剩余时间按分钟还是秒显示：不到一分钟按秒，否则按分钟向上取整
    public static func eta(_ secs: UInt32) -> (value: UInt32, minutes: Bool) {
        secs < 60 ? (secs, false) : ((secs + 59) / 60, true)
    }
}

/// 远程升级进度回调 → 闭包（内核线程，由使用者切主线程）
public final class UpgradeListenerAdapter: UpgradeListener, @unchecked Sendable {
    public var started: ((String) -> Void)?
    public var progress: ((String) -> Void)?
    public var offline: (() -> Void)?
    public var finished: ((String?, String?) -> Void)?
    public init() {}
    public func onStarted(version: String) { started?(version) }
    public func onProgress(text: String) { progress?(text) }
    public func onOffline() { offline?() }
    public func onFinished(version: String?, error: String?) { finished?(version, error) }
}
