package cn.lemonit.galaxy.ui.remote

import android.content.res.Configuration
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.core.bridge.DisplayInfo
import cn.lemonit.galaxy.core.bridge.InputEvent
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.PointerButton
import cn.lemonit.galaxy.core.bridge.RecordingInfo
import cn.lemonit.galaxy.data.VideoQuality
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.Clock
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.isPrimaryPressed
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.isTertiaryPressed
import androidx.compose.ui.platform.LocalHapticFeedback
import cn.lemonit.galaxy.ui.components.formatBytes
import kotlinx.coroutines.delay
import kotlin.math.abs
import kotlin.math.roundToInt

interface RemoteActions {
    fun onInput(events: List<InputEvent>)
    fun onDisplay(id: UInt)
    fun onQuality(q: VideoQuality)
    fun onMouseMode(on: Boolean)

    /** 悬浮鼠标按键显示 / 隐藏（调用方记住选择）。 */
    fun onMouseKeys(on: Boolean) = Unit

    /** 拖把手挪了悬浮鼠标按键的位置（比例），调用方记住。 */
    fun onMouseKeysMoved(x: Float, y: Float) = Unit

    /** 悬浮话筒显示 / 隐藏（调用方记住选择）。 */
    fun onVoicePad(on: Boolean) = Unit

    /** 拖把手挪了悬浮话筒的位置（比例），调用方记住。 */
    fun onVoicePadMoved(x: Float, y: Float) = Unit

    /** 按住话筒时申请过麦克风权限（设置里的系统权限页据此判断要不要去系统设置开）。 */
    fun onMicAsked() = Unit
    fun onClipboardSend()
    fun onClipboardGet()
    fun onDisconnect()

    /** 失败界面的「重试」（出过画面的重新开始自动重连）。 */
    fun onRetry() = Unit

    /** 隐私屏开关（对端能力里有 "privacy" 时才显示）。 */
    fun onPrivacy(on: Boolean) = Unit

    /** 声音开关（对端能力里有 "audio" 时才显示）。 */
    fun onSound(on: Boolean) = Unit

    /** 录像按钮：没在录就开始，在录就停止。 */
    fun onRecord() = Unit

    /** 打开这台设备的文件管理（会离开远程画面，返回时重新打开）。 */
    fun onFiles() = Unit

    /** 横竖屏切换。 */
    fun onRotate() = Unit

    /** 在被控端加一块虚拟屏（会话的虚拟屏上限大于 0 时才有入口），加好后直接切过去。 */
    fun onAddVirtualDisplay(width: Int, height: Int, refresh: Int) = Unit

    /** 删掉自己加的虚拟屏。 */
    fun onRemoveVirtualDisplay(id: UInt) = Unit

    /** 收起画面回到主界面（手机上；会话在后台照常运行，由外壳接管）。 */
    fun onMinimize() = Unit

    /** 显示一条提示（如长按路径标记的路径说明）。 */
    fun onToast(text: String) = Unit
}

private fun click(button: PointerButton, x: Int, y: Int) = listOf(
    InputEvent.MouseMove(x, y),
    InputEvent.MouseButton(button, true, x, y),
    InputEvent.MouseButton(button, false, x, y),
)

/** 屏幕上方的短暂提示。 */
private data class Notice(val title: String, val subtitle: String? = null)

/**
 * 远程桌面：画面（硬件解码 SurfaceView，测试时为占位图）+ 手势 + 右侧贴边菜单。
 * [video] 由调用方提供，传入的 Modifier 已带好位置与尺寸（始终按被控屏幕比例，放大后可以超出屏幕）。
 * 光标位置由本机记（[RemoteViewState.pointer]，手指一动立即更新）。鼠标模式且被控端支持 "client_cursor" 时，
 * 被控端画面里不画光标，指针在这里本地画（跟手）：被控端还报光标形状（"cursor_shape"）时画远端的形状，否则画内置箭头；
 * 其余情况光标在画面里，这里不再叠加。
 */
