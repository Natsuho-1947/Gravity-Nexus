import { HomePage } from './HomePage';
import { AgentPage } from './AgentPage';
import { CalendarPage } from './CalendarPage';
import { ProjectsPage } from './ProjectsPage';
import { SchedulePage } from './SchedulePage';
import { NotesPage } from './NotesPage';
import { ScheduledTasksPage } from './ScheduledTasksPage';
import { TeamPage } from './TeamPage';
import { GroupsPage } from './GroupsPage';
import { ModelsPage } from './ModelsPage';
import { OpenClawPage } from './OpenClawPage';
import { SkillsPage } from './SkillsPage';
import { TerminalPage } from './TerminalPage';
import { FilesPage } from './FilesPage';
import { ActivityPage } from './ActivityPage';
import { Project, ProjectStore, isSchedule, bumpDataTick } from '../model/Project';
import { Contact, ContactStore } from '../model/Contact';
import { loadProjectsAndSchedules, runMigrationIfReconciled } from '../model/UnifiedTasks';
import { SyncCoordinator } from '../model/SyncCoordinator';
import { SyncSchema } from '../model/SyncSchema';
import { GNX_ANIM_FAST_MS, pageEnterTransition } from '../components/Motion';

class SearchResult {
  label: string = '';
  kind: string = ''; // '项目' | '联系人'
  tab: number = 0;
  contactId: string = '';

  constructor(label: string, kind: string, tab: number, contactId: string) {
    this.label = label;
    this.kind = kind;
    this.tab = tab;
    this.contactId = contactId;
  }
}

@Entry
@Component
struct Index {
  @State currentTab: number = 0;
  @State sidebarExpanded: boolean = true;
  @State hoveredTab: number = -1;
  @State pressedTab: number = -1;
  @State searchQuery: string = '';
  @State searchProjects: Project[] = [];
  @State searchContacts: Contact[] = [];
  // PR #14 P2-2：数据变更 tick——任意写路径（页面增删改、下行合并、迁移完成）
  // 落盘后广播；侧边栏搜索源（searchProjects）按最新数据重载，解决冷启动异步
  // 同步/迁移完成后搜索仍显示旧数据的问题
  @StorageLink('gnx_data_tick') @Watch('onDataTick') dataTick: number = 0;

