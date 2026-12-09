import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { ClipboardJs } from 'libgalaxy.so';
import { remotePrefs } from './RemoteController';

/**
 * 远程桌面录像的分享、存到相册，以及「获取远端剪贴板」放进本机剪贴板（安卓 Recordings.kt、RemoteClipboard.kt）。
 * 录像存在应用 files/Recordings（沙箱内，卸载时一起删）。
 */
export class Recordings {
  /** 给人看的保存位置：去掉沙箱前缀（files/Recordings/xxx.mp4）。 */
  static displayPath(path: string): string {
    const base = remotePrefs.filesDir;
    if (base.length > 0 && path.startsWith(base + '/')) {
      return 'files/' + path.substring(base.length + 1);
    }
    return path;
  }

  static share(ctx: common.UIAbilityContext, paths: string[]): Promise<void> {
    if (paths.length === 0) {
      return Promise.resolve();
    }
    const data = new systemShare.SharedData({
      utd: uniformTypeDescriptor.UniformDataType.MPEG4,
      uri: fileUri.getUriFromPath(paths[0])
    });
    for (let i = 1; i < paths.length; i++) {
      data.addRecord({ utd: uniformTypeDescriptor.UniformDataType.MPEG4, uri: fileUri.getUriFromPath(paths[i]) });
    }
    return new systemShare.ShareController(data).show(ctx, { previewMode: systemShare.SharePreviewMode.DEFAULT });
  }

  /** 存到系统相册：系统弹框确认后写进图库（不需要相册权限）。用户取消时抛错。 */
  static async saveToGallery(ctx: common.UIAbilityContext, paths: string[]): Promise<void> {
    const helper = photoAccessHelper.getPhotoAccessHelper(ctx);
    const src: string[] = paths.map((p: string) => fileUri.getUriFromPath(p));
    const configs: photoAccessHelper.PhotoCreationConfig[] = paths.map((p: string) => {
      const name = p.substring(p.lastIndexOf('/') + 1).replace(/\.mp4$/i, '');
      const c: photoAccessHelper.PhotoCreationConfig = {
        title: name,
        fileNameExtension: 'mp4',
        photoType: photoAccessHelper.PhotoType.VIDEO
      };
      return c;
    });
    const dst = await helper.showAssetsCreationDialog(src, configs);
    if (dst.length !== paths.length) {
      throw new Error('cancelled');
    }
    for (let i = 0; i < paths.length; i++) {
      const from = fileIo.openSync(paths[i], fileIo.OpenMode.READ_ONLY);
      const to = fileIo.openSync(dst[i], fileIo.OpenMode.WRITE_ONLY);
      try {
        fileIo.copyFileSync(from.fd, to.fd);
      } finally {
        fileIo.closeSync(from);
        fileIo.closeSync(to);
      }
    }
    helper.release();
  }
}

export class LocalClipboard {
  /** 本机剪贴板里的文字（没有返回 ''）。 */
  static async text(): Promise<string> {
    const data = await pasteboard.getSystemPasteboard().getData();
    const s = data.getPrimaryText();
    return s ?? '';
  }

  /** 把远端剪贴板放进本机：文字直接放，图片解码后以图片放。放好返回 true。 */
  static async put(d: ClipboardJs): Promise<boolean> {
    const pb = pasteboard.getSystemPasteboard();
    if (d.kind === 'text' && d.text !== null && d.text.length > 0) {
      await pb.setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, d.text));
      return true;
    }
    if (d.kind === 'image' && d.image !== null && d.image.data.length > 0) {
      const bytes = d.image.data;
      const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
      const source = image.createImageSource(buf);
      try {
        const pm = await source.createPixelMap();
        await pb.setData(pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pm));
      } finally {
        source.release();
      }
      return true;
    }
    return false;
  }
}
