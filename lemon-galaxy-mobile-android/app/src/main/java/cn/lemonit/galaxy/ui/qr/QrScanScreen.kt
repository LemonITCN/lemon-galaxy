package cn.lemonit.galaxy.ui.qr

import android.util.Size
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.UseCase
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.GlassIconButton
import cn.lemonit.galaxy.ui.components.GlassWeight
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.glass
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import java.util.concurrent.Executors

/** 扫码页的相机权限状态。 */
enum class CameraAccess {
    /** 还没结果（系统权限框正显示） */
    PENDING,
    GRANTED,
    DENIED,
}

/**
 * 扫一扫：全屏相机 + 取景框 + 玻璃返回键。相机画面由 [preview] 提供（截图测试里换成静态背景）。
 * [message] 为临时提示（不是登录二维码、过期、别的服务器、相机无法启动），显示在取景框下方；
 * [lookingUp] 时扫到了登录二维码、正在向服务器读取，取景框里转圈。[title] / [hint] 默认是扫码登录的文字。
 */
@Composable
fun QrScanScreen(
    access: CameraAccess,
    message: String?,
    onBack: () -> Unit,
    onOpenSettings: () -> Unit,
    lookingUp: Boolean = false,
    title: String = stringResource(R.string.qr_scan_title),
    hint: String = stringResource(R.string.qr_scan_hint),
    preview: @Composable () -> Unit,
) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        when (access) {
            CameraAccess.GRANTED -> {
                preview()
                Viewfinder(message, lookingUp, hint)
            }
            CameraAccess.DENIED -> CameraDenied(onOpenSettings)
            CameraAccess.PENDING -> Unit
        }
        Box(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 12.dp, vertical = 6.dp)) {
            GlassIconButton(
                Glyphs.ChevronLeft, stringResource(R.string.back), onBack,
                tint = Color.White, weight = GlassWeight.Dark, state = null, iconSize = 20.dp,
                modifier = Modifier.align(Alignment.CenterStart),
            )
            Text(title, style = Galaxy.type.headline, color = Color.White, modifier = Modifier.align(Alignment.Center))
        }
    }
}

/** 取景框边长：竖屏为宽的 68%，横屏为高的 55%（下方要留出提示文字），最大 280dp。框略偏上。 */
private fun frameSide(w: Dp, h: Dp): Dp = (if (w > h) h * 0.55f else min(w, h) * 0.68f).coerceAtMost(280.dp)

@Composable
private fun Viewfinder(message: String?, lookingUp: Boolean, hint: String) {
    val accent = Galaxy.colors.accentOnDark
    val transition = rememberInfiniteTransition(label = "scan")
    val sweep by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(2200, easing = LinearEasing), RepeatMode.Restart),
        label = "sweep",
    )
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val side = frameSide(maxWidth, maxHeight)
        val left = (maxWidth - side) / 2
        val top = ((maxHeight - side) / 2 - 32.dp).coerceAtLeast(72.dp)
        Canvas(Modifier.fillMaxSize()) {
            val rect = Rect(Offset(left.toPx(), top.toPx()), androidx.compose.ui.geometry.Size(side.toPx(), side.toPx()))
            val radius = 28.dp.toPx()
            val hole = Path().apply { addRoundRect(RoundRect(rect, CornerRadius(radius))) }
            clipPath(hole, ClipOp.Difference) { drawRect(Color.Black.copy(alpha = 0.5f)) }
            // 四角
            val len = 34.dp.toPx()
            val stroke = Stroke(width = 4.5.dp.toPx(), cap = StrokeCap.Round)
            fun corner(x: Float, y: Float, dx: Float, dy: Float) {
                val p = Path().apply {
                    moveTo(x, y + dy * len)
                    lineTo(x, y + dy * radius)
                    quadraticTo(x, y, x + dx * radius, y)
                    lineTo(x + dx * len, y)
                }
                drawPath(p, Color.White, style = stroke)
            }
            corner(rect.left, rect.top, 1f, 1f)
            corner(rect.right, rect.top, -1f, 1f)
            corner(rect.left, rect.bottom, 1f, -1f)
            corner(rect.right, rect.bottom, -1f, -1f)
            if (lookingUp) {
                drawRoundRect(Color.Black.copy(alpha = 0.55f), rect.topLeft, rect.size, CornerRadius(radius))
                return@Canvas
            }
            // 扫描线
            val inset = 16.dp.toPx()
            val y = rect.top + inset + (rect.height - inset * 2) * sweep
            drawLine(
                Brush.horizontalGradient(
                    listOf(Color.Transparent, accent, Color.Transparent),
                    startX = rect.left + inset,
                    endX = rect.right - inset,
                ),
                Offset(rect.left + inset, y),
                Offset(rect.right - inset, y),
                strokeWidth = 2.dp.toPx(),
                cap = StrokeCap.Round,
            )
        }
        if (lookingUp) {
            Box(Modifier.offset(x = left, y = top).size(side), contentAlignment = Alignment.Center) {
                ActivityIndicator(size = 30.dp, color = Color.White)
            }
        }
        Column(
            Modifier.fillMaxWidth().offset(y = top + side + 24.dp).padding(horizontal = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                if (lookingUp) stringResource(R.string.qr_checking) else hint,
                style = Galaxy.type.subheadline,
                color = Color.White.copy(alpha = 0.88f),
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 320.dp),
            )
            if (message != null) {
                Spacer(Modifier.height(16.dp))
                Row(
                    Modifier
                        .widthIn(max = 340.dp)
                        .glass(RoundedCornerShape(22.dp), GlassWeight.Dark, state = null)
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CircleGlyph(Glyphs.Exclamation, Color(0xFFFF4245), size = 20.dp)
                    Spacer(Modifier.width(10.dp))
                    Text(message, style = Galaxy.type.subheadline, color = Color.White)
                }
            }
        }
    }
}

