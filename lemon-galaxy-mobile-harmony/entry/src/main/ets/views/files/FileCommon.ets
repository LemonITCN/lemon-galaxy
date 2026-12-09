import { FileEntryJs } from 'libgalaxy.so';
import { theme, withAlpha } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { Icon } from '../../components/Icon';
import { FileKind, extOf } from '../../model/Files';

/*
 * 文件类型图标与颜色（照安卓 ui/files/FileGlyphs.kt）。
 */

/** iOS 的分享图标（方框 + 向上箭头，安卓 ShareGlyph）。 */
export const SHARE_GLYPH: string =
  'M12 3v11M8 6.5L12 3l4 3.5M8.5 9.5H7a2 2 0 0 0 -2 2V19a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2v-7.5a2 2 0 0 0 -2 -2h-1.5';

const IMAGE_EXT: string[] = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'svg', 'bmp'];
const VIDEO_EXT: string[] = ['mp4', 'mov', 'mkv', 'avi', 'webm'];
const AUDIO_EXT: string[] = ['mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg'];
const ARCHIVE_EXT: string[] = ['zip', 'gz', 'tgz', 'xz', 'bz2', '7z', 'rar', 'iso', 'tar', 'dmg', 'zst'];
const CODE_EXT: string[] = ['sh', 'bash', 'zsh', 'ps1', 'bat', 'py', 'rb', 'js', 'ts', 'go', 'rs', 'kt', 'java', 'c', 'h', 'cpp',
  'swift', 'json', 'yaml', 'yml', 'toml', 'xml', 'html', 'css'];
/** 纯文本（iOS doc.plaintext）；其余没认出来的是普通文件图标 */
const TEXT_EXT: string[] = ['txt', 'log', 'md', 'conf', 'ini', 'cfg', 'env', 'csv'];

function isPdf(e: FileEntryJs): boolean {
  return e.kind === FileKind.FILE && extOf(e.name) === 'pdf';
}

/** 文件类型 → 图标（安卓 fileIcon）。 */
export function fileIcon(e: FileEntryJs): string {
  if (e.kind === FileKind.DIR) {
    return Lucide.folderFill;
  }
  if (e.kind === FileKind.SYMLINK) {
    return Lucide.fileSymlink;
  }
  if (e.kind !== FileKind.FILE) {
    return Lucide.file;
  }
  const ext = extOf(e.name);
  if (IMAGE_EXT.indexOf(ext) >= 0) {
    return Lucide.fileImage;
  }
  if (VIDEO_EXT.indexOf(ext) >= 0) {
    return Lucide.fileVideo;
  }
  if (AUDIO_EXT.indexOf(ext) >= 0) {
    return Lucide.fileAudio;
  }
  if (ARCHIVE_EXT.indexOf(ext) >= 0) {
    return Lucide.fileArchive;
  }
  if (CODE_EXT.indexOf(ext) >= 0) {
    return Lucide.fileCode;
  }
  // pdf、纯文本各有图标，其余是普通文件（iOS Icons.file）
  if (ext === 'pdf' || TEXT_EXT.indexOf(ext) >= 0) {
    return Lucide.fileText;
  }
  return Lucide.file;
}

/** 文件夹的浅蓝色（iOS「文件」App 那种）。 */
export function folderTint(): string {
  return theme.c.dark ? '#5EB3F6' : '#3D9BEF';
}

export function fileTint(e: FileEntryJs): string {
  const c = theme.c;
  if (e.kind === FileKind.DIR) {
    return folderTint();
  }
  if (e.kind === FileKind.SYMLINK) {
    return c.indigo;
  }
  if (e.kind !== FileKind.FILE) {
    return c.gray;
  }
  const icon = fileIcon(e);
  if (icon === Lucide.fileImage) {
    return c.orange;
  }
  if (icon === Lucide.fileVideo) {
    return c.pink;
  }
  if (icon === Lucide.fileAudio) {
    return c.purple;
  }
  if (icon === Lucide.fileArchive) {
    return c.brown;
  }
  if (icon === Lucide.fileCode) {
    return c.green;
  }
  if (isPdf(e)) {
    return c.red;
  }
  return c.gray;
}

/** 列表左侧的文件图标：文件夹是实心浅蓝文件夹，文件是浅色圆角块里的类型图标（安卓 FileIcon）。 */
@ComponentV2
export struct FileIcon {
  @Param @Require entry: FileEntryJs;
  @Param iconSize: number = 36;

  build() {
    if (this.entry.kind === FileKind.DIR) {
      Stack() {
        Icon({ d: Lucide.folderFill, fillD: Lucide.folderFill, weight: 0, iconSize: this.iconSize * 0.92, color: folderTint() })
      }
      .width(this.iconSize)
      .height(this.iconSize)
    } else {
      Stack() {
        Icon({ d: fileIcon(this.entry), iconSize: this.iconSize * 0.56, color: fileTint(this.entry) })
      }
      .width(this.iconSize)
      .height(this.iconSize)
      .borderRadius(this.iconSize * 0.26)
      .backgroundColor(withAlpha(fileTint(this.entry), theme.c.dark ? 0.22 : 0.13))
    }
  }
}
