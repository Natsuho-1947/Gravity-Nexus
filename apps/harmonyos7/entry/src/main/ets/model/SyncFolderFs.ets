/**
 * Phase 4 Slice 3：指定同步文件夹的本地文件系统抽象与路径安全校验。
 * RealSyncFolderFs 底层使用 @kit.CoreFileKit (fileIo)，流式计算 SHA-256 与原子落盘；
 * ohosTest 通过 SyncFolderFsHook 注入内存替身，无真机磁盘依赖即可覆盖全部扫描/同步分支。
 */
import { fileIo } from '@kit.CoreFileKit';
import { FileStream } from '../net/FilePickerBridge';
import { Sha256Stream } from '../util/Sha256';

const SCAN_CHUNK_SIZE: number = 512 * 1024;
const TMP_SUFFIX: string = '.gnxtmp';

export class LocalFileEntry {
  relPath: string = '';
  size: number = 0;
  sha256: string = '';

  constructor(relPath: string, size: number, sha256: string) {
    this.relPath = relPath;
    this.size = size;
    this.sha256 = sha256;
  }
}

/**
 * 规范化相对路径：统一 '/' 分隔、去首尾 '/'，严格拒绝空值、'.'、'..' 与空字符（防路径穿越）。
 * 非法输入返回空串 ''。
 */
export function normalizeRelPath(raw: string): string {
  const replaced: string = raw.split('\\').join('/');
  if (replaced.indexOf('\u0000') >= 0) {
    return '';
  }
  const parts: string[] = replaced.split('/');
  const clean: string[] = [];
  for (const seg of parts) {
    const s: string = seg.trim();
    if (s === '') {
      continue;
    }
    if (s === '.' || s === '..') {
      return '';
    }
    clean.push(s);
  }
  if (clean.length === 0) {
    return '';
  }
  const out: string = clean.join('/');
  if (out.length > 255) {
    return '';
  }
  return out;
}

/**
 * 为双端冲突生成不覆盖原文件的副本相对路径（例：docs/note.md → docs/note (conflict 20261214-2030).md）。
 */
export function conflictCopyRelPath(relPath: string, tag: string): string {
  const norm: string = normalizeRelPath(relPath);
  const slash: number = norm.lastIndexOf('/');
  const dir: string = slash >= 0 ? norm.substring(0, slash + 1) : '';
  const base: string = slash >= 0 ? norm.substring(slash + 1) : norm;
  const dot: number = base.lastIndexOf('.');
  const safeTag: string = tag.replace(/[^A-Za-z0-9_-]/g, '-');
  if (dot > 0) {
    return dir + base.substring(0, dot) + ' (conflict ' + safeTag + ')' + base.substring(dot);
  }
  return dir + base + ' (conflict ' + safeTag + ')';
}

export interface SyncFolderFs {
  ensureDir(rootDir: string): Promise<void>;
  listFiles(rootDir: string): Promise<LocalFileEntry[]>;
  openStream(rootDir: string, relPath: string): Promise<FileStream>;
  readBytes(rootDir: string, relPath: string): Promise<Uint8Array>;
  writeBytesAtomic(rootDir: string, relPath: string, bytes: Uint8Array): Promise<void>;
  writeFromStreamAtomic(rootDir: string, relPath: string, stream: FileStream): Promise<number>;
  deleteFile(rootDir: string, relPath: string): Promise<void>;
}

export class SyncFolderFsHook {
  static impl: SyncFolderFs | null = null;
}

export function getSyncFolderFs(): SyncFolderFs {
  return SyncFolderFsHook.impl !== null ? SyncFolderFsHook.impl : new RealSyncFolderFs();
}

export class RealSyncFolderFs implements SyncFolderFs {
  private resolveFull(rootDir: string, relPath: string): string {
    const cleanRoot: string = rootDir.endsWith('/') ? rootDir.substring(0, rootDir.length - 1) : rootDir;
    const norm: string = normalizeRelPath(relPath);
    if (cleanRoot === '' || norm === '') {
      throw new Error('同步路径非法：' + relPath);
    }
    return cleanRoot + '/' + norm;
  }

  private mkdirParents(fullPath: string): void {
    const slash: number = fullPath.lastIndexOf('/');
    if (slash <= 0) {
      return;
    }
    const parent: string = fullPath.substring(0, slash);
    try {
      if (!fileIo.accessSync(parent)) {
        fileIo.mkdirSync(parent, true);
      }
    } catch (e) {
      fileIo.mkdirSync(parent, true);
    }
  }

  async ensureDir(rootDir: string): Promise<void> {
    if (rootDir.trim() === '') {
      throw new Error('同步目录路径为空');
    }
    try {
      if (!fileIo.accessSync(rootDir)) {
        fileIo.mkdirSync(rootDir, true);
      }
    } catch (e) {
      fileIo.mkdirSync(rootDir, true);
    }
  }

