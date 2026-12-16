import { hilog } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import { AgentClient, AgentMessage, AgentSessionSummary, AgentStreamEvent } from '../net/AgentClient';
import { MacFloat } from '../components/MacFloat';
import {
  DEFAULT_GLASS_BLUR,
  DEFAULT_GLASS_OPACITY,
  DEFAULT_GLASS_STYLE,
  DEFAULT_TEXT_CONTRAST_MODE,
  DEFAULT_THEME_ID,
  DEFAULT_WALLPAPER_LUMA_DARK,
  DEFAULT_WALLPAPER_URI,
  KEY_GLASS_BLUR,
  KEY_GLASS_OPACITY,
  KEY_GLASS_STYLE,
  KEY_TEXT_CONTRAST_MODE,
  KEY_THEME_ID,
  KEY_WALLPAPER_LUMA_DARK,
  KEY_WALLPAPER_URI,
  ThemeStore
} from '../model/ThemeStore';

const DOMAIN = 0x0011;
const TAG = 'GNX';

@Component
export struct AgentPage {
  @StorageLink(KEY_THEME_ID) private themeId: string = DEFAULT_THEME_ID;
  @StorageLink(KEY_GLASS_STYLE) private glassStyle: string = DEFAULT_GLASS_STYLE;
  @StorageLink(KEY_GLASS_BLUR) private glassBlur: string = DEFAULT_GLASS_BLUR;
  @StorageLink(KEY_GLASS_OPACITY) private glassOpacity: string = DEFAULT_GLASS_OPACITY;
  @StorageLink(KEY_WALLPAPER_URI) private wallpaperUri: string = DEFAULT_WALLPAPER_URI;
  @StorageLink(KEY_WALLPAPER_LUMA_DARK) private wallpaperLumaDark: string = DEFAULT_WALLPAPER_LUMA_DARK;
  @StorageLink(KEY_TEXT_CONTRAST_MODE) private textContrastMode: string = DEFAULT_TEXT_CONTRAST_MODE;
  @State messages: AgentMessage[] = [];
  @State taskState: string = 'idle';
  @State inputText: string = '';
  @State sessionId: string = '';
  @State providerName: string = '';
  @State errorMsg: string = '';
  @State sessionsOpen: boolean = false; // 会话列表面板开关
  @State sessionList: AgentSessionSummary[] = []; // Hub 上的全部会话
  private scroller: Scroller = new Scroller();
  private streamClient: http.HttpRequest | null = null;
  private connecting: boolean = false;

  aboutToAppear(): void {
    this.initSession();
    this.refreshSessions();
  }

  aboutToDisappear(): void {
    this.closeStream();
  }

  private closeStream(): void {
    if (this.streamClient !== null) {
      this.streamClient.destroy();
      this.streamClient = null;
    }
  }

  // 拉取 Hub 会话列表（失败静默，保留旧值）
  private refreshSessions(): void {
    AgentClient.fetchSessions()
      .then((list: AgentSessionSummary[]) => {
        this.sessionList = list;
      })
      .catch(() => {
      });
  }

  private toggleSessions(): void {
    this.sessionsOpen = !this.sessionsOpen;
    if (this.sessionsOpen) {
      this.refreshSessions();
    }
  }

  // 切换会话：关旧流 → 记忆新 id → 拉历史并重开事件流
  private switchSession(id: string): void {
    this.sessionsOpen = false;
    if (id === this.sessionId) {
      return;
    }
    this.closeStream();
    this.taskState = 'idle';
    this.errorMsg = '';
    AppStorage.setOrCreate<string>('gnx_agent_session_id', id);
    this.connectSession(id);
  }

  private initSession(): void {
    const saved: string | undefined = AppStorage.get<string>('gnx_agent_session_id');
    if (saved !== undefined) {
      this.connectSession(saved);
    } else {
      this.createNewSession();
    }
  }

  private connectSession(sessionId: string): void {
    this.connecting = true;
    AgentClient.fetchMessages(sessionId)
      .then((msgs: AgentMessage[]) => {
        this.sessionId = sessionId;
        this.messages = msgs;
        this.providerName = 'mock';
        this.connecting = false;
        this.openStream(sessionId);
      })
      .catch(() => {
        this.connecting = false;
        this.createNewSession();
      });
  }

  private createNewSession(): void {
    this.errorMsg = '';
    this.sessionsOpen = false;
    this.connecting = true;
    AgentClient.createSession()
      .then((info) => {
        AppStorage.setOrCreate<string>('gnx_agent_session_id', info.sessionId);
        this.sessionId = info.sessionId;
        this.providerName = info.provider;
        this.messages = [];
        this.taskState = 'idle';
        this.connecting = false;
        this.openStream(info.sessionId);
        this.refreshSessions();
      })
      .catch((err: Error) => {
        this.connecting = false;
        this.errorMsg = err.message;
      });
  }

