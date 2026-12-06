/**
 * 纯 TypeScript WebDAV 日记元数据同步协议（零系统依赖，支持宿主机 Node 直接单测）：
 * 包含 WebDAV Basic Auth UTF-8 Base64 编码、URL 规范化、JSON 序列化校验，
 * 以及项目本 + 每日微日记按 updatedAt 时间戳的确定性双向合并。
 */

export interface WebDavConfig {
  enabled: boolean;
  url: string;
  username: string;
  password: string;
  lastSyncAt: number;
  lastStatus: string;
}

export interface SyncProjectRecord {
  id: string;
  name: string;
  aspectRatio: '9:16' | '16:9' | '1:1';
  clipDurationMs: number;
  archiveQuality: '1080p' | '4k';
  createdAt: number;
  updatedAt: number;
}

export interface SyncClipRecord {
  id: string;
  projectId: string;
  date: string;
  sourceType: 'video' | 'photo';
  durationMs: number;
  caption: string;
  mood: string;
  tag: string;
  mute: boolean;
  createdAt: number;
  updatedAt: number;
}

export interface JournalSyncBundle {
  format: string;
  version: number;
  syncedAt: number;
  projects: SyncProjectRecord[];
  clips: SyncClipRecord[];
}

export interface ParseSyncOutcome {
  ok: boolean;
  bundle: JournalSyncBundle | null;
  error: string;
}

export interface MergeSyncOutcome {
  projects: SyncProjectRecord[];
  clips: SyncClipRecord[];
  upsertedProjects: SyncProjectRecord[];
  upsertedClips: SyncClipRecord[];
}

const SYNC_FORMAT = 'moment-second-journal-sync';
const SYNC_FILENAME = 'moment-second-journal.json';
const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export function defaultWebDavConfig(): WebDavConfig {
  return {
    enabled: false,
    url: '',
    username: '',
    password: '',
    lastSyncAt: 0,
    lastStatus: ''
  };
}

export function parseWebDavConfig(raw: string): WebDavConfig {
  const def = defaultWebDavConfig();
  if (!raw || !raw.trim()) {
    return def;
  }
  try {
    const obj = JSON.parse(raw) as Partial<WebDavConfig>;
    return {
      enabled: Boolean(obj.enabled),
      url: typeof obj.url === 'string' ? obj.url : '',
      username: typeof obj.username === 'string' ? obj.username : '',
      password: typeof obj.password === 'string' ? obj.password : '',
      lastSyncAt: typeof obj.lastSyncAt === 'number' ? obj.lastSyncAt : 0,
      lastStatus: typeof obj.lastStatus === 'string' ? obj.lastStatus : ''
    };
  } catch (_e) {
    return def;
  }
}

/** 规范化用户输入的 WebDAV 地址；若传入目录路径则自动补全默认 JSON 文件名。 */
export function normalizeWebDavFileUrl(raw: string): string {
  const s = (raw || '').trim();
  if (!s) {
    return '';
  }
  if (s.endsWith('/')) {
    return `${s}${SYNC_FILENAME}`;
  }
  const lastSlash = s.lastIndexOf('/');
  const tail = lastSlash >= 0 ? s.substring(lastSlash + 1) : s;
  if (tail.indexOf('.') < 0) {
    return `${s}/${SYNC_FILENAME}`;
  }
  return s;
}

/** 纯 TypeScript UTF-8 -> Base64 编码，兼容 ArkTS 与宿主 Node。 */
export function encodeBase64Utf8(text: string): string {
  const bytes: number[] = [];
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xC0 | (code >> 6), 0x80 | (code & 0x3F));
    } else if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
      const next = text.charCodeAt(++i);
      const cp = 0x10000 + (((code & 0x3FF) << 10) | (next & 0x3FF));
      bytes.push(
        0xF0 | (cp >> 18),
        0x80 | ((cp >> 12) & 0x3F),
        0x80 | ((cp >> 6) & 0x3F),
        0x80 | (cp & 0x3F)
      );
    } else {
      bytes.push(0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F));
    }
  }
  let out = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i];
    const hasB1 = i + 1 < bytes.length;
    const hasB2 = i + 2 < bytes.length;
    const b1 = hasB1 ? bytes[i + 1] : 0;
    const b2 = hasB2 ? bytes[i + 2] : 0;
    const trip = (b0 << 16) | (b1 << 8) | b2;
    out += B64_CHARS.charAt((trip >> 18) & 0x3F);
    out += B64_CHARS.charAt((trip >> 12) & 0x3F);
    out += hasB1 ? B64_CHARS.charAt((trip >> 6) & 0x3F) : '=';
    out += hasB2 ? B64_CHARS.charAt(trip & 0x3F) : '=';
  }
  return out;
}

export function buildBasicAuthHeader(username: string, password: string): string {
  return `Basic ${encodeBase64Utf8(`${username}:${password}`)}`;
}

export function buildJournalSyncJson(
  projects: SyncProjectRecord[],
  clips: SyncClipRecord[],
  syncedAt: number = Date.now()
): string {
  const bundle: JournalSyncBundle = {
    format: SYNC_FORMAT,
    version: 1,
    syncedAt: syncedAt,
    projects: projects,
    clips: clips
  };
  return JSON.stringify(bundle, null, 2);
}

function normalizeAspect(raw: unknown): '9:16' | '16:9' | '1:1' {
  if (raw === '16:9' || raw === '1:1') {
    return raw;
  }
  return '9:16';
}

function normalizeArchiveQuality(raw: unknown): '1080p' | '4k' {
  return raw === '4k' ? '4k' : '1080p';
}

