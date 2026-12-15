/**
 * Phase 4 文件管理器视图模型：合并本地目录、远端文件、同步基线、离线队列与冲突记录，
 * 按文件夹层级、文件类型图标与同步状态输出统一的工作区条目列表。
 */
import { FileMeta } from '../net/StorageClient';
import { FileConflictRecord, FileOutboxOp, FileSyncBaseline } from './FolderSync';
import { LocalFileEntry, normalizeRelPath } from './SyncFolderFs';

export const FILE_CLIPBOARD_KEY: string = 'gnx_file_clipboard';

export class FileClipboardItem {
  relPath: string = '';
  name: string = '';
  fileId: string = '';
  isRemoteOnly: boolean = false;
  size: number = 0;
  sha256: string = '';
  kind: string = 'other';

  constructor(relPath: string, name: string, fileId: string, isRemoteOnly: boolean, size: number,
    sha256: string = '', kind: string = '') {
    this.relPath = relPath;
    this.name = name;
    this.fileId = fileId;
    this.isRemoteOnly = isRemoteOnly;
    this.size = size;
    this.sha256 = sha256;
    this.kind = kind !== '' ? kind : detectFileKind(name);
  }
}

export class FileClipboardStore {
  static set(item: FileClipboardItem | null): void {
    const encoded: string = item === null ? '' : JSON.stringify(item);
    AppStorage.setOrCreate<string>(FILE_CLIPBOARD_KEY, encoded);
  }

  static clear(): void {
    AppStorage.setOrCreate<string>(FILE_CLIPBOARD_KEY, '');
  }

  static load(): FileClipboardItem | null {
    const raw: string | undefined = AppStorage.get<string>(FILE_CLIPBOARD_KEY);
    if (raw === undefined || raw === '') {
      return null;
    }
    try {
      const parsed: FileClipboardItem = JSON.parse(raw) as FileClipboardItem;
      if (parsed === null || parsed.name === undefined || parsed.name === '') {
        return null;
      }
      return new FileClipboardItem(
        parsed.relPath !== undefined ? parsed.relPath : '',
        parsed.name,
        parsed.fileId !== undefined ? parsed.fileId : '',
        parsed.isRemoteOnly === true,
        parsed.size !== undefined ? parsed.size : 0,
        parsed.sha256 !== undefined ? parsed.sha256 : '',
        parsed.kind !== undefined ? parsed.kind : ''
      );
    } catch (_e) {
      return null;
    }
  }
}

export function formatFileSize(size: number): string {
  if (size < 1024) {
    return size + ' B';
  }
  if (size < 1024 * 1024) {
    return (size / 1024).toFixed(1) + ' KB';
  }
  return (size / (1024 * 1024)).toFixed(2) + ' MB';
}

export function shortSha256(sha: string): string {
  return sha === '' ? '—' : sha.substring(0, 10) + '…' + sha.substring(sha.length - 4);
}

export class BreadcrumbSegment {
  label: string = '';
  relPath: string = '';

  constructor(label: string, relPath: string) {
    this.label = label;
    this.relPath = relPath;
  }
}

export class WorkspaceItem {
  key: string = '';
  isFolder: boolean = false;
  name: string = '';
  relPath: string = '';
  kind: string = 'other'; // 'folder' | 'image' | 'video' | 'audio' | 'pdf' | 'doc' | 'sheet' | 'code' | 'archive' | 'other'
  syncStatus: string = 'synced'; // 'folder' | 'synced' | 'pending' | 'remote_only' | 'conflict'
  size: number = 0;
  rev: number = 0;
  sha256: string = '';
  updatedAt: string = '';
  fileId: string = '';
  conflict: FileConflictRecord | null = null;
  childCount: number = 0;
  syncedCount: number = 0;
  unsyncedCount: number = 0;
  conflictCount: number = 0;
}

