/**
 * 合规与关于软件（AGC 隐私政策 / 免责声明 / 版本号 / Sync 端配套包导出）。
 *
 * - 隐私政策与 docs/PRIVACY.md（中英双语）保持一致，供首次启动弹层与「设置 → 关于软件」共用；
 * - 同意记录通过 ReliableStore 持久化（KEY_PRIVACY_ACCEPTED_VERSION），升级政策版本时可要求重签；
 * - Sync 端安装包从 rawfile 读取并解压到用户选定目录；若当前 HAP 尚未内置对应平台包，
 *   如实提示用户前往 GitHub 获取，不静默失败。
 */
import { bundleManager, common } from '@kit.AbilityKit';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReliableStore } from './ReliableStore';

const DOMAIN = 0x0011;
const TAG = 'GNXPrivacy';

export const KEY_PRIVACY_ACCEPTED_VERSION: string = 'gnx_privacy_accepted_version';
export const GNX_PRIVACY_VERSION: string = '2026-12-29';
export const GNX_GITHUB_URL: string = 'https://github.com/Natsuho-1947/Gravity-Nexus';
export const GNX_PRIVACY_DOC_URL: string =
  'https://github.com/Natsuho-1947/Gravity-Nexus/blob/main/docs/PRIVACY.md';
export const GNX_ISSUES_URL: string = 'https://github.com/Natsuho-1947/Gravity-Nexus/issues';

export const RAWFILE_SYNC_MACOS: string = 'gnx-sync-macos.zip';
export const RAWFILE_SYNC_WINDOWS: string = 'gnx-sync-windows.zip';

export const PRIVACY_POLICY_SUMMARY: string =
  'Gravity Nexus（引枢）坚持本地优先原则，默认将数据保存在设备沙箱内，不含广告，也不接入第三方统计 SDK。'
  + '仅在您主动开启对应功能时申请网络、目录授权、后台保活、日历、剪贴板或麦克风权限。'
  + '同步与协作数据仅传输至您自行配置或订阅授权的服务端（包括自建 GNX Sync、企业私有节点或官方云端加密同步服务）；'
  + 'AI 对话与授权上下文仅发送至您主动接入的 Agent 服务或自有执行端（如 OpenClaw、官方 Harness，'
  + '或您个人设备上连接的 Antigravity、Codex、DeepSeek Harness 等工具），并遵循对应服务方各自的隐私政策。';

export const PRIVACY_POLICY_TEXT: string =
  '生效日期：2026-12-29\n'
  + '应用包名：Gravity_Nexus.Natsuho.huawei\n\n'
  + '1. 总则\n'
  + 'Gravity Nexus（引枢，以下简称“GNX”）坚持本地优先（Local-First）与用户拥有数据的原则。'
  + '默认将数据保存在设备沙箱内，不含广告，也不接入任何第三方统计分析 SDK。\n\n'
  + '2. 权限与信息说明\n'
  + '• 网络（INTERNET）：仅用于连接您选择并授权的同步服务、AI Agent / Harness 或端侧执行端，以及打开外部链接。\n'
  + '• 持久化目录授权（FILE_ACCESS_PERSIST）：仅用于您主动选择的同步目录及导出 Sync 配套包。\n'
  + '• 后台运行（KEEP_BACKGROUND_RUNNING）：仅在您开启实时同步/剪贴板同步后维持低功耗连接。\n'
  + '• 日历读写（READ_CALENDAR / WRITE_CALENDAR）：仅在您授权后同步至本机专属账户“Gravity Nexus”，不读取或修改其他日历账户。\n'
  + '• 剪贴板读取（READ_PASTEBOARD）：仅在您开启跨端剪贴板同步后读取并同步至您选择的同步服务。\n'
  + '• 麦克风（MICROPHONE）：仅在您点击录音时录制会议音频备忘录。\n\n'
  + '3. 存储与共享\n'
  + '项目、日程、笔记、画板、联系人与设置默认保存在本机应用沙箱内。开启同步或协作功能后，'
  + '数据仅传输至您自行配置或订阅授权的服务端（自建 GNX Sync、企业私有节点或官方云端加密同步服务）；'
  + '接入 AI 功能时，仅您主动发送的对话与授权上下文会转发至您选择的 Agent 服务或自有设备执行端'
  + '（如 OpenClaw、官方订阅 Harness，以及个人设备上授权连接的 Antigravity、Codex、DeepSeek Harness 等），'
  + '第三方服务遵循其各自的隐私政策。我们不会向无关第三方出售或共享您的个人信息。\n\n'
  + '4. 您的权利\n'
  + '您可随时在系统设置中撤回任意权限、在“设置 → 关于软件”重新查看本政策，删除应用内数据或卸载应用以清除本地沙箱数据。\n\n'
  + '5. 联系与完整双语文档\n'
  + '完整中英双语隐私政策见：' + GNX_PRIVACY_DOC_URL + '\n'
  + '项目主页与反馈：' + GNX_ISSUES_URL;

export const DISCLAIMER_TEXT: string =
  '1. 工作空间与数据责任\n'
  + 'GNX 为个人与团队工作空间工具。如使用自建同步节点，服务器地址、HTTPS 证书、访问令牌及重要数据备份由您自行负责；'
  + '如使用企业或官方订阅服务，相关权限与数据策略以对应服务条款为准。\n\n'
  + '2. AI 与自动化提案\n'
  + '如您接入 OpenClaw、官方 Harness 或自有设备上的 Antigravity、Codex、DeepSeek Harness 等 Agent 工具，'
  + '其回复内容、日程提案或任务建议仅供参考。涉及修改日历、覆盖文件或对外发送内容等重要操作时，请务必自行核对确认。\n\n'
  + '3. 配套组件与外部链接\n'
  + '应用内提供的 Sync 端配套包仅供与您自己的设备配套使用；跳转至第三方网页或地图应用后，其内容与隐私规则由对应服务方负责。\n\n'
  + '4. 按“现状”提供\n'
  + '本软件按“现状（AS IS）”提供。因网络波动、第三方网关或模型异常、设备故障、未及时备份或误操作造成的数据损失，开发者不承担连带责任。';

