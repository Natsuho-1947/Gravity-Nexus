import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ProjectStore } from '../model/Project';
import { ScheduleStore, ScheduleProposalStore } from '../model/Schedule';
import { SyncStore } from '../model/Sync';
import { SyncSchema } from '../model/SyncSchema';
import { ReliableStore } from '../model/ReliableStore';
import { ThemeStore } from '../model/ThemeStore';
import { CalendarSync } from '../model/CalendarSync';
import { CalendarSyncNotify } from '../model/CalendarSyncNotify';
import { RealCalendarBridge } from '../model/SystemCalendar';
import { FolderSyncEngine } from '../model/FolderSync';
import { ClipboardSyncEngine } from '../model/ClipboardSync';
import { NoteSyncEngine } from '../model/NoteStore';
import { ClipboardNotifier } from '../model/ClipboardNotifier';
import { StatusBarController } from '../model/StatusBarController';
import { BackgroundKeepAlive } from '../model/BackgroundKeepAlive';
import { WindowCloseController } from '../model/WindowCloseController';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  private mainWindowStage: window.WindowStage | undefined = undefined;
  private windowStageCallback: ((event: window.WindowStageEventType) => void) | undefined = undefined;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // D-021：持久化地基——必须在任何 AppStorage 数据访问之前落位。
    // legacy persistProp 先读旧 persistent_storage，随后 ReliableStore 以 gnx_store.json
    // 为权威覆盖/迁移（写穿透 + fsync，进程被杀/设备重启不丢数据）。
    ProjectStore.initPersistence();
    ScheduleStore.initPersistence();
    ScheduleProposalStore.initPersistence();
    SyncStore.init();
    ThemeStore.initDefaults();
    ReliableStore.init(this.context);
    // Issue #7（Schedule v8 §1）：Schema 三分支——升级走两键批量原子提交
    // （gnx_sync_schema + registryRev=-1，一次落盘）；本地 Schema 高于客户端版本时
    // 暂停同步、禁止自动降级（本地数据读写不受影响）。升级批量写入失败时异常上抛，
    // 启动中止，下次启动重试（状态一致，无两键只提交其一的中间态）。
    const syncAllowed: boolean = SyncSchema.checkOnLaunch();
    AppStorage.setOrCreate<boolean>('gnx_sync_suspended', !syncAllowed);
    // Issue #4：启动即巡检超时——应用关闭期间跨过截止日的项目在此补记系统事件
    ProjectStore.checkOverdue();
    // PR #14 P1-3：日程超时巡检同入口补齐——status='planned' 且 date 已过今天的
    // 日程在此记一次系统 overdue 事件（去重标记持久化，跨重启不重复）
    ScheduleStore.checkOverdue();
    // PR #18：系统日历单向同步——注册写路径触发器并在启动时补一轮
    // （权限未授予时内部静默跳过，GNX 功能不受影响）
    RealCalendarBridge.getInstance().setContext(this.context);
    CalendarSyncNotify.impl = () => {
      CalendarSync.triggerBackground(ScheduleStore.load());
    };
    CalendarSync.triggerBackground(ScheduleStore.load());
    // Phase 4 Slice 3：若已开启同步文件夹，启动时静默排空离线队列并拉取远端变更（离线不报错阻塞）
    WindowCloseController.markForeground();
    AppStorage.setOrCreate<boolean>('gnx_app_in_foreground', true);
    FolderSyncEngine.triggerBackground(this.context);
    // 跨端剪贴板：开启 SSE 低功耗实时通道、2in1 后台 TASK_KEEPING 保活、桌面状态栏托盘与通知 Context
    ClipboardNotifier.setContext(this.context);
    WindowCloseController.setHostContext(this.context);
    StatusBarController.setQuitHandler(() => {
      WindowCloseController.quitApplication().catch(() => {});
    });
    BackgroundKeepAlive.syncWithClipboardSetting(this.context).catch(() => {});
    ClipboardSyncEngine.onAppForeground();
    NoteSyncEngine.onAppForeground();
    StatusBarController.register(this.context, ClipboardSyncEngine.loadState().latest).catch(() => {});
    try {
      const sysDark: boolean = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      AppStorage.setOrCreate<string>('gnx_system_dark', sysDark ? '1' : '0');
      ThemeStore.syncResolvedStates(this.context);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    if (newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ||
      newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) {
      const sysDark: boolean = newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      ThemeStore.handleSystemColorModeChange(sysDark, this.context);
    }
  }

  onDestroy(): void {
    WindowCloseController.detach();
    ClipboardSyncEngine.stopRealtimeSync();
    NoteSyncEngine.stopRealtimeSync();
    StatusBarController.unregister(this.context);
    ClipboardNotifier.setContext(undefined);
    BackgroundKeepAlive.stop(this.context).catch(() => {});
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onNewWant(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    WindowCloseController.restoreToForeground().catch(() => {});
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');
    this.mainWindowStage = windowStage;
    this.windowStageCallback = (event: window.WindowStageEventType): void => {
      if (event === window.WindowStageEventType.SHOWN
        || event === window.WindowStageEventType.ACTIVE
        || event === window.WindowStageEventType.RESUMED) {
        WindowCloseController.markForeground();
        AppStorage.setOrCreate<boolean>('gnx_app_in_foreground', true);
        ClipboardSyncEngine.onWindowFocusGained();
      } else if (event === window.WindowStageEventType.HIDDEN) {
        AppStorage.setOrCreate<boolean>('gnx_app_in_foreground', false);
      }
    };
    try {
      windowStage.on('windowStageEvent', this.windowStageCallback);
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', 'Failed to bind windowStageEvent: %{public}s', JSON.stringify(e));
    }
    WindowCloseController.attach(this.context, windowStage);

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      if (ThemeStore.clipboardSyncEnabled()) {
        ClipboardSyncEngine.ensureReadPermission(this.context, false).catch(() => {});
      } else {
        ClipboardSyncEngine.refreshReadPermissionState().catch(() => {});
      }
      const isDarkSurface: boolean = AppStorage.get<string>('gnx_text_light') === '1';
      WindowCloseController.applyImmersiveDecor(isDarkSurface);
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    WindowCloseController.detach();
    if (this.mainWindowStage !== undefined && this.windowStageCallback !== undefined) {
      try {
        this.mainWindowStage.off('windowStageEvent', this.windowStageCallback);
      } catch (_e) {
        // ignore
      }
    }
    this.mainWindowStage = undefined;
    this.windowStageCallback = undefined;
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    // Issue #4：回前台重算超时（停留后台跨过截止日/跨午夜的补记入口），
    // 并广播 tick 让可见页面（HomePage @StorageLink @Watch）按新日期刷新列表。
    ProjectStore.checkOverdue();
    // PR #14 P1-3：日程超时巡检同入口（回前台跨过 date 的 planned 日程补记）
    ScheduleStore.checkOverdue();
    AppStorage.setOrCreate<number>('gnx_foreground_tick', Date.now());
    // PR #18：回前台补一轮系统日历单向同步（外部删除的事件在此重建）
    CalendarSync.triggerBackground(ScheduleStore.load());
    // Phase 4 Slice 3：若已开启同步文件夹，启动时静默排空离线队列并拉取远端变更（离线不报错阻塞）
    WindowCloseController.markForeground();
    AppStorage.setOrCreate<boolean>('gnx_app_in_foreground', true);
    FolderSyncEngine.triggerBackground(this.context);
    // 跨端剪贴板：开启 SSE 低功耗实时通道、2in1 后台 TASK_KEEPING 保活、桌面状态栏托盘与通知 Context
    ClipboardNotifier.setContext(this.context);
    WindowCloseController.setHostContext(this.context);
    StatusBarController.setQuitHandler(() => {
      WindowCloseController.quitApplication().catch(() => {});
    });
    BackgroundKeepAlive.syncWithClipboardSetting(this.context).catch(() => {});
    ClipboardSyncEngine.onAppForeground();
    NoteSyncEngine.onAppForeground();
    StatusBarController.register(this.context, ClipboardSyncEngine.loadState().latest).catch(() => {});
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    AppStorage.setOrCreate<boolean>('gnx_app_in_foreground', false);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}