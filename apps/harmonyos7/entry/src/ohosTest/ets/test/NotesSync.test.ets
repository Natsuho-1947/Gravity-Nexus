/**
 * 笔记系统同步与去重回归测试（MockTransport，覆盖 Issue #43 B2「保存 -> 返回/二次保存」与并发编辑场景）。
 */
import { describe, it, expect, beforeEach, afterEach } from '@ohos/hypium';
import { util } from '@kit.ArkTS';
import {
  StorageResponse,
  StorageTransport,
  StorageTransportHook
} from '../../../main/ets/net/StorageClient';
import { NoteRecord } from '../../../main/ets/net/NoteClient';
import { LocalNoteItem, NoteSyncEngine, PersistedNotesState } from '../../../main/ets/model/NoteStore';
import { ThemeStore } from '../../../main/ets/model/ThemeStore';

interface MockNoteUpsertBody {
  id?: string;
  title?: string;
  kind?: string;
  content?: string;
  tags?: string[];
  color?: string;
  pinned?: boolean;
  sourceApp?: string;
  sourceDevice?: string;
  externalId?: string;
  baseRev?: number;
}

interface MockNotesListResp {
  registryRev: number;
  notes: NoteRecord[];
}

interface MockNoteMutationResp {
  ok: boolean;
  created: boolean;
  deduplicated: boolean;
  registryRev: number;
  note: NoteRecord;
}

function utf8ToBytes(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
}

function bytesToUtf8(bytes: Uint8Array): string {
  const decoder = util.TextDecoder.create('utf-8');
  return decoder.decodeToString(bytes);
}

class MockNotesServer implements StorageTransport {
  registryRev: number = 0;
  notes: NoteRecord[] = [];
  upsertCount: number = 0;
  onBeforePost?: () => Promise<void>;

  async send(method: string, path: string, _headers: Record<string, string>, body?: Uint8Array): Promise<StorageResponse> {
    const jsonResp = (status: number, payloadJson: string): StorageResponse => {
      return {
        status: status,
        bodyText: payloadJson,
        bodyBytes: new Uint8Array(0),
        headers: {}
      };
    };

    if (method === 'GET' && path.indexOf('/notes') === 0) {
      const activeOnly: boolean = path.indexOf('includeDeleted=0') >= 0;
      const out: NoteRecord[] = [];
      for (const n of this.notes) {
        if (!activeOnly || !n.deleted) {
          out.push(n);
        }
      }
      const listResp: MockNotesListResp = {
        registryRev: this.registryRev,
        notes: out
      };
      return jsonResp(200, JSON.stringify(listResp));
    }

    if (method === 'POST' && path === '/notes') {
      if (this.onBeforePost !== undefined) {
        const hook: () => Promise<void> = this.onBeforePost;
        this.onBeforePost = undefined;
        await hook();
      }
      const raw: string = body !== undefined ? bytesToUtf8(body) : '{}';
      const req: MockNoteUpsertBody = JSON.parse(raw) as MockNoteUpsertBody;
      this.upsertCount += 1;
      this.registryRev += 1;
      const nowIso: string = new Date().toISOString();

      let assignedId: string = typeof req.id === 'string' ? req.id.trim() : '';
      let existingIdx: number = -1;
      if (assignedId !== '') {
        for (let i = 0; i < this.notes.length; i++) {
          if (this.notes[i].id === assignedId) {
            existingIdx = i;
            break;
          }
        }
      } else {
        assignedId = 'note_srv_' + String(this.registryRev);
      }

      const nextRec: NoteRecord = {
        id: assignedId,
        title: typeof req.title === 'string' && req.title.trim() !== '' ? req.title : '无标题笔记',
        kind: typeof req.kind === 'string' && req.kind !== '' ? req.kind : 'markdown',
        content: typeof req.content === 'string' ? req.content : '',
        tags: req.tags instanceof Array ? req.tags.slice() : [],
        color: typeof req.color === 'string' ? req.color : '',
        pinned: req.pinned === true,
        sourceApp: typeof req.sourceApp === 'string' ? req.sourceApp : 'gnx',
        sourceDevice: typeof req.sourceDevice === 'string' ? req.sourceDevice : 'Fold S',
        externalId: typeof req.externalId === 'string' ? req.externalId : '',
        canvasJson: '',
        rev: this.registryRev,
        deleted: false,
        createdAt: existingIdx >= 0 ? this.notes[existingIdx].createdAt : nowIso,
        updatedAt: nowIso,
        sha256: 'sha_' + String(this.registryRev)
      };

      if (existingIdx >= 0) {
        this.notes[existingIdx] = nextRec;
      } else {
        this.notes.unshift(nextRec);
      }

      const mutResp: MockNoteMutationResp = {
        ok: true,
        created: existingIdx < 0,
        deduplicated: false,
        registryRev: this.registryRev,
        note: nextRec
      };
      return jsonResp(existingIdx < 0 ? 201 : 200, JSON.stringify(mutResp));
    }

    if (method === 'DELETE' && path.indexOf('/notes/') === 0) {
      const rest: string = path.slice('/notes/'.length);
      const qIdx: number = rest.indexOf('?');
      const targetId: string = decodeURIComponent(qIdx >= 0 ? rest.slice(0, qIdx) : rest);
      for (let i = 0; i < this.notes.length; i++) {
        if (this.notes[i].id === targetId) {
          this.registryRev += 1;
          const prev: NoteRecord = this.notes[i];
          const tomb: NoteRecord = {
            id: prev.id,
            title: prev.title,
            kind: prev.kind,
            content: prev.content,
            tags: prev.tags,
            color: prev.color,
            pinned: prev.pinned,
            sourceApp: prev.sourceApp,
            sourceDevice: prev.sourceDevice,
            externalId: prev.externalId,
            canvasJson: prev.canvasJson,
            rev: this.registryRev,
            deleted: true,
            createdAt: prev.createdAt,
            updatedAt: new Date().toISOString(),
            sha256: prev.sha256
          };
          this.notes[i] = tomb;
          const delResp: MockNoteMutationResp = {
            ok: true,
            created: false,
            deduplicated: false,
            registryRev: this.registryRev,
            note: tomb
          };
          return jsonResp(200, JSON.stringify(delResp));
        }
      }
      return jsonResp(404, '{}');
    }

    return jsonResp(404, '{}');
  }
}

