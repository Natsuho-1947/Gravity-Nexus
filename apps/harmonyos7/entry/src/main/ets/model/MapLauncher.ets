/**
 * PR #19（Phase 3）：地点 → 地图应用跳转的独立桥接层。
 *
 * 设计：
 * - 构造标准 `geo:` URI（`geo:0,0?q=<地点>`），经 Want 隐式启动系统地图/花瓣地图
 *   （action='ohos.want.action.viewData'）。不绑定具体地图应用，交给系统解析。
 * - 全部异常安全降级：空地点 / 无可用地图应用 / 用户取消 / 参数异常 → 返回结构化
 *   结果，页面仅提示，不崩溃、不阻塞。
 * - 测试通过 MapLauncherHook 注入启动实现（ohosTest 无系统地图也能稳定覆盖）。
 */

import { common, Want } from '@kit.AbilityKit';
import { petalMaps } from '@kit.MapKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'GNX';

// 跳转结果：ok=false 时 reason 说明降级原因（''|'empty'|'noApp'|'invalid'|'error'）
export class MapLaunchResult {
  ok: boolean = false;
  reason: string = '';
  uri: string = '';

  constructor(ok: boolean, reason: string, uri: string) {
    this.ok = ok;
    this.reason = reason;
    this.uri = uri;
  }
}

// 启动器抽象：返回 true=已成功拉起，false=系统无可用应用
export class MapLauncherHook {
  static impl: ((uri: string) => Promise<boolean>) | null = null;
}

// 构造 Petal Maps 文本搜索 URI；空串/仅空白返回 ''。
// 实测（Fold S）：系统装有 com.huawei.hmos.maps.app（Petal Maps），其 skills 声明
// scheme='maps' + host='textSearch' + action='ohos.want.action.viewData'；
// Android 式 geo: URI 在该设备无接收方（16000019），故改用官方 maps:// 链接。
export const PETAL_MAPS_BUNDLE: string = 'com.huawei.hmos.maps.app';
export const PETAL_MAPS_ABILITY: string = 'EntryAbility';

export function buildMapUri(location: string): string {
  const trimmed: string = location.trim();
  if (trimmed === '') {
    return '';
  }
  return 'maps://textSearch?query=' + encodeURIComponent(trimmed);
}

export class MapLauncher {
  // 打开地图：先构造 URI，再经启动器拉起；任何失败都返回降级结果
  static async open(location: string, context: common.UIAbilityContext | null | undefined): Promise<MapLaunchResult> {
    const uri: string = buildMapUri(location);
    if (uri === '') {
      return new MapLaunchResult(false, 'empty', '');
    }
    try {
      let launched: boolean = false;
      if (MapLauncherHook.impl !== null) {
        launched = await MapLauncherHook.impl(uri);
      } else {
        if (context === null || context === undefined) {
          return new MapLaunchResult(false, 'invalid', uri);
        }
        // 官方首选：Map Kit petalMaps.openMapTextSearch（按地点名称搜索并展示）
        const keyword: string = location.trim();
        try {
          const params: petalMaps.TextSearchParams = { destinationName: keyword };
          await petalMaps.openMapTextSearch(context, params);
          launched = true;
        } catch (sdkErr) {
          hilog.warn(DOMAIN, TAG, 'petalMaps.openMapTextSearch failed: %{public}s', JSON.stringify(sdkErr));
          // 兜底：显式拉起 Petal Maps 并附带 maps:// 链接
          try {
            const explicit: Want = {
              bundleName: PETAL_MAPS_BUNDLE,
              abilityName: PETAL_MAPS_ABILITY,
              action: 'ohos.want.action.viewData',
              uri: uri
            };
            await context.startAbility(explicit);
            launched = true;
          } catch (fallbackErr) {
            const implicit: Want = {
              action: 'ohos.want.action.viewData',
              uri: uri
            };
            await context.startAbility(implicit);
            launched = true;
          }
        }
      }
      return new MapLaunchResult(launched, launched ? '' : 'noApp', uri);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      // 16000001/16000002/16000019：目标 ability 不存在或参数不匹配 → 无可用地图（Fold S 实测 16000019）
      const noApp: boolean = e.code === 16000001 || e.code === 16000002 || e.code === 16000019;
      hilog.warn(DOMAIN, TAG, 'map launch failed: %{public}d %{public}s', e.code, e.message);
      return new MapLaunchResult(false, noApp ? 'noApp' : 'error', uri);
    }
  }

  // 降级文案（UI 直接展示）
  static messageOf(result: MapLaunchResult): string {
    if (result.ok) {
      return '已打开地图';
    }
    if (result.reason === 'empty') {
      return '未设置地点';
    }
    if (result.reason === 'noApp') {
      return '未找到可用的地图应用';
    }
    if (result.reason === 'invalid') {
      return '无法打开地图（缺少运行上下文）';
    }
    return '打开地图失败，请稍后重试';
  }
}