@Composable
private fun CameraDenied(onOpenSettings: () -> Unit) {
    Column(
        Modifier.fillMaxSize().padding(horizontal = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(Lucide.CameraOff, null, Modifier.size(52.dp), tint = Color.White.copy(alpha = 0.7f))
        Spacer(Modifier.height(18.dp))
        Text(stringResource(R.string.qr_camera_denied_title), style = Galaxy.type.title3, color = Color.White, textAlign = TextAlign.Center)
        Spacer(Modifier.height(8.dp))
        Text(
            stringResource(R.string.qr_camera_denied_body),
            style = Galaxy.type.subheadline,
            color = Color.White.copy(alpha = 0.75f),
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 320.dp),
        )
        Spacer(Modifier.height(26.dp))
        IosButton(stringResource(R.string.qr_camera_open_settings), onOpenSettings, Modifier.widthIn(max = 280.dp))
    }
}

/**
 * 相机取景 + 逐帧找二维码（CameraX，后置摄像头，没有时用前置）。解出文字后在主线程回调 [onDecoded]（可能连续多次，调用方自己去重）；
 * 相机打不开时回调 [onError]。离开界面时解绑。
 */
@Composable
fun CameraPreview(onDecoded: (String) -> Unit, onError: (Throwable) -> Unit) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val decoded by rememberUpdatedState(onDecoded)
    val failed by rememberUpdatedState(onError)
    val previewView = remember {
        PreviewView(context).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }
    // 应用自己处理旋转（不重建 Activity），转屏后重新绑定，画面方向才对
    val orientation = LocalConfiguration.current.orientation
    DisposableEffect(lifecycleOwner, orientation) {
        val main = ContextCompat.getMainExecutor(context)
        val analysisThread = Executors.newSingleThreadExecutor()
        val future = ProcessCameraProvider.getInstance(context)
        var provider: ProcessCameraProvider? = null
        var useCases: Array<UseCase> = emptyArray()
        // 只在主线程读写（相机就绪回调、解码结果都切回主线程）
        var disposed = false
        future.addListener({
            if (disposed) return@addListener
            try {
                val p = future.get()
                val preview = Preview.Builder().build().also { it.setSurfaceProvider(previewView.surfaceProvider) }
                val analysis = ImageAnalysis.Builder()
                    .setResolutionSelector(
                        ResolutionSelector.Builder()
                            .setResolutionStrategy(ResolutionStrategy(Size(1280, 720), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER))
                            .build(),
                    )
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                val decoder = QrDecoder()
                var frame = ByteArray(0)
                analysis.setAnalyzer(analysisThread) { image ->
                    val text = try {
                        if (frame.size < image.planes[0].buffer.remaining()) frame = ByteArray(image.planes[0].buffer.remaining())
                        decodeFrame(decoder, image, frame)
                    } catch (_: Exception) {
                        null
                    } finally {
                        image.close()
                    }
                    if (text != null) main.execute { if (!disposed) decoded(text) }
                }
                val selector = if (runCatching { p.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) }.getOrDefault(true)) {
                    CameraSelector.DEFAULT_BACK_CAMERA
                } else {
                    CameraSelector.DEFAULT_FRONT_CAMERA
                }
                p.bindToLifecycle(lifecycleOwner, selector, preview, analysis)
                provider = p
                useCases = arrayOf(preview, analysis)
            } catch (e: Exception) {
                failed(e)
            }
        }, main)
        onDispose {
            disposed = true
            runCatching { provider?.unbind(*useCases) }
            analysisThread.shutdown()
        }
    }
    AndroidView({ previewView }, Modifier.fillMaxSize())
}

/** 取 Y 平面解码（二维码不分方向，不用按传感器方向旋转）。[buffer] 复用，至少与 Y 平面一样大。 */
private fun decodeFrame(decoder: QrDecoder, image: ImageProxy, buffer: ByteArray): String? {
    val plane = image.planes[0]
    val src = plane.buffer
    src.rewind()
    val n = src.remaining()
    src.get(buffer, 0, n)
    return decoder.decode(buffer, image.width, image.height, plane.rowStride)
}
