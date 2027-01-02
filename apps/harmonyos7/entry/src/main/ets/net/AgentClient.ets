import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { ThemeStore } from '../model/ThemeStore';

export interface AgentSessionInfo {
  sessionId: string;
  provider: string;
  createdAt: string;
}

export interface AgentSessionSummary {
  sessionId: string;
  provider: string;
  createdAt: string;
  messageCount: number;
  taskState: string;
}

export interface SessionListPayload {
  sessions: AgentSessionSummary[];
}

export interface AgentMessagePayload {
  id: string;
  role: string;
  content: string;
  status: string;
  createdAt: string;
}

export interface MessagesPayload {
  messages: AgentMessagePayload[];
}

export interface SendMessageResult {
  userMessageId: string;
  assistantMessageId: string;
  taskState: string;
}

// D-021 / task-sync v0.3：远端任务记录（含来源字段与墓碑标记）
export interface RemoteTaskRecord {
  id: string;
  entityType: string; // Issue #7 v8：'project' | 'schedule'；旧记录缺失视为 project（读取方容错）
  name: string;
  desc: string;
  color: string;
  startDate: string;
  endDate: string;
  byAgent: boolean;
  cc: string[];
  ccSent: string[];
  hidden: boolean;
  done: boolean; // Issue #4：完成状态（服务端为 payload 镜像，旧记录可能缺失，读取需容错）
  doneAt: string; // 完成时间（ISO，仅展示）
  status?: string; // PR 1：项目多状态 'active' | 'paused' | 'archived' | 'done'（旧记录缺失时按 done 推断）
  linkedNoteIds?: string[]; // PR 2：关联笔记/画板 ID 列表
  linkedFilePaths?: string[]; // PR 2：关联文件相对路径列表
  revision: number;
  origin: string;
  lastModifiedBy: string;
  updatedAt: string;
  deleted: boolean;
}

export interface TaskRegistryPayload {
  tasks: RemoteTaskRecord[];
  registryRev: number;
  syncedAt: string;
}

export interface OpSubmitResult {
  opId: string;
  entityId: string;
  status: string; // 'applied' | 'conflict' | 'duplicate' | 'invalid'
  revision: number;
  currentRev: number;
  currentRecord: RemoteTaskRecord;
}

export interface OpsResponse {
  results: OpSubmitResult[];
  registryRev: number;
}

export interface AgentStreamEvent {
  type: string;
  messageId: string;
  text: string;
  taskState: string;
  code: string;
  message: string;
}

export class AgentMessage {
  id: string;
  role: string;
  content: string;
  status: string;

  constructor(id: string, role: string, content: string, status: string) {
    this.id = id;
    this.role = role;
    this.content = content;
    this.status = status;
  }
}

export class AgentClient {
  private static request(method: http.RequestMethod, path: string, body?: string): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      const client: http.HttpRequest = http.createHttp();
      const baseUrl: string = ThemeStore.serverUrl();
      const token: string = ThemeStore.serverToken();
      const header: Record<string, string> = {
        'Authorization': 'Bearer ' + token
      };
      if (body !== undefined) {
        header['Content-Type'] = 'application/json';
      }
      client.request(baseUrl + path, {
        method: method,
        header: header,
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000,
        readTimeout: 8000
      }).then((resp: http.HttpResponse) => {
        client.destroy();
        const text: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
        if (resp.responseCode >= 200 && resp.responseCode < 300) {
          resolve(text);
        } else if (resp.responseCode === 409) {
          reject(new Error('上一条消息仍在处理中，请稍候'));
        } else if (resp.responseCode === 404) {
          reject(new Error('会话不存在，服务端可能已重启'));
        } else {
          reject(new Error('HTTP ' + resp.responseCode));
        }
      }).catch((err: BusinessError) => {
        client.destroy();
        reject(new Error(err.message));
      });
    });
  }

  static createSession(): Promise<AgentSessionInfo> {
    return AgentClient.request(http.RequestMethod.POST, '/agent/sessions', '{}')
      .then((text: string) => {
        return JSON.parse(text) as AgentSessionInfo;
      });
  }

  static fetchSessions(): Promise<AgentSessionSummary[]> {
    return AgentClient.request(http.RequestMethod.GET, '/agent/sessions')
      .then((text: string) => {
        const payload: SessionListPayload = JSON.parse(text) as SessionListPayload;
        return payload.sessions;
      });
  }

  static fetchMessages(sessionId: string): Promise<AgentMessage[]> {
    return AgentClient.request(http.RequestMethod.GET, '/agent/sessions/' + sessionId + '/messages')
      .then((text: string) => {
        const payload: MessagesPayload = JSON.parse(text) as MessagesPayload;
        const result: AgentMessage[] = [];
        for (const m of payload.messages) {
          result.push(new AgentMessage(m.id, m.role, m.content, m.status));
        }
        return result;
      });
  }

  static sendMessage(sessionId: string, content: string): Promise<SendMessageResult> {
    const body: string = JSON.stringify({ content: content });
    return AgentClient.request(http.RequestMethod.POST, '/agent/sessions/' + sessionId + '/messages', body)
      .then((text: string) => {
        return JSON.parse(text) as SendMessageResult;
      });
  }

  // D-021 / task-sync v0.3：批量提交操作（POST /agent/tasks/ops）
  static submitOps(payloadJson: string): Promise<OpsResponse> {
    return AgentClient.request(http.RequestMethod.POST, '/agent/tasks/ops', payloadJson)
      .then((text: string) => {
        return JSON.parse(text) as OpsResponse;
      });
  }

  // D-021 / task-sync v0.3：拉取远端登记表（GET /agent/tasks，含 registryRev 与墓碑）
  static fetchRegistry(): Promise<TaskRegistryPayload> {
    return AgentClient.request(http.RequestMethod.GET, '/agent/tasks')
      .then((text: string) => {
        return JSON.parse(text) as TaskRegistryPayload;
      });
  }

  static openEventStream(sessionId: string,
    onEvent: (event: AgentStreamEvent) => void,
    onClosed: (reason: string) => void): http.HttpRequest {
    const client: http.HttpRequest = http.createHttp();
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    let buffer: string = '';
    client.on('dataReceive', (chunk: ArrayBuffer) => {
      buffer += decoder.decodeToString(new Uint8Array(chunk));
      let index: number = buffer.indexOf('\n\n');
      while (index >= 0) {
        const block: string = buffer.substring(0, index);
        buffer = buffer.substring(index + 2);
        AgentClient.parseEventBlock(block, onEvent);
        index = buffer.indexOf('\n\n');
      }
    });
    client.on('dataEnd', () => {
      onClosed('事件流已关闭');
    });
    client.requestInStream(ThemeStore.serverUrl() + '/agent/sessions/' + sessionId + '/events', {
      method: http.RequestMethod.GET,
      header: {
        'Authorization': 'Bearer ' + ThemeStore.serverToken()
      },
      connectTimeout: 5000,
      readTimeout: 60000
    }).catch((err: BusinessError) => {
      onClosed('事件流连接失败: ' + err.message);
    });
    return client;
  }

  private static parseEventBlock(block: string, onEvent: (event: AgentStreamEvent) => void): void {
    const lines: string[] = block.split('\n');
    for (const line of lines) {
      if (line.startsWith('data: ')) {
        const text: string = line.substring(6);
        const event: AgentStreamEvent = JSON.parse(text) as AgentStreamEvent;
        onEvent(event);
      }
    }
  }
}
