import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Ids, PrefsStore } from 'core-storage';
import { IapActionResult, IapProduct, IapService, ProLicense } from 'core-iap';
import { ThemeManager, ThemeModes } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { AppError } from '../common/AppError';
import { Formats } from '../common/Formats';
import {
  ArchiveQuality,
  AspectRatio,
  DailyClip,
  IngestRequest,
  MomentProject
} from '../common/Types';
import { BatchAssignedSlot, sanitizeClipDurationMs } from '../model/JournalLogic';
import { MomentDatabase } from './MomentDatabase';
import { ClipFiles } from './ClipFiles';
import { MediaInfo } from 'libmomentmedia.so';
import { EngineError, EngineJobs, MediaEngine, PhotoMotion, RenderClipRequest } from './MediaEngine';
import { PhotoDecoder } from './PhotoDecoder';
import { ReminderService } from './ReminderService';
import { WidgetPublisher } from '../widget/WidgetPublisher';

const TAG = 'MomentStore';

/** Pro 商品的本地目录：价格在真机上由应用市场下发，这里的只做兜底。 */
export const PRO_PRODUCT: IapProduct = {
  productId: AppConstants.IAP_PRO_PRODUCT_ID,
  title: AppConstants.IAP_PRODUCT_TITLE,
  priceText: AppConstants.PRO_PRICE_TEXT,
  description: '一次买断，永久解锁：无限项目本、1080P/4K 无水印导出、胶片与手写时间戳、全曲库与本机配乐混音、1.5s/2s/3s 片段时长'
};

/**
 * 全局状态与业务编排（V2 状态管理：@Trace 字段变化会自动刷新引用它的界面）。
 * 单例；EntryAbility 启动时 init，之后各页面直接 getInstance。
 */
@ObservedV2
export class AppStore {
  /**
   * 惰性创建：不能在静态字段里直接 new。那样实例会在类定义期（装饰器生效之前）创建，
   * @Trace 字段的变化就不再通知界面，表现为全局状态改了但页面不刷新。
   */
  private static instance: AppStore | null = null;

  static getInstance(): AppStore {
    if (!AppStore.instance) {
      AppStore.instance = new AppStore();
    }
    return AppStore.instance;
  }

  context: common.Context | null = null;
  prefs: PrefsStore = new PrefsStore(AppConstants.PREFS_NAME);

  @Trace ready: boolean = false;
  @Trace projects: MomentProject[] = [];
  @Trace projectCounts: Record<string, number> = {};
  @Trace projectThumbs: Record<string, string> = {};
  @Trace currentProjectId: string = '';
  @Trace clips: DailyClip[] = [];
  @Trace isPro: boolean = false;
  @Trace proPrice: string = '';
  @Trace proPriceKnown: boolean = false;
  @Trace themeMode: string = 'system';
  @Trace privacyAccepted: boolean = false;
  @Trace reminderEnabled: boolean = false;
  @Trace reminderHour: number = 21;
  @Trace reminderMinute: number = 0;
  @Trace storageBytes: number = 0;
  @Trace busy: boolean = false;
  /** 遮罩上的「取消」只在能真正中断时出现（恢复备份这类不可中断的任务不显示） */
  @Trace busyCancellable: boolean = true;
  @Trace busyText: string = '';
  @Trace progress: number = 0;
  /** 当前 Tab：0 日历 / 1 项目 / 2 合成 / 3 我的 */
  @Trace tab: number = 0;
  /** 「我的」二级分区：'' / 'appearance' / 'data' / 'about'（由 Index.onBackPress 协同拦截返回键） */
  @Trace meSection: string = '';
  /** 日历正在看的月份（当月 1 日的 key） */
  @Trace viewMonthKey: string = '';
  /** 最近一次入库的日期，首页用来提示「今日已记录」 */
  @Trace lastIngestDate: string = '';
  /** 「回到今天」的请求计数：每次 +1，日历视图收到后翻回当月 */
  @Trace jumpHomeRequest: number = 0;
  /** 桌面卡片 / 快捷方式点进来要直接开始记录：每次 +1 */
  @Trace quickRecordRequest: number = 0;
  /** 桌面快捷方式点进来直达时间轴视图：每次 +1 */
  @Trace timelineViewRequest: number = 0;
  /** 窗口宽度（vp），EntryAbility 在窗口变化时更新 */
  @Trace windowWidthVp: number = 360;
  @Trace windowHeightVp: number = 780;

