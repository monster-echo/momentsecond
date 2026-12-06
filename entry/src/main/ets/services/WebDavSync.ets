import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DailyClip, MomentProject } from '../common/Types';
import {
  buildBasicAuthHeader,
  buildJournalSyncJson,
  defaultWebDavConfig,
  mergeJournalSync,
  normalizeWebDavFileUrl,
  parseJournalSyncJson,
  parseWebDavConfig,
  SyncClipRecord,
  SyncProjectRecord,
  WebDavConfig
} from '../model/SyncProtocol';
import { AppStore } from './AppStore';
import { MomentDatabase } from './MomentDatabase';

const TAG = 'MomentWebDav';
const PREF_KEY = 'webdav_config';

export interface SyncOutcome {
  ok: boolean;
  message: string;
}

/**
 * 可选的 WebDAV 日记元数据同步服务（兼容坚果云、Nextcloud、群晖等标准 WebDAV）：
 * 仅在用户主动填写自有 WebDAV 地址并点击「测试连接 / 立即同步」时通过 HTTPS Basic Auth
 * 双向合并项目本与每日微日记 JSON（心情、标签、备注、时长），视频切片始终留在本地设备。
 */
@ObservedV2
export class WebDavSync {
  private static instance: WebDavSync | null = null;

  @Trace config: WebDavConfig = defaultWebDavConfig();
  @Trace syncing: boolean = false;
  private loaded: boolean = false;

  static getInstance(): WebDavSync {
    if (!WebDavSync.instance) {
      WebDavSync.instance = new WebDavSync();
    }
    return WebDavSync.instance;
  }

  ensureLoaded(store: AppStore): void {
    if (this.loaded) {
      return;
    }
    this.loaded = true;
    const raw = store.prefs.getString(PREF_KEY, '');
    this.config = parseWebDavConfig(raw);
  }

  saveConfig(store: AppStore, next: WebDavConfig): void {
    this.config = {
      enabled: next.enabled,
      url: next.url.trim(),
      username: next.username.trim(),
      password: next.password,
      lastSyncAt: next.lastSyncAt,
      lastStatus: next.lastStatus
    };
    store.prefs.put(PREF_KEY, JSON.stringify(this.config));
    store.prefs.flush().catch(() => {
    });
  }

