/**
 * 无限思维画板文件关联与打包导入/导出服务。
 *
 * 复用既有 `StorageClient`（带 SHA-256 校验）、`FileOpener` 与 `pasteboard`，零后端改动：
 * - 拉取文件库清单供画板「贴文件」；
 * - 下载并缓存引用文件到 `filesDir/board_cache/`，支持画板内文本预览与系统打开；
 * - 一键将框选子图/整张画板打包为 `.gnxboard.json`（复制剪贴板或上传文件库）。
 */
import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { DownloadResult, FileMeta, StorageClient } from '../net/StorageClient';
import { BoardShareClient } from '../net/BoardShareClient';
import { FileOpener, FileOpenResult } from './FileOpener';
import {
  BOARD_PACK_EXT,
  isBoardImageName,
  MindBoardFileRef,
  MindBoardPack,
  normalizeBoardUrl,
  parseBoardPack
} from './NoteBoardModel';

const CACHE_DIR_NAME: string = 'board_cache';
const MAX_PREVIEW_BYTES: number = 64 * 1024;
const TEXT_PREVIEW_EXTS: string[] = [
  '.md', '.markdown', '.txt', '.json', '.js', '.ts', '.ets', '.mjs', '.cjs',
  '.py', '.csv', '.log', '.xml', '.yaml', '.yml', '.html', '.css', '.sql', '.sh'
];

function sanitizeId(raw: string): string {
  let out: string = '';
  for (let i = 0; i < raw.length; i++) {
    const ch: string = raw.charAt(i);
    if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9')
      || ch === '_' || ch === '-') {
      out += ch;
    } else {
      out += '_';
    }
  }
  return out === '' ? 'file' : out.slice(0, 64);
}

function fileExtOf(name: string): string {
  const clean: string = name.trim().toLowerCase();
  const dot: number = clean.lastIndexOf('.');
  if (dot < 0 || dot >= clean.length - 1) {
    return '';
  }
  return clean.substring(dot);
}

function ensureCacheDir(context: common.Context): string {
  const dir: string = context.filesDir + '/' + CACHE_DIR_NAME;
  try {
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir);
    }
  } catch (_e) {
    try {
      fileIo.mkdirSync(dir);
    } catch (_e2) {
      // ignore if already exists
    }
  }
  return dir;
}

export interface BoardImageThumb {
  pm: image.PixelMap;
  w: number;
  h: number;
}

export class NoteBoardFileService {
  static isBoardPackFile(name: string): boolean {
    return name.trim().toLowerCase().endsWith(BOARD_PACK_EXT);
  }

  static isImageFile(name: string, mime: string = ''): boolean {
    return isBoardImageName(name, mime);
  }

