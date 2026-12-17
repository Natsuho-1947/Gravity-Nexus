/**
 * Fold S 2in1 桌面状态栏（任务栏托盘）剪贴板快捷面板控制器。
 *
 * - 仅在支持 `@kit.DeskTopExtensionKit` StatusBarManager 的 2in1 设备注册，
 *   其他形态或无受限权限环境静默降级，不阻塞主应用启动；
 * - 左键点击状态栏图标展开 `StatusBarAbility` (`pages/StatusBarPanel`) 查看最近剪贴板。
 */
import { statusBarManager } from '@kit.DeskTopExtensionKit';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ClipboardEntry } from '../net/ClipboardClient';

const DOMAIN = 0x0011;
const TAG = 'GNXStatusBar';

export class StatusBarController {
  private static hostCtx: common.UIAbilityContext | undefined = undefined;
  private static registered: boolean = false;
  private static registering: boolean = false;
  private static whiteIcon: image.PixelMap | null = null;
  private static blackIcon: image.PixelMap | null = null;
  private static lastHoverTips: string = '';
  private static lastTipsUpdateMs: number = 0;

  private static async loadMediaPixelMap(ctx: common.Context, res: Resource): Promise<image.PixelMap> {
    const raw: Uint8Array = await ctx.resourceManager.getMediaContent(res.id);
    const buf: ArrayBuffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
    const src: image.ImageSource = image.createImageSource(buf);
    try {
      return await src.createPixelMap({ desiredSize: { width: 48, height: 48 } });
    } finally {
      try {
        await src.release();
      } catch (e) {
        // ignore release errors
      }
    }
  }

  static buildHoverTips(entry: ClipboardEntry | null): string {
    if (entry === null || entry.text.trim() === '') {
      return 'GNX 剪贴板 · 暂无记录';
    }
    const compact: string = entry.text.replace(/\s+/g, ' ').trim();
    const maxBody: number = 64;
    const body: string = compact.length > maxBody ? compact.substring(0, maxBody) + '…' : compact;
    return 'GNX · ' + body;
  }

  static async register(ctx: common.UIAbilityContext, initialLatest: ClipboardEntry | null): Promise<void> {
    StatusBarController.hostCtx = ctx;
    if (StatusBarController.registered || StatusBarController.registering) {
      return;
    }
    StatusBarController.registering = true;
    try {
      const supported: boolean = await statusBarManager.isStatusBarCapabilitySupported(ctx);
      if (!supported) {
        return;
      }
      const whitePm: image.PixelMap = await StatusBarController.loadMediaPixelMap(ctx, $r('app.media.statusbar_white'));
      const blackPm: image.PixelMap = await StatusBarController.loadMediaPixelMap(ctx, $r('app.media.statusbar_black'));
      StatusBarController.whiteIcon = whitePm;
      StatusBarController.blackIcon = blackPm;

      const hoverTips: string = StatusBarController.buildHoverTips(initialLatest);
      const moduleName: string = ctx.abilityInfo !== undefined ? ctx.abilityInfo.moduleName : 'entry';
      const item: statusBarManager.StatusBarItem = {
        icons: {
          white: whitePm,
          black: blackPm
        },
        quickOperation: {
          title: 'GNX 剪贴板',
          height: 320,
          abilityName: 'StatusBarAbility',
          moduleName: moduleName,
          loadingStatus: false
        },
        hoverTips: hoverTips,
        statusBarGroupMenu: [
          [
            {
              title: '打开 Gravity Nexus',
              menuCode: 'open_gnx_main',
              menuAction: {
                abilityName: 'EntryAbility',
                moduleName: moduleName,
                notifyOnly: false
              }
            }
          ]
        ]
      };
      statusBarManager.addToStatusBar(ctx, item);
      StatusBarController.registered = true;
      StatusBarController.lastHoverTips = hoverTips;
      StatusBarController.lastTipsUpdateMs = Date.now();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'StatusBar registration skipped: %{public}s', JSON.stringify(err));
      StatusBarController.releaseIcons();
    } finally {
      StatusBarController.registering = false;
    }
  }

  static updateHoverTipsFromEntry(entry: ClipboardEntry | null): void {
    const ctx: common.UIAbilityContext | undefined = StatusBarController.hostCtx;
    if (!StatusBarController.registered || ctx === undefined) {
      return;
    }
    const tips: string = StatusBarController.buildHoverTips(entry);
    const now: number = Date.now();
    if (tips === StatusBarController.lastHoverTips || now - StatusBarController.lastTipsUpdateMs < 800) {
      return;
    }
    StatusBarController.lastHoverTips = tips;
    StatusBarController.lastTipsUpdateMs = now;
    statusBarManager.updateStatusBarHoverTips(ctx, tips).catch(() => {
      // 频率限制或窗口状态切换时忽略
    });
  }

  static unregister(ctx: common.UIAbilityContext): void {
    if (StatusBarController.registered) {
      try {
        statusBarManager.removeFromStatusBar(ctx);
      } catch (e) {
        // 窗口不在前台时系统可能拒绝移除，静默忽略
      }
      StatusBarController.registered = false;
    }
    StatusBarController.hostCtx = undefined;
    StatusBarController.releaseIcons();
  }

  private static releaseIcons(): void {
    if (StatusBarController.whiteIcon !== null) {
      StatusBarController.whiteIcon.release().catch(() => {});
      StatusBarController.whiteIcon = null;
    }
    if (StatusBarController.blackIcon !== null) {
      StatusBarController.blackIcon.release().catch(() => {});
      StatusBarController.blackIcon = null;
    }
  }
}
