import { hilog } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import { AgentClient, AgentMessage, AgentStreamEvent } from '../net/AgentClient';

const DOMAIN = 0x0011;
const TAG = 'GNX';

@Component
export struct AgentPage {
  @State messages: AgentMessage[] = [];
  @State taskState: string = 'idle';
  @State inputText: string = '';
  @State sessionId: string = '';
  @State providerName: string = '';
  @State errorMsg: string = '';
  private scroller: Scroller = new Scroller();
  private streamClient: http.HttpRequest | null = null;
  private connecting: boolean = false;

  aboutToAppear(): void {
    this.initSession();
  }

  aboutToDisappear(): void {
    if (this.streamClient !== null) {
      this.streamClient.destroy();
      this.streamClient = null;
    }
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
    this.connecting = true;
    AgentClient.createSession()
      .then((info) => {
        AppStorage.setOrCreate<string>('gnx_agent_session_id', info.sessionId);
        this.sessionId = info.sessionId;
        this.providerName = info.provider;
        this.messages = [];
        this.connecting = false;
        this.openStream(info.sessionId);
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

  private taskLabel(): string {
    if (this.taskState === 'queued' || this.taskState === 'running') {
      return '处理中…';
    }
    if (this.taskState === 'failed') {
      return '失败';
    }
    if (this.taskState === 'succeeded') {
      return '已完成';
    }
    return '空闲';
  }

  private canSend(): boolean {
    return this.sessionId !== '' && this.taskState !== 'queued' && this.taskState !== 'running';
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
          .backgroundColor($r('app.color.gnx_nav_active_bg'))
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
          .backgroundColor($r('app.color.gnx_glass_surface'))
          .backdropBlur(8)
          .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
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
          .fontColor([$r('app.color.gnx_accent')])
        Text('Provider: ' + (this.providerName === '' ? '—' : this.providerName))
          .fontSize(12)
          .fontColor($r('app.color.gnx_text_secondary'))
        Text('· ' + this.taskLabel())
          .fontSize(12)
          .fontColor(this.taskState === 'failed' ? $r('app.color.gnx_error') : $r('app.color.gnx_text_tertiary'))
        Blank()
      }
      .width('100%')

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
          .backgroundColor($r('app.color.gnx_glass_surface'))
          .backdropBlur(8)
          .border({ width: 0.5, color: $r('app.color.gnx_glass_border') })
          .fontColor($r('app.color.gnx_text_primary'))
          .placeholderColor($r('app.color.gnx_text_tertiary'))

        Button() {
          SymbolGlyph($r('sys.symbol.arrow_up_circle'))
            .fontSize(22)
            .fontColor([$r('app.color.gnx_accent')])
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor($r('app.color.gnx_nav_active_bg'))
        .enabled(this.canSend())
        .opacity(this.canSend() ? 1 : 0.4)
        .onClick(() => {
          this.send();
        })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .constraintSize({ maxWidth: 560 })
    .padding({ left: 24, right: 24, bottom: 24 })
  }
}