  private ingestJobId: number = -1;
  private batchCancelled: boolean = false;
  private pendingLaunchAction: string = '';

  // ---------------- 启动 ----------------

  async init(context: common.Context): Promise<void> {
    this.context = context;
    this.prefs.openSync(context);
    this.themeMode = ThemeModes.parse(this.prefs.getString('themeMode', 'system'));
    this.isPro = ProLicense.isPro(this.prefs);
    // 隐私声明由平台隐私托管在应用启动前完成，应用内不再二次拦截。
    this.privacyAccepted = true;
    this.prefs.put('privacyAccepted', true);
    this.reminderEnabled = this.prefs.getBool('reminderEnabled', false);
    this.reminderHour = this.prefs.getNumber('reminderHour', 21);
    this.reminderMinute = this.prefs.getNumber('reminderMinute', 0);
    ReminderService.setReminderId(this.prefs.getNumber('reminderId', -1));
    this.viewMonthKey = Formats.dateKey(Formats.monthStart(new Date()));
    // 上次运行留下的预览、角标、临时成片都清掉
    ClipFiles.clearCache(context);

    await MomentDatabase.open(context);
    this.projects = await MomentDatabase.listProjects();
    const savedId = this.prefs.getString('currentProjectId', '');
    const saved = this.projects.find((p: MomentProject) => p.id === savedId);
    const target = saved ? saved : (this.projects.length > 0 ? this.projects[0] : null);
    if (target) {
      await this.selectProject(target.id);
    }
    await this.refreshProjectSummaries();
    this.ready = true;
    if (this.pendingLaunchAction) {
      const queued = this.pendingLaunchAction;
      this.pendingLaunchAction = '';
      this.applyLaunchAction(queued);
    }
    this.refreshStorage();
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  /** 首帧之前同步定主题：避免先浅后深闪一下。 */
  applyBootTheme(appContext: common.ApplicationContext): void {
    this.prefs.openSync(appContext);
    const mode = ThemeModes.parse(this.prefs.getString('themeMode', 'system'));
    this.themeMode = mode;
    ThemeManager.applyMode(mode);
  }

  requireContext(): common.Context {
    if (!this.context) {
      throw new AppError('应用尚未准备好，请稍后再试');
    }
    return this.context;
  }

  // ---------------- 查询 ----------------

  currentProject(): MomentProject | null {
    for (const project of this.projects) {
      if (project.id === this.currentProjectId) {
        return project;
      }
    }
    return null;
  }

  clipOn(date: string): DailyClip | null {
    for (const clip of this.clips) {
      if (clip.date === date) {
        return clip;
      }
    }
    return null;
  }

  clipDatesDesc(): string[] {
    return this.clips.map((c: DailyClip) => c.date).sort((a: string, b: string) => b.localeCompare(a));
  }

  latestThumbPath(): string {
    const project = this.currentProject();
    if (!project || !this.context) {
      return '';
    }
    return ClipFiles.latestThumb(this.context, project.id, this.clipDatesDesc());
  }

  projectCountOf(projectId: string): number {
    if (projectId === this.currentProjectId) {
      return this.clips.length;
    }
    const cached = this.projectCounts[projectId];
    return typeof cached === 'number' ? cached : 0;
  }

  projectThumbOf(projectId: string): string {
    const cached = this.projectThumbs[projectId];
    if (typeof cached === 'string' && cached.length > 0) {
      return cached;
    }
    return projectId === this.currentProjectId ? this.latestThumbPath() : '';
  }

  totalRecordedDays(): number {
    let sum = 0;
    for (const project of this.projects) {
      sum += this.projectCountOf(project.id);
    }
    return sum;
  }

  async refreshProjectSummaries(): Promise<void> {
    const context = this.context;
    if (!context) {
      return;
    }
    const counts: Record<string, number> = {};
    const thumbs: Record<string, string> = {};
    for (const project of this.projects) {
      const dates = await MomentDatabase.listClipDatesDesc(project.id);
      counts[project.id] = dates.length;
      thumbs[project.id] = ClipFiles.latestThumb(context, project.id, dates);
    }
    this.projectCounts = counts;
    this.projectThumbs = thumbs;
  }

  refreshStorage(): void {
    if (!this.context) {
      return;
    }
    this.storageBytes = ClipFiles.storageBytes(this.context);
  }

  // ---------------- 项目本 ----------------

  canAddProject(): boolean {
    return this.isPro || this.projects.length < AppConstants.FREE_MAX_PROJECTS;
  }

  async createProject(name: string, aspectRatio: AspectRatio, clipDurationMs: number,
    archiveQuality: ArchiveQuality): Promise<MomentProject> {
    if (!this.canAddProject()) {
      throw new AppError('免费版包含 1 个项目本，解锁 Pro 后可以创建多个', true);
    }
    const context = this.requireContext();
    const now = Date.now();
    const safeDuration = sanitizeClipDurationMs(clipDurationMs, this.isPro, AppConstants.FREE_MAX_CLIP_MS);
    const project: MomentProject = {
      id: Ids.newId(),
      name: name.trim().length > 0 ? name.trim() : '我的每一天',
      aspectRatio: aspectRatio,
      clipDurationMs: safeDuration,
      archiveQuality: this.isPro ? archiveQuality : '1080p',
      createdAt: now,
      updatedAt: now
    };
    ClipFiles.projectDir(context, project.id);
    await MomentDatabase.upsertProject(project);
    this.projects = [project].concat(this.projects);
    await this.selectProject(project.id);
    await this.refreshProjectSummaries();
    WidgetPublisher.publish(this).catch(() => {
    });
    return project;
  }

  async renameProject(projectId: string, name: string): Promise<void> {
    const trimmed = name.trim();
    if (!trimmed) {
      throw new AppError('请输入项目本名称');
    }
    const target = this.projects.find((p: MomentProject) => p.id === projectId);
    if (!target) {
      return;
    }
    const updated: MomentProject = {
      id: target.id,
      name: trimmed.substring(0, 20),
      aspectRatio: target.aspectRatio,
      clipDurationMs: target.clipDurationMs,
      archiveQuality: target.archiveQuality,
      createdAt: target.createdAt,
      updatedAt: Date.now()
    };
    await MomentDatabase.upsertProject(updated);
    this.projects = this.projects.map((p: MomentProject) => p.id === projectId ? updated : p);
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  async ensureProject(): Promise<MomentProject> {
    const current = this.currentProject();
    if (current) {
      return current;
    }
    return this.createProject(`${new Date().getFullYear()} 每一天`, '9:16', AppConstants.FREE_MAX_CLIP_MS, '1080p');
  }

  /** 从备份导入或云同步绕过 Store 的写入之后，重新读一遍项目本列表与封面统计。 */
  async reloadProjects(): Promise<void> {
    this.projects = await MomentDatabase.listProjects();
    if (!this.projects.some((p: MomentProject) => p.id === this.currentProjectId)) {
      this.currentProjectId = this.projects.length > 0 ? this.projects[0].id : '';
      this.prefs.put('currentProjectId', this.currentProjectId);
    }
    await this.loadClips();
    await this.refreshProjectSummaries();
    this.refreshStorage();
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  async selectProject(projectId: string): Promise<void> {
    this.currentProjectId = projectId;
    this.prefs.put('currentProjectId', projectId);
    this.prefs.flush().catch(() => {
    });
    await this.loadClips();
    this.viewMonthKey = Formats.dateKey(Formats.monthStart(new Date()));
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  private async loadClips(): Promise<void> {
    this.clips = this.currentProjectId ? await MomentDatabase.listClips(this.currentProjectId) : [];
  }

  async deleteProject(projectId: string): Promise<void> {
    const context = this.requireContext();
    for (const clip of await MomentDatabase.listClips(projectId)) {
      ClipFiles.deleteClipFiles(context, projectId, clip.date);
    }
    ClipFiles.deleteProjectFiles(context, projectId);
    await MomentDatabase.deleteProject(projectId);
    this.projects = this.projects.filter((p: MomentProject) => p.id !== projectId);
    if (this.currentProjectId === projectId) {
      this.currentProjectId = this.projects.length > 0 ? this.projects[0].id : '';
      await this.loadClips();
      this.prefs.put('currentProjectId', this.currentProjectId);
    }
    await this.refreshProjectSummaries();
    this.refreshStorage();
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  // ---------------- 入库 / 编辑 ----------------

  private begin(text: string): void {
    this.busy = true;
    this.busyCancellable = true;
    this.busyText = text;
    this.progress = 0;
    this.batchCancelled = false;
    this.ingestJobId = EngineJobs.newId();
  }

  private end(): void {
    this.busy = false;
    this.busyText = '';
    this.ingestJobId = -1;
    this.batchCancelled = false;
  }

  cancelIngest(): void {
    this.batchCancelled = true;
    if (this.ingestJobId >= 0) {
      EngineJobs.cancel(this.ingestJobId);
    }
  }

  /** 把一段视频截取指定时长归一化入库。 */
  async ingestVideo(request: IngestRequest): Promise<void> {
    const context = this.requireContext();
    const project = await this.ensureProject();
    this.begin('正在读取视频…');
    try {
      await this.renderAndSaveVideo(context, project, request, this.ingestJobId,
        (stageText: string): void => {
          this.busyText = stageText;
        },
        (p: number): void => {
          this.progress = p;
        },
        true
      );
    } finally {
      this.end();
    }
  }

  /** 一张照片 → 带 Ken Burns 动效与画幅适配（铺满裁切 / 模糊留白）的视频片段。 */
  async ingestPhoto(request: IngestRequest): Promise<void> {
    const context = this.requireContext();
    const project = await this.ensureProject();
    this.begin('正在读取照片…');
    try {
      await this.renderAndSavePhoto(context, project, request, this.ingestJobId,
        (stageText: string): void => {
          this.busyText = stageText;
        },
        (p: number): void => {
          this.progress = p;
        },
        true
      );
    } finally {
      this.end();
    }
  }

  /**
   * 相册批量智能补录：按排期顺序逐条归一化入库（视频自动取居中/开头 1s，照片自动 zoomIn 运镜），
   * 全程展示 `正在智能补录 X / N…` 并支持随时取消（已完成天数自动保留）。
   */
  async ingestBatch(slots: BatchAssignedSlot[], trimCenter: boolean = true): Promise<BatchIngestResult> {
    const context = this.requireContext();
    const project = await this.ensureProject();
    const active = slots.filter((s: BatchAssignedSlot): boolean => s.status !== 'skip' && s.assignedDate.length > 0);
    if (active.length === 0) {
      return { completed: 0, failed: 0, cancelled: false, lastMonthKey: '' };
    }
    const targetDurationMs = sanitizeClipDurationMs(project.clipDurationMs, this.isPro, project.clipDurationMs);
    this.busy = true;
    this.busyCancellable = true;
    this.progress = 0;
    this.batchCancelled = false;

    let completed = 0;
    let failed = 0;
    let lastAssignedDate = '';

    try {
      for (let i = 0; i < active.length; i++) {
        if (this.batchCancelled) {
          break;
        }
        const item = active[i];
        const stepLabel = `正在智能补录 ${i + 1} / ${active.length}…`;
        this.busyText = stepLabel;
        this.progress = i / active.length;
        this.ingestJobId = EngineJobs.newId();
        const jobId = this.ingestJobId;

        const existing = this.clipOn(item.assignedDate);
        const keepCaption = existing ? existing.caption : '';
        const keepMood = existing ? existing.mood : '';
        const keepTag = existing ? existing.tag : '';

        try {
          if (item.sourceType === 'video') {
            const info: MediaInfo = await MediaEngine.inspect(item.uri);
            const maxStart = Math.max(0, info.durationMs - targetDurationMs - 80);
            const preferredStart = trimCenter && info.durationMs > targetDurationMs + 600
              ? Math.floor((info.durationMs - targetDurationMs) / 2)
              : 0;
            const req: IngestRequest = {
              date: item.assignedDate,
              sourceUri: item.uri,
              sourceType: 'video',
              durationMs: targetDurationMs,
              startMs: Math.min(Math.max(0, preferredStart), maxStart),
              fit: 'cover',
              mute: false,
              caption: keepCaption,
              mood: keepMood,
              tag: keepTag,
              motion: 'zoomIn'
            };
            await this.renderAndSaveVideo(context, project, req, jobId,
              (_stage: string): void => {
                this.busyText = stepLabel;
              },
              (p: number): void => {
                this.progress = (i + p) / active.length;
              },
              false
            );
          } else {
            const req: IngestRequest = {
              date: item.assignedDate,
              sourceUri: item.uri,
              sourceType: 'photo',
              durationMs: targetDurationMs,
              startMs: 0,
              fit: 'cover',
              mute: false,
              caption: keepCaption,
              mood: keepMood,
              tag: keepTag,
              motion: 'zoomIn'
            };
            await this.renderAndSavePhoto(context, project, req, jobId,
              (_stage: string): void => {
                this.busyText = stepLabel;
              },
              (p: number): void => {
                this.progress = (i + p) / active.length;
              },
              false
            );
          }
          completed += 1;
          lastAssignedDate = item.assignedDate;
        } catch (itemErr) {
          if (itemErr instanceof EngineError && itemErr.cancelled) {
            this.batchCancelled = true;
            break;
          }
          hilog.warn(0x0001, TAG, 'batch item failed date=%{public}s err=%{public}s', item.assignedDate,
            JSON.stringify(itemErr));
          failed += 1;
        }
      }

      if (completed > 0) {
        const now = Date.now();
        const refreshed: MomentProject = {
          id: project.id,
          name: project.name,
          aspectRatio: project.aspectRatio,
          clipDurationMs: project.clipDurationMs,
          archiveQuality: project.archiveQuality,
          createdAt: project.createdAt,
          updatedAt: now
        };
        await MomentDatabase.upsertProject(refreshed);
        this.projects = this.projects.map((p: MomentProject) => p.id === project.id ? refreshed : p);
        await this.loadClips();
        await this.refreshProjectSummaries();
        this.lastIngestDate = lastAssignedDate;
        this.refreshStorage();
        WidgetPublisher.publish(this).catch(() => {
        });
      }
      const lastMonthKey = lastAssignedDate.length >= 7 ? `${lastAssignedDate.substring(0, 7)}-01` : '';
      return {
        completed: completed,
        failed: failed,
        cancelled: this.batchCancelled,
        lastMonthKey: lastMonthKey
      };
    } finally {
      this.end();
    }
  }

  private async renderAndSaveVideo(
    context: common.Context,
    project: MomentProject,
    request: IngestRequest,
    jobId: number,
    onStage: (text: string) => void,
    onProgress: (p: number) => void,
    refreshImmediately: boolean
  ): Promise<void> {
    const size = Formats.frameSize(project.aspectRatio, project.archiveQuality);
    const effectiveMs = sanitizeClipDurationMs(request.durationMs, this.isPro, project.clipDurationMs);
    const existed = this.clipOn(request.date) !== null;
    try {
      const info: MediaInfo = await MediaEngine.inspect(request.sourceUri);
      const maxStart = Math.max(0, info.durationMs - effectiveMs - 80);
      const startMs = Math.min(Math.max(0, request.startMs), maxStart);
      onStage('正在截取并归一化…');
      const render: RenderClipRequest = {
        outPath: ClipFiles.clipPath(context, project.id, request.date),
        width: size.width,
        height: size.height,
        fps: AppConstants.FPS,
        durationMs: effectiveMs,
        video: request.sourceUri,
        startMs: startMs,
        fit: request.fit,
        mute: request.mute
      };
      const result = await MediaEngine.renderClip(jobId, render, onProgress);
      if (result.frames <= 0) {
        throw new AppError('没能从这段视频里截出画面');
      }
      onStage('正在生成缩略图…');
      await ClipFiles.makeThumb(context, render.outPath, ClipFiles.thumbPath(context, project.id, request.date),
        size.width, size.height);
      await this.commitClip(project, request, effectiveMs, refreshImmediately);
    } catch (e) {
      if (!existed) {
        ClipFiles.deleteClipFiles(context, project.id, request.date);
      }
      throw e as Error;
    }
  }

  private async renderAndSavePhoto(
    context: common.Context,
    project: MomentProject,
    request: IngestRequest,
    jobId: number,
    onStage: (text: string) => void,
    onProgress: (p: number) => void,
    refreshImmediately: boolean
  ): Promise<void> {
    const size = Formats.frameSize(project.aspectRatio, project.archiveQuality);
    const effectiveMs = sanitizeClipDurationMs(request.durationMs, this.isPro, project.clipDurationMs);
    const existed = this.clipOn(request.date) !== null;
    try {
      const photo = await PhotoDecoder.decode(request.sourceUri,
        { width: size.width, height: size.height, longSideLimit: Formats.photoLongSideLimit(project.archiveQuality) },
        request.motion as PhotoMotion);
      onStage('正在生成片段…');
      const render: RenderClipRequest = {
        outPath: ClipFiles.clipPath(context, project.id, request.date),
        width: size.width,
        height: size.height,
        fps: AppConstants.FPS,
        durationMs: effectiveMs,
        photo: photo,
        fit: request.fit
      };
      await MediaEngine.renderClip(jobId, render, onProgress);
      onStage('正在生成缩略图…');
      await ClipFiles.makeThumb(context, render.outPath, ClipFiles.thumbPath(context, project.id, request.date),
        size.width, size.height);
      await this.commitClip(project, request, effectiveMs, refreshImmediately);
    } catch (e) {
      if (!existed) {
        ClipFiles.deleteClipFiles(context, project.id, request.date);
      }
      throw e as Error;
    }
  }

  private async commitClip(
    project: MomentProject,
    request: IngestRequest,
    effectiveMs: number,
    refreshImmediately: boolean = true
  ): Promise<void> {
    const existing = this.clipOn(request.date);
    const now = Date.now();
    const clip: DailyClip = {
      id: existing ? existing.id : Ids.newId(),
      projectId: project.id,
      date: request.date,
      sourceType: request.sourceType,
      durationMs: effectiveMs,
      caption: request.caption.trim().substring(0, AppConstants.CAPTION_MAX),
      mood: request.mood.trim(),
      tag: request.tag.trim(),
      mute: request.mute,
      createdAt: existing ? existing.createdAt : now,
      updatedAt: now
    };
    await MomentDatabase.upsertClip(clip);
    if (!refreshImmediately) {
      // 同步内存列表以便同一批次后续项正确感知已写入日期
      const idx = this.clips.findIndex((c: DailyClip): boolean => c.date === clip.date);
      if (idx >= 0) {
        const copy = this.clips.slice();
        copy[idx] = clip;
        this.clips = copy;
      } else {
        this.clips = [clip].concat(this.clips);
      }
      return;
    }
    const refreshed: MomentProject = {
      id: project.id,
      name: project.name,
      aspectRatio: project.aspectRatio,
      clipDurationMs: project.clipDurationMs,
      archiveQuality: project.archiveQuality,
      createdAt: project.createdAt,
      updatedAt: now
    };
    await MomentDatabase.upsertProject(refreshed);
    this.projects = this.projects.map((p: MomentProject) => p.id === project.id ? refreshed : p);
    await this.loadClips();
    await this.refreshProjectSummaries();
    this.lastIngestDate = request.date;
    this.refreshStorage();
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  async deleteClip(date: string): Promise<void> {
    const context = this.requireContext();
    const project = this.currentProject();
    const clip = this.clipOn(date);
    if (!project || !clip) {
      return;
    }
    ClipFiles.deleteClipFiles(context, project.id, date);
    await MomentDatabase.deleteClip(clip.id);
    await this.loadClips();
    await this.refreshProjectSummaries();
    this.refreshStorage();
    WidgetPublisher.publish(this).catch(() => {
    });
  }

  async updateClipJournal(date: string, caption: string, mood: string, tag: string): Promise<void> {
    const clip = this.clipOn(date);
    if (!clip) {
      return;
    }
    const updated: DailyClip = {
      id: clip.id,
      projectId: clip.projectId,
      date: clip.date,
      sourceType: clip.sourceType,
      durationMs: clip.durationMs,
      caption: caption.trim().substring(0, AppConstants.CAPTION_MAX),
      mood: mood.trim(),
      tag: tag.trim(),
      mute: clip.mute,
      createdAt: clip.createdAt,
      updatedAt: Date.now()
    };
    await MomentDatabase.upsertClip(updated);
    await this.loadClips();
  }

  async setCaption(date: string, caption: string): Promise<void> {
    const clip = this.clipOn(date);
    if (!clip) {
      return;
    }
    await this.updateClipJournal(date, caption, clip.mood, clip.tag);
  }

  // ---------------- 设置 & 内购 ----------------

  setTab(tab: number): void {
    this.tab = tab;
  }

  jumpToToday(): void {
    this.viewMonthKey = Formats.dateKey(Formats.monthStart(new Date()));
    this.jumpHomeRequest += 1;
  }

  requestQuickRecord(): void {
    this.handleLaunchAction('record');
  }

  /**
   * 统一处理桌面服务卡片与桌面图标长按快捷方式唤起意图（record / timeline / compile）。
   * 冷启动尚未 ready 时先设置目标 Tab 并暂存动作，待数据库加载完毕后立即触发。
   */
  handleLaunchAction(rawAction: string): void {
    const normalized = rawAction.trim().toLowerCase();
    const action = normalized.endsWith('record') ? 'record'
      : normalized.endsWith('timeline') ? 'timeline'
      : normalized.endsWith('compile') ? 'compile' : '';
    if (!action) {
      return;
    }
    this.meSection = '';
    if (action === 'compile') {
      this.tab = 2;
    } else {
      this.tab = 0;
    }
    if (!this.ready) {
      this.pendingLaunchAction = action;
      return;
    }
    this.applyLaunchAction(action);
  }

  private applyLaunchAction(action: string): void {
    this.meSection = '';
    if (action === 'record') {
      this.tab = 0;
      this.jumpToToday();
      this.quickRecordRequest += 1;
    } else if (action === 'timeline') {
      this.tab = 0;
      this.timelineViewRequest += 1;
    } else if (action === 'compile') {
      this.tab = 2;
    }
  }

  setThemeMode(mode: string): void {
    this.themeMode = mode;
    this.prefs.put('themeMode', mode);
    this.prefs.flush().catch(() => {
    });
    ThemeManager.applyMode(ThemeModes.parse(mode));
  }

  /** 返回空串表示成功，否则是给用户看的一句话。 */
  async setReminder(enabled: boolean, hour: number, minute: number): Promise<string> {
    const context = this.requireContext();
    try {
      if (enabled) {
        await ReminderService.enable(context, hour, minute);
        this.prefs.put('reminderId', ReminderService.getReminderId());
      } else {
        await ReminderService.disable();
        this.prefs.remove('reminderId');
      }
      this.reminderEnabled = enabled;
      this.reminderHour = hour;
      this.reminderMinute = minute;
      this.prefs.put('reminderEnabled', enabled);
      this.prefs.put('reminderHour', hour);
      this.prefs.put('reminderMinute', minute);
      this.prefs.flush().catch(() => {
      });
      return '';
    } catch (e) {
      MomentDatabase.logError('setReminder', e);
      const code = (e as BusinessError)?.code;
      // 1600004：用户在系统弹窗里拒绝了「允许通知」
      if (code === 1600004) {
        return '没有拿到通知权限，请在系统设置里允许「时光一秒」发送通知';
      }
      // 1700002：系统提醒数量达到上限（每台设备有总额度）
      if (code === 1700002) {
        return '系统的提醒数量已达上限，清理其他应用的提醒后再试';
      }
      return '设置提醒失败，请稍后重试';
    }
  }

  /** 触发华为内购收银台；成功时落盘授权并更新 isPro，返回完整结果（含 alreadyOwned 标记）。 */
  async purchasePro(context: common.UIAbilityContext): Promise<IapActionResult> {
    const result = await IapService.purchase(context, PRO_PRODUCT);
    if (result.success) {
      ProLicense.grant(this.prefs, result.productId || AppConstants.IAP_PRO_PRODUCT_ID);
      this.isPro = true;
    }
    return result;
  }

  async restorePro(context: common.UIAbilityContext): Promise<IapActionResult> {
    const result = await IapService.restorePurchases(context, [PRO_PRODUCT]);
    if (result.success) {
      ProLicense.grant(this.prefs, result.productId || AppConstants.IAP_PRO_PRODUCT_ID);
      this.isPro = true;
    }
    return result;
  }

  /** 应用市场下发的价格；拿不到（模拟器、断网）时 known=false，界面不展示假价格。 */
  async queryProPrice(context: common.UIAbilityContext): Promise<ProPrice> {
    const catalog = await IapService.queryProducts(context, [PRO_PRODUCT]);
    const item = catalog.items.length > 0 ? catalog.items[0] : PRO_PRODUCT;
    if (catalog.fromStore) {
      this.proPrice = item.priceText;
      this.proPriceKnown = true;
    } else {
      this.proPrice = '';
      this.proPriceKnown = false;
    }
    const price: ProPrice = {
      priceText: item.priceText,
      known: catalog.fromStore,
      error: catalog.error ?? ''
    };
    return price;
  }

  /** 把引擎 / 系统抛出的东西收敛成一句人话。 */
  describeError(e: Object): string {
    if (e instanceof AppError) {
      return e.message;
    }
    if (e instanceof EngineError) {
      return e.cancelled ? '已取消' : `处理失败：${e.message}`;
    }
    if (e instanceof Error) {
      hilog.warn(0x0001, TAG, 'error %{public}s', e.message);
      return e.message.startsWith('没有') || e.message.startsWith('无法') || e.message.startsWith('暂不') ||
        e.message.startsWith('当前') || e.message.startsWith('选') || e.message.startsWith('这个') ||
        e.message.startsWith('请')
        ? e.message : '操作失败，请稍后重试';
    }
    hilog.warn(0x0001, TAG, 'error %{public}s', JSON.stringify(e));
    return '操作失败，请稍后重试';
  }
}

export interface ProPrice {
  priceText: string;
  known: boolean;
  error: string;
}

export interface BatchIngestResult {
  completed: number;
  failed: number;
  cancelled: boolean;
  lastMonthKey: string;
}