  async testConnection(cfg: WebDavConfig): Promise<SyncOutcome> {
    const fileUrl = normalizeWebDavFileUrl(cfg.url);
    if (!fileUrl || !/^https?:\/\//i.test(fileUrl)) {
      return { ok: false, message: '请输入以 http:// 或 https:// 开头的 WebDAV 地址' };
    }
    const req = http.createHttp();
    try {
      const headers: Record<string, string> = {};
      if (cfg.username) {
        headers['Authorization'] = buildBasicAuthHeader(cfg.username, cfg.password);
      }
      const resp = await req.request(fileUrl, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 5000,
        readTimeout: 6000
      });
      if (resp.responseCode === 200) {
        return { ok: true, message: '连接成功，云端已有日记同步文件' };
      }
      if (resp.responseCode === 404) {
        return { ok: true, message: '连接成功（首次同步将自动创建云端日记文件）' };
      }
      if (resp.responseCode === 401 || resp.responseCode === 403) {
        return { ok: false, message: `鉴权失败（HTTP ${resp.responseCode}），请检查账号与应用密码` };
      }
      return { ok: false, message: `服务器返回 HTTP ${resp.responseCode}` };
    } catch (e) {
      return { ok: false, message: `连接失败：${e instanceof Error ? e.message : '网络不可达'}` };
    } finally {
      req.destroy();
    }
  }

  async syncNow(store: AppStore): Promise<SyncOutcome> {
    this.ensureLoaded(store);
    const fileUrl = normalizeWebDavFileUrl(this.config.url);
    if (!fileUrl || !/^https?:\/\//i.test(fileUrl)) {
      return { ok: false, message: '请先填写有效的 WebDAV 地址' };
    }
    if (this.syncing) {
      return { ok: false, message: '正在同步中' };
    }
    this.syncing = true;
    const req = http.createHttp();
    try {
      const authHeaders: Record<string, string> = {};
      if (this.config.username) {
        authHeaders['Authorization'] = buildBasicAuthHeader(this.config.username, this.config.password);
      }

      const getResp = await req.request(fileUrl, {
        method: http.RequestMethod.GET,
        header: authHeaders,
        connectTimeout: 6000,
        readTimeout: 10000
      });

      const localProjects = await MomentDatabase.listProjects();
      const localClips = await MomentDatabase.listAllClips();
      let pulledCount = 0;

      if (getResp.responseCode === 200 && typeof getResp.result === 'string' && getResp.result.trim()) {
        const parsed = parseJournalSyncJson(getResp.result);
        if (parsed.ok && parsed.bundle) {
          const merged = mergeJournalSync(
            localProjects.map((p: MomentProject): SyncProjectRecord => WebDavSync.toSyncProject(p)),
            localClips.map((c: DailyClip): SyncClipRecord => WebDavSync.toSyncClip(c)),
            parsed.bundle
          );
          for (const p of merged.upsertedProjects) {
            await MomentDatabase.upsertProject(WebDavSync.toMomentProject(p));
          }
          for (const c of merged.upsertedClips) {
            await MomentDatabase.upsertClip(WebDavSync.toDailyClip(c));
          }
          pulledCount = merged.upsertedProjects.length + merged.upsertedClips.length;
          if (pulledCount > 0) {
            await store.reloadProjects();
          }
        } else {
          hilog.warn(0x0001, TAG, 'remote json invalid: %{public}s', parsed.error);
        }
      } else if (getResp.responseCode === 401 || getResp.responseCode === 403) {
        const msg = `同步失败：鉴权被拒（HTTP ${getResp.responseCode}）`;
        this.recordStatus(store, msg);
        return { ok: false, message: msg };
      } else if (getResp.responseCode !== 404 && getResp.responseCode >= 400) {
        const msg = `同步失败：HTTP ${getResp.responseCode}`;
        this.recordStatus(store, msg);
        return { ok: false, message: msg };
      }

      const finalProjects = await MomentDatabase.listProjects();
      const finalClips = await MomentDatabase.listAllClips();
      const body = buildJournalSyncJson(
        finalProjects.map((p: MomentProject): SyncProjectRecord => WebDavSync.toSyncProject(p)),
        finalClips.map((c: DailyClip): SyncClipRecord => WebDavSync.toSyncClip(c)),
        Date.now()
      );
      const putHeaders: Record<string, string> = {
        'Content-Type': 'application/json; charset=utf-8'
      };
      if (this.config.username) {
        putHeaders['Authorization'] = buildBasicAuthHeader(this.config.username, this.config.password);
      }
      const putResp = await req.request(fileUrl, {
        method: http.RequestMethod.PUT,
        header: putHeaders,
        extraData: body,
        connectTimeout: 6000,
        readTimeout: 12000
      });
      if (putResp.responseCode >= 200 && putResp.responseCode < 300) {
        const summary = pulledCount > 0
          ? `已合并云端 ${pulledCount} 项更新并回写（共 ${finalClips.length} 条日记）`
          : `已同步 ${finalProjects.length} 本项目、${finalClips.length} 条日记到云端`;
        this.recordStatus(store, summary);
        return { ok: true, message: summary };
      }
      const failMsg = `上传失败：HTTP ${putResp.responseCode}`;
      this.recordStatus(store, failMsg);
      return { ok: false, message: failMsg };
    } catch (e) {
      const msg = `同步失败：${e instanceof Error ? e.message : '网络异常'}`;
      this.recordStatus(store, msg);
      return { ok: false, message: msg };
    } finally {
      req.destroy();
      this.syncing = false;
    }
  }

  private static toSyncProject(p: MomentProject): SyncProjectRecord {
    return {
      id: p.id,
      name: p.name,
      aspectRatio: p.aspectRatio,
      clipDurationMs: p.clipDurationMs,
      archiveQuality: p.archiveQuality,
      createdAt: p.createdAt,
      updatedAt: p.updatedAt
    };
  }

  private static toMomentProject(p: SyncProjectRecord): MomentProject {
    return {
      id: p.id,
      name: p.name,
      aspectRatio: p.aspectRatio,
      clipDurationMs: p.clipDurationMs,
      archiveQuality: p.archiveQuality,
      createdAt: p.createdAt,
      updatedAt: p.updatedAt
    };
  }

  private static toSyncClip(c: DailyClip): SyncClipRecord {
    return {
      id: c.id,
      projectId: c.projectId,
      date: c.date,
      sourceType: c.sourceType,
      durationMs: c.durationMs,
      caption: c.caption,
      mood: c.mood,
      tag: c.tag,
      mute: c.mute,
      createdAt: c.createdAt,
      updatedAt: c.updatedAt
    };
  }

  private static toDailyClip(c: SyncClipRecord): DailyClip {
    return {
      id: c.id,
      projectId: c.projectId,
      date: c.date,
      sourceType: c.sourceType,
      durationMs: c.durationMs,
      caption: c.caption,
      mood: c.mood,
      tag: c.tag,
      mute: c.mute,
      createdAt: c.createdAt,
      updatedAt: c.updatedAt
    };
  }

  private recordStatus(store: AppStore, status: string): void {
    this.saveConfig(store, {
      enabled: true,
      url: this.config.url,
      username: this.config.username,
      password: this.config.password,
      lastSyncAt: Date.now(),
      lastStatus: status
    });
  }
}
