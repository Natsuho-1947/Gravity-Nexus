import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ProjectStore } from '../model/Project';
import { SyncStore } from '../model/Sync';
import { ReliableStore } from '../model/ReliableStore';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // D-021：持久化地基——必须在任何 AppStorage 数据访问之前落位。
    // legacy persistProp 先读旧 persistent_storage，随后 ReliableStore 以 gnx_store.json
    // 为权威覆盖/迁移（写穿透 + fsync，进程被杀/设备重启不丢数据）。
    ProjectStore.initPersistence();
    SyncStore.init();
    ReliableStore.init(this.context);
    // Issue #4：启动即巡检超时——应用关闭期间跨过截止日的项目在此补记系统事件
    ProjectStore.checkOverdue();
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    // Issue #4：回前台重算超时（停留后台跨过截止日/跨午夜的补记入口），
    // 并广播 tick 让可见页面（HomePage @StorageLink @Watch）按新日期刷新列表。
    ProjectStore.checkOverdue();
    AppStorage.setOrCreate<number>('gnx_foreground_tick', Date.now());
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}