  private onDataTick(): void {
    this.searchProjects = loadProjectsAndSchedules();
  }

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    ContactStore.ensureSeeded();
    this.searchProjects = loadProjectsAndSchedules();
    this.searchContacts = ContactStore.load();
    // Issue #7 v8 阶段三 + PR #11 审查修复②：旧式单日日程迁移到 ScheduleStore
    // 必须先完成"下行同步 + 旧 Project 操作有效对账"，再基于最新远端状态执行——
    // 迁移在 downSync 成功（远端状态已知）后进行，否则本轮推迟到下次联网启动
    // （避免旧本地数据迁移出副本后与远端更新形成重复）。
    // PR #11 三轮 P1-1：对账必须"有效"——drainOutbox 的 Promise settle ≠ 投递成功
    // （网络失败 catch 兜底、服务端 conflict 均正常 settle），runMigrationIfReconciled
    // 显式区分 网络失败/未解决冲突/仍有待处理旧 Project 操作，非 RECONCILED 一律
    // 推迟本轮迁移（Outbox 与本地数据保持原样，迁移幂等，下次启动重试）。
    // PR #11 四轮：invalid（协议拒绝）≠ 成功对账（REJECTED，条目隔离保留）；
    // 五轮：状态机上线前的旧版迁移副本与旧版 started 记录均由迁移门经远端登记表
    // 核对（本地 Activity/revision 不足为凭），远端不可达/类型版本不匹配 →
    // 迁移推迟、本地数据保留。
    // 同步暂停（Schema 高于客户端）时迁移一并推迟：无法核对远端状态前不迁移，
    // 恢复兼容客户端后下次启动自然执行（迁移幂等，推迟无副作用）。
    if (SyncSchema.syncSuspended()) {
      return;
    }
    SyncCoordinator.downSync() // PR #14 P1-2：启动时下行同步（协调器统一分发 project/schedule；失败 reject → 迁移推迟）
      .then(() => runMigrationIfReconciled('user')) // 三轮 P1-1 迁移门：有效对账通过才执行迁移
      .then((migrated: boolean) => {
        if (migrated) {
          SyncCoordinator.drainOutbox(); // 迁移产生的 upsert/delete op 补投递（发起即可）
          // PR #14 审查 P3：迁移落盘同样广播 tick，首页/日历等已挂载页面同步刷新
          bumpDataTick();
          this.searchProjects = loadProjectsAndSchedules();
        }
      })
      .catch(() => {
        // 下行失败（离线/服务端不可达）：迁移推迟到下次联网启动
      });
  }

  private searchResults(): SearchResult[] {
    const q: string = this.searchQuery.trim().toLowerCase();
    if (q === '') {
      return [];
    }
    const out: SearchResult[] = [];
    for (const p of this.searchProjects) {
      if (p.name.toLowerCase().indexOf(q) >= 0 || p.desc.toLowerCase().indexOf(q) >= 0) {
        // 日程（单日）与项目（跨天）分属不同页签
        out.push(new SearchResult(p.name, isSchedule(p) ? '日程' : '项目', isSchedule(p) ? 14 : 3, ''));
      }
    }
    for (const c of this.searchContacts) {
      if (c.name.toLowerCase().indexOf(q) >= 0 || c.title.toLowerCase().indexOf(q) >= 0) {
        out.push(new SearchResult(c.name, '联系人', 6, c.id));
      }
    }
    return out.slice(0, 6);
  }

  private openResult(r: SearchResult): void {
    if (r.kind === '联系人') {
      AppStorage.setOrCreate<string>('gnx_pending_contact', r.contactId);
    }
    this.currentTab = r.tab;
    this.searchQuery = '';
  }

  @Builder
  navItem(label: string, iconActive: Resource, iconNormal: Resource, index: number) {
    Row({ space: 10 }) {
      SymbolGlyph(this.currentTab === index ? iconActive : iconNormal)
        .fontSize(20)
        .fontColor([this.currentTab === index ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_secondary')])
        .scale({
          x: this.currentTab === index ? 1.06 : 1,
          y: this.currentTab === index ? 1.06 : 1
        })
        .animation({ duration: GNX_ANIM_FAST_MS, curve: Curve.Smooth })
      if (this.sidebarExpanded) {
        Text(label)
          .fontSize(14)
          .fontWeight(this.currentTab === index ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.currentTab === index ? $r('app.color.gnx_accent') : $r('app.color.gnx_text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height(44)
    .padding({ left: 10, right: 10 })
    .borderRadius(10)
    .backgroundColor(this.currentTab === index
      ? $r('app.color.gnx_nav_active_bg')
      : (this.hoveredTab === index ? $r('app.color.gnx_glass_surface') : Color.Transparent))
    .scale({
      x: this.pressedTab === index ? 0.97 : 1,
      y: this.pressedTab === index ? 0.97 : 1
    })
    .animation({ duration: GNX_ANIM_FAST_MS, curve: Curve.EaseOut })
    .justifyContent(this.sidebarExpanded ? FlexAlign.Start : FlexAlign.Center)
    .onHover((hovered: boolean) => {
      this.hoveredTab = hovered ? index : (this.hoveredTab === index ? -1 : this.hoveredTab);
    })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.pressedTab = index;
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        if (this.pressedTab === index) {
          this.pressedTab = -1;
        }
      }
    })
    .onClick(() => {
      this.currentTab = index;
    })
  }

  @Builder
  navSection(title: string) {
    if (this.sidebarExpanded) {
      Text(title)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.gnx_text_tertiary'))
        .width('100%')
        .maxLines(1)
        .padding({ left: 22, top: 14, bottom: 2 })
    }
  }

  @Builder
  searchBar() {
    if (this.sidebarExpanded) {
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(10)
            .fontColor([$r('app.color.gnx_text_tertiary')])
          TextInput({ placeholder: '搜索项目 / 联系人', text: this.searchQuery })
            .fontSize(14)
            .placeholderFont({ size: 10 })
            .fontColor($r('app.color.gnx_text_primary'))
            .placeholderColor($r('app.color.gnx_text_tertiary'))
            .backgroundColor(Color.Transparent)
            .padding(0)
            .height(28)
            .borderRadius(0)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.searchQuery = v;
            })
        }
        .width('100%')
        .height(28)
        .padding({ left: 8, right: 8 })
        .borderRadius(9)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .alignItems(VerticalAlign.Center)

        if (this.searchQuery.trim() !== '') {
          Scroll() {
            Column({ space: 4 }) {
              ForEach(this.searchResults(), (r: SearchResult) => {
                Row({ space: 8 }) {
                  SymbolGlyph(r.kind === '联系人' ? $r('sys.symbol.person')
                    : (r.kind === '日程' ? $r('sys.symbol.clock') : $r('sys.symbol.rectangle_grid_1x2')))
                    .fontSize(13)
                    .fontColor([$r('app.color.gnx_text_secondary')])
                  Text(r.label)
                    .fontSize(12)
                    .fontColor($r('app.color.gnx_text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(r.kind)
                    .fontSize(9)
                    .fontColor($r('app.color.gnx_text_tertiary'))
                }
                .width('100%')
                .height(32)
                .padding({ left: 10, right: 10 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
                .onClick(() => this.openResult(r))
              }, (r: SearchResult) => r.kind + '-' + r.label + '-' + r.contactId)

              if (this.searchResults().length === 0) {
                Text('无匹配结果')
                  .fontSize(11)
                  .fontColor($r('app.color.gnx_text_tertiary'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 6, bottom: 6 })
              }
            }
            .width('100%')
          }
          .width('100%')
          .constraintSize({ maxHeight: 260 })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 12, bottom: 12 })
    } else {
      Row() {
        SymbolGlyph($r('sys.symbol.magnifyingglass'))
          .fontSize(14)
          .fontColor([$r('app.color.gnx_text_secondary')])
      }
      .width(26)
      .height(26)
      .justifyContent(FlexAlign.Center)
      .borderRadius(13)
      .backgroundColor($r('app.color.gnx_nav_active_bg'))
      .margin({ top: 10 })
      .onClick(() => {
        this.sidebarExpanded = true;
      })
    }
  }

  @Builder
  sidebarHeader() {
    if (this.sidebarExpanded) {
      Row({ space: 10 }) {
        Image($r('app.media.logo'))
          .width(28)
          .height(28)
          .objectFit(ImageFit.Contain)
        Column({ space: 2 }) {
          Text('Gravity Nexus')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.gnx_text_primary'))
          Text('引枢 · GNX')
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 22, bottom: 18 })
    } else {
      Column() {
        Image($r('app.media.logo'))
          .width(30)
          .height(30)
          .objectFit(ImageFit.Contain)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 22, bottom: 18 })
    }
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 180,
          colors: [[$r('app.color.gnx_bg_grad_top'), 0], [$r('app.color.gnx_bg_grad_bottom'), 1]]
        })
      Column() {
        Circle({ width: 360, height: 360 })
          .fill($r('app.color.gnx_blob'))
      }
      .width(720)
      .height(720)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .blur(80)
      .position({ x: '56%', y: -140 })
      .offset({ x: -360, y: 0 })

      Column() {
        Circle({ width: 320, height: 320 })
          .fill($r('app.color.gnx_blob'))
      }
      .width(640)
      .height(640)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .blur(70)
      .position({ x: '62%', y: 80 })
      .offset({ x: -320, y: 0 })

      Row() {
        Column() {
          this.sidebarHeader()
          Divider()
            .color($r('app.color.gnx_separator'))
            .margin({ left: 12, right: 12 })

          this.searchBar()

          Scroll() {
            Column({ space: 4 }) {
              this.navItem('首页', $r('sys.symbol.house_fill'), $r('sys.symbol.house'), 0)

              this.navSection('工作站')
              this.navItem('Agent', $r('sys.symbol.message_fill'), $r('sys.symbol.message'), 1)
              this.navItem('日历', $r('sys.symbol.calendar_fill'), $r('sys.symbol.calendar'), 2)
              this.navItem('日程', $r('sys.symbol.clock_fill'), $r('sys.symbol.clock'), 14)
              this.navItem('项目', $r('sys.symbol.rectangle_grid_1x2'), $r('sys.symbol.rectangle_grid_1x2'), 3)
              this.navItem('笔记', $r('sys.symbol.square_and_pencil'), $r('sys.symbol.square_and_pencil'), 4)
              this.navItem('任务', $r('sys.symbol.timer'), $r('sys.symbol.timer'), 5)
              this.navItem('操作历史', $r('sys.symbol.clock_arrow_2_circlepath_fill'), $r('sys.symbol.clock_arrow_2_circlepath'), 13)

              this.navSection('团队')
              this.navItem('联系人', $r('sys.symbol.person_2_fill'), $r('sys.symbol.person_2'), 6)
              this.navItem('群组', $r('sys.symbol.person_3_fill'), $r('sys.symbol.person_3'), 7)

              this.navSection('资源')
              this.navItem('大模型', $r('sys.symbol.bolt_fill'), $r('sys.symbol.bolt'), 8)
              this.navItem('OpenClaw', $r('sys.symbol.gearshape_fill'), $r('sys.symbol.gearshape'), 9)
              this.navItem('技能', $r('sys.symbol.wand_and_stars'), $r('sys.symbol.wand_and_stars'), 10)
              this.navItem('终端', $r('sys.symbol.doc_plaintext'), $r('sys.symbol.doc_plaintext'), 11)
              this.navItem('文件库', $r('sys.symbol.folder_fill'), $r('sys.symbol.folder'), 12)
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.None)

          Divider()
            .color($r('app.color.gnx_separator'))
            .margin({ left: 12, right: 12 })

          Row() {
            SymbolGlyph(this.sidebarExpanded ? $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
              .fontSize(14)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width('100%')
          .justifyContent(this.sidebarExpanded ? FlexAlign.Start : FlexAlign.Center)
          .padding({ left: 16, right: 16, top: 12, bottom: 16 })
          .onClick(() => {
            this.sidebarExpanded = !this.sidebarExpanded;
          })
        }
        .width(this.sidebarExpanded ? 208 : 64)
        .height('100%')
        .backgroundColor($r('app.color.gnx_sidebar_bg'))
        .backdropBlur(30)
        .animation({ duration: 250, curve: Curve.Smooth })

        Divider()
          .vertical(true)
          .height('100%')
          .color($r('app.color.gnx_separator'))

        if (this.currentTab === 12) {
          Column() {
            FilesPage()
          }
          .layoutWeight(1)
          .height('100%')
          .transition(pageEnterTransition())
        } else {
          Scroll() {
            Column() {
              if (this.currentTab === 0) {
                Column() {
                  HomePage({
                    onOpenTab: (tab: number): void => {
                      this.currentTab = tab;
                    }
                  })
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 1) {
                Column() {
                  AgentPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 2) {
                Column() {
                  CalendarPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 3) {
                Column() {
                  ProjectsPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 14) {
                Column() {
                  // Issue #7 阶段三：日程页切换为独立 Schedule 实体（ScheduleStore），
                  // 侧边栏入口/tab 号/首页与搜索分流保持 PR #8 行为不变
                  SchedulePage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 4) {
                Column() {
                  NotesPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 5) {
                Column() {
                  ScheduledTasksPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 6) {
                Column() {
                  TeamPage()
                }
                .width('100%')
                .height('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 7) {
                Column() {
                  GroupsPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 8) {
                Column() {
                  ModelsPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 9) {
                Column() {
                  OpenClawPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 10) {
                Column() {
                  SkillsPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else if (this.currentTab === 11) {
                Column() {
                  TerminalPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              } else {
                Column() {
                  ActivityPage()
                }
                .width('100%')
                .transition(pageEnterTransition())
              }
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .alignItems(HorizontalAlign.Center)
          }
          .layoutWeight(1)
          .height('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
  }
}
