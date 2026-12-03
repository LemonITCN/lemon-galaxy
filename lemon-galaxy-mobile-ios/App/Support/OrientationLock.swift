import UIKit

/// 远程桌面菜单里的「横屏 / 竖屏」：在 iPhone 上锁定界面方向（锁定后在两个横向或两个竖向之间仍跟随重力），离开远程画面时解除。
/// iPhone 进入远程画面时默认横屏（与安卓一致，桌面画面利用率高）。iPad 不提供（分屏、台前调度下请求方向不一定生效），跟随设备方向。
@MainActor
enum OrientationLock {
    private static var locked: UIInterfaceOrientationMask?

    static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    /// AppDelegate 回答系统「支持哪些方向」
    static var mask: UIInterfaceOrientationMask { locked ?? defaultMask }

    static var supported: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// 当前是竖屏就转到横屏，反之亦然
    static func toggle(portraitNow: Bool) {
        apply(portraitNow ? .landscape : .portrait)
    }

    /// 进入远程画面：iPhone 默认锁横屏（已经锁过方向的保持不变）
    static func enterRemote() {
        guard supported, locked == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        apply(.landscape)
    }

    /// 解除锁定（离开远程画面）。只放开限制时界面会停在横屏，直到用户再转一下手机；
    /// 这里按手机实际朝向转回去（竖着拿就立刻回竖屏），与安卓恢复跟随传感器一致
    static func release() {
        guard locked != nil else { return }
        let o = UIDevice.current.orientation
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        apply(nil, settle: o.isLandscape ? .landscape : .portrait)
    }

    private static func apply(_ m: UIInterfaceOrientationMask?, settle: UIInterfaceOrientationMask? = nil) {
        locked = m
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for w in scene.windows {
                // 全屏层（fullScreenCover）是弹出的控制器：整条弹出链都要刷新
                var vc = w.rootViewController
                while let c = vc {
                    c.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = c.presentedViewController
                }
            }
            if let target = m ?? settle { scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in } }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
