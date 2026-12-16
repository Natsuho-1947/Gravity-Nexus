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

// 流式文件句柄：按偏移分片读取，避免整文件进内存（D-009）
export class FileStream {
  name: string = '';
  mimeType: string = '';
  size: number = 0;
  private fd: number = -1;

  constructor(fd: number, name: string, size: number) {
    this.fd = fd;
    this.name = name;
    this.size = size;
  }

  async read(offset: number, length: number): Promise<Uint8Array> {
    if (this.fd < 0) {
      throw new Error('文件已关闭');
    }
    const len: number = Math.max(0, Math.min(length, this.size - offset));
    const buffer: ArrayBuffer = new ArrayBuffer(len);
    try {
      fileIo.readSync(this.fd, buffer, { offset: offset, length: len });
    } catch (err) {
      throw new Error('读取文件分片失败');
    }
    return new Uint8Array(buffer);
  }

  async close(): Promise<void> {
    if (this.fd < 0) {
      return;
    }
    const fd: number = this.fd;
    this.fd = -1;
    try {
      fileIo.closeSync(fd);
    } catch (e) {
      // 已关闭/异常都视为关闭完成
    }
  }
}

export class FilePickerHook {
  // 返回 null 表示用户取消
  static pickImpl: ((context: common.Context | undefined) => Promise<PickedFile | null>) | null = null;
  static saveImpl: ((context: common.Context | undefined, name: string, bytes: Uint8Array) => Promise<string>) | null = null;
  static saveAsImpl: ((context: common.Context | undefined, name: string, bytes: Uint8Array) => Promise<string | null>) | null = null;
  static streamImpl: ((context: common.Context | undefined) => Promise<FileStream | null>) | null = null;
}

export class FilePickerBridge {
  // 单次整体读取上限（小文件直接读路径；测试可修改）
  static MAX_PICK_BYTES: number = 16 * 1024 * 1024;
  // 流式分块上传上限：与后端 DEFAULT_UPLOAD_MAX_BYTES（64MB）对齐
  static MAX_STREAM_BYTES: number = 64 * 1024 * 1024;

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

  // 选取文件并返回流式句柄（大文件分块上传用；用户取消返回 null）
  static async pickStream(context: common.Context | undefined): Promise<FileStream | null> {
    if (FilePickerHook.streamImpl !== null) {
      return await FilePickerHook.streamImpl(context);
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
    let fd: number = -1;
    try {
      const file: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      fd = file.fd;
      const stat: fileIo.Stat = fileIo.statSync(fd);
      if (stat.size > FilePickerBridge.MAX_STREAM_BYTES) {
        try {
          fileIo.closeSync(fd);
        } catch (e) {
          // 关闭失败忽略
        }
        throw new Error('文件超过 ' + Math.floor(FilePickerBridge.MAX_STREAM_BYTES / (1024 * 1024)) +
          'MB 上限，已取消读取');
      }
      const raw: string = uri.substring(uri.lastIndexOf('/') + 1);
      let name: string = raw;
      try {
        name = decodeURIComponent(raw);
      } catch (e) {
        name = raw;
      }
      return new FileStream(fd, name, stat.size);
    } catch (err) {
      if (fd >= 0) {
        try {
          fileIo.closeSync(fd);
        } catch (e) {
          // 关闭失败忽略
        }
      }
      throw new Error((err as Error).message !== undefined && (err as Error).message !== ''
        ? (err as Error).message : '打开所选文件失败');
    }
  }

  private static writeBytesToPath(targetPath: string, bytes: Uint8Array): void {
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(targetPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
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
    try {
      FilePickerBridge.writeBytesToPath(path, bytes);
      return path;
    } catch (err) {
      throw new Error('写入下载文件失败');
    }
  }

  // 另存为：弹出系统 DocumentViewPicker 保存目录选择（用户取消返回 null）
  static async saveAs(context: common.Context | undefined, name: string, bytes: Uint8Array): Promise<string | null> {
    if (FilePickerHook.saveAsImpl !== null) {
      return await FilePickerHook.saveAsImpl(context, name, bytes);
    }
    if (context === undefined) {
      throw new Error('缺少上下文，无法另存文件');
    }
    const safe: string = FilePickerBridge.sanitizeName(name);
    const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const saveOpts: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    saveOpts.newFileNames = [safe];
    const uris: string[] = await viewPicker.save(saveOpts);
    if (uris.length === 0) {
      return null;
    }
    const destUri: string = uris[0];
    try {
      FilePickerBridge.writeBytesToPath(destUri, bytes);
      return destUri;
    } catch (err) {
      throw new Error('另存为写入失败');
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