class MergedFileRef {
  relPath: string = '';
  local: LocalFileEntry | null = null;
  remote: FileMeta | null = null;
  baseline: FileSyncBaseline | null = null;
  outbox: FileOutboxOp | null = null;
  conflict: FileConflictRecord | null = null;
  syncStatus: string = 'synced';
}

class FolderStats {
  relPath: string = '';
  name: string = '';
  childCount: number = 0;
  syncedCount: number = 0;
  unsyncedCount: number = 0;
  conflictCount: number = 0;
}

export function detectFileKind(name: string, mimeType: string = ''): string {
  const lower: string = name.toLowerCase();
  const dot: number = lower.lastIndexOf('.');
  const ext: string = dot >= 0 ? lower.substring(dot + 1) : '';
  const mime: string = mimeType.toLowerCase();

  if (ext === 'png' || ext === 'jpg' || ext === 'jpeg' || ext === 'gif' || ext === 'webp' ||
    ext === 'bmp' || ext === 'heic' || ext === 'svg' || mime.indexOf('image/') === 0) {
    return 'image';
  }
  if (ext === 'mp4' || ext === 'mov' || ext === 'mkv' || ext === 'avi' || ext === 'webm' ||
    ext === 'm4v' || mime.indexOf('video/') === 0) {
    return 'video';
  }
  if (ext === 'mp3' || ext === 'wav' || ext === 'flac' || ext === 'aac' || ext === 'm4a' ||
    ext === 'ogg' || mime.indexOf('audio/') === 0) {
    return 'audio';
  }
  if (ext === 'pdf' || mime === 'application/pdf') {
    return 'pdf';
  }
  if (ext === 'xls' || ext === 'xlsx' || ext === 'csv' || ext === 'tsv' || ext === 'numbers') {
    return 'sheet';
  }
  if (ext === 'txt' || ext === 'md' || ext === 'doc' || ext === 'docx' || ext === 'rtf' || ext === 'pages') {
    return 'doc';
  }
  if (ext === 'ts' || ext === 'ets' || ext === 'js' || ext === 'json' || ext === 'json5' ||
    ext === 'py' || ext === 'java' || ext === 'c' || ext === 'cpp' || ext === 'h' ||
    ext === 'html' || ext === 'css' || ext === 'sh' || ext === 'yml' || ext === 'yaml' || ext === 'xml') {
    return 'code';
  }
  if (ext === 'zip' || ext === 'rar' || ext === '7z' || ext === 'tar' || ext === 'gz' ||
    ext === 'har' || ext === 'hap') {
    return 'archive';
  }
  return 'other';
}

export function breadcrumbsOf(currentDir: string): BreadcrumbSegment[] {
  const out: BreadcrumbSegment[] = [new BreadcrumbSegment('文件库', '')];
  const norm: string = normalizeRelPath(currentDir);
  if (norm === '') {
    return out;
  }
  const parts: string[] = norm.split('/');
  let acc: string = '';
  for (const p of parts) {
    acc = acc === '' ? p : acc + '/' + p;
    out.push(new BreadcrumbSegment(p, acc));
  }
  return out;
}

function getOrCreateRef(map: Map<string, MergedFileRef>, relPath: string): MergedFileRef {
  let ref: MergedFileRef | undefined = map.get(relPath);
  if (ref === undefined) {
    ref = new MergedFileRef();
    ref.relPath = relPath;
    map.set(relPath, ref);
  }
  return ref;
}

function computeFileSyncStatus(ref: MergedFileRef): string {
  if (ref.conflict !== null) {
    return 'conflict';
  }
  if (ref.outbox !== null) {
    return 'pending';
  }
  if (ref.local !== null) {
    if (ref.remote !== null) {
      return ref.local.sha256.toLowerCase() === ref.remote.sha256.toLowerCase() ? 'synced' : 'pending';
    }
    if (ref.baseline !== null && ref.local.sha256.toLowerCase() === ref.baseline.sha256.toLowerCase()) {
      return 'synced';
    }
    return 'pending';
  }
  if (ref.remote !== null) {
    return 'remote_only';
  }
  return 'synced';
}

