import { hilog } from '@kit.PerformanceAnalysisKit';
import { WorkspaceClient, WorkspaceStatus } from '../net/WorkspaceClient';
import { GlassCard } from '../components/GlassCard';

const DOMAIN = 0x0011;
const TAG = 'GNX';

@Component
export struct HomePage {
  @State connState: number = 0; // 0 connecting / 1 online / 2 offline
  @State statusName: string = '';
  @State statusPhase: string = '';
  @State statusTime: string = '';

  aboutToAppear(): void {
    this.refreshStatus();
  }

  private refreshStatus(): void {
    this.connState = 0;
    this.statusName = '';
    this.statusPhase = '';
    this.statusTime = '';
    WorkspaceClient.fetchStatus()
      .then((status: WorkspaceStatus) => {
        hilog.info(DOMAIN, TAG, 'workspace status fetched: %{public}s', status.serverTime);
        this.connState = 1;
        this.statusName = status.workspaceName + ' · ' + status.version;
        this.statusPhase = status.phase;
        this.statusTime = status.serverTime;
      })
      .catch((err: Error) => {
        hilog.error(DOMAIN, TAG, 'workspace status failed: %{public}s', err.message);
        this.connState = 2;
      });
  }

  @Builder
  statusTile() {
    GlassCard() {
      Column() {
        Row({ space: 8 }) {
          Circle({ width: 8, height: 8 })
            .fill(this.connState === 1 ? $r('app.color.gnx_success') :
              (this.connState === 2 ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary')))
          Text('后端状态')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
        }
        Blank()
        Text(this.connState === 1 ? '已连接' : (this.connState === 2 ? '未连接 · 点击重试' : '连接中…'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.gnx_text_primary'))
        if (this.connState === 1) {
          Text(this.statusName)
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_secondary'))
            .margin({ top: 3 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.statusPhase + ' · ' + this.statusTime)
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .margin({ top: 2 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .height(148)
      .onClick(() => {
        this.refreshStatus();
      })
    }
  }

  @Builder
  infoTile(icon: Resource, title: string, value: string) {
    GlassCard() {
      Column() {
        Row({ space: 8 }) {
          SymbolGlyph(icon)
            .fontSize(20)
            .fontColor([$r('app.color.gnx_accent')])
          Text(title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
        }
        Blank()
        Text(value)
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .height(148)
    }
  }

  build() {
    Column({ space: 12 }) {
      Text('首页')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.gnx_text_primary'))
        .width('100%')
        .margin({ top: 28, bottom: 8 })

      Row({ space: 12 }) {
        Column() {
          this.statusTile()
        }
        .layoutWeight(1)

        Column() {
          this.infoTile($r('sys.symbol.clock'), '今日日程', '暂无日程')
        }
        .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 12 }) {
        Column() {
          this.infoTile($r('sys.symbol.list_checkmark'), '待办任务', '暂无任务')
        }
        .layoutWeight(1)

        Column() {
          this.infoTile($r('sys.symbol.seal'), '待审批', '暂无待审批事项')
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .constraintSize({ maxWidth: 560 })
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
