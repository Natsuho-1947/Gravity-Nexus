/**
 * 系统图库选图并安全落盘到应用沙箱（头像 / 自定义壁纸）。
 * 支持 PhotoImportHook 注入测试替身；超大图自动等比缩放，避免启动解码 OOM。
 */
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'GNX';

export class PhotoImportHook {
  static pickAndStoreImpl: ((context: common.Context | undefined, kind: string) => Promise<string | null>) | null = null;
}

export class PhotoImportBridge {
  static async pickAndImportImage(
    context: common.Context | undefined,
    kind: 'avatar' | 'wallpaper'
  ): Promise<string | null> {
    if (PhotoImportHook.pickAndStoreImpl !== null) {
      return await PhotoImportHook.pickAndStoreImpl(context, kind);
    }
    if (context === undefined) {
      return null;
    }
    const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = 1;
    const res: photoAccessHelper.PhotoSelectResult = await picker.select(options);
    if (res.photoUris.length === 0) {
      return null;
    }
    const srcUri: string = res.photoUris[0];
    const maxEdge: number = kind === 'avatar' ? 384 : 1920;
    const prefix: string = kind === 'avatar' ? 'gnx_avatar_' : 'gnx_wallpaper_';
    const destPath: string = context.filesDir + '/' + prefix + String(Date.now()) + '.jpg';

    PhotoImportBridge.cleanupOldFiles(context.filesDir, prefix);
    await PhotoImportBridge.transcodeOrCopy(srcUri, destPath, maxEdge);
    return fileUri.getUriFromPath(destPath);
  }

  static deleteManagedImageUri(context: common.Context | undefined, uri: string): void {
    if (context === undefined || uri === '' || uri.startsWith('preset:')) {
      return;
    }
    try {
      const prefix: string = 'file://' + context.filesDir + '/';
      if (uri.startsWith(prefix)) {
        const path: string = uri.substring('file://'.length);
        if (fs.accessSync(path)) {
          fs.unlinkSync(path);
        }
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'deleteManagedImageUri skipped: %{public}s', JSON.stringify(err));
    }
  }

  private static cleanupOldFiles(dir: string, prefix: string): void {
    try {
      const names: string[] = fs.listFileSync(dir);
      for (const name of names) {
        if (name.startsWith(prefix)) {
          try {
            fs.unlinkSync(dir + '/' + name);
          } catch (e) {
            // ignore single cleanup error
          }
        }
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'cleanupOldFiles failed: %{public}s', JSON.stringify(err));
    }
  }

  private static async transcodeOrCopy(srcUri: string, destPath: string, maxEdge: number): Promise<void> {
    let srcFile: fs.File | null = null;
    let dstFile: fs.File | null = null;
    let imageSource: image.ImageSource | null = null;
    let pixelMap: image.PixelMap | null = null;
    let packer: image.ImagePacker | null = null;
    try {
      srcFile = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
      imageSource = image.createImageSource(srcFile.fd);
      const info: image.ImageInfo = await imageSource.getImageInfo();
      const origW: number = info.size.width;
      const origH: number = info.size.height;
      let targetW: number = origW;
      let targetH: number = origH;
      if (origW > maxEdge || origH > maxEdge) {
        if (origW >= origH) {
          targetW = maxEdge;
          targetH = Math.max(1, Math.round((origH * maxEdge) / origW));
        } else {
          targetH = maxEdge;
          targetW = Math.max(1, Math.round((origW * maxEdge) / origH));
        }
      }
      pixelMap = await imageSource.createPixelMap({
        desiredSize: { width: targetW, height: targetH }
      });
      dstFile = fs.openSync(destPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      packer = image.createImagePacker();
      const packOpts: image.PackingOption = { format: 'image/jpeg', quality: 88 };
      await packer.packToFile(pixelMap, dstFile.fd, packOpts);
      fs.fsyncSync(dstFile.fd);
    } finally {
      if (packer !== null) {
        try { await packer.release(); } catch (e) {}
      }
      if (pixelMap !== null) {
        try { await pixelMap.release(); } catch (e) {}
      }
      if (imageSource !== null) {
        try { await imageSource.release(); } catch (e) {}
      }
      if (dstFile !== null) {
        try { fs.closeSync(dstFile); } catch (e) {}
      }
      if (srcFile !== null) {
        try { fs.closeSync(srcFile); } catch (e) {}
      }
    }
  }
}
