package cn.lemonit.galaxy.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.core.bridge.DeviceInfo
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

@Composable
fun StatusDot(color: Color, modifier: Modifier = Modifier, size: Dp = 8.dp) {
    Box(modifier.size(size).clip(CircleShape).background(color))
}

@Composable
fun deviceStatusColor(d: DeviceInfo): Color = when {
    d.online -> Galaxy.colors.online
    d.lanSeen -> Galaxy.colors.lan
    else -> Galaxy.colors.offline
}

/** 平台图标（与 iOS 端的 SF Symbols 同一套含义：Mac 笔记本、Windows 显示器、Linux 服务器、手机）。 */
fun platformIcon(platform: Platform): ImageVector = when (platform) {
    Platform.MACOS -> Lucide.Laptop
    Platform.WINDOWS -> Lucide.Monitor
    Platform.LINUX -> Lucide.Server
    Platform.IOS, Platform.ANDROID, Platform.HARMONYOS -> Lucide.Smartphone
}

/** 平台图标的底色（iOS 客户端同样做法：浅色块 + 同色图标）。 */
@Composable
fun platformTint(platform: Platform): Color = when (platform) {
    Platform.MACOS, Platform.IOS -> Galaxy.colors.gray
    Platform.WINDOWS -> Galaxy.colors.blue
    Platform.LINUX -> Galaxy.colors.orange
    Platform.ANDROID -> Galaxy.colors.green
    Platform.HARMONYOS -> Galaxy.colors.red
}

/** 列表左侧的图标块：圆角方块浅色底 + 同色图标 + 右下角状态点。 */
@Composable
fun EntryAvatar(
    icon: ImageVector,
    tint: Color = Galaxy.colors.accent,
    container: Color = tint.copy(alpha = if (Galaxy.colors.isDark) 0.22f else 0.13f),
    status: Color? = null,
    size: Dp = 40.dp,
) {
    Box(Modifier.size(size)) {
        Box(
            Modifier.fillMaxSize().clip(RoundedCornerShape(size * 0.27f)).background(container),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = tint, modifier = Modifier.size(size * 0.52f))
        }
        if (status != null) {
            Box(
                Modifier
                    .align(Alignment.BottomEnd)
                    .padding(0.dp)
                    .size(13.dp)
                    .clip(CircleShape)
                    .background(Galaxy.colors.cell)
                    .padding(2.dp)
                    .clip(CircleShape)
                    .background(status),
            )
        }
    }
}

fun deviceKindIcon(kind: DeviceKind, platform: Platform): ImageVector = when (kind) {
    DeviceKind.MOBILE -> Lucide.Smartphone
    else -> platformIcon(platform)
}

val SshIcon: ImageVector get() = Lucide.SquareTerminal
val RdpIcon: ImageVector get() = Lucide.Monitor
val ComputerIcon: ImageVector get() = Lucide.Monitor

/** 分组标题（列表里单独用的那种）。 */
@Composable
fun SectionHeader(text: String, modifier: Modifier = Modifier, trailing: @Composable RowScope.() -> Unit = {}) {
    SectionHeaderText(text, modifier.padding(top = 4.dp), trailing = trailing)
}

/** 灰色小标签（主机的标签等）。 */
@Composable
fun Tag(text: String, modifier: Modifier = Modifier, color: Color = Galaxy.colors.secondaryLabel) {
    Text(
        text,
        style = Galaxy.type.caption1Emphasized,
        color = color,
        maxLines = 1,
        modifier = modifier
            .clip(CircleShape)
            .background(Galaxy.colors.tertiaryFill)
            .padding(horizontal = 7.dp, vertical = 2.dp),
    )
}

/** 风险级别、状态等彩色小标签。 */
@Composable
fun Pill(text: String, color: Color, modifier: Modifier = Modifier, filled: Boolean = false) {
    Text(
        text,
        style = Galaxy.type.caption1Emphasized,
        color = if (filled) Color.White else color,
        maxLines = 1,
        modifier = modifier
            .clip(CircleShape)
            .background(if (filled) color else color.copy(alpha = if (Galaxy.colors.isDark) 0.22f else 0.13f))
            .padding(horizontal = 8.dp, vertical = 2.dp),
    )
}

/** 旧页面的顶栏：不浮动、实底的 [NavBar]。 */
@Composable
fun GalaxyTopBar(
    title: String,
    onBack: (() -> Unit)? = null,
    subtitle: (@Composable () -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    @Suppress("UNUSED_PARAMETER") centered: Boolean = false,
) {
    NavBar(
        title = title,
        onBack = onBack,
        titleContent = {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(title, style = Galaxy.type.headline, color = Galaxy.colors.label, maxLines = 1)
                subtitle?.invoke()
            }
        },
        actions = actions,
        edge = false,
    )
}

/** 空状态：大号细线图标 + 一句话，可带一个按钮。 */
@Composable
fun EmptyState(icon: ImageVector, text: String, modifier: Modifier = Modifier, detail: String? = null, action: (@Composable () -> Unit)? = null) {
    val c = Galaxy.colors
    Column(
        modifier.fillMaxWidth().padding(vertical = 56.dp, horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(icon, null, tint = c.tertiaryLabel, modifier = Modifier.size(46.dp))
        Spacer(Modifier.height(14.dp))
        Text(text, style = Galaxy.type.headline, color = c.secondaryLabel, textAlign = TextAlign.Center)
        if (detail != null) {
            Spacer(Modifier.height(4.dp))
            Text(detail, style = Galaxy.type.subheadline, color = c.tertiaryLabel, textAlign = TextAlign.Center)
        }
        if (action != null) {
            Spacer(Modifier.height(16.dp))
            action()
        }
    }
}

/** 相对时间（刚刚 / N 分钟前 / N 小时前 / N 天前）。 */
@Composable
fun relativeTime(at: Long, now: Long = Clock.now()): String {
    val d = (now - at).coerceAtLeast(0) / 60_000
    return when {
        d < 1 -> stringResource(R.string.time_just_now)
        d < 60 -> stringResource(R.string.time_minutes_ago, d.toInt())
        d < 24 * 60 -> stringResource(R.string.time_hours_ago, (d / 60).toInt())
        else -> stringResource(R.string.time_days_ago, (d / 60 / 24).toInt())
    }
}

fun formatBytes(n: Long): String {
    if (n < 1024) return "$n B"
    val units = listOf("KB", "MB", "GB", "TB")
    var v = n.toDouble() / 1024
    var i = 0
    while (v >= 1024 && i < units.lastIndex) {
        v /= 1024
        i++
    }
    return if (v >= 100) "%.0f %s".format(v, units[i]) else "%.1f %s".format(v, units[i])
}

fun formatCount(n: Long): String = when {
    n >= 1_000_000 -> "%.1fM".format(n / 1_000_000.0)
    n >= 1_000 -> "%.1fK".format(n / 1_000.0)
    else -> n.toString()
}

/** 当前时间来源（截图测试里固定为 MockData.NOW）。 */
object Clock {
    @Volatile var fixedNow: Long? = null
    fun now(): Long = fixedNow ?: System.currentTimeMillis()
}
