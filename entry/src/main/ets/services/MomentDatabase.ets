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
      'caption TEXT NOT NULL DEFAULT \'\', mute INTEGER NOT NULL DEFAULT 0, ' +
      'created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, UNIQUE(project_id, date))');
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
      'caption': c.caption,
      'mute': c.mute ? 1 : 0,
      'created_at': c.createdAt,
      'updated_at': c.updatedAt
    };
    return bucket;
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
          out.push({
            id: rs.getString(rs.getColumnIndex('id')),
            projectId: rs.getString(rs.getColumnIndex('project_id')),
            date: rs.getString(rs.getColumnIndex('date')),
            sourceType: rs.getString(rs.getColumnIndex('source_type')) as ClipSource,
            caption: rs.getString(rs.getColumnIndex('caption')),
            mute: rs.getLong(rs.getColumnIndex('mute')) !== 0,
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
