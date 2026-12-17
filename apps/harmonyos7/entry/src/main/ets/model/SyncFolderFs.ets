/**
 * Phase 4 Slice 3：指定同步文件夹的本地文件系统抽象与路径安全校验。
 * RealSyncFolderFs 底层使用 @kit.CoreFileKit (fileIo)，流式计算 SHA-256 与原子落盘；
 * ohosTest 通过 SyncFolderFsHook 注入内存替身，无真机磁盘依赖即可覆盖全部扫描/同步分支。
 */
import { fileIo, fileShare, fileUri } from '@kit.CoreFileKit';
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

/**
 * 将本地路径或 HarmonyOS file:// URI 解析为合法文件系统路径（如 file://docs/storage/... → /storage/...）。
 * 绝不返回去掉 'file://' 后缺失前导 '/' 的残缺相对路径（如 'docs/storage/...'）。
 */
export function resolveSyncRootPath(rootOrUri: string): string {
  let clean: string = rootOrUri.trim();
  while (clean.length > 1 && clean.endsWith('/')) {
    clean = clean.substring(0, clean.length - 1);
  }
  if (clean === '') {
    return '';
  }
  if (clean.indexOf('file://') === 0) {
    try {
      const parsed: fileUri.FileUri = new fileUri.FileUri(clean);
      if (typeof parsed.path === 'string' && parsed.path !== '') {
        let p: string = parsed.path;
        while (p.length > 1 && p.endsWith('/')) {
          p = p.substring(0, p.length - 1);
        }
        return p;
      }
    } catch (e) {
      // 回退纯字符串 URI 路径解析
    }
    const rest: string = clean.substring('file://'.length);
    let rawPath: string = '';
    if (rest.indexOf('/') === 0) {
      rawPath = rest;
    } else {
      const slash: number = rest.indexOf('/');
      rawPath = slash >= 0 ? rest.substring(slash) : '';
    }
    if (rawPath === '') {
      return '';
    }
    try {
      rawPath = decodeURIComponent(rawPath);
    } catch (e) {
      // 保留原文
    }
    while (rawPath.length > 1 && rawPath.endsWith('/')) {
      rawPath = rawPath.substring(0, rawPath.length - 1);
    }
    return rawPath;
  }
  return clean;
}

export function folderDisplayNameFromUri(rootOrUri: string): string {
  const pathStr: string = resolveSyncRootPath(rootOrUri);
  const slash: number = pathStr.lastIndexOf('/');
  const base: string = slash >= 0 ? pathStr.substring(slash + 1) : pathStr;
  return base !== '' ? base : '外部目录';
}

export function resolveSyncFileTarget(rootDir: string, relPath: string): string {
  const norm: string = normalizeRelPath(relPath);
  const trimmed: string = rootDir.trim();
  const cleanBase: string = trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  if (cleanBase === '' || norm === '') {
    return '';
  }
  if (cleanBase.indexOf('file://') === 0) {
    const parts: string[] = norm.split('/');
    const encoded: string[] = [];
    for (const part of parts) {
      encoded.push(encodeURIComponent(part));
    }
    return cleanBase + '/' + encoded.join('/');
  }
  return cleanBase + '/' + norm;
}

export async function tryPersistFolderUri(uri: string): Promise<boolean> {
  if (uri.indexOf('file://') !== 0) {
    return false;
  }
  try {
    if (!canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')) {
      return false;
    }
    const mode: number = fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE;
    const policy: fileShare.PolicyInfo = { uri: uri, operationMode: mode };
    await fileShare.persistPermission([policy]);
    return true;
  } catch (e) {
    return false;
  }
}

export async function tryActivateFolderUri(uri: string): Promise<void> {
  if (uri.indexOf('file://') !== 0) {
    return;
  }
  try {
    if (!canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization')) {
      return;
    }
    const mode: number = fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE;
    const policy: fileShare.PolicyInfo = { uri: uri, operationMode: mode };
    await fileShare.activatePermission([policy]);
  } catch (e) {
    // 非持久化或设备无 ACL 权限时静默回退会话临时授权
  }
}

