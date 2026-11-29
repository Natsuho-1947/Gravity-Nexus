import { GlassCard } from '../components/GlassCard';
import { Project, ProjectStore, parseDate, formatDate, formatShort, ccLabel, ccSentLabel, PRESET_COLORS } from '../model/Project';
import { Contact, ContactStore } from '../model/Contact';

@Component
export struct ProjectsPage {
  @State projects: Project[] = [];
  @State contacts: Contact[] = [];
  @State showForm: boolean = false;
  @State newName: string = '';
  @State newDesc: string = '';
  @State newColor: string = '#B8860B';
  @State newStart: string = '';
  @State newEnd: string = '';
  @State expandedId: string = ''; // 展开设置的项目卡
  @State ccPickerId: string = ''; // 正在打开抄送下拉的项目

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
    this.refresh();
  }

  private refresh(): void {
    this.projects = ProjectStore.load();
  }

  // 修改单个项目并保存刷新
  private mutateProject(id: string, mutate: (p: Project) => void): void {
    const list: Project[] = ProjectStore.load();
    for (const p of list) {
      if (p.id === id) {
        mutate(p);
      }
    }
    ProjectStore.save(list);
    this.refresh();
  }

  private changeProjectColor(id: string, color: string): void {
    this.mutateProject(id, (p: Project) => {
      p.color = color;
    });
  }

  private setHidden(id: string, hidden: boolean): void {
    this.mutateProject(id, (p: Project) => {
      p.hidden = hidden;
    });
  }

  private pickProjectDate(p: Project, isStart: boolean): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: parseDate(isStart ? p.startDate : p.endDate),
      onDateAccept: (value: Date) => {
        const s: string = formatDate(value);
        this.mutateProject(p.id, (t: Project) => {
          if (isStart) {
            t.startDate = s;
            if (t.endDate < s) {
              t.endDate = s;
            }
          } else {
            t.endDate = s;
            if (s < t.startDate) {
              t.startDate = s;
            }
          }
        });
      }
    });
  }

  // 抄送多选：加入/移除联系人
  private toggleCc(p: Project, name: string): void {
    this.mutateProject(p.id, (t: Project) => {
      const idx: number = t.cc.indexOf(name);
      if (idx >= 0) {
        t.cc.splice(idx, 1);
      } else {
        t.cc.push(name);
      }
    });
  }

  // 收纳卡片：新勾选的抄送目标自动发送（并入 ccSent 锁定，不可撤回；可再追加新人）
  private collapseCard(p: Project): void {
    const fresh: string[] = [];
    for (const name of p.cc) {
      if (p.ccSent.indexOf(name) < 0) {
        fresh.push(name);
      }
    }
    if (fresh.length > 0) {
      this.mutateProject(p.id, (t: Project) => {
        t.ccSent = t.ccSent.concat(fresh);
        t.cc = [];
      });
    }
    this.ccPickerId = '';
    this.expandedId = '';
  }

  private removeProject(id: string): void {
    const list: Project[] = ProjectStore.load().filter((p: Project) => p.id !== id);
    if (this.expandedId === id) {
      this.expandedId = '';
    }
    ProjectStore.save(list);
    this.refresh();
  }

  // 删除前二次确认，防止误删
  private confirmRemove(p: Project): void {
    this.getUIContext().showAlertDialog({
      title: '删除项目',
      message: '确定删除「' + p.name + '」吗？删除后不可恢复。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.gnx_accent'),
        action: () => {
          this.removeProject(p.id);
        }
      }
    });
  }

  private addProject(): void {
    if (this.newName.trim() === '' || this.newStart === '' || this.newEnd === '') {
      return;
    }
    if (this.newEnd < this.newStart) {
      return;
    }
    const list: Project[] = ProjectStore.load();
    list.push(new Project('p-' + Date.now().toString(), this.newName.trim(), this.newDesc.trim(),
      this.newColor, this.newStart, this.newEnd, false, [], [], false));
    ProjectStore.save(list);
    this.newName = '';
    this.newDesc = '';
    this.newStart = '';
    this.newEnd = '';
    this.showForm = false;
    this.refresh();
  }

  private pickDate(isStart: boolean): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2024, 0, 1),
      end: new Date(2030, 11, 31),
      selected: new Date(),
      onDateAccept: (value: Date) => {
        const s: string = formatDate(value);
        if (isStart) {
          this.newStart = s;
          if (this.newEnd !== '' && this.newEnd < s) {
            this.newEnd = s;
          }
        } else {
          this.newEnd = s;
          if (this.newStart !== '' && s < this.newStart) {
            this.newStart = s;
          }
        }
      }
    });
  }

  // 大卡：紧凑态点开展开设置（与日历任务栏同款操作，尺寸更大）
  @Builder
  projectCard(p: Project) {
    GlassCard() {
      if (this.expandedId === p.id) {
        this.expandedCard(p)
      } else {
        this.collapsedCard(p)
      }
    }
  }

  // 紧凑态：色条 + 名称 + 徽章 + 内容 + 日期，整卡点击展开
  @Builder
  collapsedCard(p: Project) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Column()
          .width(4)
          .height(52)
          .borderRadius(2)
          .backgroundColor(p.color)
        Column({ space: 5 }) {
          Row({ space: 8 }) {
            Text(p.name)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (p.byAgent) {
              Text('Agent 分配')
                .fontSize(9)
                .fontColor($r('app.color.gnx_accent'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
            }
            if (p.ccSent.length > 0) {
              Row({ space: 3 }) {
                SymbolGlyph($r('sys.symbol.paperplane'))
                  .fontSize(9)
                  .fontColor([$r('app.color.gnx_accent')])
                Text('已抄送')
                  .fontSize(9)
                  .fontColor($r('app.color.gnx_accent'))
              }
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
            }
            if (p.hidden) {
              Text('已隐藏')
                .fontSize(9)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
            }
          }
          .width('100%')

          if (p.desc !== '') {
            Text(p.desc)
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_secondary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          Text(formatShort(p.startDate) + ' – ' + formatShort(p.endDate)
            + (p.cc.length > 0 ? ' · 抄送：' + ccLabel(p)
              : (p.ccSent.length > 0 ? ' · 已抄送：' + ccSentLabel(p) : '')))
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(12)
          .fontColor([$r('app.color.gnx_text_tertiary')])
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .onClick(() => {
      this.expandedId = p.id;
    })
  }

  // 展开态：颜色 / 名称 / 内容 / 日期 / 抄送 / 隐藏 / 删除
  @Builder
  expandedCard(p: Project) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Column()
          .width(4)
          .height(44)
          .borderRadius(2)
          .backgroundColor(p.color)
        Row({ space: 8 }) {
          Text(p.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (p.byAgent) {
            Text('Agent 分配')
              .fontSize(9)
              .fontColor($r('app.color.gnx_accent'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
          }
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_up'))
              .fontSize(13)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width(28)
          .height(28)
          .justifyContent(FlexAlign.Center)
          .borderRadius(14)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            this.collapseCard(p);
          })
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')

      Row({ space: 8 }) {
        ForEach(PRESET_COLORS, (c: string) => {
          Stack() {
            Circle({ width: 18, height: 18 })
              .fill(c)
            if (p.color === c) {
              Circle({ width: 18, height: 18 })
                .stroke($r('app.color.gnx_text_primary'))
                .strokeWidth(1.5)
                .fill(Color.Transparent)
            }
          }
          .width(24)
          .height(24)
          .onClick(() => this.changeProjectColor(p.id, c))
        }, (c: string) => c + '-' + (p.color === c))
      }
      .width('100%')

      TextInput({ text: p.name, placeholder: '项目名称' })
        .fontSize(13)
        .height(38)
        .padding({ left: 12, right: 12 })
        .fontColor($r('app.color.gnx_text_primary'))
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .borderRadius(10)
        .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
          t.name = v;
        }))

      TextInput({ text: p.desc, placeholder: '任务内容（可选）' })
        .fontSize(13)
        .height(38)
        .padding({ left: 12, right: 12 })
        .fontColor($r('app.color.gnx_text_primary'))
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .borderRadius(10)
        .onChange((v: string) => this.mutateProject(p.id, (t: Project) => {
          t.desc = v;
        }))

      Row({ space: 10 }) {
        Text('日期')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_secondary'))
        Row() {
          Text(formatShort(p.startDate))
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_primary'))
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.pickProjectDate(p, true))
        Text('至')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
        Row() {
          Text(formatShort(p.endDate))
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_primary'))
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.pickProjectDate(p, false))
      }
      .width('100%')

      // 抄送目标：可多选联系人；收纳卡片后自动发送给 TA 们的 GNX；已发送的不可再选
      if (p.ccSent.length > 0) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.paperplane'))
            .fontSize(12)
            .fontColor([$r('app.color.gnx_accent')])
          Text('已抄送 ' + ccSentLabel(p))
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('已发送 · 不可撤回')
            .fontSize(9)
            .fontColor($r('app.color.gnx_accent'))
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
        .height(34)
        .borderRadius(10)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
      }

      Row({ space: 8 }) {
        Text('抄送')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_secondary'))
        Row({ space: 5 }) {
          Text(p.cc.length === 0
            ? (p.ccSent.length > 0 ? '追加联系人' : '选择联系人（可多选）') : ccLabel(p))
            .fontSize(12)
            .fontColor(p.cc.length === 0 ? $r('app.color.gnx_text_tertiary') : $r('app.color.gnx_text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          SymbolGlyph(this.ccPickerId === p.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(10)
            .fontColor([$r('app.color.gnx_text_tertiary')])
        }
        .padding({ left: 12, right: 12 })
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .layoutWeight(1)
        .onClick(() => {
          this.ccPickerId = this.ccPickerId === p.id ? '' : p.id;
        })
      }
      .width('100%')

      if (this.ccPickerId === p.id) {
        Column({ space: 5 }) {
          ForEach(this.contacts, (c: Contact) => {
            Row({ space: 10 }) {
              Circle({ width: 7, height: 7 })
                .fill(p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0
                  ? p.color : $r('app.color.gnx_glass_border'))
              Text(c.name)
                .fontSize(12)
                .fontColor($r('app.color.gnx_text_primary'))
                .layoutWeight(1)
                .maxLines(1)
              if (p.ccSent.indexOf(c.name) >= 0) {
                Text('已发送')
                  .fontSize(9)
                  .fontColor($r('app.color.gnx_accent'))
              } else {
                Text(c.title)
                  .fontSize(10)
                  .fontColor($r('app.color.gnx_text_tertiary'))
              }
              if (p.cc.indexOf(c.name) >= 0 || p.ccSent.indexOf(c.name) >= 0) {
                SymbolGlyph($r('sys.symbol.checkmark'))
                  .fontSize(13)
                  .fontColor([$r('app.color.gnx_accent')])
              }
            }
            .width('100%')
            .height(34)
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .backgroundColor($r('app.color.gnx_nav_active_bg'))
            .onClick(() => {
              if (p.ccSent.indexOf(c.name) < 0) {
                this.toggleCc(p, c.name);
              }
            })
          }, (c: Contact) => c.id + '-' + c.name + '-' + (p.cc.indexOf(c.name) >= 0) + '-' + (p.ccSent.indexOf(c.name) >= 0))
          Text('收纳卡片后自动发送，已发送的联系人不可再选')
            .fontSize(9)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .width('100%')
        }
        .width('100%')
      }

      Row({ space: 10 }) {
        Text('在日历与任务栏隐藏')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_secondary'))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: p.hidden })
          .selectedColor($r('app.color.gnx_accent'))
          .width(34)
          .height(19)
          .onChange((isOn: boolean) => this.setHidden(p.id, isOn))
      }
      .width('100%')

      Row() {
        Blank()
        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.trash'))
            .fontSize(13)
            .fontColor([$r('app.color.gnx_text_tertiary')])
          Text('删除项目')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .padding({ left: 14, right: 14 })
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => this.confirmRemove(p))
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  addForm() {
    GlassCard() {
      Column({ space: 12 }) {
        Text('新建项目')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.gnx_text_primary'))
          .width('100%')

        TextInput({ placeholder: '项目名称', text: this.newName })
          .fontSize(13)
          .height(38)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newName = v;
          })

        TextInput({ placeholder: '任务内容（可选）', text: this.newDesc })
          .fontSize(13)
          .height(38)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .borderRadius(10)
          .onChange((v: string) => {
            this.newDesc = v;
          })

        Text('颜色')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_secondary'))
          .width('100%')
        Row({ space: 10 }) {
          ForEach(PRESET_COLORS, (c: string) => {
            Stack() {
              Circle({ width: 22, height: 22 })
                .fill(c)
              if (this.newColor === c) {
                Circle({ width: 22, height: 22 })
                  .stroke($r('app.color.gnx_text_primary'))
                  .strokeWidth(1.5)
                  .fill(Color.Transparent)
              }
            }
            .width(26)
            .height(26)
            .onClick(() => {
              this.newColor = c;
            })
          }, (c: string) => c + '-' + (this.newColor === c))
        }
        .width('100%')

        Row({ space: 10 }) {
          Text('日期')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_secondary'))
          Row() {
            Text(this.newStart === '' ? '开始日期' : formatShort(this.newStart))
              .fontSize(12)
              .fontColor(this.newStart === '' ? $r('app.color.gnx_text_tertiary') : $r('app.color.gnx_text_primary'))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => this.pickDate(true))
          Text('至')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_tertiary'))
          Row() {
            Text(this.newEnd === '' ? '结束日期' : formatShort(this.newEnd))
              .fontSize(12)
              .fontColor(this.newEnd === '' ? $r('app.color.gnx_text_tertiary') : $r('app.color.gnx_text_primary'))
          }
          .padding({ left: 12, right: 12 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => this.pickDate(false))
        }
        .width('100%')

        Row({ space: 10 }) {
          Blank()
          Row() {
            Text('取消')
              .fontSize(13)
              .fontColor($r('app.color.gnx_text_secondary'))
          }
          .padding({ left: 16, right: 16 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            this.showForm = false;
          })
          Row() {
            Text('添加')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
          .padding({ left: 16, right: 16 })
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor($r('app.color.gnx_accent'))
          .onClick(() => this.addProject())
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text('项目')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.gnx_text_primary'))
        Blank()
        Row({ space: 6 }) {
          SymbolGlyph(this.showForm ? $r('sys.symbol.xmark') : $r('sys.symbol.plus'))
            .fontSize(13)
            .fontColor([$r('app.color.gnx_text_secondary')])
        }
        .width(30)
        .height(30)
        .justifyContent(FlexAlign.Center)
        .borderRadius(15)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          this.showForm = !this.showForm;
        })
      }
      .width('100%')
      .margin({ top: 28, bottom: 8 })

      if (this.showForm) {
        this.addForm()
      }

      ForEach(this.projects, (p: Project) => {
        this.projectCard(p)
      }, (p: Project) => p.id + '-' + p.color + '-' + p.startDate + '-' + p.endDate + '-' + p.cc.join(',') + '-' + p.ccSent.join(',') + '-' + p.hidden + '-' + (this.expandedId === p.id) + '-' + (this.ccPickerId === p.id))

      if (this.projects.length === 0 && !this.showForm) {
        Text('暂无项目，点右上角 + 新建')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 32 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
