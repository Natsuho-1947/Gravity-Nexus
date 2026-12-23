/**
 * 通用图片缩略图组件（文件库图标、列表行、画板贴文件面板共用）：
 * - 非图片或尚未缓存完成时回退展示原本的 `SymbolGlyph` 图标；
 * - 图片文件自动经 `StorageClient`（SHA-256 校验）下载缓存并解码低内存 `PixelMap`；
 * - 使用静态内存缓存避免列表滚动时重复下载解码。
 */
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { NoteBoardFileService } from '../model/NoteBoardFileService';
import { MindBoardFileRef } from '../model/NoteBoardModel';

const thumbPixelCache: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
const thumbLoadingKeys: Set<string> = new Set<string>();

@Component
export struct FileThumbnailView {
  @Prop fileId: string = '';
  @Prop fileName: string = '';
  @Prop mimeType: string = '';
  @Prop fileSize: number = 0;
  @Prop thumbW: number = 48;
  @Prop thumbH: number = 48;
  @Prop cornerRadius: number = 8;
  @Prop fallbackIcon: Resource = $r('sys.symbol.picture');
  @Prop fallbackColor: ResourceColor = Color.Gray;
  @Prop fallbackSize: number = 22;

  @State private loadedPm: image.PixelMap | null = null;

  private cacheKey(): string {
    return this.fileId + '_' + String(Math.round(this.thumbW)) + 'x' + String(Math.round(this.thumbH));
  }

  aboutToAppear(): void {
    this.ensureThumb();
  }

  private ensureThumb(): void {
    if (this.fileId === '' || !NoteBoardFileService.isImageFile(this.fileName, this.mimeType)) {
      return;
    }
    const key: string = this.cacheKey();
    const cached: image.PixelMap | undefined = thumbPixelCache.get(key);
    if (cached !== undefined) {
      this.loadedPm = cached;
      return;
    }
    if (thumbLoadingKeys.has(key)) {
      return;
    }
    let ctx: common.Context | undefined = undefined;
    try {
      ctx = this.getUIContext().getHostContext();
    } catch (_e) {
      return;
    }
    thumbLoadingKeys.add(key);
    const ref: MindBoardFileRef = {
      fileId: this.fileId,
      name: this.fileName,
      mime: this.mimeType,
      size: this.fileSize
    };
    NoteBoardFileService.downloadAndCacheFile(ctx, ref)
      .then(async (localPath: string) => {
        const pm: image.PixelMap | null = await NoteBoardFileService.loadImagePixelMap(
          localPath,
          this.thumbW * 2,
          this.thumbH * 2
        );
        if (pm !== null) {
          thumbPixelCache.set(key, pm);
          this.loadedPm = pm;
        }
      })
      .catch(() => {
        // silent fallback to icon
      })
      .finally(() => {
        thumbLoadingKeys.delete(key);
      });
  }

  build() {
    if (this.loadedPm !== null) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.loadedPm)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
      }
      .width(this.thumbW)
      .height(this.thumbH)
      .padding(2)
      .borderRadius(this.cornerRadius)
      .backgroundColor('#FFFFFF')
      .clip(true)
    } else {
      SymbolGlyph(this.fallbackIcon)
        .fontSize(this.fallbackSize)
        .fontColor([this.fallbackColor])
    }
  }
}
