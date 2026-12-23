/**
 * 笔记音频附件服务：
 * - 导入本地录音文件（DocumentViewPicker 流式复制到应用沙箱 `filesDir/note_audio/`，零 OOM）
 * - 应用内麦克风录音（AVRecorder AAC/M4A + 运行时 `ohos.permission.MICROPHONE` 授权）
 * - 内联播放（AVPlayer fdSrc + 进度条拖动防抖 + 安全释放）
 * - 后台分片上传/按需拉取（复用 StorageClientChunked / StorageClient，自动与 Mac 文件库同步）
 */
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { FileStream } from '../net/FilePickerBridge';
import { DownloadResult, FileMeta, StorageClient, StorageClientChunked } from '../net/StorageClient';
import {
  AUDIO_MAX_BYTES,
  AUDIO_SUPPORTED_EXTS,
  audioFileExt,
  isSupportedAudioName,
  newAudioAttachment,
  newAudioAttachmentId,
  NoteAudioAttachment
} from './NoteRichText';

const AUDIO_DIR_NAME: string = 'note_audio';
const COPY_CHUNK_BYTES: number = 256 * 1024;

function ensureAudioDir(context: common.Context): string {
  const dirPath: string = context.filesDir + '/' + AUDIO_DIR_NAME;
  try {
    if (!fileIo.accessSync(dirPath)) {
      fileIo.mkdirSync(dirPath, true);
    }
  } catch (_e) {
    try {
      fileIo.mkdirSync(dirPath, true);
    } catch (_e2) {
      // ignore if already exists
    }
  }
  return dirPath;
}

function decodeUriFileName(uri: string): string {
  const slashIdx: number = uri.lastIndexOf('/');
  const raw: string = slashIdx >= 0 ? uri.substring(slashIdx + 1) : uri;
  try {
    return decodeURIComponent(raw);
  } catch (_e) {
    return raw;
  }
}

function makeRecordingDisplayName(): string {
  const d: Date = new Date();
  const mm: string = d.getMonth() + 1 < 10 ? ('0' + String(d.getMonth() + 1)) : String(d.getMonth() + 1);
  const dd: string = d.getDate() < 10 ? ('0' + String(d.getDate())) : String(d.getDate());
  const hh: string = d.getHours() < 10 ? ('0' + String(d.getHours())) : String(d.getHours());
  const mi: string = d.getMinutes() < 10 ? ('0' + String(d.getMinutes())) : String(d.getMinutes());
  const ss: string = d.getSeconds() < 10 ? ('0' + String(d.getSeconds())) : String(d.getSeconds());
  return '会议录音_' + mm + dd + '_' + hh + mi + ss + '.m4a';
}

export class NoteAudioService {
  static async requestMicrophonePermission(context: common.Context | undefined): Promise<boolean> {
    if (context === undefined) {
      return false;
    }
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    const perms: Array<Permissions> = ['ohos.permission.MICROPHONE'];
    try {
      const result = await atManager.requestPermissionsFromUser(context as common.UIAbilityContext, perms);
      if (result.authResults.length > 0 && result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        return true;
      }
      return false;
    } catch (_e) {
      return false;
    }
  }

  static fileExists(path: string | undefined): boolean {
    if (path === undefined || path.trim() === '') {
      return false;
    }
    try {
      return fileIo.accessSync(path);
    } catch (_e) {
      return false;
    }
  }

