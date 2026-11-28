import { GlassCard } from '../components/GlassCard';
import { Contact, ContactStore } from '../model/Contact';

class ChatMsg {
  fromMe: boolean = false;
  text: string = '';

  constructor(fromMe: boolean, text: string) {
    this.fromMe = fromMe;
    this.text = text;
  }
}

@Component
export struct TeamPage {
  @State contacts: Contact[] = [];
  @State selectedId: string = '';
  @State messages: ChatMsg[] = [];
  @State showAdd: boolean = false;
  @State newName: string = '';
  @State newTitle: string = '';
  @State inputText: string = '';
  private chatCache: Map<string, ChatMsg[]> = new Map();

  aboutToAppear(): void {
    ContactStore.ensureSeeded();
    this.contacts = ContactStore.load();
    // 侧边栏搜索跳转：打开指定联系人的聊天卡片
    const pending: string | undefined = AppStorage.get<string>('gnx_pending_contact');
    if (pending !== undefined && pending !== '') {
      AppStorage.setOrCreate<string>('gnx_pending_contact', '');
      this.openChat(pending);
    }
  }

  private refresh(): void {
    this.contacts = ContactStore.load();
  }

  private openChat(id: string): void {
    const found: Contact | undefined = this.contacts.find((c: Contact) => c.id === id);
    if (found === undefined) {
      return;
    }
    this.selectedId = id;
    let cached: ChatMsg[] | undefined = this.chatCache.get(id);
    if (cached === undefined) {
      cached = [new ChatMsg(false, '你好，我是 ' + found.name + '（演示消息，GNX 联邦通讯就绪后互通）')];
      this.chatCache.set(id, cached);
    }
    this.messages = cached;
  }

  private sendMessage(): void {
    const text: string = this.inputText.trim();
    if (text === '' || this.selectedId === '') {
      return;
    }
    const next: ChatMsg[] = this.messages.concat([new ChatMsg(true, text)]);
    this.chatCache.set(this.selectedId, next);
    this.messages = next;
    this.inputText = '';
  }

  private addContact(): void {
    if (this.newName.trim() === '') {
      return;
    }
    const list: Contact[] = ContactStore.load();
    list.push(new Contact('c-' + Date.now().toString(), this.newName.trim(), this.newTitle.trim()));
    ContactStore.save(list);
    this.newName = '';
    this.newTitle = '';
    this.showAdd = false;
    this.refresh();
  }