@Composable
fun RemoteDesktopScreen(
    ui: RemoteUi,
    actions: RemoteActions,
    video: @Composable (Modifier) -> Unit,
    initialMenuOpen: Boolean = false,
    initialPanel: RemotePanel? = null,
    initialKeyboard: Boolean = false,
    /** 打开时显示器面板里已展开加虚拟屏表单（截图用） */
    initialAddDisplay: Boolean = false,
    /** 悬浮话筒的本机语音识别；null 时不显示话筒（截图、预览） */
    voice: cn.lemonit.galaxy.app.voice.VoiceInputController? = null,
    /** 截图用：话筒的确认卡片里已有这段文字 */
    initialVoiceDraft: String? = null,
    state: RemoteViewState = remember { RemoteViewState() },
) {
    val density = LocalDensity.current
    var menuOpen by remember { mutableStateOf(initialMenuOpen || initialPanel != null) }
    var panel by remember { mutableStateOf(initialPanel) }
    // 显示器面板里展开的加虚拟屏表单
    var addDisplayOpen by remember { mutableStateOf(initialAddDisplay && initialPanel == RemotePanel.DISPLAY) }
    var keyboardOpen by remember { mutableStateOf(initialKeyboard) }
    var notice by remember { mutableStateOf<Notice?>(null) }
    val currentUi by rememberUpdatedState(ui)
    val currentActions by rememberUpdatedState(actions)
    val zoomText = stringResource(R.string.rd_zoom_level)
    val displayText = stringResource(R.string.rd_display_n)
    val touchText = stringResource(R.string.rd_mode_touch)
    val mouseText = stringResource(R.string.rd_mode_mouse)
    val touchHint = stringResource(R.string.rd_mode_touch_hint)
    val mouseHint = stringResource(R.string.rd_mode_mouse_hint)
    val primaryText = stringResource(R.string.rd_primary)
    val vdAddedText = stringResource(R.string.rd_vd_added)
    val vdRemovedText = stringResource(R.string.rd_vd_removed)
    val zoomNotice by rememberUpdatedState { v: Viewport -> notice = Notice(String.format(zoomText, (v.zoom * 100).roundToInt())) }
    val haptic = LocalHapticFeedback.current
    val viewOnlyText = stringResource(R.string.rd_view_only)

    fun showDisplay(d: DisplayInfo) {
        val list = currentUi.displays
        val i = list.indexOfFirst { it.id == d.id }
        notice = Notice(
            String.format(displayText, i + 1, list.size),
            d.name + " · ${d.width}×${d.height}" + if (d.primary) " · $primaryText" else "",
        )
    }

    // 外接键盘：画面根部先看到物理键盘的按键（软键盘的按键交给输入框），按 HID 用法码直通
    val rootFocus = remember { FocusRequester() }
    val heldKeys = remember { HashSet<UInt>() }
    fun hardwareKey(e: androidx.compose.ui.input.key.KeyEvent): Boolean {
        val ne = e.nativeKeyEvent
        if (ne.deviceId == android.view.KeyCharacterMap.VIRTUAL_KEYBOARD || ne.device?.isVirtual == true) return false
        val usage = Hid.fromKeyCode(ne.keyCode) ?: return false
        val down = when (e.type) {
            KeyEventType.KeyDown -> true
            KeyEventType.KeyUp -> false
            else -> return false
        }
        // 按住不放的自动重复交给被控端自己做
        if (down && ne.repeatCount > 0) return true
        if (currentUi.status != RemoteStatus.STREAMING) return true
        val events = mutableListOf<InputEvent>()
        // 普通键：先按事件里的修饰键状态对齐，漏掉的抬起在这里补上，远端不会一直卡着 Ctrl / Shift（与 iOS 一致）
        if (!Hid.isModifier(usage)) {
            listOf(
                Triple(e.isCtrlPressed, Hid.CTRL, Hid.CTRL_R),
                Triple(e.isShiftPressed, Hid.SHIFT, Hid.SHIFT_R),
                Triple(e.isAltPressed, Hid.ALT, Hid.ALT_R),
                Triple(e.isMetaPressed, Hid.GUI, Hid.GUI_R),
            ).forEach { (on, left, right) ->
                if (!on) {
                    listOf(left, right).forEach { u -> if (heldKeys.remove(u)) events += InputEvent.Key(u, false) }
                } else if (left !in heldKeys && right !in heldKeys) {
                    heldKeys += left
                    events += InputEvent.Key(left, true)
                }
            }
        }
        if (down) heldKeys += usage else heldKeys -= usage
        events += InputEvent.Key(usage, down)
        currentActions.onInput(events)
        return true
    }
    DisposableEffect(Unit) {
        onDispose {
            if (heldKeys.isNotEmpty()) currentActions.onInput(heldKeys.map { InputEvent.Key(it, false) })
            heldKeys.clear()
        }
    }
    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .imePadding()
            .onPreviewKeyEvent(::hardwareKey)
            .focusRequester(rootFocus)
            .focusable(),
    ) {
        val cw = with(density) { maxWidth.toPx() }
        val ch = with(density) { maxHeight.toPx() }
        // 视图或被控分辨率变化：旋转保持倍数与中心，换分辨率回到适应屏幕（不在组合期订阅缩放，缩放只触发重新摆放）
        val old = Snapshot.withoutReadObservation { state.viewport }
        val synced = old.resized(cw, ch, ui.remoteW, ui.remoteH)
        if (synced != old) state.viewport = synced
        // 换屏幕（含第一次打开）：光标放到控制器给的初始位置
        if (Snapshot.withoutReadObservation { state.pointerDisplay } != ui.displayId) {
            state.pointerDisplay = ui.displayId
            state.pointerSeq = ui.cursorSeq
            state.pointer.reset(ui.cursorX, ui.cursorY)
        }
        // 被控端回报了光标（对面有人动了鼠标，或自己移动的回声）：按本机停手规则决定采不采用
        LaunchedEffect(ui.cursorSeq) {
            if (ui.cursorSeq != state.pointerSeq) {
                state.pointerSeq = ui.cursorSeq
                state.pointer.hostReport(ui.cursorX, ui.cursorY, ui.cursorVisible, Clock.now())
            }
        }

        val keys = remember { MouseKeysState() }
        val keysShown = ui.mouseMode && ui.mouseKeys && ui.status == RemoteStatus.STREAMING
        fun sendKeys(presses: List<MouseKeysLogic.Press>) {
            if (presses.isEmpty()) return
            val x = state.pointer.x
            val y = state.pointer.y
            currentActions.onInput(presses.map { InputEvent.MouseButton(it.button, it.down, x, y) })
            state.pointer.moved(x, y, Clock.now())
        }
        // 按键条收起（切到触控、关掉按键、断开）：按着的键抬起
        LaunchedEffect(keysShown) { if (!keysShown) sendKeys(keys.run { cancel() }) }
        DisposableEffect(Unit) { onDispose { sendKeys(keys.run { cancel() }) } }

        val sink = remember {
            object : RemoteGestureSink {
                var dragButtonDown = false
                fun remote(o: Offset) = state.viewport.toRemote(o.x, o.y)
                fun cursor() = state.pointer.x to state.pointer.y
                fun send(e: List<InputEvent>) {
                    // 本机先记下光标位置（不等被控端回报），再发出去
                    val now = Clock.now()
                    e.forEach { ev ->
                        when (ev) {
                            is InputEvent.MouseMove -> state.pointer.moved(ev.x, ev.y, now)
                            is InputEvent.MouseButton -> state.pointer.moved(ev.x, ev.y, now)
                            else -> Unit
                        }
                    }
                    currentActions.onInput(e)
                }

                override fun tap(at: Offset) {
                    // 鼠标按键按着或锁定时（正在拖拽），画面轻点不再单击
                    if (currentUi.mouseMode && keys.logic.busy) return
                    val (x, y) = if (currentUi.mouseMode) cursor() else remote(at)
                    send(click(PointerButton.LEFT, x, y))
                }

                override fun twoFingerTap() {
                    val (x, y) = cursor()
                    send(click(PointerButton.RIGHT, x, y))
                }

                override fun twoFingerDoubleTap(at: Offset) {
                    state.viewport = state.viewport.toggled(at.x, at.y)
                    zoomNotice(state.viewport)
                }

                override fun longPress(at: Offset) {
                    if (!currentUi.mouseMode) {
                        // 长按右键：轻震一下（与 iOS 一致）
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        val (x, y) = remote(at)
                        send(click(PointerButton.RIGHT, x, y))
                    }
                }

                override fun dragStart(at: Offset, afterLongPress: Boolean) {
                    if (currentUi.mouseMode) {
                        if (afterLongPress) {
                            val (x, y) = cursor()
                            send(listOf(InputEvent.MouseButton(PointerButton.LEFT, true, x, y)))
                            dragButtonDown = true
                        }
                    } else if (!afterLongPress) {
                        val (x, y) = remote(at)
                        send(listOf(InputEvent.MouseMove(x, y), InputEvent.MouseButton(PointerButton.LEFT, true, x, y)))
                        dragButtonDown = true
                    }
                }

                override fun dragMove(at: Offset, delta: Offset) {
                    if (currentUi.mouseMode) {
                        // 鼠标按键刚按下还没定性：先按下，拖拽从起点开始
                        sendKeys(keys.run { beforeMove() })
                        // 触控板：相对移动，带一点加速；放大后画面跟着光标走，光标始终看得见
                        val k = state.viewport.remotePerViewPx() * 1.6f
                        val (cx, cy) = cursor()
                        val nx = (cx + delta.x * k).roundToInt().coerceIn(0, (currentUi.remoteW - 1).coerceAtLeast(0))
                        val ny = (cy + delta.y * k).roundToInt().coerceIn(0, (currentUi.remoteH - 1).coerceAtLeast(0))
                        send(listOf(InputEvent.MouseMove(nx, ny)))
                        state.viewport = state.viewport.follow(nx, ny)
                    } else if (dragButtonDown) {
                        val (x, y) = remote(at)
                        send(listOf(InputEvent.MouseMove(x, y)))
                    }
                }

                override fun dragEnd() {
                    if (dragButtonDown) {
                        val (x, y) = cursor()
                        send(listOf(InputEvent.MouseButton(PointerButton.LEFT, false, x, y)))
                        dragButtonDown = false
                    }
                }

                /** 不足一个被控像素的滚动余量（放大后慢慢滑也不会丢，与 iOS 一致） */
                var scrollRestX = 0f
                var scrollRestY = 0f

                override fun scroll(dx: Float, dy: Float) {
                    // 像触控板「自然滚动」：手指上推 = 内容跟着上移。协议里 dy 为正是滚轮往上推（内容下移），
                    // 所以手指位移直接作为滚动量；按视图像素换算成被控像素
                    val k = state.viewport.remotePerViewPx()
                    scrollRestX += dx * k
                    scrollRestY += dy * k
                    val sx = scrollRestX.toInt()
                    val sy = scrollRestY.toInt()
                    if (sx == 0 && sy == 0) return
                    scrollRestX -= sx
                    scrollRestY -= sy
                    send(listOf(InputEvent.Wheel(sx, sy)))
                }

                override fun pinch(factor: Float, from: Offset, to: Offset) {
                    state.viewport = state.viewport.pinched(factor, from.x, from.y, to.x, to.y)
                    zoomNotice(state.viewport)
                }

                override fun twoFingerPan(delta: Offset) {
                    state.viewport = state.viewport.panned(delta.x, delta.y)
                }
            }
        }
        Box(
            Modifier
                .fillMaxSize()
                .clipToBounds()
                .testTag("remote-surface")
                // 外接鼠标 / 触控板：悬停移动光标、左中右键、滚轮（与 iOS 一致），触控手势不再处理鼠标事件
                .pointerInput(Unit) {
                    var buttons = 0
                    val wheelStepPx = 40.dp.toPx()
                    awaitPointerEventScope {
                        while (true) {
                            val e = awaitPointerEvent(PointerEventPass.Initial)
                            val c = e.changes.firstOrNull { it.type == PointerType.Mouse } ?: continue
                            if (currentUi.status != RemoteStatus.STREAMING) {
                                c.consume()
                                continue
                            }
                            val (x, y) = state.viewport.toRemote(c.position.x, c.position.y)
                            when (e.type) {
                                PointerEventType.Scroll -> {
                                    // 滚轮往上（离开自己）scrollDelta.y 为负，协议里 dy 为正是往上
                                    val k = state.viewport.remotePerViewPx() * wheelStepPx
                                    sink.send(listOf(InputEvent.Wheel((-c.scrollDelta.x * k).roundToInt(), (-c.scrollDelta.y * k).roundToInt())))
                                }
                                else -> {
                                    val now = (if (e.buttons.isPrimaryPressed) 1 else 0) or
                                        (if (e.buttons.isSecondaryPressed) 2 else 0) or
                                        (if (e.buttons.isTertiaryPressed) 4 else 0)
                                    val events = mutableListOf<InputEvent>(InputEvent.MouseMove(x, y))
                                    listOf(1 to PointerButton.LEFT, 2 to PointerButton.RIGHT, 4 to PointerButton.MIDDLE).forEach { (bit, b) ->
                                        if (now and bit != buttons and bit) events += InputEvent.MouseButton(b, now and bit != 0, x, y)
                                    }
                                    buttons = now
                                    sink.send(events)
                                }
                            }
                            c.consume()
                        }
                    }
                }
                .pointerInput(Unit) { detectRemoteGestures(sink) { !currentUi.mouseMode && state.viewport.isZoomed } },
        ) {
            if (ui.remoteW > 0) {
                // 自己摆放：按画面实际大小测量（不受父布局夹住，宽高同比例），放到左上角坐标处
                video(
                    Modifier
                        .layout { m, c ->
                            val v = state.viewport
                            val p = m.measure(Constraints.fixed(v.contentW.roundToInt().coerceAtLeast(1), v.contentH.roundToInt().coerceAtLeast(1)))
                            layout(c.maxWidth, c.maxHeight) { p.place(v.left.roundToInt(), v.top.roundToInt()) }
                        }
                        .testTag("remote-video"),
                )
            }
            if (ui.localCursor && ui.status == RemoteStatus.STREAMING) {
                LocalPointerView(state.pointer, { state.viewport }, ui.cursorShape, ui.display?.scale ?: 1f, Modifier.fillMaxSize())
            }
            if (ui.status == RemoteStatus.RECONNECTING || ui.status == RemoteStatus.FAILED) {
                // 断线重连 / 失败：最后一帧留着变暗
                Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f)).testTag("remote-dim"))
            }
            if (ui.status != RemoteStatus.STREAMING) {
                Column(
                    Modifier.align(Alignment.Center).widthIn(max = 340.dp).padding(24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    if (ui.status == RemoteStatus.CONNECTING || ui.status == RemoteStatus.RECONNECTING) {
                        ActivityIndicator(size = 28.dp, color = Color.White)
                        Spacer(Modifier.height(14.dp))
                        Text(
                            stringResource(if (ui.status == RemoteStatus.RECONNECTING) R.string.rd_reconnecting else R.string.rd_connecting),
                            style = Galaxy.type.subheadline,
                            color = Color.White.copy(alpha = 0.9f),
                        )
                    } else {
                        // 失败：图标 + 原因 + 实心「重试」与描边「断开」（与 iOS 一致）
                        Icon(Lucide.MonitorX, null, tint = Color.White.copy(alpha = 0.8f), modifier = Modifier.size(40.dp))
                        Spacer(Modifier.height(14.dp))
                        Text(
                            ui.error?.takeIf { it.isNotEmpty() } ?: stringResource(R.string.rd_failed),
                            style = Galaxy.type.subheadline,
                            color = Color.White,
                            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                        )
                        Spacer(Modifier.height(18.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Box(
                                Modifier.height(44.dp).clip(CircleShape).background(DockColors.Accent).clickable(onClick = actions::onRetry).padding(horizontal = 24.dp),
                                contentAlignment = Alignment.Center,
                            ) { Text(stringResource(R.string.retry), style = Galaxy.type.headline, color = DockColors.OnAccent) }
                            Box(
                                Modifier.height(44.dp).clip(CircleShape).border(1.dp, Color.White.copy(alpha = 0.7f), CircleShape).clickable(onClick = actions::onDisconnect).padding(horizontal = 24.dp),
                                contentAlignment = Alignment.Center,
                            ) { Text(stringResource(R.string.rd_disconnect), style = Galaxy.type.headline, color = Color.White) }
                        }
                    }
                }
            }
        }
        // 悬浮鼠标按键放在画面之外（同层兄弟），按键上的手指不会进画面手势
        if (keysShown) {
            // 整块屏幕都能拖（刘海两侧、右侧菜单旁、画面外的黑边），不必压在画面上；只离屏幕边缘留 6dp（与 iOS 一致）
            val margin = with(density) { 6.dp.toPx() }
            MouseKeysBar(
                keys, ui.mouseKeysX, ui.mouseKeysY,
                areaW = cw - margin * 2, areaH = ch - margin * 2,
                onPress = ::sendKeys,
                onMoved = { x, y -> currentActions.onMouseKeysMoved(x, y) },
                modifier = Modifier.padding(6.dp),
            )
        }
        // 悬浮话筒：与操作方式无关，只看工具里的开关；只能查看时不显示（输不进去）
        if (voice != null && ui.voicePad && ui.status == RemoteStatus.STREAMING && !ui.viewOnly) {
            val margin = with(density) { 6.dp.toPx() }
            VoicePad(
                voice, ui.voicePadX, ui.voicePadY,
                areaW = cw - margin * 2, areaH = ch - margin * 2,
                onMoved = { x, y -> currentActions.onVoicePadMoved(x, y) },
                onSend = { t -> currentActions.onInput(listOf(InputEvent.Text(t))) },
                onNotice = { t, s -> notice = Notice(t, s) },
                onMicAsked = { currentActions.onMicAsked() },
                modifier = Modifier.padding(6.dp),
                initialDraft = initialVoiceDraft,
            )
        }
        if (keyboardOpen) {
            RemoteKeyboard(ui.platform, actions, Modifier.align(Alignment.BottomCenter)) { keyboardOpen = false }
        }
        // 收起软键盘后焦点回到画面，外接键盘接着可用
        LaunchedEffect(keyboardOpen) { if (!keyboardOpen) runCatching { rootFocus.requestFocus() } }
        val elapsed = recordingElapsed(ui.recordingSince)
        // 菜单收起时左上角一直显示录像中（红点 + 计时）
        if (elapsed != null && !menuOpen) {
            RecordingBadge(elapsed, Modifier.align(Alignment.TopStart).windowInsetsPadding(WindowInsets.displayCutout).padding(12.dp))
        }
        val shown = notice
        AnimatedVisibility(
            shown != null,
            modifier = Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.displayCutout).padding(top = 16.dp),
            enter = fadeIn(),
            exit = fadeOut(),
        ) {
            var last by remember { mutableStateOf(Notice("")) }
            if (shown != null) last = shown
            RemoteNotice(last.title, last.subtitle, Modifier)
        }
        LaunchedEffect(shown) {
            if (shown != null) {
                delay(1600)
                notice = null
            }
        }
        // 加好虚拟屏：表单收起回到屏幕卡片（控制器已切到新屏），轻提示一下；删掉同样提示
        var seenAdded by remember { mutableIntStateOf(ui.virtualAddedSeq) }
        LaunchedEffect(ui.virtualAddedSeq) {
            if (ui.virtualAddedSeq != seenAdded) {
                seenAdded = ui.virtualAddedSeq
                addDisplayOpen = false
                notice = Notice(String.format(vdAddedText, ui.virtualAdded?.let { "${it.width}×${it.height}" } ?: ""))
            }
        }
        // 没有控制权限：出画面后提示一次「只能查看」
        var viewOnlyShown by remember { mutableStateOf(false) }
        LaunchedEffect(ui.viewOnly, ui.status) {
            if (ui.viewOnly && ui.status == RemoteStatus.STREAMING && !viewOnlyShown) {
                viewOnlyShown = true
                notice = Notice(viewOnlyText)
            }
        }
        var seenRemoved by remember { mutableIntStateOf(ui.virtualRemovedSeq) }
        LaunchedEffect(ui.virtualRemovedSeq) {
            if (ui.virtualRemovedSeq != seenRemoved) {
                seenRemoved = ui.virtualRemovedSeq
                notice = Notice(vdRemovedText)
            }
        }
        val configuration = LocalConfiguration.current
        val portrait = configuration.orientation == Configuration.ORIENTATION_PORTRAIT
        // 只在“是否放大 / 是否原始像素”变化时重组，捏合过程中不跟着每帧重组
        val zoomFlags by remember(state) {
            derivedStateOf {
                val v = state.viewport
                val canActual = v.actualSizeZoom > 1.01f
                Triple(v.isZoomed, canActual, canActual && abs(v.zoom - v.actualSizeZoom) < 0.01f)
            }
        }
        BackHandler(enabled = menuOpen) {
            when {
                addDisplayOpen -> addDisplayOpen = false
                panel != null -> panel = null
                else -> menuOpen = false
            }
        }
        RemoteDock(
            ui = ui,
            elapsed = elapsed,
            expanded = menuOpen,
            panel = panel,
            addDisplayOpen = addDisplayOpen,
            view = DockView(
                zoomed = zoomFlags.first,
                canActualSize = zoomFlags.second,
                atActualSize = zoomFlags.third,
                portrait = portrait,
                keyboardOn = keyboardOpen,
            ),
            actions = actions,
            callbacks = DockCallbacks(
                onSwitchDisplay = { step ->
                    val list = currentUi.displays
                    if (list.size > 1) {
                        val i = list.indexOfFirst { it.id == currentUi.displayId }.coerceAtLeast(0)
                        // 循环切换：两块屏时上滑下滑都能换过去
                        val next = list[((i + step) % list.size + list.size) % list.size]
                        showDisplay(next)
                        currentActions.onDisplay(next.id)
                    }
                },
                onPickDisplay = { id ->
                    currentUi.displays.firstOrNull { it.id == id }?.let(::showDisplay)
                    currentActions.onDisplay(id)
                },
                onKeyboard = {
                    keyboardOpen = !keyboardOpen
                    menuOpen = false
                    panel = null
                },
                onMouseMode = {
                    val on = !currentUi.mouseMode
                    notice = Notice(if (on) mouseText else touchText, if (on) mouseHint else touchHint)
                    currentActions.onMouseMode(on)
                },
                onFit = { state.viewport = state.viewport.fit() },
                onActualSize = {
                    val v = state.viewport
                    state.viewport = v.zoomedTo(v.actualSizeZoom, v.containerW / 2f, v.containerH / 2f)
                },
                onRotate = { currentActions.onRotate() },
            ),
            onExpanded = { open ->
                menuOpen = open
                if (!open) {
                    panel = null
                    addDisplayOpen = false
                }
            },
            onPanel = {
                panel = it
                addDisplayOpen = false
            },
            onAddDisplayOpen = { addDisplayOpen = it },
        )
    }
}

