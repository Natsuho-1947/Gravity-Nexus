import { hilog } from '@kit.PerformanceAnalysisKit';
import { WorkspaceClient, WorkspaceStatus } from '../net/WorkspaceClient';
import { GlassCard } from '../components/GlassCard';
import { Project, ProjectStore, formatDate, formatShort, parseDate, isSchedule } from '../model/Project';
import { loadProjectsAndSchedules } from '../model/UnifiedTasks';
import { Schedule, ScheduleProposalStore } from '../model/Schedule';

const DOMAIN = 0x0011;
const TAG = 'GNX';

@Component
export struct HomePage {
  onOpenTab: (tab: number) => void = (_: number) => {
  }; // 点击卡片跳转到指定侧栏页（由 Index 注入）
  @State connState: number = 0; // 0 connecting / 1 online / 2 offline
  @State statusName: string = '';
  @State statusPhase: string = '';
  @State statusTime: string = '';
  @State todayProjects: Project[] = []; // 今日行程：今天在排期内的项目
  @State openProjects: Project[] = []; // 待办：尚未结束（进行中 + 未开始）的项目
  @State overdueProjects: Project[] = []; // Issue #4：超时项——已过截止但未点完成（日程/项目）
  @State proposals: Schedule[] = []; // PR #16 收尾：Agent 待审批日程提案（首页「待审批」卡）
  // Issue #4：应用回前台（EntryAbility.onForeground）广播的 tick——
  // 首页停留可见时跨过截止日/跨午夜后，回前台立即按新日期重算超时/行程列表。
  @StorageLink('gnx_foreground_tick') @Watch('onForegroundTick') foregroundTick: number = 0;
  // PR #14 P2-2：数据变更 tick——任意写路径（增删改、下行合并、迁移完成）落盘后
  // 广播；首页挂载期间其他页面/后台同步改了数据，切回首页前列表已是最新
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;

  private onDataTick(): void {
    this.loadProjects();
  }

  private onForegroundTick(): void {
    this.loadProjects();
  }

  aboutToAppear(): void {
    this.refreshStatus();
    this.loadProjects();
  }