/**
 * 为复制粘贴生成不与现有文件碰撞的相对路径（例：docs/note.md → docs/note (副本).md / 副本 2）。
 */
export function uniqueCopyRelPath(destRelPath: string, existingPaths: Set<string>): string {
  const norm: string = normalizeRelPath(destRelPath);
  if (norm === '') {
    return '';
  }
  if (!existingPaths.has(norm)) {
    return norm;
  }
  const slash: number = norm.lastIndexOf('/');
  const dir: string = slash >= 0 ? norm.substring(0, slash + 1) : '';
  const base: string = slash >= 0 ? norm.substring(slash + 1) : norm;
  const dot: number = base.lastIndexOf('.');
  const stem: string = dot > 0 ? base.substring(0, dot) : base;
  const ext: string = dot > 0 ? base.substring(dot) : '';
  for (let i = 1; i <= 999; i++) {
    const suffix: string = i === 1 ? ' (副本)' : ' (副本 ' + i + ')';
    const candidate: string = dir + stem + suffix + ext;
    if (!existingPaths.has(candidate)) {
      return candidate;
    }
  }
  return dir + stem + ' (' + Date.now() + ')' + ext;
}

export interface SyncFolderFs {
  ensureDir(rootDir: string): Promise<void>;
  listFiles(rootDir: string): Promise<LocalFileEntry[]>;
  listDirs(rootDir: string): Promise<string[]>;
  createDir(rootDir: string, relDir: string): Promise<void>;
  copyFile(rootDir: string, srcRelPath: string, destRelPath: string): Promise<void>;
  openStream(rootDir: string, relPath: string): Promise<FileStream>;
  readBytes(rootDir: string, relPath: string): Promise<Uint8Array>;
  writeBytesAtomic(rootDir: string, relPath: string, bytes: Uint8Array): Promise<void>;
  writeFromStreamAtomic(rootDir: string, relPath: string, stream: FileStream): Promise<number>;
  deleteFile(rootDir: string, relPath: string): Promise<void>;
  deleteDir(rootDir: string, relDir: string): Promise<void>;
}

export class SyncFolderFsHook {
  static impl: SyncFolderFs | null = null;
}

export function getSyncFolderFs(): SyncFolderFs {
  return SyncFolderFsHook.impl !== null ? SyncFolderFsHook.impl : new RealSyncFolderFs();
}

export class RealSyncFolderFs implements SyncFolderFs {
  private encodeUriSegments(relPath: string): string {
    const parts: string[] = relPath.split('/');
    const encoded: string[] = [];
    for (const part of parts) {
      encoded.push(encodeURIComponent(part));
    }
    return encoded.join('/');
  }

  private joinTarget(base: string, relPath: string): string {
    const cleanBase: string = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    const norm: string = normalizeRelPath(relPath);
    if (cleanBase === '' || norm === '') {
      throw new Error('同步路径非法：' + relPath);
    }
    if (cleanBase.indexOf('file://') === 0) {
      return cleanBase + '/' + this.encodeUriSegments(norm);
    }
    return cleanBase + '/' + norm;
  }

  private tryListReadableDir(candidate: string): boolean {
    if (candidate === '') {
      return false;
    }
    try {
      const stat: fileIo.Stat = fileIo.statSync(candidate);
      if (!stat.isDirectory()) {
        return false;
      }
      fileIo.listFileSync(candidate);
      return true;
    } catch (e) {
      return false;
    }
  }

  private resolveActiveBase(rootDir: string): string {
    const fsPath: string = resolveSyncRootPath(rootDir);
    if (rootDir.indexOf('file://') === 0) {
      if (this.tryListReadableDir(fsPath)) {
        return fsPath;
      }
      if (this.tryListReadableDir(rootDir)) {
        return rootDir;
      }
      throw new Error('外部目录无读写权限或授权已过期，请点击「选择目录」重新授权，或点「恢复默认」使用沙盒目录');
    }
    if (fsPath === '') {
      throw new Error('同步目录路径非法');
    }
    return fsPath;
  }

  private resolveFull(rootDir: string, relPath: string): string {
    return this.joinTarget(this.resolveActiveBase(rootDir), relPath);
  }