/** 录像计时（每秒刷新）；没在录返回 null。 */
@Composable
private fun recordingElapsed(since: Long?): String? {
    if (since == null) return null
    var now by remember(since) { mutableLongStateOf(Clock.now()) }
    LaunchedEffect(since) {
        while (true) {
            delay(1000 - (Clock.now() - since).coerceAtLeast(0) % 1000)
            now = Clock.now()
        }
    }
    return formatElapsed(now - since)
}

private val RecordRed = DockColors.Record

@Composable
private fun RecordingBadge(elapsed: String, modifier: Modifier) {
    Row(
        modifier
            .dockGlass(CircleShape)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(RecordRed))
        Spacer(Modifier.width(7.dp))
        Text(elapsed, color = Color.White, style = Galaxy.type.footnoteEmphasized, fontFamily = FontFamily.Monospace)
    }
}

/** 录像停止后：时长、大小、分段数与保存位置，可分享或存到相册（两端合并：安卓的分段与路径 + iOS 的样式）。 */
@Composable
fun RecordingSavedDialog(
    info: RecordingInfo,
    location: String,
    canSaveToGallery: Boolean,
    onShare: () -> Unit,
    onSaveToGallery: () -> Unit,
    onDismiss: () -> Unit,
) {
    IosAlert(
        onDismissRequest = onDismiss,
        title = stringResource(R.string.rd_record_saved),
        message = stringResource(R.string.rd_record_summary, formatElapsed(info.durationMs.toLong()), formatBytes(info.bytes.toLong())),
        actions = buildList {
            add(AlertAction(stringResource(R.string.rd_record_share), AlertRole.Preferred, onClick = onShare))
            if (canSaveToGallery) add(AlertAction(stringResource(R.string.rd_record_save_gallery), onClick = onSaveToGallery))
            add(AlertAction(stringResource(R.string.done), AlertRole.Cancel, onClick = onDismiss))
        },
    ) {
        val c = Galaxy.colors
        if (info.paths.size > 1) {
            Text(stringResource(R.string.rd_record_parts, info.paths.size), style = Galaxy.type.footnote, color = c.secondaryLabel)
            Spacer(Modifier.height(8.dp))
        }
        Text(
            location,
            style = Galaxy.type.footnote,
            fontFamily = FontFamily.Monospace,
            color = c.secondaryLabel,
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(c.tertiaryFill).padding(10.dp),
        )
    }
}

