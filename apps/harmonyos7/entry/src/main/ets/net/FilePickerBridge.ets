/**
 * PR #23（Phase 4 Slice 1）：文件选取/保存桥接（隔离系统 picker 能力）。
 * ohosTest 通过 FilePickerHook 注入 mock，无需系统弹窗即可跑通上传/下载状态机。
 */
import { picker } from '@kit.CoreFileKit';
import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';

export class PickedFile {
  name: string = '';
  mimeType: string = '';
  bytes: Uint8Array = new Uint8Array(0);

  constructor(name: string, mimeType: string, bytes: Uint8Array) {
    this.name = name;
    this.mimeType = mimeType;
    this.bytes = bytes;
  }
}

export class FilePickerHook {
  // 返回 null 表示用户取消
  static pickImpl: ((context: common.Context | undefined) => Promise<PickedFile | null>) | null = null;
  static saveImpl: ((context: common.Context | undefined, name: string, bytes: Uint8Array) => Promise<string>) | null = null;
}

export class FilePickerBridge {
  // 读取上限（与后端默认 16MB 对齐；测试可修改）
  static MAX_PICK_BYTES: number = 16 * 1024 * 1024;

  // 选取一个文件（DocumentViewPicker；用户取消返回 null）
  static async pickFile(context: common.Context | undefined): Promise<PickedFile | null> {
    if (FilePickerHook.pickImpl !== null) {
      return await FilePickerHook.pickImpl(context);
    }
    if (context === undefined) {
      return null;
    }
    const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    const uris: string[] = await viewPicker.select(options);
    if (uris.length === 0) {
      return null;
    }
    const uri: string = uris[0];
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat: fileIo.Stat = fileIo.statSync(file.fd);
      if (stat.size > FilePickerBridge.MAX_PICK_BYTES) {
        throw new Error('文件超过 ' + Math.floor(FilePickerBridge.MAX_PICK_BYTES / (1024 * 1024)) +
          'MB 上限，已取消读取');
      }
      const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
      fileIo.readSync(file.fd, buffer);
      // URI 中的文件名可能是百分比编码（中文/空格），还原失败时保留原文
      const raw: string = uri.substring(uri.lastIndexOf('/') + 1);
      let name: string = raw;
      try {
        name = decodeURIComponent(raw);
      } catch (e) {
        name = raw;
      }
      return new PickedFile(name, '', new Uint8Array(buffer));
    } catch (err) {
      throw new Error((err as Error).message !== undefined && (err as Error).message !== ''
        ? (err as Error).message : '读取所选文件失败');
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          // 关闭失败不覆盖原始异常
        }
      }
    }
  }

  // 保存下载内容到应用沙箱 filesDir（返回落地路径）
  static async saveBytes(context: common.Context | undefined, name: string, bytes: Uint8Array): Promise<string> {
    if (FilePickerHook.saveImpl !== null) {
      return await FilePickerHook.saveImpl(context, name, bytes);
    }
    if (context === undefined) {
      throw new Error('缺少上下文，无法保存文件');
    }
    const dir: string = context.filesDir + '/downloads';
    try {
      fileIo.mkdirSync(dir);
    } catch (e) {
      // 目录已存在
    }
    const safe: string = FilePickerBridge.sanitizeName(name);
    const path: string = dir + '/' + safe;
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
      return path;
    } catch (err) {
      throw new Error('写入下载文件失败');
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch (e) {
          // 关闭失败不覆盖原始异常
        }
      }
    }
  }

  // 只保留文件名（去掉任何路径分隔与 ..），防御落地路径穿越
  static sanitizeName(name: string): string {
    let base: string = name;
    const slash: number = Math.max(base.lastIndexOf('/'), base.lastIndexOf('\\'));
    if (slash >= 0) {
      base = base.substring(slash + 1);
    }
    base = base.split('..').join('');
    if (base.trim() === '') {
      base = 'download.bin';
    }
    return base;
  }
}
