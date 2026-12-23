/**
 * 无限思维画板扩展卡片浮层组件：
 * - BoardLinkEditorOverlay：添加/编辑网页跳转超链接节点
 * - BoardMapEditorOverlay：添加/编辑地图导航标节点（联动 MapLauncher / 花瓣地图）
 * - BoardContactPickerOverlay：从团队联系人库选择或手动添加项目关系人节点
 */
import {
  DEFAULT_TEXT_LIGHT,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_TEXT_LIGHT,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';
import { Contact, ContactStore } from '../model/Contact';
import { normalizeBoardUrl } from '../model/NoteBoardModel';
import { MacFloat } from './MacFloat';

@Component
export struct BoardLinkEditorOverlay {
  @Prop initialUrl: string = '';
  @Prop initialTitle: string = '';
  onConfirm: (url: string, title: string) => void = (_u: string, _t: string) => {
  };
  onCancel: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private urlDraft: string = '';
  @State private titleDraft: string = '';

  aboutToAppear(): void {
    this.urlDraft = this.initialUrl;
    this.titleDraft = this.initialTitle;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.34)')
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('网页超链接')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onCancel();
            })
        }
        .width('100%')

        TextInput({ text: this.urlDraft, placeholder: '输入网址（如 example.com 或 https://...）' })
          .height(38)
          .fontSize(12)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .placeholderColor(ThemeStore.textTertiary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((val: string) => {
            this.urlDraft = val;
          })

        TextInput({ text: this.titleDraft, placeholder: '显示标题（可选，留空显示网址）' })
          .height(38)
          .fontSize(12)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .placeholderColor(ThemeStore.textTertiary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((val: string) => {
            this.titleDraft = val;
          })

        Row({ space: 8 }) {
          Blank()
          Text('取消')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.onCancel();
            })
          MacFloat({ radius: 9, showShadow: false }) {
            Text('贴入画板')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.urlDraft.trim() !== ''
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(9)
              .backgroundColor(this.urlDraft.trim() !== ''
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.navBg(this.themeId))
              .onClick(() => {
                const u: string = normalizeBoardUrl(this.urlDraft);
                if (u !== '') {
                  this.onConfirm(u, this.titleDraft.trim());
                }
              })
          }
        }
        .width('100%')
      }
      .width(340)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}

@Component
export struct BoardMapEditorOverlay {
  @Prop initialLabel: string = '';
  @Prop initialAddress: string = '';
  onConfirm: (label: string, address: string) => void = (_l: string, _a: string) => {
  };
  onCancel: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private labelDraft: string = '';
  @State private addressDraft: string = '';

  aboutToAppear(): void {
    this.labelDraft = this.initialLabel;
    this.addressDraft = this.initialAddress;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.34)')
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.map'))
            .fontSize(16)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('地图导航标')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onCancel();
            })
        }
        .width('100%')

        TextInput({ text: this.labelDraft, placeholder: '地点名称（如 会议地点 / 客户大厦）' })
          .height(38)
          .fontSize(12)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .placeholderColor(ThemeStore.textTertiary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((val: string) => {
            this.labelDraft = val;
          })

        TextInput({ text: this.addressDraft, placeholder: '详细地址或搜索关键词（用于地图导航）' })
          .height(38)
          .fontSize(12)
          .fontColor(ThemeStore.textPrimary(this.textLight))
          .placeholderColor(ThemeStore.textTertiary(this.textLight))
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((val: string) => {
            this.addressDraft = val;
          })

        Row({ space: 8 }) {
          Blank()
          Text('取消')
            .fontSize(12)
            .fontColor(ThemeStore.textSecondary(this.textLight))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(9)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.onCancel();
            })
          MacFloat({ radius: 9, showShadow: false }) {
            Text('贴入画板')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor((this.labelDraft.trim() !== '' || this.addressDraft.trim() !== '')
                ? ThemeStore.onAccent(this.themeId)
                : ThemeStore.textTertiary(this.textLight))
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(9)
              .backgroundColor((this.labelDraft.trim() !== '' || this.addressDraft.trim() !== '')
                ? ThemeStore.accent(this.themeId)
                : ThemeStore.navBg(this.themeId))
              .onClick(() => {
                const l: string = this.labelDraft.trim();
                const a: string = this.addressDraft.trim();
                if (l !== '' || a !== '') {
                  this.onConfirm(l !== '' ? l : a, a !== '' ? a : l);
                }
              })
          }
        }
        .width('100%')
      }
      .width(340)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}