  static async loadImageThumb(localPath: string, maxW: number, maxH: number): Promise<BoardImageThumb | null> {
    if (!NoteBoardFileService.fileExists(localPath)) {
      return null;
    }
    let f: fileIo.File | null = null;
    let src: image.ImageSource | null = null;
    try {
      f = fileIo.openSync(localPath, fileIo.OpenMode.READ_ONLY);
      src = image.createImageSource(f.fd);
      let targetW: number = Math.max(24, Math.round(maxW));
      let targetH: number = Math.max(24, Math.round(maxH));
      try {
        const info: image.ImageInfo = await src.getImageInfo();
        const origW: number = info.size.width;
        const origH: number = info.size.height;
        if (origW > 0 && origH > 0) {
          const scale: number = Math.min(maxW / origW, maxH / origH, 1.0);
          targetW = Math.max(16, Math.round(origW * scale));
          targetH = Math.max(16, Math.round(origH * scale));
        }
      } catch (_infoErr) {
        // fallback to max bounds if header metadata unavailable
      }
      const pm: image.PixelMap = await src.createPixelMap({
        desiredSize: {
          width: targetW,
          height: targetH
        }
      });
      return { pm: pm, w: targetW, h: targetH };
    } catch (_e) {
      return null;
    } finally {
      if (src !== null) {
        try {
          src.release();
        } catch (_e) {
          // ignore
        }
      }
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (_e) {
          // ignore
        }
      }
    }
  }

  static async loadImagePixelMap(localPath: string, targetW: number, targetH: number): Promise<image.PixelMap | null> {
    const thumb: BoardImageThumb | null = await NoteBoardFileService.loadImageThumb(localPath, targetW, targetH);
    return thumb !== null ? thumb.pm : null;
  }

  static async openWebUrl(context: common.UIAbilityContext | undefined, rawUrl: string): Promise<boolean> {
    const cleanUrl: string = normalizeBoardUrl(rawUrl);
    if (cleanUrl === '' || context === undefined) {
      return false;
    }
    try {
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri: cleanUrl
      };
      await context.startAbility(want);
      return true;
    } catch (_e) {
      return false;
    }
  }

  static isTextPreviewable(name: string, mime: string = ''): boolean {
    const lowerMime: string = mime.trim().toLowerCase();
    if (lowerMime.startsWith('text/') || lowerMime === 'application/json' || lowerMime === 'application/xml') {
      return true;
    }
    const ext: string = fileExtOf(name);
    return TEXT_PREVIEW_EXTS.indexOf(ext) >= 0;
  }

  static fileExists(path: string): boolean {
    if (path === '') {
      return false;
    }
    try {
      return fileIo.accessSync(path);
    } catch (_e) {
      return false;
    }
  }

  static async listLibraryFiles(): Promise<FileMeta[]> {
    return await StorageClient.list();
  }

  static async downloadAndCacheFile(context: common.Context | undefined, fileRef: MindBoardFileRef): Promise<string> {
    if (context === undefined) {
      throw new Error('无法获取应用上下文');
    }
    if (fileRef.fileId.trim() === '') {
      throw new Error('文件引用缺少 ID');
    }
    const dir: string = ensureCacheDir(context);
    const ext: string = fileExtOf(fileRef.name);
    const destPath: string = dir + '/' + sanitizeId(fileRef.fileId) + ext;
    if (NoteBoardFileService.fileExists(destPath)) {
      try {
        const st: fileIo.Stat = fileIo.statSync(destPath);
        if (st.size > 0 && (fileRef.size <= 0 || st.size === fileRef.size)) {
          return destPath;
        }
      } catch (_e) {
        // re-download if stat fails
      }
    }
    const downloaded: DownloadResult = await StorageClient.download(fileRef.fileId);
    let f: fileIo.File | null = null;
    try {
      f = fileIo.openSync(destPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const ab: ArrayBuffer = downloaded.bytes.buffer.slice(
        downloaded.bytes.byteOffset,
        downloaded.bytes.byteOffset + downloaded.bytes.byteLength
      );
      fileIo.writeSync(f.fd, ab);
    } finally {
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (_e) {
          // ignore
        }
      }
    }
    return destPath;
  }

  static readTextPreview(filePath: string): string {
    let f: fileIo.File | null = null;
    try {
      f = fileIo.openSync(filePath, fileIo.OpenMode.READ_ONLY);
      const stat: fileIo.Stat = fileIo.statSync(f.fd);
      const readLen: number = Math.min(stat.size, MAX_PREVIEW_BYTES);
      if (readLen <= 0) {
        return '';
      }
      const buf: ArrayBuffer = new ArrayBuffer(readLen);
      const got: number = fileIo.readSync(f.fd, buf, { offset: 0, length: readLen });
      const bytes: Uint8Array = new Uint8Array(buf, 0, Math.max(0, got));
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      const text: string = decoder.decodeToString(bytes);
      return stat.size > MAX_PREVIEW_BYTES ? (text + '\n\n…（预览仅展示前 64 KB）') : text;
    } finally {
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (_e) {
          // ignore
        }
      }
    }
  }

  static async openFileExternally(
    context: common.Context | undefined,
    filePath: string,
    name: string
  ): Promise<FileOpenResult> {
    return await FileOpener.openPathOrUri(context, filePath, name);
  }

  static async copyTextToClipboard(text: string): Promise<void> {
    const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await board.setData(data);
  }

  static async uploadBoardPackToLibrary(title: string, packJson: string): Promise<FileMeta> {
    const safeBase: string = sanitizeId(title.trim() === '' ? 'mindboard' : title.trim());
    const fileName: string = safeBase + BOARD_PACK_EXT;
    const encoder: util.TextEncoder = new util.TextEncoder();
    const bytes: Uint8Array = encoder.encodeInto(packJson);
    return await StorageClient.upload(fileName, 'application/json', bytes);
  }

  static async downloadBoardPackFromLibrary(fileId: string): Promise<MindBoardPack | null> {
    const downloaded: DownloadResult = await StorageClient.download(fileId);
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    const text: string = decoder.decodeToString(downloaded.bytes);
    return parseBoardPack(text);
  }

  static async downloadAndCacheShareFile(
    context: common.Context | undefined,
    shareId: string,
    fileRef: MindBoardFileRef,
    password: string
  ): Promise<string> {
    if (context === undefined) {
      throw new Error('无法获取应用上下文');
    }
    if (shareId.trim() === '' || fileRef.fileId.trim() === '') {
      throw new Error('分享文件引用无效');
    }
    const dir: string = ensureCacheDir(context);
    const ext: string = fileExtOf(fileRef.name);
    const destPath: string = dir + '/share_' + sanitizeId(shareId) + '_' + sanitizeId(fileRef.fileId) + ext;
    if (NoteBoardFileService.fileExists(destPath)) {
      try {
        const st: fileIo.Stat = fileIo.statSync(destPath);
        if (st.size > 0 && (fileRef.size <= 0 || st.size === fileRef.size)) {
          return destPath;
        }
      } catch (_e) {
        // re-download if stat fails
      }
    }
    const bytes: Uint8Array = await BoardShareClient.downloadBundledFile(shareId, fileRef.fileId, password);
    let f: fileIo.File | null = null;
    try {
      f = fileIo.openSync(destPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const ab: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      fileIo.writeSync(f.fd, ab);
    } finally {
      if (f !== null) {
        try {
          fileIo.closeSync(f);
        } catch (_e) {
          // ignore
        }
      }
    }
    return destPath;
  }

  static purgeShareCache(context: common.Context | undefined, shareId: string): void {
    if (context === undefined || shareId.trim() === '') {
      return;
    }
    const prefix: string = 'share_' + sanitizeId(shareId) + '_';
    const dir: string = context.filesDir + '/' + CACHE_DIR_NAME;
    try {
      if (!fileIo.accessSync(dir)) {
        return;
      }
      const names: string[] = fileIo.listFileSync(dir);
      for (const name of names) {
        if (name.startsWith(prefix)) {
          try {
            fileIo.unlinkSync(dir + '/' + name);
          } catch (_e) {
            // ignore
          }
        }
      }
    } catch (_e) {
      // ignore cache cleanup error
    }
  }
}