export interface AppVersionInfo {
  versionName: string;
  versionCode: number;
  bundleName: string;
}

export class PrivacyConsentStore {
  static isAccepted(): boolean {
    const saved: string | undefined = AppStorage.get<string>(KEY_PRIVACY_ACCEPTED_VERSION);
    return saved === GNX_PRIVACY_VERSION;
  }

  static accept(): void {
    ReliableStore.setString(KEY_PRIVACY_ACCEPTED_VERSION, GNX_PRIVACY_VERSION);
  }

  static getAppVersionInfo(): AppVersionInfo {
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT
      );
      return {
        versionName: info.versionName !== '' ? info.versionName : '1.0.0',
        versionCode: info.versionCode > 0 ? info.versionCode : 1000000,
        bundleName: info.name !== '' ? info.name : 'Gravity_Nexus.Natsuho.huawei'
      };
    } catch (_err) {
      return {
        versionName: '1.0.0',
        versionCode: 1000000,
        bundleName: 'Gravity_Nexus.Natsuho.huawei'
      };
    }
  }
}

export interface SyncExportResult {
  ok: boolean;
  cancelled: boolean;
  message: string;
}

export class SyncBundleExporter {
  static rawfileNameOf(platform: string): string {
    return platform === 'windows' ? RAWFILE_SYNC_WINDOWS : RAWFILE_SYNC_MACOS;
  }

  static folderNameOf(platform: string): string {
    return platform === 'windows' ? 'GNX-Sync-Windows' : 'GNX-Sync-macOS';
  }

  static platformLabelOf(platform: string): string {
    return platform === 'windows' ? 'Windows 版' : 'macOS 版';
  }

  static async hasBundledPackage(context: common.Context | undefined, platform: string): Promise<boolean> {
    if (context === undefined) {
      return false;
    }
    const target: string = SyncBundleExporter.rawfileNameOf(platform);
    try {
      const files: string[] = await context.resourceManager.getRawFileList('');
      return files.indexOf(target) >= 0;
    } catch (_err) {
      return false;
    }
  }

  static async exportAndExtract(
    context: common.UIAbilityContext | undefined,
    platform: string
  ): Promise<SyncExportResult> {
    const label: string = SyncBundleExporter.platformLabelOf(platform);
    if (context === undefined) {
      return { ok: false, cancelled: false, message: '缺少应用上下文，无法保存安装包' };
    }
    const rawName: string = SyncBundleExporter.rawfileNameOf(platform);
    const bundled: boolean = await SyncBundleExporter.hasBundledPackage(context, platform);
    if (!bundled) {
      return {
        ok: false,
        cancelled: false,
        message: '当前安装包尚未内置 ' + label + ' Sync 压缩包（rawfile/' + rawName + '），请前往 GitHub 获取最新版本'
      };
    }

    let selectedUri: string = '';
    try {
      const viewPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris: string[] = await viewPicker.select(options);
      if (uris.length === 0) {
        return { ok: false, cancelled: true, message: '已取消选择目录' };
      }
      selectedUri = uris[0];
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      return { ok: false, cancelled: false, message: '选择目标文件夹失败：' + String(e.message) };
    }

    let basePath: string = '';
    try {
      basePath = new fileUri.FileUri(selectedUri).path;
    } catch (_err) {
      basePath = '';
    }
    if (basePath === '') {
      return { ok: false, cancelled: false, message: '无法解析所选目录路径，请改选本地可见文件夹' };
    }

    const tmpZipPath: string = context.cacheDir + '/_' + rawName;
    const targetDir: string = basePath.endsWith('/')
      ? basePath + SyncBundleExporter.folderNameOf(platform)
      : basePath + '/' + SyncBundleExporter.folderNameOf(platform);

    let fileFd: number = -1;
    try {
      const bytes: Uint8Array = await context.resourceManager.getRawFileContent(rawName);
      const file: fs.File = fs.openSync(
        tmpZipPath,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC
      );
      fileFd = file.fd;
      const buf: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      fs.writeSync(fileFd, buf);
      fs.fsyncSync(fileFd);
      fs.closeSync(fileFd);
      fileFd = -1;

      if (!fs.accessSync(targetDir)) {
        fs.mkdirSync(targetDir, true);
      }
      await zlib.decompressFile(tmpZipPath, targetDir, {});
      hilog.info(DOMAIN, TAG, 'extracted %{public}s to %{public}s', rawName, targetDir);
      return {
        ok: true,
        cancelled: false,
        message: '已解压 ' + label + ' Sync 端到：' + targetDir
      };
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'sync bundle export failed: code=%{public}s msg=%{public}s',
        String(e.code), String(e.message));
      return {
        ok: false,
        cancelled: false,
        message: '解压保存失败：' + String(e.message)
      };
    } finally {
      if (fileFd >= 0) {
        try {
          fs.closeSync(fileFd);
        } catch (_e) {
          // ignore close error
        }
      }
      try {
        if (fs.accessSync(tmpZipPath)) {
          fs.unlinkSync(tmpZipPath);
        }
      } catch (_e) {
        // ignore cleanup error
      }
    }
  }
}
