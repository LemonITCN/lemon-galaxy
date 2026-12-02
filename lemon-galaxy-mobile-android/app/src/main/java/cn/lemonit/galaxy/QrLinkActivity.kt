package cn.lemonit.galaxy

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * lemongalaxy://login?... 链接的中转页（系统相机、浏览器扫到登录二维码时打开）。
 * 把链接交给 AppContainer.qr，再把应用自己任务里的主界面带到前台（已在运行时走 onNewIntent，不新开一份），随即关闭。
 * 主界面拿到链接后：已登录进确认页，未登录提示先登录（见 GalaxyApp）。
 */
class QrLinkActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent?.dataString?.let { (application as GalaxyApplication).container.qr.offerLink(it) }
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        finish()
    }
}
