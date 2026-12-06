import { suite, ok, eq } from './harness';
import {
  buildBasicAuthHeader,
  buildJournalSyncJson,
  encodeBase64Utf8,
  mergeJournalSync,
  normalizeWebDavFileUrl,
  parseJournalSyncJson,
  parseWebDavConfig,
  SyncClipRecord,
  SyncProjectRecord
} from '../entry/src/main/ets/model/SyncProtocol';

suite('WebDAV protocol & deterministic journal metadata merge', () => {
  eq(encodeBase64Utf8('alice:secret123'), 'YWxpY2U6c2VjcmV0MTIz', 'ASCII Base64');
  eq(buildBasicAuthHeader('时光', '口令'), `Basic ${encodeBase64Utf8('时光:口令')}`, 'UTF-8 Basic Auth');

  eq(
    normalizeWebDavFileUrl('https://dav.jianguoyun.com/dav/moment/'),
    'https://dav.jianguoyun.com/dav/moment/moment-second-journal.json',
    'appends default sync filename to trailing slash'
  );
  eq(
    normalizeWebDavFileUrl('https://dav.example.com/moment'),
    'https://dav.example.com/moment/moment-second-journal.json',
    'appends default sync filename to folder URL'
  );
  eq(
    normalizeWebDavFileUrl('https://dav.example.com/moment/my-notes.json'),
    'https://dav.example.com/moment/my-notes.json',
    'preserves explicit file URL'
  );

  const cfg = parseWebDavConfig(JSON.stringify({
    enabled: true,
    url: 'https://dav.example.com/m/',
    username: 'echo',
    password: 'app-password',
    lastSyncAt: 1700000000,
    lastStatus: '已同步'
  }));
  ok(cfg.enabled && cfg.username === 'echo' && cfg.lastStatus === '已同步', 'parses WebDAV config');

  const localProjects: SyncProjectRecord[] = [{
    id: 'proj_1',
    name: '旧名字',
    aspectRatio: '9:16',
    clipDurationMs: 1000,
    archiveQuality: '1080p',
    createdAt: 100,
    updatedAt: 200
  }];
  const localClips: SyncClipRecord[] = [
    {
      id: 'clip_local_1',
      projectId: 'proj_1',
      date: '2026-12-05',
      sourceType: 'video',
      durationMs: 1500,
      caption: '旧备注',
      mood: '平静',
      tag: '日常',
      mute: false,
      createdAt: 100,
      updatedAt: 200
    },
    {
      id: 'clip_local_2',
      projectId: 'proj_1',
      date: '2026-12-06',
      sourceType: 'photo',
      durationMs: 1000,
      caption: '本地更新的备注',
      mood: '开心',
      tag: '萌宠',
      mute: true,
      createdAt: 150,
      updatedAt: 500
    }
  ];

  const remoteJson = buildJournalSyncJson(
    [{
      id: 'proj_1',
      name: '2026 新名字',
      aspectRatio: '9:16',
      clipDurationMs: 1000,
      archiveQuality: '1080p',
      createdAt: 100,
      updatedAt: 350
    }],
    [
      {
        id: 'clip_remote_1',
        projectId: 'proj_1',
        date: '2026-12-05',
        sourceType: 'video',
        durationMs: 1500,
        caption: '远端刚改好的微日记',
        mood: '治愈',
        tag: '旅行',
        mute: false,
        createdAt: 100,
        updatedAt: 400
      },
      {
        id: 'clip_remote_2',
        projectId: 'proj_1',
        date: '2026-12-06',
        sourceType: 'photo',
        durationMs: 1000,
        caption: '远端过时的备注',
        mood: '平静',
        tag: '日常',
        mute: true,
        createdAt: 150,
        updatedAt: 300
      },
      {
        id: 'clip_remote_3',
        projectId: 'proj_1',
        date: '2026-12-01',
        sourceType: 'video',
        durationMs: 2000,
        caption: '另一台设备记的一天',
        mood: '纪念',
        tag: '家人',
        mute: false,
        createdAt: 90,
        updatedAt: 260
      }
    ],
    600
  );

  const parsed = parseJournalSyncJson(remoteJson);
  ok(parsed.ok && parsed.bundle !== null, 'parses sync JSON payload');
  if (parsed.bundle) {
    const merged = mergeJournalSync(localProjects, localClips, parsed.bundle);
    eq(merged.projects[0].name, '2026 新名字', 'newer remote project rename wins');
    eq(merged.upsertedProjects.length, 1, '1 project upserted');
    eq(merged.clips.length, 3, 'merged 3 unique dates');
    eq(merged.upsertedClips.length, 2, 'only newer/missing remote clips upserted');

    const dec5 = merged.clips.find((c: SyncClipRecord): boolean => c.date === '2026-12-05');
    const dec6 = merged.clips.find((c: SyncClipRecord): boolean => c.date === '2026-12-06');
    ok(dec5 !== undefined && dec5.id === 'clip_local_1' && dec5.caption === '远端刚改好的微日记' && dec5.mood === '治愈',
      'preserves local clip id while applying newer remote journal text');
    ok(dec6 !== undefined && dec6.caption === '本地更新的备注' && dec6.mood === '开心',
      'keeps newer local journal text over older remote');
  }
});