  static removeLocalCache(path: string | undefined): void {
    if (path === undefined || path.trim() === '') {
      return;
    }
    try {
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (_e) {
      // ignore
    }
  }

  static async importAudioFile(context: common.Context | undefined): Promise<NoteAudioAttachment | null> {
    if (context === undefined) {
      throw new Error('无法获取应用上下文');
    }
    const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = AUDIO_SUPPORTED_EXTS.slice();
    const uris: string[] = await viewPicker.select(options);
    if (uris.length === 0) {
      return null;
    }
    const uri: string = uris[0];
    const displayName: string = decodeUriFileName(uri);
    if (!isSupportedAudioName(displayName)) {
      throw new Error('暂不支持该音频格式，请选择 m4a / mp3 / wav / aac / ogg / flac / amr 文件');
    }
    const ext: string = audioFileExt(displayName);
    const attId: string = newAudioAttachmentId();
    const dirPath: string = ensureAudioDir(context);
    const destPath: string = dirPath + '/' + attId + (ext === '' ? '.m4a' : ext);

    let srcFile: fileIo.File | null = null;
    let dstFile: fileIo.File | null = null;
    let totalSize: number = 0;
    try {
      srcFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat: fileIo.Stat = fileIo.statSync(srcFile.fd);
      if (stat.size <= 0) {
        throw new Error('所选音频文件为空');
      }
      if (stat.size > AUDIO_MAX_BYTES) {
        throw new Error('音频文件超过 64MB 上限');
      }
      totalSize = stat.size;
      dstFile = fileIo.openSync(destPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      const buffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
      let offset: number = 0;
      while (offset < totalSize) {
        const readLen: number = Math.min(COPY_CHUNK_BYTES, totalSize - offset);
        const bytesRead: number = fileIo.readSync(srcFile.fd, buffer, { offset: offset, length: readLen });
        if (bytesRead <= 0) {
          break;
        }
        fileIo.writeSync(dstFile.fd, buffer, { offset: offset, length: bytesRead });
        offset += bytesRead;
      }
    } catch (err) {
      NoteAudioService.removeLocalCache(destPath);
      const msg: string = (err as Error).message !== undefined && (err as Error).message !== ''
        ? (err as Error).message
        : '导入音频文件失败';
      throw new Error(msg);
    } finally {
      if (srcFile !== null) {
        try {
          fileIo.closeSync(srcFile);
        } catch (_e) {
          // ignore
        }
      }
      if (dstFile !== null) {
        try {
          fileIo.closeSync(dstFile);
        } catch (_e) {
          // ignore
        }
      }
    }
    return newAudioAttachment(attId, displayName, totalSize, 0, destPath);
  }

  static async uploadAttachmentToServer(att: NoteAudioAttachment): Promise<FileMeta> {
    if (att.localPath === undefined || !NoteAudioService.fileExists(att.localPath)) {
      throw new Error('本地音频缓存不存在，无法上传');
    }
    let fd: number = -1;
    let stream: FileStream | null = null;
    try {
      const f: fileIo.File = fileIo.openSync(att.localPath, fileIo.OpenMode.READ_ONLY);
      fd = f.fd;
      const stat: fileIo.Stat = fileIo.statSync(fd);
      stream = new FileStream(fd, att.name, stat.size);
      stream.mimeType = att.mime;
      fd = -1;
      const meta: FileMeta = await StorageClientChunked.uploadStream(stream);
      return meta;
    } finally {
      if (stream !== null) {
        await stream.close();
      } else if (fd >= 0) {
        try {
          fileIo.closeSync(fd);
        } catch (_e) {
          // ignore
        }
      }
    }
  }

  static async ensureLocalAudioPath(context: common.Context | undefined, att: NoteAudioAttachment): Promise<string> {
    if (att.localPath !== undefined && NoteAudioService.fileExists(att.localPath)) {
      return att.localPath;
    }
    if (context === undefined) {
      throw new Error('无法获取应用上下文');
    }
    if (att.remoteFileId === undefined || att.remoteFileId.trim() === '') {
      throw new Error('本地音频已丢失且尚未同步到云端');
    }
    const downloaded: DownloadResult = await StorageClient.download(att.remoteFileId);
    const ext: string = audioFileExt(att.name);
    const dirPath: string = ensureAudioDir(context);
    const destPath: string = dirPath + '/' + att.id + (ext === '' ? '.m4a' : ext);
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
}

export interface AudioPlayerListener {
  onStateChange: (attachmentId: string, state: string) => void;
  onProgress: (attachmentId: string, currentMs: number, durationMs: number) => void;
  onError: (attachmentId: string, message: string) => void;
}

export class NoteAudioPlayer {
  private avPlayer: media.AVPlayer | undefined = undefined;
  private openFile: fileIo.File | undefined = undefined;
  private activeId: string = '';
  private durationMs: number = 0;
  private isSeeking: boolean = false;
  private listener: AudioPlayerListener | null = null;

  setListener(listener: AudioPlayerListener | null): void {
    this.listener = listener;
  }

  currentAttachmentId(): string {
    return this.activeId;
  }

  async playLocalFile(attachmentId: string, localPath: string): Promise<void> {
    await this.stopAndRelease();
    this.activeId = attachmentId;
    this.durationMs = 0;
    this.isSeeking = false;

    const file: fileIo.File = fileIo.openSync(localPath, fileIo.OpenMode.READ_ONLY);
    this.openFile = file;
    const stat: fileIo.Stat = fileIo.statSync(file.fd);
    const player: media.AVPlayer = await media.createAVPlayer();
    this.avPlayer = player;

    player.on('stateChange', (state: string) => {
      if (this.avPlayer !== player) {
        return;
      }
      if (this.listener !== null) {
        this.listener.onStateChange(this.activeId, state);
      }
      if (state === 'initialized') {
        player.prepare().catch((err: BusinessError) => {
          this.reportError(err.message !== '' ? err.message : '音频准备失败');
        });
      } else if (state === 'prepared') {
        if (player.duration > 0) {
          this.durationMs = player.duration;
        }
        player.play().catch((err: BusinessError) => {
          this.reportError(err.message !== '' ? err.message : '音频播放失败');
        });
      }
    });

    player.on('durationUpdate', (duration: number) => {
      if (this.avPlayer !== player) {
        return;
      }
      if (duration > 0) {
        this.durationMs = duration;
        if (this.listener !== null) {
          this.listener.onProgress(this.activeId, Math.max(0, player.currentTime), this.durationMs);
        }
      }
    });

    player.on('timeUpdate', (time: number) => {
      if (this.avPlayer !== player || this.isSeeking) {
        return;
      }
      if (this.listener !== null) {
        this.listener.onProgress(this.activeId, Math.max(0, time), this.durationMs);
      }
    });

    player.on('seekDone', (seekDoneTime: number) => {
      if (this.avPlayer !== player) {
        return;
      }
      this.isSeeking = false;
      if (this.listener !== null) {
        this.listener.onProgress(this.activeId, Math.max(0, seekDoneTime), this.durationMs);
      }
    });

    player.on('error', (err: BusinessError) => {
      if (this.avPlayer !== player) {
        return;
      }
      this.reportError(err.message !== '' ? err.message : ('播放出错 (' + String(err.code) + ')'));
    });

    const fdSrc: media.AVFileDescriptor = {
      fd: file.fd,
      offset: 0,
      length: stat.size
    };
    player.fdSrc = fdSrc;
  }

  private reportError(msg: string): void {
    const id: string = this.activeId;
    if (this.listener !== null) {
      this.listener.onError(id, msg);
    }
  }

  pause(): void {
    if (this.avPlayer !== undefined && this.avPlayer.state === 'playing') {
      this.avPlayer.pause().catch(() => {
        // ignore
      });
    }
  }

  resume(): void {
    if (this.avPlayer !== undefined &&
      (this.avPlayer.state === 'paused' || this.avPlayer.state === 'prepared' || this.avPlayer.state === 'completed')) {
      this.avPlayer.play().catch(() => {
        // ignore
      });
    }
  }

  seekToMs(targetMs: number): void {
    if (this.avPlayer === undefined) {
      return;
    }
    const st: string = this.avPlayer.state;
    if (st !== 'prepared' && st !== 'playing' && st !== 'paused' && st !== 'completed') {
      return;
    }
    const clamped: number = Math.max(0, this.durationMs > 0 ? Math.min(this.durationMs, Math.round(targetMs)) : Math.round(targetMs));
    this.isSeeking = true;
    this.avPlayer.seek(clamped, media.SeekMode.SEEK_PREV_SYNC);
  }

  async stopAndRelease(): Promise<void> {
    const player: media.AVPlayer | undefined = this.avPlayer;
    const f: fileIo.File | undefined = this.openFile;
    this.avPlayer = undefined;
    this.openFile = undefined;
    this.activeId = '';
    this.durationMs = 0;
    this.isSeeking = false;

    if (player !== undefined) {
      try {
        await player.release();
      } catch (_e) {
        // ignore
      }
    }
    if (f !== undefined) {
      try {
        fileIo.closeSync(f);
      } catch (_e) {
        // ignore
      }
    }
  }
}

export class NoteAudioRecorder {
  private avRecorder: media.AVRecorder | undefined = undefined;
  private outFile: fileIo.File | undefined = undefined;
  private currentId: string = '';
  private currentName: string = '';
  private currentPath: string = '';
  private startedAtMs: number = 0;
  private pausedAccumMs: number = 0;
  private pausedAtMs: number = 0;
  private recordingState: string = 'idle'; // 'idle' | 'recording' | 'paused'

  state(): string {
    return this.recordingState;
  }

  elapsedSeconds(): number {
    if (this.recordingState === 'idle') {
      return 0;
    }
    const endMs: number = this.recordingState === 'paused' ? this.pausedAtMs : Date.now();
    return Math.max(0, Math.floor((endMs - this.startedAtMs - this.pausedAccumMs) / 1000));
  }

  async start(context: common.Context | undefined): Promise<void> {
    if (this.recordingState !== 'idle') {
      return;
    }
    if (context === undefined) {
      throw new Error('无法获取应用上下文');
    }
    const granted: boolean = await NoteAudioService.requestMicrophonePermission(context);
    if (!granted) {
      throw new Error('未授予麦克风权限，请在系统设置中开启后重试');
    }
    const attId: string = newAudioAttachmentId();
    const displayName: string = makeRecordingDisplayName();
    const dirPath: string = ensureAudioDir(context);
    const outPath: string = dirPath + '/' + attId + '.m4a';

    let file: fileIo.File | undefined = undefined;
    let recorder: media.AVRecorder | undefined = undefined;
    try {
      file = fileIo.openSync(outPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      recorder = await media.createAVRecorder();
      const profile: media.AVRecorderProfile = {
        audioBitrate: 64000,
        audioChannels: 1,
        audioCodec: media.CodecMimeType.AUDIO_AAC,
        audioSampleRate: 44100,
        fileFormat: media.ContainerFormatType.CFT_MPEG_4A
      };
      const config: media.AVRecorderConfig = {
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: profile,
        url: 'fd://' + file.fd.toString()
      };
      await recorder.prepare(config);
      await recorder.start();

      this.avRecorder = recorder;
      this.outFile = file;
      this.currentId = attId;
      this.currentName = displayName;
      this.currentPath = outPath;
      this.startedAtMs = Date.now();
      this.pausedAccumMs = 0;
      this.pausedAtMs = 0;
      this.recordingState = 'recording';
    } catch (err) {
      if (recorder !== undefined) {
        try {
          await recorder.release();
        } catch (_e) {
          // ignore
        }
      }
      if (file !== undefined) {
        try {
          fileIo.closeSync(file);
        } catch (_e) {
          // ignore
        }
      }
      NoteAudioService.removeLocalCache(outPath);
      const bErr: BusinessError = err as BusinessError;
      throw new Error(bErr.message !== '' ? bErr.message : '启动录音失败');
    }
  }

  async pause(): Promise<void> {
    if (this.avRecorder === undefined || this.recordingState !== 'recording') {
      return;
    }
    await this.avRecorder.pause();
    this.pausedAtMs = Date.now();
    this.recordingState = 'paused';
  }

  async resume(): Promise<void> {
    if (this.avRecorder === undefined || this.recordingState !== 'paused') {
      return;
    }
    await this.avRecorder.resume();
    this.pausedAccumMs += Math.max(0, Date.now() - this.pausedAtMs);
    this.pausedAtMs = 0;
    this.recordingState = 'recording';
  }

  async stopAndSave(): Promise<NoteAudioAttachment | null> {
    if (this.recordingState === 'idle') {
      return null;
    }
    const durSec: number = Math.max(1, this.elapsedSeconds());
    const id: string = this.currentId;
    const name: string = this.currentName;
    const path: string = this.currentPath;
    await this.releaseRecorder();

    let size: number = 0;
    try {
      const stat: fileIo.Stat = fileIo.statSync(path);
      size = stat.size;
    } catch (_e) {
      size = 0;
    }
    if (size <= 0) {
      NoteAudioService.removeLocalCache(path);
      throw new Error('录音文件为空，未保存');
    }
    return newAudioAttachment(id, name, size, durSec, path);
  }

  async cancel(): Promise<void> {
    const path: string = this.currentPath;
    await this.releaseRecorder();
    NoteAudioService.removeLocalCache(path);
  }

  private async releaseRecorder(): Promise<void> {
    const recorder: media.AVRecorder | undefined = this.avRecorder;
    const file: fileIo.File | undefined = this.outFile;
    this.avRecorder = undefined;
    this.outFile = undefined;
    this.currentId = '';
    this.currentName = '';
    this.currentPath = '';
    this.startedAtMs = 0;
    this.pausedAccumMs = 0;
    this.pausedAtMs = 0;
    this.recordingState = 'idle';

    if (recorder !== undefined) {
      try {
        await recorder.stop();
      } catch (_e) {
        // ignore if already stopped
      }
      try {
        await recorder.reset();
      } catch (_e) {
        // ignore
      }
      try {
        await recorder.release();
      } catch (_e) {
        // ignore
      }
    }
    if (file !== undefined) {
      try {
        fileIo.closeSync(file);
      } catch (_e) {
        // ignore
      }
    }
  }
}