  private mkdirParents(baseDir: string, fullPath: string): void {
    const slash: number = fullPath.lastIndexOf('/');
    if (slash <= 0) {
      return;
    }
    const parent: string = fullPath.substring(0, slash);
    if (parent === baseDir || this.tryListReadableDir(parent)) {
      return;
    }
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
    await tryActivateFolderUri(rootDir);
    if (rootDir.indexOf('file://') === 0) {
      this.resolveActiveBase(rootDir);
      return;
    }
    const fsPath: string = resolveSyncRootPath(rootDir);
    if (fsPath === '') {
      throw new Error('同步目录路径非法');
    }
    if (this.tryListReadableDir(fsPath)) {
      return;
    }
    try {
      if (!fileIo.accessSync(fsPath)) {
        fileIo.mkdirSync(fsPath, true);
      }
    } catch (e) {
      try {
        fileIo.mkdirSync(fsPath, true);
      } catch (mkErr) {
        const msg: string = (mkErr as Error).message !== undefined ? (mkErr as Error).message : '';
        throw new Error('无法访问或创建目录（' + msg + '）；若为外部目录请通过「选择目录」授权，或点「恢复默认」使用沙盒目录');
      }
    }
  }

  async listFiles(rootDir: string): Promise<LocalFileEntry[]> {
    await this.ensureDir(rootDir);
    const activeBase: string = this.resolveActiveBase(rootDir);
    const out: LocalFileEntry[] = [];
    await this.walk(activeBase, '', out, null);
    return out;
  }

  async listDirs(rootDir: string): Promise<string[]> {
    await this.ensureDir(rootDir);
    const activeBase: string = this.resolveActiveBase(rootDir);
    const outFiles: LocalFileEntry[] = [];
    const outDirs: string[] = [];
    await this.walkDirsOnly(activeBase, '', outDirs);
    if (outFiles.length < 0) {
      return outDirs;
    }
    return outDirs;
  }

  async createDir(rootDir: string, relDir: string): Promise<void> {
    await this.ensureDir(rootDir);
    const norm: string = normalizeRelPath(relDir);
    if (norm === '') {
      throw new Error('文件夹名称非法');
    }
    const base: string = this.resolveActiveBase(rootDir);
    const targetPath: string = base.indexOf('file://') === 0
      ? resolveSyncRootPath(base) + '/' + norm : base + '/' + norm;
    if (this.tryListReadableDir(targetPath)) {
      return;
    }
    fileIo.mkdirSync(targetPath, true);
  }

  async copyFile(rootDir: string, srcRelPath: string, destRelPath: string): Promise<void> {
    const stream: FileStream = await this.openStream(rootDir, srcRelPath);
    try {
      await this.writeFromStreamAtomic(rootDir, destRelPath, stream);
    } finally {
      await stream.close();
    }
  }

  private async walkDirsOnly(absDir: string, relPrefix: string, outDirs: string[]): Promise<void> {
    const cleanAbs: string = absDir.endsWith('/') ? absDir.substring(0, absDir.length - 1) : absDir;
    const entries: string[] = fileIo.listFileSync(cleanAbs);
    entries.sort();
    for (const name of entries) {
      if (name === '.' || name === '..' || name.endsWith(TMP_SUFFIX)) {
        continue;
      }
      const childPart: string = cleanAbs.indexOf('file://') === 0 ? encodeURIComponent(name) : name;
      const full: string = cleanAbs + '/' + childPart;
      const rel: string = relPrefix === '' ? name : relPrefix + '/' + name;
      const stat: fileIo.Stat = fileIo.statSync(full);
      if (stat.isDirectory()) {
        const norm: string = normalizeRelPath(rel);
        if (norm !== '') {
          outDirs.push(norm);
        }
        await this.walkDirsOnly(full, rel, outDirs);
      }
    }
  }