export function parseJournalSyncJson(raw: string): ParseSyncOutcome {
  if (!raw || !raw.trim()) {
    return { ok: false, bundle: null, error: '同步文件为空' };
  }
  try {
    const parsed = JSON.parse(raw) as Partial<JournalSyncBundle>;
    if (parsed.format !== SYNC_FORMAT || !Array.isArray(parsed.projects) || !Array.isArray(parsed.clips)) {
      return { ok: false, bundle: null, error: '远端文件不是时光一秒日记同步格式' };
    }
    const projects: SyncProjectRecord[] = [];
    for (let i = 0; i < parsed.projects.length; i++) {
      const p = parsed.projects[i] as Partial<SyncProjectRecord>;
      if (typeof p.id !== 'string' || !p.id || typeof p.name !== 'string') {
        continue;
      }
      projects.push({
        id: p.id,
        name: p.name,
        aspectRatio: normalizeAspect(p.aspectRatio),
        clipDurationMs: typeof p.clipDurationMs === 'number' && p.clipDurationMs > 0 ? p.clipDurationMs : 1000,
        archiveQuality: normalizeArchiveQuality(p.archiveQuality),
        createdAt: typeof p.createdAt === 'number' ? p.createdAt : 0,
        updatedAt: typeof p.updatedAt === 'number' ? p.updatedAt : 0
      });
    }
    const clips: SyncClipRecord[] = [];
    for (let i = 0; i < parsed.clips.length; i++) {
      const c = parsed.clips[i] as Partial<SyncClipRecord>;
      if (typeof c.id !== 'string' || typeof c.projectId !== 'string' || typeof c.date !== 'string') {
        continue;
      }
      clips.push({
        id: c.id,
        projectId: c.projectId,
        date: c.date,
        sourceType: c.sourceType === 'photo' ? 'photo' : 'video',
        durationMs: typeof c.durationMs === 'number' && c.durationMs > 0 ? c.durationMs : 0,
        caption: typeof c.caption === 'string' ? c.caption : '',
        mood: typeof c.mood === 'string' ? c.mood : '',
        tag: typeof c.tag === 'string' ? c.tag : '',
        mute: Boolean(c.mute),
        createdAt: typeof c.createdAt === 'number' ? c.createdAt : 0,
        updatedAt: typeof c.updatedAt === 'number' ? c.updatedAt : 0
      });
    }
    return {
      ok: true,
      bundle: {
        format: SYNC_FORMAT,
        version: typeof parsed.version === 'number' ? parsed.version : 1,
        syncedAt: typeof parsed.syncedAt === 'number' ? parsed.syncedAt : 0,
        projects: projects,
        clips: clips
      },
      error: ''
    };
  } catch (_e) {
    return { ok: false, bundle: null, error: '远端 JSON 解析失败' };
  }
}

/**
 * 按 updatedAt 最新时间合并本地与远端的项目本和日记元数据：
 * - 项目本以 `id` 为主键，远端更新更晚或本地不存在时纳入 `upsertedProjects`；
 * - 每日记录以 `projectId + '#' + date` 为唯一键（与 SQLite UNIQUE(project_id, date) 对齐）：
 *   若本地已有该日切片且远端 updatedAt 更新，保留本地 `id` 与媒体类型，仅更新文字日记字段（caption/mood/tag/durationMs）；
 *   若本地尚无该日记录，也将远端日记元数据落库，方便跨设备查阅时间轴与导出 Markdown。
 */
export function mergeJournalSync(
  localProjects: SyncProjectRecord[],
  localClips: SyncClipRecord[],
  remote: JournalSyncBundle
): MergeSyncOutcome {
  const projectMap = new Map<string, SyncProjectRecord>();
  for (let i = 0; i < localProjects.length; i++) {
    projectMap.set(localProjects[i].id, localProjects[i]);
  }
  const upsertedProjects: SyncProjectRecord[] = [];
  for (let i = 0; i < remote.projects.length; i++) {
    const rp = remote.projects[i];
    const lp = projectMap.get(rp.id);
    if (!lp || rp.updatedAt > lp.updatedAt) {
      projectMap.set(rp.id, rp);
      upsertedProjects.push(rp);
    }
  }

  const clipMap = new Map<string, SyncClipRecord>();
  for (let i = 0; i < localClips.length; i++) {
    const lc = localClips[i];
    clipMap.set(`${lc.projectId}#${lc.date}`, lc);
  }
  const upsertedClips: SyncClipRecord[] = [];
  for (let i = 0; i < remote.clips.length; i++) {
    const rc = remote.clips[i];
    const key = `${rc.projectId}#${rc.date}`;
    const lc = clipMap.get(key);
    if (!lc) {
      clipMap.set(key, rc);
      upsertedClips.push(rc);
    } else if (rc.updatedAt > lc.updatedAt) {
      const merged: SyncClipRecord = {
        id: lc.id,
        projectId: lc.projectId,
        date: lc.date,
        sourceType: lc.sourceType,
        durationMs: lc.durationMs > 0 ? lc.durationMs : rc.durationMs,
        caption: rc.caption,
        mood: rc.mood,
        tag: rc.tag,
        mute: lc.mute,
        createdAt: Math.min(lc.createdAt, rc.createdAt || lc.createdAt),
        updatedAt: rc.updatedAt
      };
      clipMap.set(key, merged);
      upsertedClips.push(merged);
    }
  }

  const mergedProjects = Array.from(projectMap.values()).sort(
    (a: SyncProjectRecord, b: SyncProjectRecord): number => b.updatedAt - a.updatedAt
  );
  const mergedClips = Array.from(clipMap.values()).sort(
    (a: SyncClipRecord, b: SyncClipRecord): number => a.date.localeCompare(b.date)
  );
  return {
    projects: mergedProjects,
    clips: mergedClips,
    upsertedProjects: upsertedProjects,
    upsertedClips: upsertedClips
  };
}