@Component
export struct BoardContactPickerOverlay {
  onPick: (contactId: string, name: string, title: string) => void = (_id: string, _n: string, _t: string) => {
  };
  onCancel: () => void = () => {
  };

  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_TEXT_LIGHT) private textLight: string = DEFAULT_TEXT_LIGHT;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;

  @State private contacts: Contact[] = [];
  @State private nameDraft: string = '';
  @State private titleDraft: string = '';

  aboutToAppear(): void {
    ContactStore.ensureSeeded();
    try {
      this.contacts = ContactStore.load();
    } catch (_e) {
      this.contacts = [];
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(0, 0, 0, 0.34)')
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.person_badge_plus'))
            .fontSize(16)
            .fontColor([ThemeStore.accent(this.themeId)])
          Text('关联联系人 / 关系人')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(14)
            .fontColor([ThemeStore.textTertiary(this.textLight)])
            .padding(6)
            .onClick(() => {
              this.onCancel();
            })
        }
        .width('100%')

        if (this.contacts.length > 0) {
          Scroll() {
            Column({ space: 6 }) {
              ForEach(this.contacts, (c: Contact) => {
                Row({ space: 10 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    Circle({ width: 28, height: 28 })
                      .fill(ThemeStore.accent(this.themeId))
                    Text(c.name.slice(0, 1))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(ThemeStore.onAccent(this.themeId))
                  }
                  .width(28)
                  .height(28)

                  Column({ space: 1 }) {
                    Text(c.name)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(ThemeStore.textPrimary(this.textLight))
                    if (c.title !== '') {
                      Text(c.title)
                        .fontSize(10)
                        .fontColor(ThemeStore.textTertiary(this.textLight))
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text('贴入')
                    .fontSize(11)
                    .fontColor(ThemeStore.accent(this.themeId))
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .borderRadius(8)
                    .backgroundColor(ThemeStore.navBg(this.themeId))
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                .borderRadius(10)
                .backgroundColor(ThemeStore.navBg(this.themeId))
                .onClick(() => {
                  this.onPick(c.id, c.name, c.title);
                })
              }, (c: Contact) => c.id + '_' + c.name)
            }
            .width('100%')
          }
          .constraintSize({ maxHeight: 190 })
          .scrollBar(BarState.Auto)
        }

        Divider().height(0.6).color($r('app.color.gnx_separator'))

        Text('或手动添加关系人')
          .fontSize(11)
          .fontColor(ThemeStore.textTertiary(this.textLight))
          .width('100%')

        Row({ space: 6 }) {
          TextInput({ text: this.nameDraft, placeholder: '姓名' })
            .height(34)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(9)
            .padding({ left: 10, right: 10 })
            .layoutWeight(1)
            .onChange((v: string) => {
              this.nameDraft = v;
            })
          TextInput({ text: this.titleDraft, placeholder: '角色/备注' })
            .height(34)
            .fontSize(12)
            .fontColor(ThemeStore.textPrimary(this.textLight))
            .placeholderColor(ThemeStore.textTertiary(this.textLight))
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .borderRadius(9)
            .padding({ left: 10, right: 10 })
            .layoutWeight(1)
            .onChange((v: string) => {
              this.titleDraft = v;
            })
          Text('添加')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.nameDraft.trim() !== ''
              ? ThemeStore.onAccent(this.themeId)
              : ThemeStore.textTertiary(this.textLight))
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(9)
            .backgroundColor(this.nameDraft.trim() !== ''
              ? ThemeStore.accent(this.themeId)
              : ThemeStore.navBg(this.themeId))
            .onClick(() => {
              if (this.nameDraft.trim() !== '') {
                this.onPick('', this.nameDraft.trim(), this.titleDraft.trim());
              }
            })
        }
        .width('100%')
      }
      .width(380)
      .padding(16)
      .borderRadius(16)
      .backgroundColor(ThemeStore.adaptiveSidebarSolid(this.themeId, this.wallpaperUri, this.wallpaperLumaDark))
      .backdropBlur(16)
      .border({ width: 0.8, color: $r('app.color.gnx_glass_border') })
      .shadow({ radius: 24, color: 'rgba(0, 0, 0, 0.28)', offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }
}