export function buildWorkspaceItems(
  currentDir: string,
  locals: LocalFileEntry[],
  localDirs: string[],
  remotes: FileMeta[],
  baselines: FileSyncBaseline[],
  outbox: FileOutboxOp[],
  conflicts: FileConflictRecord[],
  searchQuery: string,
  statusFilter: string, // 'all' | 'synced' | 'unsynced' | 'conflict'
  sortBy: string // 'name' | 'time' | 'size'
): WorkspaceItem[] {
  const normDir: string = normalizeRelPath(currentDir);
  const prefix: string = normDir === '' ? '' : normDir + '/';
  const refs: Map<string, MergedFileRef> = new Map<string, MergedFileRef>();

  for (const l of locals) {
    if (l.size <= 0) {
      continue;
    }
    const p: string = normalizeRelPath(l.relPath);
    if (p === '') {
      continue;
    }
    getOrCreateRef(refs, p).local = l;
  }

  for (const r of remotes) {
    const p: string = normalizeRelPath(r.name);
    if (p === '') {
      continue;
    }
    const ref: MergedFileRef = getOrCreateRef(refs, p);
    if (ref.remote === null || r.rev > ref.remote.rev ||
      (r.rev === ref.remote.rev && r.updatedAt > ref.remote.updatedAt)) {
      ref.remote = r;
    }
  }

  for (const b of baselines) {
    const p: string = normalizeRelPath(b.relPath);
    if (p === '') {
      continue;
    }
    const existing: MergedFileRef | undefined = refs.get(p);
    if (existing !== undefined) {
      existing.baseline = b;
    }
  }

  for (const o of outbox) {
    const p: string = normalizeRelPath(o.relPath);
    if (p === '') {
      continue;
    }
    getOrCreateRef(refs, p).outbox = o;
  }

  for (const c of conflicts) {
    const p: string = normalizeRelPath(c.relPath);
    if (p === '') {
      continue;
    }
    getOrCreateRef(refs, p).conflict = c;
  }

  for (const ref of refs.values()) {
    ref.syncStatus = computeFileSyncStatus(ref);
  }

  const folders: Map<string, FolderStats> = new Map<string, FolderStats>();
  const ensureFolder = (relFolder: string, baseName: string): FolderStats => {
    let fs: FolderStats | undefined = folders.get(relFolder);
    if (fs === undefined) {
      fs = new FolderStats();
      fs.relPath = relFolder;
      fs.name = baseName;
      folders.set(relFolder, fs);
    }
    return fs;
  };

  // 空目录也要显示出来，便于创建文件夹后立即进入/粘贴
  for (const d of localDirs) {
    const normD: string = normalizeRelPath(d);
    if (normD === '' || (prefix !== '' && normD.indexOf(prefix) !== 0)) {
      continue;
    }
    const tail: string = prefix === '' ? normD : normD.substring(prefix.length);
    if (tail === '') {
      continue;
    }
    const slash: number = tail.indexOf('/');
    const childName: string = slash >= 0 ? tail.substring(0, slash) : tail;
    ensureFolder(prefix + childName, childName);
  }

  const fileItems: WorkspaceItem[] = [];
  const q: string = searchQuery.trim().toLowerCase();

  for (const ref of refs.values()) {
    if (prefix !== '' && ref.relPath.indexOf(prefix) !== 0) {
      continue;
    }
    const tail: string = prefix === '' ? ref.relPath : ref.relPath.substring(prefix.length);
    if (tail === '') {
      continue;
    }
    const slash: number = tail.indexOf('/');
    if (slash >= 0) {
      const folderName: string = tail.substring(0, slash);
      const folderRel: string = prefix + folderName;
      const stats: FolderStats = ensureFolder(folderRel, folderName);
      stats.childCount++;
      if (ref.syncStatus === 'synced') {
        stats.syncedCount++;
      } else if (ref.syncStatus === 'conflict') {
        stats.conflictCount++;
      } else {
        stats.unsyncedCount++;
      }
      continue;
    }

    if (q !== '' && tail.toLowerCase().indexOf(q) < 0 && ref.relPath.toLowerCase().indexOf(q) < 0) {
      continue;
    }
    if (statusFilter === 'synced' && ref.syncStatus !== 'synced') {
      continue;
    }
    if (statusFilter === 'unsynced' && ref.syncStatus !== 'pending' && ref.syncStatus !== 'remote_only') {
      continue;
    }
    if (statusFilter === 'conflict' && ref.syncStatus !== 'conflict') {
      continue;
    }

    const item: WorkspaceItem = new WorkspaceItem();
    item.key = 'file:' + ref.relPath;
    item.isFolder = false;
    item.name = tail;
    item.relPath = ref.relPath;
    item.syncStatus = ref.syncStatus;
    item.conflict = ref.conflict;
    const mime: string = ref.remote !== null ? ref.remote.mimeType : '';
    item.kind = detectFileKind(tail, mime);
    item.size = ref.local !== null ? ref.local.size : (ref.remote !== null ? ref.remote.size : 0);
    item.rev = ref.remote !== null ? ref.remote.rev : (ref.baseline !== null ? ref.baseline.rev : 0);
    item.sha256 = ref.local !== null ? ref.local.sha256 : (ref.remote !== null ? ref.remote.sha256 : '');
    item.updatedAt = ref.remote !== null ? ref.remote.updatedAt :
      (ref.baseline !== null ? ref.baseline.syncedAt : (ref.outbox !== null ? ref.outbox.createdAt : ''));
    item.fileId = ref.remote !== null ? ref.remote.id :
      (ref.baseline !== null ? ref.baseline.fileId : (ref.conflict !== null ? ref.conflict.fileId : ''));
    fileItems.push(item);
  }

  const folderItems: WorkspaceItem[] = [];
  for (const st of folders.values()) {
    if (q !== '' && st.name.toLowerCase().indexOf(q) < 0) {
      continue;
    }
    if (statusFilter === 'conflict' && st.conflictCount === 0) {
      continue;
    }
    if (statusFilter === 'unsynced' && st.unsyncedCount === 0) {
      continue;
    }
    if (statusFilter === 'synced' && (st.syncedCount === 0 || st.unsyncedCount > 0 || st.conflictCount > 0)) {
      continue;
    }
    const fi: WorkspaceItem = new WorkspaceItem();
    fi.key = 'dir:' + st.relPath;
    fi.isFolder = true;
    fi.name = st.name;
    fi.relPath = st.relPath;
    fi.kind = 'folder';
    fi.syncStatus = 'folder';
    fi.childCount = st.childCount;
    fi.syncedCount = st.syncedCount;
    fi.unsyncedCount = st.unsyncedCount;
    fi.conflictCount = st.conflictCount;
    folderItems.push(fi);
  }

  folderItems.sort((a: WorkspaceItem, b: WorkspaceItem) => a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1);
  fileItems.sort((a: WorkspaceItem, b: WorkspaceItem) => {
    if (sortBy === 'size') {
      if (a.size !== b.size) {
        return b.size - a.size;
      }
    } else if (sortBy === 'time') {
      if (a.updatedAt !== b.updatedAt) {
        return b.updatedAt > a.updatedAt ? 1 : -1;
      }
    }
    return a.name.toLowerCase() < b.name.toLowerCase() ? -1 : 1;
  });

  const merged: WorkspaceItem[] = [];
  for (const f of folderItems) {
    merged.push(f);
  }
  for (const f of fileItems) {
    merged.push(f);
  }
  return merged;
}
