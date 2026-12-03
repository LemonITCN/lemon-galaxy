import Foundation

/// 本机升级进度报给内核（docs/ffi.md 5.0 `reportUpdateProgress`）：本机被控服务据此经信令报给服务器，
/// 各端的设备列表与详情里显示这台 Mac 的升级状态（谁发起的都一样：远程升级、本机「立即更新」）。
/// 只报真要装的那一轮；后台预先下载新版本不算升级，不报。主控端兼本机被控、被控端菜单栏应用与 root 后台服务共用。
enum UpdateProgressReport {
    private static let lock = NSLock()
    private static var last: String?

    /// `stage` 为空表示没有进行中的升级
    static func report(_ stage: DeviceUpdateStage?, version: String = "", done: UInt64 = 0, total: UInt64 = 0, error: String = "") {
        let key = stage.map { "\($0)|\(version)|\(done)|\(total)|\(error)" } ?? "none"
        let changed: Bool = lock.locked {
            guard key != last else { return false }
            last = key
            return true
        }
        guard changed else { return }
        reportUpdateProgress(progress: stage.map { AppUpdateProgress(stage: $0, version: version, done: done, total: total, error: error) })
    }

    /// 本机两份升级模型（主控端 UpdateModel、被控端 WorkerUpdater）的状态都长这样：按「是不是要装」换成要报的阶段
    static func report(downloading info: UpdateInfo?, done: UInt64, total: UInt64, installing: Bool, restarting: Bool, failed: String?, intent: Bool) {
        guard intent, let info else {
            report(nil)
            return
        }
        if let failed {
            report(.failed, version: info.version, error: failed)
        } else if restarting {
            report(.restarting, version: info.version)
        } else if installing {
            report(.installing, version: info.version)
        } else {
            report(.downloading, version: info.version, done: done, total: total == 0 ? info.size : total)
        }
    }
}