  private openStream(sessionId: string): void {
    this.streamClient = AgentClient.openEventStream(
      sessionId,
      (event) => {
        this.handleEvent(event);
      },
      (reason: string) => {
        this.errorMsg = reason;
      }
    );
  }

  private handleEvent(event: AgentStreamEvent): void {
    if (event.type === 'message.delta') {
      for (let i = this.messages.length - 1; i >= 0; i--) {
        if (this.messages[i].role === 'assistant' && this.messages[i].status === 'streaming') {
          const m: AgentMessage = this.messages[i];
          this.messages[i] = new AgentMessage(m.id, m.role, m.content + event.text, m.status);
          break;
        }
      }
    } else if (event.type === 'message.completed') {
      for (let i = this.messages.length - 1; i >= 0; i--) {
        if (this.messages[i].id === event.messageId) {
          const m: AgentMessage = this.messages[i];
          this.messages[i] = new AgentMessage(m.id, m.role, m.content, 'complete');
          break;
        }
      }
    } else if (event.type === 'message.failed') {
      for (let i = this.messages.length - 1; i >= 0; i--) {
        if (this.messages[i].id === event.messageId) {
          const m: AgentMessage = this.messages[i];
          this.messages[i] = new AgentMessage(m.id, m.role, m.content, 'failed');
          break;
        }
      }
    } else if (event.type === 'task.update') {
      this.taskState = event.taskState;
    } else if (event.type === 'error') {
      this.errorMsg = event.code + ': ' + event.message;
    }
    hilog.info(DOMAIN, TAG, 'agent event: %{public}s', event.type);
  }

  private send(): void {
    const content: string = this.inputText.trim();
    if (content === '' || this.sessionId === '' || this.taskState === 'queued' || this.taskState === 'running') {
      return;
    }
    this.inputText = '';
    this.errorMsg = '';
    AgentClient.sendMessage(this.sessionId, content)
      .then((result) => {
        this.taskState = result.taskState;
        this.messages.push(new AgentMessage(result.userMessageId, 'user', content, 'complete'));
        this.messages.push(new AgentMessage(result.assistantMessageId, 'assistant', '', 'streaming'));
        this.scroller.scrollEdge(Edge.Bottom);
      })
      .catch((err: Error) => {
        this.errorMsg = err.message;
        this.inputText = content;
      });
  }

  private taskStateLabel(state: string): string {
    if (state === 'queued' || state === 'running') {
      return '处理中…';
    }
    if (state === 'failed') {
      return '失败';
    }
    if (state === 'succeeded') {
      return '已完成';
    }
    return '空闲';
  }

  private taskLabel(): string {
    return this.taskStateLabel(this.taskState);
  }

  // '2026-11-29T09:00:00.000Z' -> '11.29 17:00'（本地时区）
  private sessionTimeLabel(iso: string): string {
    const d: Date = new Date(iso);
    if (Number.isNaN(d.getTime())) {
      return iso;
    }
    const mm: number = d.getMonth() + 1;
    const dd: number = d.getDate();
    const hh: number = d.getHours();
    const mi: number = d.getMinutes();
    return (mm < 10 ? '0' + mm : '' + mm) + '.' + (dd < 10 ? '0' + dd : '' + dd)
      + ' ' + (hh < 10 ? '0' + hh : '' + hh) + ':' + (mi < 10 ? '0' + mi : '' + mi);
  }

  private canSend(): boolean {
    return this.sessionId !== '' && this.taskState !== 'queued' && this.taskState !== 'running';
  }

