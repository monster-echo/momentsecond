import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Ids, ZipBackup } from 'core-storage';
import { ArchiveQuality, AspectRatio, ClipSource, DailyClip, MomentProject } from '../common/Types';
import { Formats } from '../common/Formats';
import { MomentDatabase } from './MomentDatabase';
import { ClipFiles } from './ClipFiles';
import { FileOutput } from './FileOutput';

const TAG = 'MomentBackup';

/** 备份包里的 manifest.json。 */
export interface BackupManifest {
  format: string;
  version: number;
  exportedAt: number;
  project: MomentProject;
  clips: BackupClipRow[];
}

export interface BackupClipRow {
  date: string;
  sourceType: ClipSource;
  durationMs?: number;
  caption: string;
  mood?: string;
  tag?: string;
  mute: boolean;
  createdAt: number;
  updatedAt: number;
}

/** 选了备份文件之后的预览：告诉用户里面有什么，再决定合并还是覆盖。 */
export interface BackupPreview {
  manifest: BackupManifest;
  clipCount: number;
  fileCount: number;
  /** 解压出来的目录，确认导入时从这里拷贝 */
  stagingDir: string;
}

/**
 * 整本 ZIP 备份：一个项目本打成一个归档（全部 1 秒切片 + 缩略图 + manifest.json），
 * 换机时通过「从备份恢复」完整找回。全程本机文件，不经过任何服务器。
 */
