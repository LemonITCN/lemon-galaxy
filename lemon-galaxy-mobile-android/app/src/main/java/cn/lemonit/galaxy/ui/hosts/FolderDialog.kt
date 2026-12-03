package cn.lemonit.galaxy.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 文件夹可选颜色（与 iOS 端同一组；空为默认强调色）。 */
val FOLDER_COLORS = listOf("#3B82F6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899", "#6B7280")

/** 新建 / 重命名文件夹：名称 + 颜色。 */
@Composable
fun FolderDialog(title: String, initialName: String, initialColor: String?, onConfirm: (String, String?) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(initialName) }
    var color by remember { mutableStateOf(initialColor) }
    val c = Galaxy.colors
    IosAlert(
        onDismissRequest = onDismiss,
        title = title,
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(stringResource(R.string.ok), AlertRole.Preferred, enabled = name.isNotBlank()) {
                onConfirm(name.trim(), color)
                onDismiss()
            },
        ),
    ) {
        IosTextField(name, { name = it }, placeholder = stringResource(R.string.folder_name), modifier = Modifier.fillMaxWidth())
        Spacer(Modifier.height(14.dp))
        Text(stringResource(R.string.folder_color), style = Galaxy.type.footnote, color = c.secondaryLabel)
        Spacer(Modifier.height(8.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Swatch(null, color == null) { color = null }
            FOLDER_COLORS.forEach { hex -> Swatch(hex, color == hex) { color = hex } }
        }
    }
}

@Composable
private fun Swatch(hex: String?, selected: Boolean, onClick: () -> Unit) {
    val c = Galaxy.colors
    val fill = hex?.let { Color(android.graphics.Color.parseColor(it)) }
    Box(
        Modifier
            .size(28.dp)
            .clip(CircleShape)
            .then(if (fill != null) Modifier.background(fill) else Modifier.border(1.5.dp, c.secondaryLabel, CircleShape))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (selected) Icon(Glyphs.Checkmark, null, tint = if (fill != null) Color.White else c.label, modifier = Modifier.size(13.dp))
    }
}