  async listFiles(rootDir: string): Promise<LocalFileEntry[]> {
    await this.ensureDir(rootDir);
    const out: LocalFileEntry[] = [];
    await this.walk(rootDir, '', out);
    return out;
  }

  private async walk(absDir: string, relPrefix: string, out: LocalFileEntry[]): Promise<void> {
    const entries: string[] = fileIo.listFileSync(absDir);
    entries.sort();
    for (const name of entries) {
      if (name === '.' || name === '..' || name.endsWith(TMP_SUFFIX)) {
        continue;
      }
      const full: string = absDir + '/' + name;
      const rel: string = relPrefix === '' ? name : relPrefix + '/' + name;
      const stat: fileIo.Stat = fileIo.statSync(full);
      if (stat.isDirectory()) {
        await this.walk(full, rel, out);
      } else {
        const norm: string = normalizeRelPath(rel);
        if (norm === '') {
          continue;
        }
        const sha: string = stat.size > 0 ? await this.computeSha256(full, stat.size) : '';
        out.push(new LocalFileEntry(norm, stat.size, sha));
      }
    }
  }

  private async computeSha256(fullPath: string, size: number): Promise<string> {
    const f: fileIo.File = fileIo.openSync(fullPath, fileIo.OpenMode.READ_ONLY);
    const hash: Sha256Stream = new Sha256Stream();
    try {
      let offset: number = 0;
      while (offset < size) {
        const len: number = Math.min(SCAN_CHUNK_SIZE, size - offset);
        const buf: ArrayBuffer = new ArrayBuffer(len);
        fileIo.readSync(f.fd, buf, { offset: offset, length: len });
        await hash.update(new Uint8Array(buf));
        offset += len;
      }
      return await hash.digest();
    } finally {
      try {
        fileIo.closeSync(f.fd);
      } catch (e) {
        // 关闭失败不覆盖主异常
      }
    }
  }

  async openStream(rootDir: string, relPath: string): Promise<FileStream> {
    const norm: string = normalizeRelPath(relPath);
    const full: string = this.resolveFull(rootDir, norm);
    const f: fileIo.File = fileIo.openSync(full, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = fileIo.statSync(f.fd);
      return new FileStream(f.fd, norm, stat.size);
    } catch (err) {
      try {
        fileIo.closeSync(f.fd);
      } catch (e) {
        // 忽略关闭异常
      }
      throw new Error('打开本地同步文件失败：' + norm);
    }
  }

  async readBytes(rootDir: string, relPath: string): Promise<Uint8Array> {
    const full: string = this.resolveFull(rootDir, relPath);
    const f: fileIo.File = fileIo.openSync(full, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = fileIo.statSync(f.fd);
      const buf: ArrayBuffer = new ArrayBuffer(stat.size);
      fileIo.readSync(f.fd, buf, { offset: 0, length: stat.size });
      return new Uint8Array(buf);
    } finally {
      try {
        fileIo.closeSync(f.fd);
      } catch (e) {
        // 忽略
      }
    }
  }

  async writeBytesAtomic(rootDir: string, relPath: string, bytes: Uint8Array): Promise<void> {
    const full: string = this.resolveFull(rootDir, relPath);
    this.mkdirParents(full);
    const tmp: string = full + TMP_SUFFIX;
    const f: fileIo.File = fileIo.openSync(tmp,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      fileIo.writeSync(f.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
      fileIo.fsyncSync(f.fd);
    } finally {
      try {
        fileIo.closeSync(f.fd);
      } catch (e) {
        // 忽略
      }
    }
    fileIo.renameSync(tmp, full);
  }

  async writeFromStreamAtomic(rootDir: string, relPath: string, stream: FileStream): Promise<number> {
    const full: string = this.resolveFull(rootDir, relPath);
    this.mkdirParents(full);
    const tmp: string = full + TMP_SUFFIX;
    const f: fileIo.File = fileIo.openSync(tmp,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    let written: number = 0;
    try {
      let offset: number = 0;
      while (offset < stream.size) {
        const chunk: Uint8Array = await stream.read(offset, SCAN_CHUNK_SIZE);
        if (chunk.length === 0) {
          break;
        }
        fileIo.writeSync(f.fd, chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength));
        offset += chunk.length;
        written += chunk.length;
      }
      fileIo.fsyncSync(f.fd);
    } finally {
      try {
        fileIo.closeSync(f.fd);
      } catch (e) {
        // 忽略
      }
    }
    fileIo.renameSync(tmp, full);
    return written;
  }

  async deleteFile(rootDir: string, relPath: string): Promise<void> {
    const full: string = this.resolveFull(rootDir, relPath);
    try {
      if (fileIo.accessSync(full)) {
        fileIo.unlinkSync(full);
      }
    } catch (e) {
      // 已不存在则视为清理完成
    }
  }
}