export class BackupService {
  private static safeName(name: string): string {
    return name.replace(/[\\\\/:*?"<>|\\s]+/g, '_').substring(0, 40) || '项目本';
  }

  /** 导出当前项目本：先在缓存里打包，再交给系统保存面板。返回 false 表示用户取消。 */
  static async exportProject(context: common.Context, project: MomentProject, clips: DailyClip[]): Promise<boolean> {
    const staging = `${ClipFiles.cacheDir(context)}/backup_${Ids.newId()}`;
    fs.mkdirSync(`${staging}/clips`, true);
    fs.mkdirSync(`${staging}/thumbs`, true);
    const rows: BackupClipRow[] = [];
    for (const clip of clips) {
      const clipFile = ClipFiles.clipPath(context, project.id, clip.date);
      if (!fs.accessSync(clipFile)) {
        // 切片文件已经不在了（被系统清理或迁移中断）：不要把空记录带出去
        continue;
      }
      fs.copyFileSync(clipFile, `${staging}/clips/${clip.date}.mp4`);
      const thumb = ClipFiles.thumbPath(context, project.id, clip.date);
      if (fs.accessSync(thumb)) {
        fs.copyFileSync(thumb, `${staging}/thumbs/${clip.date}.jpg`);
      }
      const row: BackupClipRow = {
        date: clip.date,
        sourceType: clip.sourceType,
        durationMs: clip.durationMs,
        caption: clip.caption,
        mood: clip.mood,
        tag: clip.tag,
        mute: clip.mute,
        createdAt: clip.createdAt,
        updatedAt: clip.updatedAt
      };
      rows.push(row);
    }
    const manifest: BackupManifest = {
      format: 'moment-second-backup',
      version: 2,
      exportedAt: Date.now(),
      project: project,
      clips: rows
    };
    const manifestFd = fs.openSync(`${staging}/manifest.json`,
      fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC).fd;
    fs.writeSync(manifestFd, JSON.stringify(manifest));
    fs.closeSync(manifestFd);

    const stamp = Formats.dateKey(new Date()).replace(/-/g, '');
    const fileName = `时光一秒_备份_${BackupService.safeName(project.name)}_${stamp}.zip`;
    const zipPath = `${ClipFiles.cacheDir(context)}/${fileName}`;
    await ZipBackup.compressDir(staging, zipPath);
    fs.rmdirSync(staging);
    try {
      const options: picker.DocumentSaveOptions = { newFileNames: [fileName] };
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (uris.length === 0) {
        return false;
      }
      FileOutput.writeToUri(zipPath, uris[0]);
      return true;
    } finally {
      if (fs.accessSync(zipPath)) {
        fs.unlinkSync(zipPath);
      }
    }
  }

  /** 选一个备份文件并解压预览。用户取消返回 null；文件不是本 App 的备份时抛错。 */
  static async pickAndPreview(context: common.Context): Promise<BackupPreview | null> {
    let uris: string[] = [];
    try {
      // 过滤器是「描述|后缀」：没有竖线时整串会被当成后缀，一个文件都列不出来
      const options: picker.DocumentSelectOptions = { maxSelectNumber: 1, fileSuffixFilters: ['备份包 (.zip)|.zip'] };
      uris = await new picker.DocumentViewPicker(context).select(options);
    } catch (e) {
      hilog.info(0x0001, TAG, 'pick backup ended %{public}s', JSON.stringify(e));
      return null;
    }
    if (uris.length === 0) {
      return null;
    }
    const staging = `${ClipFiles.cacheDir(context)}/restore_${Ids.newId()}`;
    const zipPath = `${staging}.zip`;
    try {
      FileOutput.readUriToPath(uris[0], zipPath);
    } catch (e) {
      hilog.warn(0x0001, TAG, 'read backup failed %{public}s', JSON.stringify(e));
      throw new Error('无法读取这个备份文件，换一个再试');
    }
    await ZipBackup.decompressTo(zipPath, staging);
    const manifestPath = BackupService.findManifest(staging);
    if (!manifestPath) {
      throw new Error('这个压缩包不是时光一秒的备份');
    }
    const parsed = JSON.parse(fs.readTextSync(manifestPath)) as BackupManifest;
    if (parsed.format !== 'moment-second-backup' || !parsed.project || !Array.isArray(parsed.clips)) {
      throw new Error('这个压缩包不是时光一秒的备份');
    }
    return {
      manifest: parsed,
      clipCount: parsed.clips.length,
      fileCount: BackupService.countFiles(staging) - 1,
      stagingDir: staging
    };
  }

  /**
   * 执行导入。overwrite=false 时只补目标项目本里还没有的日期；true 时清空后整本恢复。
   * 返回导入的条数。
   */
  static async applyImport(context: common.Context, preview: BackupPreview, overwrite: boolean,
    onProgress?: (done: number, total: number) => void): Promise<number> {
    const source = preview.manifest;
    const existing = (await MomentDatabase.listProjects()).find((p: MomentProject) => p.id === source.project.id);
    let target: MomentProject = existing ? existing : source.project;
    if (!existing) {
      await MomentDatabase.upsertProject(target);
    }
    if (overwrite) {
      for (const old of await MomentDatabase.listClips(target.id)) {
        ClipFiles.deleteClipFiles(context, target.id, old.date);
        await MomentDatabase.deleteClip(old.id);
      }
    }
    const root = preview.stagingDir;
    const present = new Set<string>((await MomentDatabase.listClips(target.id)).map((c: DailyClip) => c.date));
    const total = source.clips.length;
    let imported = 0;
    for (const row of source.clips) {
      if (!overwrite && present.has(row.date)) {
        continue;
      }
      const src = `${root}/clips/${row.date}.mp4`;
      if (!fs.accessSync(src)) {
        continue;
      }
      ClipFiles.projectDir(context, target.id);
      fs.copyFileSync(src, ClipFiles.clipPath(context, target.id, row.date));
      const srcThumb = `${root}/thumbs/${row.date}.jpg`;
      if (fs.accessSync(srcThumb)) {
        fs.copyFileSync(srcThumb, ClipFiles.thumbPath(context, target.id, row.date));
      }
      const clip: DailyClip = {
        id: Ids.newId(),
        projectId: target.id,
        date: row.date,
        sourceType: row.sourceType,
        durationMs: typeof row.durationMs === 'number' && row.durationMs > 0 ? row.durationMs : 0,
        caption: row.caption ?? '',
        mood: typeof row.mood === 'string' ? row.mood : '',
        tag: typeof row.tag === 'string' ? row.tag : '',
        mute: row.mute,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt
      };
      await MomentDatabase.upsertClip(clip);
      imported += 1;
      if (onProgress) {
        onProgress(imported, total);
      }
    }
    const updated: MomentProject = {
      id: target.id,
      name: target.name,
      aspectRatio: target.aspectRatio,
      clipDurationMs: target.clipDurationMs,
      archiveQuality: target.archiveQuality,
      createdAt: target.createdAt,
      updatedAt: Date.now()
    };
    target = updated;
    await MomentDatabase.upsertProject(target);
    BackupService.cleanup(preview);
    return imported;
  }

  static cleanup(preview: BackupPreview | null): void {
    if (!preview) {
      return;
    }
    try {
      if (fs.accessSync(preview.stagingDir)) {
        fs.rmdirSync(preview.stagingDir);
      }
      const zip = `${preview.stagingDir}.zip`;
      if (fs.accessSync(zip)) {
        fs.unlinkSync(zip);
      }
    } catch (e) {
      hilog.warn(0x0001, TAG, 'cleanup failed %{public}s', JSON.stringify(e));
    }
  }

  private static findManifest(dir: string): string {
    const direct = `${dir}/manifest.json`;
    if (fs.accessSync(direct)) {
      return direct;
    }
    // 有的解压工具会多包一层目录
    for (const name of fs.listFileSync(dir)) {
      const child = `${dir}/${name}`;
      if (fs.statSync(child).isDirectory() && fs.accessSync(`${child}/manifest.json`)) {
        return `${child}/manifest.json`;
      }
    }
    return '';
  }

  private static countFiles(dir: string): number {
    let count = 0;
    for (const name of fs.listFileSync(dir)) {
      const child = `${dir}/${name}`;
      if (fs.statSync(child).isDirectory()) {
        count += BackupService.countFiles(child);
      } else {
        count += 1;
      }
    }
    return count;
  }
}
