package cn.lemonit.galaxy.ui.remote

import android.Manifest
import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.voice.VoiceInputController
import cn.lemonit.galaxy.app.voice.VoiceInputController.Phase
import cn.lemonit.galaxy.app.voice.VoiceText
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.formatBytes
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * 远程桌面的语音输入（与 iOS 的 VoicePad 一致）：不弹系统键盘也能往被控机打字。
 * 常驻一个悬浮话筒（与悬浮鼠标按键同样式的竖条，上面把手拖动换位置，整块屏幕都能放），按住话筒说话（本机识别），上滑取消。
 * 识别结果先进屏幕上方的确认卡片，可以改字、再按住话筒接着说，点「发送」才作为 Text 事件输入到被控机。
 *
 * 按下立即有反馈（震动 + 高亮），不等录音、模型加载；第一次用时先申请麦克风权限、下载模型（进度显示在旁边的气泡里）。
 *
 * [fx]/[fy]：竖条左上角在可用区域（[areaW]×[areaH] 像素）里的比例位置；拖完把手调 [onMoved]。
 */
@Composable
fun VoicePad(
    voice: VoiceInputController,
    fx: Float,
    fy: Float,
    areaW: Float,
    areaH: Float,
    onMoved: (Float, Float) -> Unit,
    onSend: (String) -> Unit,
    onNotice: (String, String?) -> Unit,
    onMicAsked: () -> Unit,
    modifier: Modifier = Modifier,
    /** 截图用：打开时就显示这段待确认的文字 */
    initialDraft: String? = null,
) {
    val density = LocalDensity.current
    val view = LocalView.current
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    val barW = with(density) { PAD_W.toPx() }
    val barH = with(density) { PAD_H.toPx() }
    val maxX = (areaW - barW).coerceAtLeast(0f)
    val maxY = (areaH - barH).coerceAtLeast(0f)
    var pos by remember { mutableStateOf(fx to fy) }
    val currentOnMoved by rememberUpdatedState(onMoved)
    val currentOnNotice by rememberUpdatedState(onNotice)
    /** 手指按在话筒上（权限询问、录音开始之前也算）：立刻高亮 */
    var pressed by remember { mutableStateOf(false) }
    /** 上滑超过阈值：松手取消 */
    var cancelArmed by remember { mutableStateOf(false) }
    /** 待确认的文字；null 时不显示确认卡片 */
    var draft by remember { mutableStateOf(initialDraft) }

    val emptyText = stringResource(R.string.rd_voice_empty)
    val micDenied = stringResource(R.string.rd_voice_mic_denied)
    val openSettings = stringResource(R.string.rd_voice_open_settings)
    val failedText = stringResource(R.string.rd_voice_failed)
    val dlFailed = stringResource(R.string.rd_voice_download_failed)
    val dlDone = stringResource(R.string.rd_voice_downloaded)

    val micRequest = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        onMicAsked()
        if (!ok) currentOnNotice(micDenied, openSettings)
    }

    // 显示话筒时预先把模型加载进内存；离开远程桌面释放（约 200 MB）
    LaunchedEffect(Unit) { voice.preload() }
    DisposableEffect(Unit) { onDispose { voice.release() } }

    fun haptic(kind: Int) {
        view.performHapticFeedback(kind)
    }

    fun report(e: Throwable) {
        when (e) {
            is VoiceInputController.Failure.MicDenied -> currentOnNotice(micDenied, openSettings)
            else -> currentOnNotice(failedText, e.message)
        }
    }

    fun press() {
        pressed = true
        cancelArmed = false
        // 说话前收起编辑键盘，免得挡住画面
        focus.clearFocus()
        haptic(HapticFeedbackConstants.VIRTUAL_KEY)
        if (!voice.micGranted()) {
            micRequest.launch(Manifest.permission.RECORD_AUDIO)
            return
        }
        if (!voice.modelReady()) {
            // 第一次用：下模型（进度在气泡里），这一下不录音；下好后提示可以说了
            voice.downloadModel { err ->
                if (err == null) currentOnNotice(dlDone, null) else currentOnNotice(dlFailed, err)
            }
            return
        }
        runCatching { voice.begin() }.onFailure(::report)
    }

    fun release() {
        pressed = false
        val cancel = cancelArmed
        cancelArmed = false
        if (voice.phase != Phase.LISTENING) return
        if (cancel) {
            voice.cancel()
            return
        }
        scope.launch {
            try {
                val text = voice.finish()
                if (text.isEmpty()) {
                    if (draft == null) currentOnNotice(emptyText, null)
                } else {
                    // 卡片已经打开：接在后面
                    draft = VoiceText.appendDraft(draft, text)
                    haptic(if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.KEYBOARD_TAP)
                }
            } catch (e: Exception) {
                report(e)
            }
        }
    }

    Box(modifier.fillMaxSize()) {
        val x = (pos.first * maxX).roundToInt()
        val y = (pos.second * maxY).roundToInt()
        val showBubble = voice.phase != Phase.IDLE || voice.download != null || (pressed && voice.loading)
        if (showBubble) {
            // 气泡放在话筒靠屏幕中间的一侧，与话筒顶部对齐
            val bubbleRight = pos.first < 0.5f
            val gap = with(density) { 10.dp.toPx() }
            // 宽 280dp，屏幕放不下时缩到话筒以外的宽度（至少 120dp）
            val bubbleWpx = (areaW - barW - gap * 2).coerceIn(with(density) { 120.dp.toPx() }, with(density) { 280.dp.toPx() })
            val bx = if (bubbleRight) x + barW + gap else x - gap - bubbleWpx
            VoiceBubble(
                voice, cancelArmed,
                Modifier
                    .offset { IntOffset(bx.roundToInt().coerceAtLeast(0), y) }
                    .width(with(density) { bubbleWpx.toDp() }),
            )
        }
        Column(
            Modifier
                .offset { IntOffset(x, y) }
                .width(PAD_W)
                .height(PAD_H)
                .dockGlass(RoundedCornerShape(20.dp))
                .testTag("voice-pad"),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val moveDesc = stringResource(R.string.rd_voice_pad_move)
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(HANDLE_H)
                    .semantics { contentDescription = moveDesc }
                    .testTag("voice-pad-handle")
                    .pointerInput(maxX, maxY) {
                        detectDragGestures(
                            onDragEnd = { currentOnMoved(pos.first, pos.second) },
                            onDragCancel = { currentOnMoved(pos.first, pos.second) },
                        ) { change, drag ->
                            change.consume()
                            val nx = if (maxX > 0) (pos.first * maxX + drag.x).coerceIn(0f, maxX) / maxX else 0f
                            val ny = if (maxY > 0) (pos.second * maxY + drag.y).coerceIn(0f, maxY) / maxY else 0f
                            pos = nx to ny
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Lucide.GripHorizontal, null, tint = DockColors.Dim, modifier = Modifier.size(18.dp))
            }
            val holdDesc = stringResource(R.string.rd_voice_hold)
            val listening = voice.phase == Phase.LISTENING
            val lit = pressed || listening
            Box(
                Modifier
                    .padding(4.dp)
                    .fillMaxWidth()
                    .height(KEY_H)
                    .semantics { contentDescription = holdDesc }
                    .testTag("voice-pad-mic")
                    .pointerInput(Unit) {
                        awaitEachGesture {
                            val d = awaitFirstDown()
                            d.consume()
                            press()
                            val threshold = density.density
                            while (true) {
                                val e = awaitPointerEvent()
                                val c = e.changes.firstOrNull { it.id == d.id } ?: break
                                c.consume()
                                if (!c.pressed) break
                                val armed = VoiceText.cancelArmed(c.position.y - d.position.y, threshold)
                                if (armed != cancelArmed && voice.phase == Phase.LISTENING) {
                                    cancelArmed = armed
                                    haptic(HapticFeedbackConstants.CLOCK_TICK)
                                }
                            }
                            release()
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                val bg = when {
                    cancelArmed -> DockColors.Danger
                    lit -> DockColors.Accent
                    else -> Color.Transparent
                }
                // 说话时外框随音量放大
                if (listening && !cancelArmed) {
                    Box(
                        Modifier
                            .fillMaxSize()
                            .scale(1f + voice.level * 0.25f)
                            .border(2.dp, DockColors.Accent.copy(alpha = 0.55f), RoundedCornerShape(17.dp)),
                    )
                }
                Box(Modifier.fillMaxSize().clip(RoundedCornerShape(15.dp)).background(bg))
                when {
                    voice.phase == Phase.FINISHING -> ActivityIndicator(size = 20.dp, color = Color.White)
                    else -> Icon(
                        if (cancelArmed) Lucide.X else Lucide.MicFill, null,
                        tint = if (lit && !cancelArmed) DockColors.OnAccent else Color.White,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
        }
        val d = draft
        if (d != null) {
            DraftCard(
                d,
                onChange = { draft = it },
                onCancel = {
                    focus.clearFocus()
                    draft = null
                },
                onSend = {
                    val t = draft
                    if (t != null && t.isNotBlank()) {
                        focus.clearFocus()
                        draft = null
                        onSend(t)
                        haptic(HapticFeedbackConstants.KEYBOARD_TAP)
                    }
                },
                modifier = Modifier.align(Alignment.TopCenter).padding(horizontal = 12.dp).padding(top = 12.dp).widthIn(max = 440.dp),
            )
        }
    }
}

/** 话筒旁边的气泡：识别中的文字（定下来的白色、还在变的灰色），或下载 / 加载模型的进度 */
@Composable
private fun VoiceBubble(voice: VoiceInputController, cancelArmed: Boolean, modifier: Modifier) {
    Column(
        modifier
            .dockGlass(RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .testTag("voice-bubble"),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val dl = voice.download
        val text = voice.text
        when {
            dl != null -> {
                val (done, total) = dl
                val pct = if (total > 0) (done * 100 / total).toInt() else 0
                Text(
                    stringResource(R.string.rd_voice_downloading, pct, "${formatBytes(done)} / ${formatBytes(total)}"),
                    style = Galaxy.type.subheadline, color = Color.White.copy(alpha = 0.85f),
                )
                Box(Modifier.fillMaxWidth().height(3.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.15f))) {
                    Box(Modifier.fillMaxWidth(if (total > 0) done.toFloat() / total else 0f).height(3.dp).background(DockColors.Accent))
                }
            }
            text.isEmpty() -> Text(
                stringResource(
                    when {
                        voice.loading -> R.string.rd_voice_preparing
                        voice.phase == Phase.FINISHING -> R.string.rd_voice_recognizing
                        else -> R.string.rd_voice_listening
                    },
                ),
                style = Galaxy.type.subheadline, color = Color.White.copy(alpha = 0.6f),
            )
            else -> Text(
                buildAnnotatedString {
                    withStyle(SpanStyle(color = Color.White)) { append(voice.finalized) }
                    if (voice.finalized.isNotEmpty() && voice.partial.isNotEmpty()) {
                        append(VoiceText.join(voice.finalized, voice.partial).removePrefix(voice.finalized).removeSuffix(voice.partial))
                    }
                    withStyle(SpanStyle(color = Color.White.copy(alpha = 0.6f))) { append(voice.partial) }
                },
                style = Galaxy.type.body,
                maxLines = 6,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (voice.phase == Phase.LISTENING) {
            Text(
                stringResource(if (cancelArmed) R.string.rd_voice_release_cancel else R.string.rd_voice_release_done),
                style = Galaxy.type.caption1,
                color = if (cancelArmed) DockColors.Danger else DockColors.Dim,
            )
        }
    }
}

/** 屏幕上方的确认卡片：可编辑的识别结果，「取消」丢掉、「发送」输入到被控机 */
@Composable
private fun DraftCard(text: String, onChange: (String) -> Unit, onCancel: () -> Unit, onSend: () -> Unit, modifier: Modifier) {
    val empty = text.isBlank()
    val draftDesc = stringResource(R.string.rd_voice_draft)
    Column(
        modifier
            .fillMaxWidth()
            .dockGlass(RoundedCornerShape(20.dp))
            .padding(12.dp)
            .testTag("voice-draft"),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        BasicTextField(
            value = text,
            onValueChange = onChange,
            textStyle = Galaxy.type.body.copy(color = Color.White),
            cursorBrush = SolidColor(DockColors.Accent),
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 64.dp, max = 120.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(Color.White.copy(alpha = 0.08f))
                .padding(horizontal = 10.dp, vertical = 8.dp)
                .verticalScroll(rememberScrollState())
                .semantics { contentDescription = draftDesc },
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier
                    .height(36.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.12f))
                    .clickable(onClick = onCancel)
                    .padding(horizontal = 16.dp)
                    .testTag("voice-draft-cancel"),
                contentAlignment = Alignment.Center,
            ) { Text(stringResource(R.string.cancel), style = Galaxy.type.subheadline, color = Color.White) }
            Spacer(Modifier.weight(1f))
            Box(
                Modifier
                    .height(36.dp)
                    .clip(CircleShape)
                    .background(DockColors.Accent.copy(alpha = if (empty) 0.4f else 1f))
                    .clickable(enabled = !empty, onClick = onSend)
                    .padding(horizontal = 22.dp)
                    .testTag("voice-draft-send"),
                contentAlignment = Alignment.Center,
            ) { Text(stringResource(R.string.rd_voice_send), style = Galaxy.type.subheadlineEmphasized, color = DockColors.OnAccent) }
        }
    }
}

private val PAD_W = 52.dp
private val HANDLE_H = 26.dp
private val KEY_H = 56.dp
private val PAD_H = HANDLE_H + KEY_H + 8.dp