  // 首页每次切入都会重建（条件渲染），此时重读最新项目数据保证同步
  private loadProjects(): void {
    ProjectStore.ensureSeeded();
    this.proposals = ScheduleProposalStore.load();
    const today: string = formatDate(new Date());
    // Issue #4：已完成的不再进首页任何列表（只在项目栏(已完成)分组可见）
    // Issue #7 v8 阶段三：合并读——ScheduleStore 日程映射为伪 Project 一并参与
    const visible: Project[] = loadProjectsAndSchedules().filter((p: Project) => !p.hidden && !p.done);
    this.todayProjects = visible.filter((p: Project) => p.startDate <= today && p.endDate >= today);
    this.openProjects = visible.filter((p: Project) => p.endDate >= today);
    // 无截止日期（''）不算超时——与 checkOverdue 排空 endDate 的语义一致（GPT 终审 R4）
    this.overdueProjects = visible.filter((p: Project) => p.endDate !== '' && p.endDate < today);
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

  // PR #16 收尾：待审批摘要——真实数量 + 首条提案名；为空保持占位文案
  private approvalSummary(): string {
    if (this.proposals.length === 0) {
      return '暂无待审批事项';
    }
    const first: Schedule = this.proposals[0];
    const name: string = first.name !== '' ? first.name : '未命名日程';
    if (this.proposals.length === 1) {
      return name;
    }
    return this.proposals.length + ' 项 · ' + name;
  }

  // 待审批卡：与信息位同构，但可点击跳转日程页（tab 14）处理提案
  @Builder
  approvalTile() {
    GlassCard() {
      Column() {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.seal'))
            .fontSize(20)
            .fontColor([$r('app.color.gnx_accent')])
          Text('待审批')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
        }
        Blank()
        Text(this.approvalSummary())
          .fontSize(12)
          .fontColor(this.proposals.length > 0 ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_tertiary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .onClick(() => {
        this.onOpenTab(14);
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

  // 日程/项目角标：单日=日程（金色），跨天=项目
  @Builder
  typeBadge(p: Project) {
    Text(isSchedule(p) ? '日程' : '项目')
      .fontSize(9)
      .fontColor(isSchedule(p) ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_secondary'))
      .padding({ left: 5, right: 5, top: 1, bottom: 1 })
      .borderRadius(6)
      .backgroundColor($r('app.color.gnx_glass_border'))
  }

  // 行程条目：色点 + 名称 + 起止日期
  @Builder
  scheduleRow(p: Project) {
    Row({ space: 10 }) {
      Circle({ width: 10, height: 10 })
        .fill(p.color)
      Text(p.name)
        .fontSize(15)
        .fontColor($r('app.color.gnx_text_primary'))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      this.typeBadge(p)
      Text(isSchedule(p) ? formatShort(p.startDate) : formatShort(p.startDate) + ' ~ ' + formatShort(p.endDate))
        .fontSize(12)
        .fontColor($r('app.color.gnx_text_tertiary'))
    }
    .width('100%')
    .constraintSize({ minHeight: 46 })
    .padding({ left: 12, right: 12 })
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_nav_active_bg'))
  }

  // 今日行程大卡：列出今天的行程，点开跳日历并打开今日详情
  @Builder
  scheduleCard() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.clock'))
            .fontSize(22)
            .fontColor([$r('app.color.gnx_accent')])
          Text('今日行程')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
            .layoutWeight(1)
          Text(this.todayProjects.length > 0 ? this.todayProjects.length + ' 个行程' : '')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .width('100%')

        if (this.todayProjects.length === 0) {
          Text('暂无日程')
            .fontSize(14)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .width('100%')
            .padding({ top: 6, bottom: 6 })
        } else {
          ForEach(this.todayProjects.slice(0, 4), (p: Project) => {
            this.scheduleRow(p)
          }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.endDate + '-' + p.color)
          if (this.todayProjects.length > 4) {
            Text('还有 ' + (this.todayProjects.length - 4) + ' 个行程未展示')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        AppStorage.setOrCreate<string>('gnx_pending_day', formatDate(new Date()));
        this.onOpenTab(2);
      })
    }
  }

  // 待办大卡：列出尚未结束的任务，点开跳项目页
  @Builder
  todoCard() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.list_checkmark'))
            .fontSize(22)
            .fontColor([$r('app.color.gnx_accent')])
          Text('待办任务')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
            .layoutWeight(1)
          Text(this.openProjects.length > 0 ? this.openProjects.length + ' 个任务' : '')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .width('100%')

        if (this.openProjects.length === 0) {
          Text('暂无任务')
            .fontSize(14)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .width('100%')
            .padding({ top: 6, bottom: 6 })
        } else {
          ForEach(this.openProjects.slice(0, 4), (p: Project) => {
            Row({ space: 10 }) {
              Circle({ width: 10, height: 10 })
                .fill(p.color)
              Text(p.name)
                .fontSize(15)
                .fontColor($r('app.color.gnx_text_primary'))
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              this.typeBadge(p)
              Text(p.startDate <= formatDate(new Date()) ? '进行中' : formatShort(p.startDate) + ' 开始')
                .fontSize(12)
                .fontColor($r('app.color.gnx_text_tertiary'))
            }
            .width('100%')
            .constraintSize({ minHeight: 46 })
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .onClick(() => {
              // 条目级分流：日程 → 日程页，项目 → 项目页
              this.onOpenTab(isSchedule(p) ? 14 : 3);
            })
          }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.endDate + '-' + p.color)
          if (this.openProjects.length > 4) {
            Text('还有 ' + (this.openProjects.length - 4) + ' 个任务未展示')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  // Issue #4：超时天数（今天 - 截止日）
  private overdueDays(p: Project): number {
    const diff: number = parseDate(formatDate(new Date())).getTime() - parseDate(p.endDate).getTime();
    return Math.floor(diff / 86400000);
  }

  // Issue #4：超时项卡——到期没点完成的条目（日程/项目）集中提示，点开跳对应页处理
  @Builder
  overdueCard() {
    if (this.overdueProjects.length > 0) {
      GlassCard() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(22)
              .fontColor([$r('app.color.gnx_error')])
            Text('超时项')
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .layoutWeight(1)
            Text(this.overdueProjects.length + ' 个超时')
              .fontSize(12)
              .fontColor($r('app.color.gnx_error'))
          }
          .width('100%')

          ForEach(this.overdueProjects.slice(0, 4), (p: Project) => {
            Row({ space: 10 }) {
              Circle({ width: 10, height: 10 })
                .fill(p.color)
              Text(p.name)
                .fontSize(15)
                .fontColor($r('app.color.gnx_text_primary'))
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              this.typeBadge(p)
              Text(this.overdueDays(p) > 0 ? '超时 ' + this.overdueDays(p) + ' 天' : '今日截止')
                .fontSize(12)
                .fontColor($r('app.color.gnx_error'))
            }
            .width('100%')
            .constraintSize({ minHeight: 46 })
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .onClick(() => {
              // 条目级分流：超时日程 → 日程页，超时项目 → 项目页
              this.onOpenTab(isSchedule(p) ? 14 : 3);
            })
          }, (p: Project) => p.id + '-' + p.name + '-' + p.startDate + '-' + p.endDate + '-' + p.color)
          if (this.overdueProjects.length > 4) {
            Text('还有 ' + (this.overdueProjects.length - 4) + ' 个超时项未展示')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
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

      this.scheduleCard()
      this.todoCard()
      this.overdueCard()

      // 优先级最低的两个信息位：审批在前、后端状态在后
      Row({ space: 12 }) {
        Column() {
          this.approvalTile()
        }
        .layoutWeight(1)

        Column() {
          this.statusTile()
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