export default function notesSyncTest() {
  describe('NotesSyncTest', () => {
    let server: MockNotesServer = new MockNotesServer();

    beforeEach(() => {
      ThemeStore.initDefaults();
      ThemeStore.setNotesSyncEnabled(false);
      NoteSyncEngine.resetForTest();
      server = new MockNotesServer();
      StorageTransportHook.impl = server;
    });

    afterEach(() => {
      StorageTransportHook.impl = null;
      NoteSyncEngine.resetForTest();
      ThemeStore.initDefaults();
    });

    it('keeps strictly one note when saving then syncing then saving again with stale id (Issue #43 B2)', 0, async () => {
      // Simulate legacy or local_ draft re-ID'd on server during background sync
      const legacyState: PersistedNotesState = {
        registryRev: 0,
        notes: [{
          id: 'local_legacy_1',
          title: '实机测试笔记',
          kind: 'markdown',
          content: '第一版正文',
          tags: ['test'],
          color: '',
          pinned: false,
          sourceApp: 'gnx',
          sourceDevice: 'Fold S',
          externalId: '',
          canvasJson: '',
          rev: 0,
          deleted: false,
          createdAt: '2026-12-18T07:43:00.000Z',
          updatedAt: '2026-12-18T07:43:00.000Z',
          sha256: '',
          localDirty: true,
          pendingDelete: false
        }],
        idAliases: {},
        lastSyncAt: '',
        statusMsg: '',
        statusIsError: false
      };
      NoteSyncEngine.saveState(legacyState);
      ThemeStore.setNotesSyncEnabled(true);

      await NoteSyncEngine.syncNow();
      expect(server.notes.length).assertEqual(1);
      const serverAssignedId: string = server.notes[0].id;
      expect(NoteSyncEngine.resolveNoteId('local_legacy_1')).assertEqual(serverAssignedId);

      // Caller holding old 'local_legacy_1' saves again -> must update same note, never duplicate!
      NoteSyncEngine.saveLocalDraft('local_legacy_1', '实机测试笔记', '第二版补充正文', ['test'], '', false, 'markdown');
      await NoteSyncEngine.syncNow();

      const visible: LocalNoteItem[] = NoteSyncEngine.listVisibleNotes();
      expect(visible.length).assertEqual(1);
      expect(visible[0].id).assertEqual(serverAssignedId);
      expect(visible[0].content).assertEqual('第二版补充正文');
      expect(server.notes.length).assertEqual(1);
    });

    it('creates stable note_hm_ id on new note so repeated Save -> Back keeps exactly 1 note', 0, async () => {
      ThemeStore.setNotesSyncEnabled(true);
      const first: LocalNoteItem = NoteSyncEngine.saveLocalDraft('', '新笔记标题', '正文内容', [], '', false, 'markdown');
      expect(first.id.indexOf('note_hm_') === 0).assertTrue();

      await NoteSyncEngine.syncNow();
      expect(server.notes.length).assertEqual(1);
      expect(server.notes[0].id).assertEqual(first.id);

      const second: LocalNoteItem = NoteSyncEngine.saveLocalDraft(first.id, '新笔记标题', '正文内容追加', ['fold'], '#007AFF', true, 'markdown');
      expect(second.id).assertEqual(first.id);
      await NoteSyncEngine.syncNow();

      const visible: LocalNoteItem[] = NoteSyncEngine.listVisibleNotes();
      expect(visible.length).assertEqual(1);
      expect(visible[0].content).assertEqual('正文内容追加');
      expect(visible[0].pinned).assertTrue();
      expect(server.notes.length).assertEqual(1);
    });

    it('preserves newer local edit made while initial upsert is in flight', 0, async () => {
      ThemeStore.setNotesSyncEnabled(false);
      const created: LocalNoteItem = NoteSyncEngine.saveLocalDraft('', '并发笔记', 'V1内容', [], '', false, 'markdown');

      ThemeStore.setNotesSyncEnabled(true);
      server.onBeforePost = async () => {
        // User edits and saves V2 while V1 HTTP POST is in flight
        NoteSyncEngine.saveLocalDraft(created.id, '并发笔记', 'V2最新内容', [], '', false, 'markdown');
      };

      await NoteSyncEngine.syncNow();

      const visible: LocalNoteItem[] = NoteSyncEngine.listVisibleNotes();
      expect(visible.length).assertEqual(1);
      expect(visible[0].content).assertEqual('V2最新内容');
      expect(server.notes.length).assertEqual(1);
      expect(server.notes[0].content).assertEqual('V2最新内容');

      // Encode/decode helper check for Chinese UTF-8 payloads
      const roundtrip: string = bytesToUtf8(utf8ToBytes(visible[0].content));
      expect(roundtrip).assertEqual('V2最新内容');
    });
  });
}
