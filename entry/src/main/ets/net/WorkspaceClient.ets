import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface WorkspaceStatus {
  workspaceName: string;
  version: string;
  phase: string;
  serverTime: string;
}

export class WorkspaceClient {
  static readonly baseUrl: string = 'http://127.0.0.1:8765';
  private static readonly token: string = 'gnx-dev-token';

  static fetchStatus(): Promise<WorkspaceStatus> {
    return new Promise<WorkspaceStatus>((resolve, reject) => {
      const client: http.HttpRequest = http.createHttp();
      const header: Record<string, string> = {
        'Authorization': 'Bearer ' + WorkspaceClient.token
      };
      client.request(WorkspaceClient.baseUrl + '/workspace/status', {
        method: http.RequestMethod.GET,
        header: header,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000,
        readTimeout: 5000
      }).then((resp: http.HttpResponse) => {
        client.destroy();
        if (resp.responseCode === 200) {
          const text: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
          resolve(JSON.parse(text) as WorkspaceStatus);
        } else {
          reject(new Error('HTTP ' + resp.responseCode));
        }
      }).catch((err: BusinessError) => {
        client.destroy();
        reject(new Error(err.message));
      });
    });
  }
}
