import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConstants } from '../common/Constants';
import { ArchiveQuality, AspectRatio, ClipSource, DailyClip, MomentProject } from '../common/Types';

const TAG = 'MomentDb';

/** 元数据存在 SQLite：项目本与每日切片两张表；媒体文件走沙盒目录（见 ClipFiles）。 */
export class MomentDatabase {
  private static store: relationalStore.RdbStore | null = null;

  static async open(context: common.Context): Promise<void> {
    if (MomentDatabase.store) {
      return;
    }
    const config: relationalStore.StoreConfig = {
      name: AppConstants.DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const store = await relationalStore.getRdbStore(context, config);
    await store.executeSql('CREATE TABLE IF NOT EXISTS projects (' +
      'id TEXT PRIMARY KEY, name TEXT NOT NULL, aspect_ratio TEXT NOT NULL, clip_duration_ms INTEGER NOT NULL, ' +
      'archive_quality TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
    await store.executeSql('CREATE TABLE IF NOT EXISTS clips (' +
      'id TEXT PRIMARY KEY, project_id TEXT NOT NULL, date TEXT NOT NULL, source_type TEXT NOT NULL, ' +
      'duration_ms INTEGER NOT NULL DEFAULT 0, caption TEXT NOT NULL DEFAULT \'\', ' +
      'mood TEXT NOT NULL DEFAULT \'\', tag TEXT NOT NULL DEFAULT \'\', mute INTEGER NOT NULL DEFAULT 0, ' +
      'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, UNIQUE(project_id, date))');

    // 旧版数据库平滑升级：逐列补齐新增字段，已存在时静默跳过
    const migrations: string[] = [
      'ALTER TABLE clips ADD COLUMN duration_ms INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE clips ADD COLUMN mood TEXT NOT NULL DEFAULT \'\'',
      'ALTER TABLE clips ADD COLUMN tag TEXT NOT NULL DEFAULT \'\''
    ];
    for (const sql of migrations) {
      try {
        await store.executeSql(sql);
      } catch (_e) {
        // 列已存在，无需重复迁移
      }
    }
    MomentDatabase.store = store;
  }

  private static bucketForProject(p: MomentProject): relationalStore.ValuesBucket {
    const bucket: relationalStore.ValuesBucket = {
      'id': p.id,
      'name': p.name,
      'aspect_ratio': p.aspectRatio,
      'clip_duration_ms': p.clipDurationMs,
      'archive_quality': p.archiveQuality,
      'created_at': p.createdAt,
      'updated_at': p.updatedAt
    };
    return bucket;
  }

  private static bucketForClip(c: DailyClip): relationalStore.ValuesBucket {
    const bucket: relationalStore.ValuesBucket = {
      'id': c.id,
      'project_id': c.projectId,
      'date': c.date,
      'source_type': c.sourceType,
      'duration_ms': c.durationMs,
      'caption': c.caption,
      'mood': c.mood,
      'tag': c.tag,
      'mute': c.mute ? 1 : 0,
      'created_at': c.createdAt,
      'updated_at': c.updatedAt
    };
    return bucket;
  }

  private static readClipRow(rs: relationalStore.ResultSet): DailyClip {
    const durIdx = rs.getColumnIndex('duration_ms');
    const moodIdx = rs.getColumnIndex('mood');
    const tagIdx = rs.getColumnIndex('tag');
    return {
      id: rs.getString(rs.getColumnIndex('id')),
      projectId: rs.getString(rs.getColumnIndex('project_id')),
      date: rs.getString(rs.getColumnIndex('date')),
      sourceType: rs.getString(rs.getColumnIndex('source_type')) as ClipSource,
      durationMs: durIdx >= 0 ? rs.getLong(durIdx) : 0,
      caption: rs.getString(rs.getColumnIndex('caption')),
      mood: moodIdx >= 0 ? rs.getString(moodIdx) : '',
      tag: tagIdx >= 0 ? rs.getString(tagIdx) : '',
      mute: rs.getLong(rs.getColumnIndex('mute')) !== 0,
      createdAt: rs.getLong(rs.getColumnIndex('created_at')),
      updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
    };
  }

  static async listProjects(): Promise<MomentProject[]> {
    const out: MomentProject[] = [];
    const store = MomentDatabase.store;
    if (!store) {
      return out;
    }
    const predicates = new relationalStore.RdbPredicates('projects');
    predicates.orderByDesc('updated_at');
    const rs = await store.query(predicates);
    try {
      if (rs.goToFirstRow()) {
        do {
          out.push({
            id: rs.getString(rs.getColumnIndex('id')),
            name: rs.getString(rs.getColumnIndex('name')),
            aspectRatio: rs.getString(rs.getColumnIndex('aspect_ratio')) as AspectRatio,
            clipDurationMs: rs.getLong(rs.getColumnIndex('clip_duration_ms')),
            archiveQuality: rs.getString(rs.getColumnIndex('archive_quality')) as ArchiveQuality,
            createdAt: rs.getLong(rs.getColumnIndex('created_at')),
            updatedAt: rs.getLong(rs.getColumnIndex('updated_at'))
          });
        } while (rs.goToNextRow());
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async upsertProject(project: MomentProject): Promise<void> {
    const store = MomentDatabase.store;
    if (!store) {
      return;
    }
    await store.insert('projects', MomentDatabase.bucketForProject(project),
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
  }

  static async deleteProject(projectId: string): Promise<void> {
    const store = MomentDatabase.store;
    if (!store) {
      return;
    }
    const clipPredicates = new relationalStore.RdbPredicates('clips');
    clipPredicates.equalTo('project_id', projectId);
    await store.delete(clipPredicates);
    const predicates = new relationalStore.RdbPredicates('projects');
    predicates.equalTo('id', projectId);
    await store.delete(predicates);
  }

  static async listClips(projectId: string): Promise<DailyClip[]> {
    const out: DailyClip[] = [];
    const store = MomentDatabase.store;
    if (!store) {
      return out;
    }
    const predicates = new relationalStore.RdbPredicates('clips');
    predicates.equalTo('project_id', projectId);
    predicates.orderByAsc('date');
    const rs = await store.query(predicates);
    try {
      if (rs.goToFirstRow()) {
        do {
          out.push(MomentDatabase.readClipRow(rs));
        } while (rs.goToNextRow());
      }
    } finally {
      rs.close();
    }
    return out;
  }

  /** 全部项目本的切片元数据（供 WebDAV 日记同步使用）。 */
  static async listAllClips(): Promise<DailyClip[]> {
    const out: DailyClip[] = [];
    const store = MomentDatabase.store;
    if (!store) {
      return out;
    }
    const predicates = new relationalStore.RdbPredicates('clips');
    predicates.orderByAsc('date');
    const rs = await store.query(predicates);
    try {
      if (rs.goToFirstRow()) {
        do {
          out.push(MomentDatabase.readClipRow(rs));
        } while (rs.goToNextRow());
      }
    } finally {
      rs.close();
    }
    return out;
  }

  /** 按日期倒序读取指定项目本已记录的日期，用于精确统计天数与定位最新缩略图。 */
  static async listClipDatesDesc(projectId: string): Promise<string[]> {
    const out: string[] = [];
    const store = MomentDatabase.store;
    if (!store) {
      return out;
    }
    const predicates = new relationalStore.RdbPredicates('clips');
    predicates.equalTo('project_id', projectId);
    predicates.orderByDesc('date');
    const rs = await store.query(predicates, ['date']);
    try {
      const idx = rs.getColumnIndex('date');
      if (idx >= 0 && rs.goToFirstRow()) {
        do {
          out.push(rs.getString(idx));
        } while (rs.goToNextRow());
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async upsertClip(clip: DailyClip): Promise<void> {
    const store = MomentDatabase.store;
    if (!store) {
      return;
    }
    await store.insert('clips', MomentDatabase.bucketForClip(clip),
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
  }

  static async deleteClip(clipId: string): Promise<void> {
    const store = MomentDatabase.store;
    if (!store) {
      return;
    }
    const predicates = new relationalStore.RdbPredicates('clips');
    predicates.equalTo('id', clipId);
    await store.delete(predicates);
  }

  static async countClips(projectId: string): Promise<number> {
    const store = MomentDatabase.store;
    if (!store) {
      return 0;
    }
    const predicates = new relationalStore.RdbPredicates('clips');
    predicates.equalTo('project_id', projectId);
    const rs = await store.query(predicates, ['date']);
    try {
      return rs.rowCount;
    } finally {
      rs.close();
    }
  }

  static logError(what: string, e: Object): void {
    hilog.error(0x0001, TAG, '%{public}s failed: %{public}s', what, JSON.stringify(e));
  }
}