  @Builder
  sessionRow(s: AgentSessionSummary) {
    MacFloat({ radius: 10 }) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.message'))
          .fontSize(14)
          .fontColor([s.sessionId === this.sessionId ? ThemeStore.accent(this.themeId) : $r('app.color.gnx_text_tertiary')])
        Column({ space: 2 }) {
          Text(this.sessionTimeLabel(s.createdAt))
            .fontSize(13)
            .fontColor($r('app.color.gnx_text_primary'))
          Text(s.messageCount + ' 条消息 · ' + this.taskStateLabel(s.taskState))
            .fontSize(11)
            .fontColor($r('app.color.gnx_text_tertiary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .height(50)
      .padding({ left: 10, right: 10 })
      .borderRadius(10)
      .backgroundColor(s.sessionId === this.sessionId ? ThemeStore.navBg(this.themeId) : Color.Transparent)
      .onClick(() => {
        this.switchSession(s.sessionId);
      })
    }
  }

  @Builder
  messageBubble(m: AgentMessage) {
    if (m.role === 'user') {
      Row() {
        Blank()
        Text(m.content)
          .fontSize(14)
          .fontColor($r('app.color.gnx_text_primary'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(14)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .constraintSize({ maxWidth: '78%' })
      }
      .width('100%')
    } else {
      Row() {
        Text(m.status === 'streaming' ? m.content + ' ▍' : m.content)
          .fontSize(14)
          .fontColor(m.status === 'failed' ? $r('app.color.gnx_error') : $r('app.color.gnx_text_primary'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(14)
          .backgroundEffect(ThemeStore.buildGlassEffect(
            this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
            this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
          .linearGradient(ThemeStore.glassGradient(
            this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
          .border(ThemeStore.glassBorder(
            this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
          .constraintSize({ maxWidth: '78%' })
        Blank()
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 12 }) {
      Text('Agent')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.gnx_text_primary'))
        .width('100%')
        .margin({ top: 28, bottom: 8 })

      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.paperplane'))
          .fontSize(14)
          .fontColor([ThemeStore.accent(this.themeId)])
        Text('Provider: ' + (this.providerName === '' ? '—' : this.providerName))
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_secondary'))
        Text('· ' + this.taskLabel())
          .fontSize(12)
          .fontColor(this.taskState === 'failed' ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary'))
        Blank()
        Row({ space: 8 }) {
          MacFloat({ radius: 13 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(14)
                .fontColor([$r('app.color.gnx_text_secondary')])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.createNewSession();
            })
          }
          MacFloat({ radius: 13 }) {
            Row() {
              SymbolGlyph($r('sys.symbol.list_bullet'))
                .fontSize(14)
                .fontColor([this.sessionsOpen ? ThemeStore.accent(this.themeId) : $r('app.color.gnx_text_secondary')])
            }
            .width(26)
            .height(26)
            .justifyContent(FlexAlign.Center)
            .borderRadius(13)
            .backgroundColor(ThemeStore.navBg(this.themeId))
            .onClick(() => {
              this.toggleSessions();
            })
          }
        }
      }
      .width('100%')

      // 会话列表面板：列出 Hub 上全部会话，点击切换，当前会话高亮
      if (this.sessionsOpen) {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('会话列表')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.gnx_text_primary'))
              .layoutWeight(1)
            Text(this.sessionList.length + ' 个会话')
              .fontSize(11)
              .fontColor($r('app.color.gnx_text_tertiary'))
          }
          .width('100%')

          if (this.sessionList.length === 0) {
            Text('暂无会话')
              .fontSize(12)
              .fontColor($r('app.color.gnx_text_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 8, bottom: 8 })
          } else {
            Scroll() {
              Column({ space: 6 }) {
                ForEach(this.sessionList.slice().reverse(), (s: AgentSessionSummary) => {
                  this.sessionRow(s)
                }, (s: AgentSessionSummary) => s.sessionId + '-' + s.messageCount + '-' + s.taskState)
              }
              .width('100%')
            }
            .width('100%')
            .constraintSize({ maxHeight: 280 })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .align(Alignment.Top)
          }
        }
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundEffect(ThemeStore.buildGlassEffect(
          this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
          this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
        .linearGradient(ThemeStore.glassGradient(
          this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
        .border(ThemeStore.glassBorder(
          this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
        .transition(TransitionEffect.OPACITY.animation({ duration: 150, curve: Curve.Smooth }))
      }

      Scroll(this.scroller) {
        Column({ space: 10 }) {
          if (this.messages.length === 0 && this.connecting) {
            Text('正在连接 Agent Hub…')
              .fontSize(13)
              .fontColor($r('app.color.gnx_text_tertiary'))
          }
          if (this.messages.length === 0 && !this.connecting) {
            Text('尚无会话，发送第一条消息开始对话')
              .fontSize(13)
              .fontColor($r('app.color.gnx_text_tertiary'))
          }
          ForEach(this.messages, (m: AgentMessage) => {
            this.messageBubble(m)
          }, (m: AgentMessage) => m.id + '_' + m.status + '_' + m.content.length)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)

      if (this.errorMsg !== '') {
        Text(this.errorMsg)
          .fontSize(11)
          .fontColor($r('app.color.gnx_error'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      Row({ space: 8 }) {
        TextInput({ placeholder: this.canSend() ? '输入消息…' : '等待回复中…', text: this.inputText })
          .onChange((value: string) => {
            this.inputText = value;
          })
          .onSubmit(() => {
            this.send();
          })
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .padding({ left: 14, right: 14 })
          .borderRadius(12)
          .backgroundEffect(ThemeStore.buildGlassEffect(
            this.themeId, this.glassStyle, this.glassBlur, this.glassOpacity,
            this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
          .linearGradient(ThemeStore.glassGradient(
            this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
          .border(ThemeStore.glassBorder(
            this.glassStyle, this.themeId, this.wallpaperUri, this.wallpaperLumaDark, this.textContrastMode))
          .fontColor($r('app.color.gnx_text_primary'))
          .placeholderColor($r('app.color.gnx_text_tertiary'))

        MacFloat({ radius: 20 }) {
          Button() {
            SymbolGlyph($r('sys.symbol.arrow_up_circle'))
              .fontSize(22)
              .fontColor([ThemeStore.accent(this.themeId)])
          }
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor(ThemeStore.navBg(this.themeId))
          .enabled(this.canSend())
          .opacity(this.canSend() ? 1 : 0.4)
          .onClick(() => {
            this.send();
          })
        }
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
