/**
 * 系统文件打开 / 预览统一桥接：
 * - 优先使用 PreviewKit (`filePreview.canPreview` + `filePreview.openPreview`) 打开图片、文本、音视频、PDF/Office；
 * - 不可预览或失败时回退 `ohos.want.action.viewData`（附带读取 URI 授权位）；
 * - 两者均无可用打开方时安全降级返回结构化提示，不抛未捕获异常、不阻塞主流程；
 * - 通过 `FileOpenerHook` 支持单测注入（ohosTest 无需真机预览弹窗即可覆盖）。
 */
import { common, Want, wantConstant } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { filePreview } from '@kit.PreviewKit';

export class FileOpenResult {
  ok: boolean = false;
  method: string = ''; // 'preview' | 'want' | 'hook' | 'none'
  uri: string = '';
  message: string = '';

  constructor(ok: boolean, method: string, uri: string, message: string) {
    this.ok = ok;
    this.method = method;
    this.uri = uri;
    this.message = message;
  }
}

export class FileOpenerHook {
  static impl: ((uri: string, fileName: string, mimeType: string) => Promise<FileOpenResult>) | null = null;
}

export function mimeTypeForFileName(name: string): string {
  const lower: string = name.trim().toLowerCase();
  const dot: number = lower.lastIndexOf('.');
  const ext: string = dot >= 0 ? lower.substring(dot + 1) : '';
  if (ext === 'txt' || ext === 'md' || ext === 'markdown' || ext === 'json' ||
    ext === 'log' || ext === 'ets' || ext === 'ts' || ext === 'js' || ext === 'yml' || ext === 'yaml') {
    return 'text/plain';
  }
  if (ext === 'html' || ext === 'htm') {
    return 'text/html';
  }
  if (ext === 'xml') {
    return 'text/xml';
  }
  if (ext === 'csv') {
    return 'text/csv';
  }
  if (ext === 'jpg' || ext === 'jpeg') {
    return 'image/jpeg';
  }
  if (ext === 'png') {
    return 'image/png';
  }
  if (ext === 'gif') {
    return 'image/gif';
  }
  if (ext === 'webp') {
    return 'image/webp';
  }
  if (ext === 'bmp') {
    return 'image/bmp';
  }
  if (ext === 'svg') {
    return 'image/svg+xml';
  }
  if (ext === 'pdf') {
    return 'application/pdf';
  }
  if (ext === 'mp4') {
    return 'video/mp4';
  }
  if (ext === 'mkv') {
    return 'video/x-matroska';
  }
  if (ext === 'mp3') {
    return 'audio/mpeg';
  }
  if (ext === 'm4a') {
    return 'audio/mp4a-latm';
  }
  if (ext === 'wav') {
    return 'audio/x-wav';
  }
  if (ext === 'doc') {
    return 'application/msword';
  }
  if (ext === 'docx') {
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }
  if (ext === 'xls') {
    return 'application/vnd.ms-excel';
  }
  if (ext === 'xlsx') {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (ext === 'ppt') {
    return 'application/vnd.ms-powerpoint';
  }
  if (ext === 'pptx') {
    return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
  }
  return '';
}

export class FileOpener {
  static resolveUri(pathOrUri: string): string {
    const trimmed: string = pathOrUri.trim();
    if (trimmed === '') {
      return '';
    }
    if (trimmed.indexOf('file://') === 0) {
      return trimmed;
    }
    try {
      return fileUri.getUriFromPath(trimmed);
    } catch (_e) {
      return trimmed;
    }
  }

  static async openPathOrUri(context: common.Context | undefined, pathOrUri: string,
    fileName: string): Promise<FileOpenResult> {
    const uri: string = FileOpener.resolveUri(pathOrUri);
    const mimeType: string = mimeTypeForFileName(fileName);
    if (uri === '') {
      return new FileOpenResult(false, 'none', '', '文件路径为空，无法打开');
    }
    if (FileOpenerHook.impl !== null) {
      return await FileOpenerHook.impl(uri, fileName, mimeType);
    }
    if (context === undefined) {
      return new FileOpenResult(false, 'none', uri, '缺少上下文，无法打开文件');
    }
    const uiCtx: common.UIAbilityContext = context as common.UIAbilityContext;
    try {
      const supported: boolean = await filePreview.canPreview(uiCtx, uri);
      if (supported) {
        const info: filePreview.PreviewInfo = {
          title: fileName,
          uri: uri,
          mimeType: mimeType
        };
        await filePreview.openPreview(uiCtx, info);
        return new FileOpenResult(true, 'preview', uri, '已打开预览：' + fileName);
      }
    } catch (_previewErr) {
      // 预览服务不支持该格式或系统窗口拉起失败时，继续尝试系统 viewData Want
    }

    try {
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri: uri,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
      };
      if (mimeType !== '') {
        want.type = mimeType;
      }
      await uiCtx.startAbility(want);
      return new FileOpenResult(true, 'want', uri, '已调起系统应用打开：' + fileName);
    } catch (_wantErr) {
      return new FileOpenResult(false, 'none', uri, '无可用打开方式（路径：' + pathOrUri + '）');
    }
  }
}