  private async walk(absDir: string, relPrefix: string, out: LocalFileEntry[], outDirs: string[] | null): Promise<void> {
    const cleanAbs: string = absDir.endsWith('/') ? absDir.substring(0, absDir.length - 1) : absDir;
    const entries: string[] = fileIo.listFileSync(cleanAbs);
    entries.sort();
    for (const name of entries) {
      if (name === '.' || name === '..' || name.endsWith(TMP_SUFFIX)) {
        continue;
      }
      const childPart: string = cleanAbs.indexOf('file://') === 0 ? encodeURIComponent(name) : name;
      const full: string = cleanAbs + '/' + childPart;
      const rel: string = relPrefix === '' ? name : relPrefix + '/' + name;
      const stat: fileIo.Stat = fileIo.statSync(full);
      if (stat.isDirectory()) {
        if (outDirs !== null) {
          const dn: string = normalizeRelPath(rel);
          if (dn !== '') {
            outDirs.push(dn);
          }
        }
        await this.walk(full, rel, out, outDirs);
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
    const base: string = this.resolveActiveBase(rootDir);
    const full: string = this.joinTarget(base, relPath);
    this.mkdirParents(base, full);
    const useDirectUri: boolean = full.indexOf('file://') === 0;
    const writeTarget: string = useDirectUri ? full : full + TMP_SUFFIX;
    const f: fileIo.File = fileIo.openSync(writeTarget,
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
    if (!useDirectUri) {
      fileIo.renameSync(writeTarget, full);
    }
  }

  async writeFromStreamAtomic(rootDir: string, relPath: string, stream: FileStream): Promise<number> {
    const base: string = this.resolveActiveBase(rootDir);
    const full: string = this.joinTarget(base, relPath);
    this.mkdirParents(base, full);
    const useDirectUri: boolean = full.indexOf('file://') === 0;
    const writeTarget: string = useDirectUri ? full : full + TMP_SUFFIX;
    const f: fileIo.File = fileIo.openSync(writeTarget,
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
    if (!useDirectUri) {
      fileIo.renameSync(writeTarget, full);
    }
    return written;
  }

  async deleteFile(rootDir: string, relPath: string): Promise<void> {
    const full: string = this.resolveFull(rootDir, relPath);
    try {
      fileIo.unlinkSync(full);
    } catch (e) {
      // 已不存在或受限时由上层处理
    }
  }

  private removeDirTree(absDir: string): void {
    const cleanAbs: string = absDir.endsWith('/') ? absDir.substring(0, absDir.length - 1) : absDir;
    const entries: string[] = fileIo.listFileSync(cleanAbs);
    for (const name of entries) {
      if (name === '.' || name === '..') {
        continue;
      }
      const childPart: string = cleanAbs.indexOf('file://') === 0 ? encodeURIComponent(name) : name;
      const full: string = cleanAbs + '/' + childPart;
      const stat: fileIo.Stat = fileIo.statSync(full);
      if (stat.isDirectory()) {
        this.removeDirTree(full);
      } else {
        fileIo.unlinkSync(full);
      }
    }
    fileIo.rmdirSync(cleanAbs);
  }

  async deleteDir(rootDir: string, relDir: string): Promise<void> {
    const norm: string = normalizeRelPath(relDir);
    if (norm === '') {
      throw new Error('文件夹名称非法');
    }
    await this.ensureDir(rootDir);
    const base: string = this.resolveActiveBase(rootDir);
    const fsTarget: string = base.indexOf('file://') === 0
      ? resolveSyncRootPath(base) + '/' + norm : base + '/' + norm;
    const candidates: string[] = [];
    if (fsTarget !== '') {
      candidates.push(fsTarget);
    }
    if (base.indexOf('file://') === 0) {
      candidates.push(this.joinTarget(base, norm));
    }
    let lastErr: Error | null = null;
    for (const candidate of candidates) {
      let exists: boolean = true;
      let st: fileIo.Stat | null = null;
      try {
        st = fileIo.statSync(candidate);
      } catch (_e) {
        exists = false;
      }
      if (!exists || st === null) {
        continue;
      }
      try {
        if (st.isDirectory()) {
          this.removeDirTree(candidate);
        } else {
          fileIo.unlinkSync(candidate);
        }
        return;
      } catch (err) {
        lastErr = err as Error;
      }
    }
    if (lastErr !== null) {
      throw lastErr;
    }
  }
}