/**
 * 远程键盘：隐藏的输入框接系统输入法（提交的文字走 Text 事件），
 * 上方一排特殊键走 HID。键位与 iOS 一致：收起 esc tab ctrl alt win/⌘ ⇧ 方向键 del，再加安卓原有的退格、回车，
 * 然后 home end pgup pgdn F1–F12。修饰键点一下是「按一次」：下一个键或输入的字带上它，之后自动放开；
 * 带修饰键输入的可见字符按美式键盘换成用法码，需要时自动补 Shift（Ctrl+Shift+A、Cmd+? 都能发）。
 */
@Composable
private fun RemoteKeyboard(platform: Platform, actions: RemoteActions, modifier: Modifier, onClose: () -> Unit) {
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    // 输入框里常驻一个占位字符，用来识别退格；输入法组字时先留在输入框里，确定了再发（RemoteImeBuffer）
    var value by remember { mutableStateOf(RemoteImeBuffer.EMPTY) }
    var ctrl by remember { mutableStateOf(false) }
    var alt by remember { mutableStateOf(false) }
    var gui by remember { mutableStateOf(false) }
    var shift by remember { mutableStateOf(false) }
    val mac = platform == Platform.MACOS
    fun takeMods(): List<UInt> {
        val m = buildList {
            if (ctrl) add(Hid.CTRL)
            if (alt) add(Hid.ALT)
            if (gui) add(Hid.GUI)
            if (shift) add(Hid.SHIFT)
        }
        ctrl = false
        alt = false
        gui = false
        shift = false
        return m
    }
    fun withMods(key: UInt): List<InputEvent> = Hid.combo(*(takeMods() + key).toUIntArray())
    fun typedWithMods(text: String): List<InputEvent> {
        val m = takeMods()
        return text.flatMap { ch ->
            val (usage, needShift) = Hid.usage(ch) ?: return@flatMap emptyList()
            val keys = if (needShift && Hid.SHIFT !in m) m + Hid.SHIFT + usage else m + usage
            Hid.combo(*keys.toUIntArray())
        }
    }
    fun deliver(outs: List<RemoteImeBuffer.Out>) {
        for (o in outs) {
            when (o) {
                RemoteImeBuffer.Out.Backspace -> actions.onInput(withMods(Hid.BACKSPACE))
                is RemoteImeBuffer.Out.Text ->
                    if (ctrl || alt || gui || shift) actions.onInput(typedWithMods(o.text)) else actions.onInput(listOf(InputEvent.Text(o.text)))
            }
        }
    }
    // 工具条上的键：还在组字的文字先发出去，再发这个键
    fun key(k: UInt) {
        val (v, outs) = RemoteImeBuffer.flush(value)
        value = v
        deliver(outs)
        actions.onInput(withMods(k))
    }
    LaunchedEffect(Unit) {
        runCatching { focus.requestFocus() }
        keyboard?.show()
    }
    Column(
        modifier
            .fillMaxWidth()
            .background(Color(0xFF1C1C1E))
            .border(0.5.dp, DockColors.Line),
    ) {
        Row(
            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp, vertical = 7.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RIcon(Glyphs.ChevronDown, stringResource(R.string.rd_keyboard_hide)) {
                keyboard?.hide()
                onClose()
            }
            RKey("esc") { key(Hid.ESC) }
            RKey("tab") { key(Hid.TAB) }
            RKey(if (mac) "⌃" else "ctrl", ctrl) { ctrl = !ctrl }
            RKey(if (mac) "⌥" else "alt", alt) { alt = !alt }
            RKey(if (mac) "⌘" else "win", gui) { gui = !gui }
            RKey("⇧", shift) { shift = !shift }
            RIcon(Lucide.ArrowLeft, null) { key(Hid.LEFT) }
            RIcon(Lucide.ArrowUp, null) { key(Hid.UP) }
            RIcon(Lucide.ArrowDown, null) { key(Hid.DOWN) }
            RIcon(Lucide.ArrowRight, null) { key(Hid.RIGHT) }
            RKey("del") { key(Hid.DELETE) }
            RIcon(Lucide.Delete, null) { key(Hid.BACKSPACE) }
            RIcon(Lucide.CornerDownLeft, null) { key(Hid.ENTER) }
            Box(Modifier.width(1.dp).height(22.dp).background(DockColors.Line))
            RKey("home") { key(Hid.HOME) }
            RKey("end") { key(Hid.END) }
            RKey("pgup") { key(Hid.PAGE_UP) }
            RKey("pgdn") { key(Hid.PAGE_DOWN) }
            (1..12).forEach { n -> RKey("F$n") { key(Hid.f(n)) } }
        }
        BasicTextField(
            value = value,
            onValueChange = { nv ->
                val (v, outs) = RemoteImeBuffer.onChange(nv)
                value = v
                deliver(outs)
            },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Text, imeAction = ImeAction.Send, autoCorrectEnabled = false),
            keyboardActions = KeyboardActions(onSend = { key(Hid.ENTER) }),
            textStyle = Galaxy.type.footnote.copy(color = Color.Transparent),
            modifier = Modifier.size(1.dp).focusRequester(focus),
        )
    }
}

@Composable
private fun RKey(label: String, active: Boolean = false, onClick: () -> Unit) {
    Box(
        Modifier
            .height(38.dp)
            .widthIn(min = 42.dp)
            .clip(RoundedCornerShape(11.dp))
            .background(if (active) DockColors.Accent else Color.White.copy(alpha = 0.12f))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(label, color = if (active) DockColors.OnAccent else Color.White, style = Galaxy.type.subheadline)
    }
}

@Composable
private fun RIcon(icon: ImageVector, description: String?, onClick: () -> Unit) {
    Box(
        Modifier
            .height(38.dp)
            .width(44.dp)
            .clip(RoundedCornerShape(11.dp))
            .background(Color.White.copy(alpha = 0.12f))
            .clickable(onClick = onClick)
            .semantics { if (description != null) contentDescription = description },
        contentAlignment = Alignment.Center,
    ) { Icon(icon, null, tint = Color.White, modifier = Modifier.size(19.dp)) }
}
