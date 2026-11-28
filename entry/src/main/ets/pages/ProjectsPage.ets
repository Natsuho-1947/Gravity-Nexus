import { GlassCard } from '../components/GlassCard';
import { Project, ProjectStore, formatDate, formatShort, PRESET_COLORS } from '../model/Project';

@Component
export struct ProjectsPage {
  @State projects: Project[] = [];
  @State showForm: boolean = false;
  @State newName: string = '';
  @State newDesc: string = '';
  @State newColor: string = '#B8860B';
  @State newStart: string = '';
  @State newEnd: string = '';

  aboutToAppear(): void {
    ProjectStore.ensureSeeded();
    this.refresh();
  }

  private refresh(): void {
    this.projects = ProjectStore.load();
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
      this.newColor, this.newStart, this.newEnd, false, '', false));
    ProjectStore.save(list);
    this.newName = '';
    this.newDesc = '';
    this.newStart = '';
    this.newEnd = '';
    this.showForm = false;
    this.refresh();
  }

  private removeProject(id: string): void {
    const list: Project[] = ProjectStore.load().filter((p: Project) => p.id !== id);
    ProjectStore.save(list);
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

  @Builder
  projectCard(p: Project) {
    GlassCard() {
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
            if (p.hidden) {
              Text('已隐藏')
                .fontSize(9)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('app.color.gnx_nav_active_bg'))
            }
            Row() {
              SymbolGlyph($r('sys.symbol.trash'))
                .fontSize(13)
                .fontColor([$r('app.color.gnx_text_tertiary')])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .onClick(() => this.removeProject(p.id))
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
            + (p.cc !== '' ? ' · 抄送：' + p.cc : ''))
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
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
            Column() {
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
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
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
      }, (p: Project) => p.id + '-' + p.name + '-' + p.color + '-' + p.startDate + '-' + p.endDate)

      if (this.projects.length === 0 && !this.showForm) {
        Text('暂无项目，点右上角 + 新建')
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_tertiary'))
          .margin({ top: 32 })
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