  @Builder
  contactRow(c: Contact) {
    Row({ space: 10 }) {
      Stack() {
        Circle({ width: 32, height: 32 })
          .fill(this.selectedId === c.id ? $r('app.color.gnx_accent') : $r('app.color.gnx_nav_active_bg'))
        Text(c.name.substring(0, 1))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selectedId === c.id ? Color.White : $r('app.color.gnx_text_secondary'))
      }
      .width(32)
      .height(32)
      Column({ space: 2 }) {
        Text(c.name)
          .fontSize(13)
          .fontWeight(this.selectedId === c.id ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.gnx_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (c.title !== '') {
          Text(c.title)
            .fontSize(10)
            .fontColor($r('app.color.gnx_text_tertiary'))
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(48)
    .padding({ left: 12, right: 12 })
    .borderRadius(10)
    .backgroundColor(this.selectedId === c.id ? $r('app.color.gnx_nav_active_bg') : Color.Transparent)
    .onClick(() => this.openChat(c.id))
  }

  @Builder
  addForm() {
    Column({ space: 8 }) {
      TextInput({ placeholder: '好友名称', text: this.newName })
        .fontSize(12)
        .height(34)
        .padding({ left: 10, right: 10 })
        .fontColor($r('app.color.gnx_text_primary'))
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .borderRadius(8)
        .onChange((v: string) => {
          this.newName = v;
        })
      TextInput({ placeholder: '职位/备注（可选）', text: this.newTitle })
        .fontSize(12)
        .height(34)
        .padding({ left: 10, right: 10 })
        .fontColor($r('app.color.gnx_text_primary'))
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .borderRadius(8)
        .onChange((v: string) => {
          this.newTitle = v;
        })
      Row({ space: 8 }) {
        Blank()
        Row() {
          Text('取消')
            .fontSize(12)
            .fontColor($r('app.color.gnx_text_secondary'))
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .onClick(() => {
          this.showAdd = false;
        })
        Row() {
          Text('添加')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
        }
        .padding({ left: 12, right: 12 })
        .height(28)
        .justifyContent(FlexAlign.Center)
        .borderRadius(14)
        .backgroundColor($r('app.color.gnx_accent'))
        .onClick(() => this.addContact())
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .borderRadius(10)
    .backgroundColor($r('app.color.gnx_nav_active_bg'))
  }

  @Builder
  chatBubble(m: ChatMsg) {
    Row() {
      Text(m.text)
        .fontSize(12)
        .fontColor(m.fromMe ? Color.White : $r('app.color.gnx_text_primary'))
        .padding({ left: 10, right: 10, top: 7, bottom: 7 })
        .borderRadius(12)
        .constraintSize({ maxWidth: '72%' })
        .backgroundColor(m.fromMe ? $r('app.color.gnx_accent') : $r('app.color.gnx_nav_active_bg'))
    }
    .width('100%')
    .justifyContent(m.fromMe ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  chatCard() {
    if (this.selectedId === '') {
      Column() {
        GlassCard() {
          Column({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.person_2'))
              .fontSize(34)
              .fontColor([$r('app.color.gnx_accent')])
            Text('选择一位联系人')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
            Text('点击左侧联系人名字打开聊天卡片')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .textAlign(TextAlign.Center)
          }
          .alignItems(HorizontalAlign.Center)
          .width('100%')
          .padding({ top: 20, bottom: 20 })
        }
      }
      .width(300)
      .margin({ top: 48 })
    } else {
      Column() {
          Row({ space: 10 }) {
            Stack() {
              Circle({ width: 30, height: 30 })
                .fill($r('app.color.gnx_accent'))
              Text(this.findContactName(this.selectedId).substring(0, 1))
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
            }
            .width(30)
            .height(30)
            Column({ space: 1 }) {
              Text(this.findContactName(this.selectedId))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.gnx_text_primary'))
              Text('GNX 演示聊天 · 联邦通讯就绪后互通')
                .fontSize(9)
                .fontColor($r('app.color.gnx_text_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          Divider()
            .color($r('app.color.gnx_separator'))
            .margin({ top: 10, bottom: 10 })

          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.messages, (m: ChatMsg) => {
                this.chatBubble(m)
              }, (m: ChatMsg, idx: number) => idx + '-' + m.text)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)

          Row({ space: 8 }) {
            TextInput({ placeholder: '输入消息…', text: this.inputText })
              .fontSize(12)
              .height(34)
              .padding({ left: 12, right: 12 })
              .fontColor($r('app.color.gnx_text_primary'))
              .backgroundColor($r('app.color.gnx_nav_active_bg'))
              .borderRadius(17)
              .layoutWeight(1)
              .onChange((v: string) => {
                this.inputText = v;
              })
              .onSubmit(() => this.sendMessage())
            Row() {
              SymbolGlyph($r('sys.symbol.paperplane'))
                .fontSize(14)
                .fontColor([Color.White])
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(17)
            .backgroundColor($r('app.color.gnx_accent'))
            .onClick(() => this.sendMessage())
          }
          .width('100%')
          .margin({ top: 10 })
      }
      .width('100%')
      .height('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.gnx_glass_surface'))
      .backdropBlur(8)
      .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 18, color: $r('app.color.gnx_shadow'), offsetY: 6 })
    }
  }

  private findContactName(id: string): string {
    const found: Contact | undefined = this.contacts.find((c: Contact) => c.id === id);
    return found === undefined ? '' : found.name;
  }

  build() {
    Row() {
      // 左：联系人面板
      Column() {
        Row({ space: 8 }) {
          Text('联系人')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.gnx_text_primary'))
          Blank()
          Row() {
            SymbolGlyph($r('sys.symbol.person_badge_plus'))
              .fontSize(14)
              .fontColor([$r('app.color.gnx_text_secondary')])
          }
          .width(26)
          .height(26)
          .justifyContent(FlexAlign.Center)
          .borderRadius(13)
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
          .onClick(() => {
            this.showAdd = !this.showAdd;
          })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 24, bottom: 10 })

        Scroll() {
          Column({ space: 4 }) {
            if (this.showAdd) {
              this.addForm()
            }
            ForEach(this.contacts, (c: Contact) => {
              this.contactRow(c)
            }, (c: Contact) => c.id + '-' + c.name + '-' + c.title + '-' + (this.selectedId === c.id))

            if (this.contacts.length === 0 && !this.showAdd) {
              Text('暂无联系人，点右上角添加')
                .fontSize(11)
                .fontColor($r('app.color.gnx_text_tertiary'))
                .margin({ top: 16 })
            }
          }
          .width('100%')
          .padding({ left: 10, right: 10, bottom: 16 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width(264)
      .height('100%')
      .backgroundColor($r('app.color.gnx_sidebar_bg'))
      .backdropBlur(30)

      Divider()
        .vertical(true)
        .height('100%')
        .color($r('app.color.gnx_separator'))

      // 右：聊天卡片（同页）
      Column() {
        this.chatCard()
      }
      .layoutWeight(1)
      .height('100%')
      .padding({ left: 24, right: 24, top: 28, bottom: 24 })
      .constraintSize({ maxWidth: 720 })
    }
    .width('100%')
    .height('100%')
  }
}
