import { fileIo as fs, picker } from '@kit.CoreFileKit';
import {
  ChoiceChip,
  ConfirmDialog,
  Control,
  EmptyState,
  Layout,
  QuickAction,
  Radius,
  Space,
  SymbolIcon,
  ToastQueue,
  Type
} from 'core-shell';
import { Colors } from '../common/Colors';
import { AppConstants } from '../common/Constants';
import { buildMonthCells, DayCell, elapsedDaysInMonth, recordedInMonth, streakCount } from '../common/Calendar';
import { Formats } from '../common/Formats';
import { DailyClip, MomentProject } from '../common/Types';
import {
  BATCH_BACKFILL_MAX,
  BatchAssignedSlot,
  BatchMediaCandidate,
  buildJournalStats,
  filterJournalClips,
  findOnThisDayClips,
  formatJournalMarkdown,
  formatSecondsShort,
  JOURNAL_MOODS,
  JOURNAL_TAGS,
  JournalStats,
  MemoryFlashbackItem,
  MonthlyHeatItem,
  pickRandomMemory,
  resolveClipDurationMs,
  weekdayLabelOf
} from '../model/JournalLogic';
import { AppStore } from '../services/AppStore';
import { ClipFiles } from '../services/ClipFiles';
import { FileOutput } from '../services/FileOutput';
import { MediaPickers } from '../services/MediaPickers';
import { BatchBackfillSheet } from '../components/BatchBackfillSheet';
import { DailyPreviewSheet } from '../components/DailyPreviewSheet';
import { ProGateSheet } from '../components/ProGateSheet';
import { SourceSheet } from '../components/SourceSheet';
import { ThumbImage } from '../components/ThumbImage';

/**
 * 首页：支持「月历 ⇄ 时间轴」双视图切换。
 * 月历视图按天展示缩略图与补录入口；时间轴视图提供打卡统计卡（12 个月热力条 + Markdown 日记导出）、
 * 搜索与心情/标签筛选，以及按时间倒序排列的图文记忆卡片。
 */
@ComponentV2
export struct CalendarView {
  @Local store: AppStore = AppStore.getInstance();
  @Local viewMode: 'calendar' | 'timeline' = 'calendar';
  @Local searchQuery: string = '';
  @Local filterMood: string = '';
  @Local filterTag: string = '';
  /** 当前打开的半屏面板：'' / source / preview / pro / batch。 */
  @Local sheet: string = '';
  @Local pickDate: string = '';
  @Local previewDate: string = '';
  @Local previewFlashbackLabel: string = '';
  @Local previewFromRoam: boolean = false;
  @Local roamMemory: MemoryFlashbackItem<DailyClip> | null = null;
  @Local batchCandidates: BatchMediaCandidate[] = [];
  @Local confirmDelete: boolean = false;
  @Local proGateTitle: string = '';
  @Local exportingMd: boolean = false;
  private scroller: Scroller = new Scroller();
  private timelineScroller: Scroller = new Scroller();
  private handledQuickRecordSeq: number = 0;
  private handledTimelineSeq: number = 0;

  aboutToAppear(): void {
    if (!this.store.viewMonthKey) {
      this.store.viewMonthKey = Formats.dateKey(Formats.monthStart(new Date()));
    }
    this.consumeLaunchRequests();
  }

  /** 桌面卡片 / 快捷方式 / 提醒点进来：直接开始记录今天或切到时间轴。 */
  @Monitor('store.quickRecordRequest', 'store.timelineViewRequest', 'store.ready')
  onLaunchRequestsChanged(): void {
    this.consumeLaunchRequests();
  }

  private consumeLaunchRequests(): void {
    if (!this.store.ready) {
      return;
    }
    if (this.store.timelineViewRequest > this.handledTimelineSeq) {
      this.handledTimelineSeq = this.store.timelineViewRequest;
      this.viewMode = 'timeline';
    }
    if (this.store.quickRecordRequest > this.handledQuickRecordSeq) {
      this.handledQuickRecordSeq = this.store.quickRecordRequest;
      this.viewMode = 'calendar';
      this.handleQuickRecordNow();
    }
  }

  private async handleQuickRecordNow(): Promise<void> {
    try {
      if (this.store.projects.length === 0) {
        await this.store.ensureProject();
      }
      const today = Formats.todayKey();
      if (this.store.clipOn(today)) {
        this.openNormalPreview(today);
      } else {
        this.pickDate = today;
        this.sheet = 'source';
      }
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  private todayKey(): string {
    return Formats.todayKey();
  }

  private project(): MomentProject | null {
    return this.store.currentProject();
  }

  private cells(): DayCell[] {
    return buildMonthCells(this.store.viewMonthKey, this.store.clips, this.todayKey());
  }

  private timelineClips(): DailyClip[] {
    return filterJournalClips(this.store.clips, this.searchQuery, this.filterMood, this.filterTag, true);
  }

  private stats(): JournalStats {
    const project = this.project();
    return buildJournalStats(this.store.clips, this.todayKey(), project ? project.clipDurationMs : 1000);
  }

  private gutter(): number {
    return Layout.pageGutter(Layout.resolveBreakpoint(this.store.windowWidthVp));
  }

  private cellWidth(): number {
    const available = Math.min(this.store.windowWidthVp - this.gutter() * 2, 640);
    return Math.floor((available - 36) / 7);
  }

  private cellHeight(): number {
    return Math.round(this.cellWidth() * 4 / 3);
  }

  private gridWidth(): number {
    return this.cellWidth() * 7 + 36;
  }

  private gridHeight(): number {
    const rows = Math.ceil(this.cells().length / 7);
    return rows * this.cellHeight() + (rows - 1) * 6;
  }

  private shiftMonth(delta: number): void {
    const first = Formats.monthStart(Formats.parseKey(this.store.viewMonthKey));
    this.store.viewMonthKey = Formats.dateKey(new Date(first.getFullYear(), first.getMonth() + delta, 1));
  }

  private isCurrentMonth(): boolean {
    return this.store.viewMonthKey === Formats.dateKey(Formats.monthStart(new Date()));
  }

  private openNormalPreview(dateKey: string): void {
    this.previewDate = dateKey;
    this.previewFlashbackLabel = '';
    this.previewFromRoam = false;
    this.sheet = 'preview';
  }

  private onTodayAction(): void {
    const today = this.todayKey();
    if (this.store.clipOn(today)) {
      this.openNormalPreview(today);
    } else {
      this.pickDate = today;
      this.sheet = 'source';
    }
  }

  private onThisDayMemories(): MemoryFlashbackItem<DailyClip>[] {
    return findOnThisDayClips(this.store.clips, this.todayKey());
  }

  private featuredRoamMemory(): MemoryFlashbackItem<DailyClip> | null {
    if (this.store.clips.length < 3) {
      return null;
    }
    if (this.roamMemory && this.store.clipOn(this.roamMemory.clip.date)) {
      return this.roamMemory;
    }
    // 按今日日期生成稳定日推种子，避免界面刷新时闪烁跳变；点击「漫游回忆」时再随机抽取新片段
    const today = this.todayKey();
    let hash = 0;
    for (let i = 0; i < today.length; i++) {
      hash = (hash * 31 + today.charCodeAt(i)) % 997;
    }
    const deterministicUnit = (hash % 997) / 997;
    return pickRandomMemory(this.store.clips, today, '', deterministicUnit);
  }

  private openFlashback(item: MemoryFlashbackItem<DailyClip>, fromRoam: boolean): void {
    this.previewDate = item.clip.date;
    this.previewFlashbackLabel = item.badgeLabel;
    this.previewFromRoam = fromRoam;
    this.sheet = 'preview';
  }

  private triggerRoamMemory(): void {
    const next = pickRandomMemory(this.store.clips, this.todayKey(), this.previewDate);
    if (!next) {
      ToastQueue.show('累计记录满 3 天即可开启回忆漫游');
      return;
    }
    this.roamMemory = next;
    this.openFlashback(next, true);
  }

  private async startBatchBackfill(): Promise<void> {
    try {
      await this.store.ensureProject();
      const uris = await MediaPickers.pickBatchMedia(BATCH_BACKFILL_MAX);
      if (uris.length === 0) {
        return;
      }
      const candidates = await MediaPickers.inspectBatchCandidates(uris);
      if (candidates.length === 0) {
        return;
      }
      this.batchCandidates = candidates;
      await this.switchSheet('batch');
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  private executeBatchBackfill(slots: BatchAssignedSlot[], trimCenter: boolean): void {
    this.sheet = '';
    setTimeout(async () => {
      try {
        const res = await this.store.ingestBatch(slots, trimCenter);
        if (res.lastMonthKey) {
          this.store.viewMonthKey = res.lastMonthKey;
        }
        if (res.cancelled) {
          ToastQueue.show(res.completed > 0 ? `已取消，已完成 ${res.completed} 天补录` : '已取消批量补录');
        } else if (res.failed > 0) {
          ToastQueue.show(`已补录 ${res.completed} 天（${res.failed} 项未能读取）`);
        } else if (res.completed > 0) {
          ToastQueue.show(`已智能补录 ${res.completed} 天`);
        }
      } catch (e) {
        ToastQueue.show(this.store.describeError(e));
      }
    }, 240);
  }

  private async createFromTemplate(title: string): Promise<void> {
    try {
      await this.store.createProject(title, '9:16', AppConstants.FREE_MAX_CLIP_MS, '1080p');
      this.pickDate = this.todayKey();
      this.sheet = 'source';
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  private async exportMarkdown(): Promise<void> {
    const project = this.project();
    if (!project || this.exportingMd) {
      return;
    }
    if (this.store.clips.length === 0) {
      ToastQueue.show('还没有记录可导出');
      return;
    }
    this.exportingMd = true;
    const context = this.store.requireContext();
    const safeName = project.name.replace(/[\\/:*?"<>|\s]+/g, '_').substring(0, 32) || '时光一秒';
    const fileName = `时光日记_${safeName}_${this.todayKey().replace(/-/g, '')}.md`;
    const tempPath = ClipFiles.tempFile(context, 'md');
    try {
      const md = formatJournalMarkdown(project, this.store.clips, this.todayKey());
      const fd = fs.openSync(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC).fd;
      fs.writeSync(fd, md);
      fs.closeSync(fd);

      const saveOpts: picker.DocumentSaveOptions = { newFileNames: [fileName] };
      const uris = await new picker.DocumentViewPicker(context).save(saveOpts);
      if (uris.length > 0) {
        FileOutput.writeToUri(tempPath, uris[0]);
        ToastQueue.show('图文日记 (.md) 已导出');
      }
    } catch (e) {
      ToastQueue.show(`导出失败：${this.store.describeError(e)}`);
    } finally {
      if (fs.accessSync(tempPath)) {
        try {
          fs.unlinkSync(tempPath);
        } catch (_e) {
          // ignore
        }
      }
      this.exportingMd = false;
    }
  }

  private switchSheet(target: string, proTitle: string = ''): Promise<void> {
    return new Promise<void>((resolve) => {
      this.proGateTitle = proTitle;
      if (this.sheet === '') {
        this.sheet = target;
        resolve();
        return;
      }
      this.sheet = '';
      setTimeout(() => {
        this.sheet = target;
        resolve();
      }, 280);
    });
  }

  @Builder
  circleButton(icon: Resource, label: string, enabled: boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      SymbolIcon({ symbol: icon, iconSize: 20, color: $r('app.color.ink_primary') })
    }
    .width(44)
    .height(44)
    .backgroundColor($r('app.color.bg_card'))
    .border({ width: 1, color: $r('app.color.line') })
    .opacity(enabled ? 1 : 0.35)
    .accessibilityText(label)
    .enabled(enabled)
    .onClick(action)
  }

  @Builder
  dateNumber(day: number, onPhoto: boolean) {
    Text(`${day}`)
      .fontSize(12)
      .fontWeight(FontWeight.Bold)
      .fontColor(onPhoto ? Color.White : $r('app.color.ink_secondary'))
      .fontFeature('"tnum" on')
      .padding({ left: onPhoto ? 5 : 0, right: onPhoto ? 5 : 0, top: onPhoto ? 2 : 0, bottom: onPhoto ? 2 : 0 })
      .backgroundColor(onPhoto ? $r('app.color.cover_scrim') : Color.Transparent)
      .borderRadius(6)
  }

  @Builder
  dayCell(cell: DayCell) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!cell.inMonth) {
        Blank().backgroundColor(Color.Transparent)
      } else if (cell.clip) {
        Stack({ alignContent: Alignment.BottomStart }) {
          ThumbImage({ path: this.thumbPath(cell.clip.date) })
          if (cell.clip.mood || cell.clip.caption) {
            Row({ space: 3 }) {
              if (cell.clip.mood) {
                Text(cell.clip.mood)
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
              } else {
                Column()
                  .width(5)
                  .height(5)
                  .borderRadius(3)
                  .backgroundColor(Color.White)
              }
            }
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .borderRadius(5)
            .backgroundColor($r('app.color.cover_scrim'))
            .margin(4)
          }
        }
        .width('100%')
        .height('100%')
        Row() {
          this.dateNumber(cell.dayOfMonth, true)
        }
        .padding(4)
      } else if (cell.isToday) {
        Column({ space: 2 }) {
          SymbolIcon({ symbol: $r('sys.symbol.plus'), iconSize: 24, color: $r('app.color.accent_text') })
          Text('今天')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.bg_card'))
        .border({ width: 1.5, color: $r('app.color.accent_text'), style: BorderStyle.Dashed })
      } else {
        Blank().backgroundColor(cell.isFuture ? $r('app.color.cal_future') : $r('app.color.cal_empty'))
        Stack({ alignContent: Alignment.TopStart }) {
          this.dateNumber(cell.dayOfMonth, false)
        }
        .width('100%')
        .height('100%')
        .padding(6)
      }
    }
    .width(this.cellWidth())
    .height(this.cellHeight())
    .borderRadius(12)
    .clip(true)
    .onClick(() => {
      if (!cell.inMonth || cell.isFuture) {
        return;
      }
      if (cell.clip) {
        this.openNormalPreview(cell.key);
      } else {
        this.pickDate = cell.key;
        this.sheet = 'source';
      }
    })
  }

  private cellKey(cell: DayCell): string {
    if (cell.clip) {
      return `${cell.key}#${cell.clip.updatedAt}#${cell.clip.mood}#${cell.clip.tag}`;
    }
    return `${cell.key}#${cell.isToday ? 'today' : cell.isFuture ? 'future' : 'empty'}`;
  }

  private thumbPath(date: string): string {
    const project = this.project();
    const context = this.store.context;
    if (!project || !context) {
      return '';
    }
    return ClipFiles.thumbPath(context, project.id, date);
  }

  @Builder
  topBar() {
    Row({ space: 8 }) {
      // 可点击的项目本胶囊：一键前往「项目」页切换、新建或重命名
      Row({ space: 6 }) {
        SymbolIcon({ symbol: $r('sys.symbol.film'), iconSize: 18, color: $r('app.color.accent_text') })
        Text(this.project()?.name ?? '时光一秒')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .maxLines(1)
          .constraintSize({ maxWidth: 156 })
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolIcon({ symbol: $r('sys.symbol.chevron_right'), iconSize: 14, color: $r('app.color.ink_secondary') })
      }
      .height(44)
      .padding({ left: 12, right: 10 })
      .backgroundColor($r('app.color.bg_card'))
      .border({ width: 1, color: $r('app.color.line') })
      .borderRadius(22)
      .accessibilityText('切换或管理项目本')
      .onClick(() => {
        this.store.setTab(1);
      })

      Blank()

      // 「月历 ⇄ 时间轴」切换器（触控高度 44vp）
      Row({ space: 2 }) {
        Button('月历')
          .height(36)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.viewMode === 'calendar' ? Color.White : $r('app.color.ink_primary'))
          .backgroundColor(this.viewMode === 'calendar' ? $r('app.color.accent_solid') : Color.Transparent)
          .borderRadius(18)
          .padding({ left: 12, right: 12 })
          .onClick(() => {
            this.viewMode = 'calendar';
          })
        Button('时间轴')
          .height(36)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.viewMode === 'timeline' ? Color.White : $r('app.color.ink_primary'))
          .backgroundColor(this.viewMode === 'timeline' ? $r('app.color.accent_solid') : Color.Transparent)
          .borderRadius(18)
          .padding({ left: 12, right: 12 })
          .onClick(() => {
            this.viewMode = 'timeline';
          })
      }
      .height(44)
      .padding({ left: 4, right: 4 })
      .backgroundColor($r('app.color.bg_card'))
      .border({ width: 1, color: $r('app.color.line') })
      .borderRadius(22)
    }
    .width('100%')
    .padding({ left: this.gutter(), right: this.gutter(), top: 8 })
  }

  @Builder
  monthGridContent() {
    Column() {
      // 月份切换 + 回到今天 + 相册批量补录（触控高度 >= 44vp）
      Row({ space: 6 }) {
        this.circleButton($r('sys.symbol.chevron_left'), '上一个月', true, () => this.shiftMonth(-1))
        Column({ space: 1 }) {
          Text(Formats.monthTitle(Formats.parseKey(this.store.viewMonthKey)))
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
            .fontFeature('"tnum" on')
          Text(`已记 ${recordedInMonth(this.store.clips, this.store.viewMonthKey)}/${elapsedDaysInMonth(this.store.viewMonthKey, this.todayKey())} 天`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_secondary'))
            .fontFeature('"tnum" on')
        }
        .alignItems(HorizontalAlign.Center)
        .padding({ left: 2, right: 2 })
        this.circleButton($r('sys.symbol.chevron_right'), '下一个月', !this.isCurrentMonth(),
          () => this.shiftMonth(1))
        Blank()
        if (!this.isCurrentMonth()) {
          this.circleButton($r('sys.symbol.arrow_counterclockwise'), '回到今天', true,
            () => this.store.jumpToToday())
        }
        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            SymbolIcon({
              symbol: $r('sys.symbol.rectangle_stack'),
              iconSize: 16,
              color: $r('app.color.accent_text')
            })
            Text(this.isCurrentMonth() ? '批量补录' : '补录')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent_text'))
          }
          .padding({ left: 12, right: 12 })
        }
        .height(44)
        .backgroundColor($r('app.color.accent_soft'))
        .borderRadius(22)
        .accessibilityText('相册批量智能补录')
        .onClick(() => {
          this.startBatchBackfill();
        })
      }
      .width('100%')
      .padding({ left: this.gutter(), right: this.gutter(), top: 10, bottom: 8 })

      // 星期表头
      Row() {
        ForEach(['一', '二', '三', '四', '五', '六', '日'], (label: string) => {
          Text(label)
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
        }, (label: string) => label)
      }
      .width(this.gridWidth())

      Scroll(this.scroller) {
        Column({ space: 12 }) {
          Grid() {
            ForEach(this.cells(), (cell: DayCell) => {
              GridItem() {
                this.dayCell(cell)
              }
            }, (cell: DayCell) => this.cellKey(cell))
          }
          .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr')
          .columnsGap(6)
          .rowsGap(6)
          .width(this.gridWidth())
          .height(this.gridHeight())

          if (this.onThisDayMemories().length > 0 || this.store.clips.length >= 3) {
            Column() {
              this.flashbackBanner()
            }
            .width(this.gridWidth())
          }
        }
        .width('100%')
        .padding({ top: Space.xs, bottom: 112 })
        .alignItems(HorizontalAlign.Center)
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  metricCell(value: string, label: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .fontFeature('"tnum" on')
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.ink_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  statsCard(stats: JournalStats) {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 2 }) {
          Text('打卡统计概览')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Text(stats.totalCount > 0
            ? `视频 ${stats.videoPercent}% · 照片 ${100 - stats.videoPercent}%`
            : '从今天开始攒下第一秒')
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            SymbolIcon({ symbol: $r('sys.symbol.doc_text'), iconSize: 16, color: $r('app.color.accent_text') })
            Text(this.exportingMd ? '导出中…' : '导出日记 (.md)')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent_text'))
          }
          .padding({ left: 10, right: 10 })
        }
        .height(44)
        .backgroundColor($r('app.color.accent_soft'))
        .borderRadius(14)
        .enabled(!this.exportingMd && stats.totalCount > 0)
        .opacity(stats.totalCount > 0 ? 1 : 0.45)
        .onClick(() => {
          this.exportMarkdown();
        })
      }
      .width('100%')

      Row() {
        this.metricCell(`${stats.thisYearCount} 天`, '本年已记')
        this.metricCell(`${stats.currentStreak} 天`, '当前连续')
        this.metricCell(`${stats.longestStreak} 天`, '最长连续')
        this.metricCell(`${formatSecondsShort(stats.totalDurationMs)}s`, '累计时长')
      }
      .width('100%')

      // 12 个月迷你热力条
      Row({ space: 4 }) {
        ForEach(stats.monthlyCounts, (item: MonthlyHeatItem) => {
          Column({ space: 4 }) {
            Stack({ alignContent: Alignment.Bottom }) {
              Column()
                .width('100%')
                .height(28)
                .borderRadius(4)
                .backgroundColor($r('app.color.cal_empty'))
              if (item.recorded > 0) {
                Column()
                  .width('100%')
                  .height(Math.max(6, Math.round(28 * item.ratio)))
                  .borderRadius(4)
                  .backgroundColor($r('app.color.accent_solid'))
              }
            }
            .width('100%')
            .height(28)
            Text(`${item.month}`)
              .fontSize(10)
              .fontColor($r('app.color.ink_secondary'))
              .fontFeature('"tnum" on')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
        }, (item: MonthlyHeatItem) => `${item.month}_${item.recorded}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(Radius.card)
    .backgroundColor($r('app.color.bg_card'))
  }

  @Builder
  memoryCard(clip: DailyClip) {
    Row({ space: 12 }) {
      Stack() {
        ThumbImage({ path: this.thumbPath(clip.date), radius: 12 })
      }
      .width(64)
      .height(84)

      Column({ space: 6 }) {
        Row({ space: 6 }) {
          Text(this.memoryDateTitle(clip.date))
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Text(`${weekdayLabelOf(clip.date)}`)
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
          Blank()
          Text(`${clip.sourceType === 'photo' ? '照片' : '视频'} · ${Formats.durationLabel(resolveClipDurationMs(clip.durationMs, this.project()?.clipDurationMs ?? 1000))}`)
            .fontSize(11)
            .fontColor($r('app.color.ink_secondary'))
            .fontFeature('"tnum" on')
        }
        .width('100%')

        if (clip.mood || clip.tag) {
          Row({ space: 6 }) {
            if (clip.mood) {
              Text(clip.mood)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.accent_text'))
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('app.color.accent_soft'))
            }
            if (clip.tag) {
              Text(`#${clip.tag}`)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.accent_text'))
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor($r('app.color.accent_soft'))
            }
          }
        }

        Text(clip.caption ? clip.caption : '轻点查看或补充今日一句')
          .fontSize(13)
          .lineHeight(19)
          .fontColor(clip.caption ? $r('app.color.ink_primary') : $r('app.color.ink_secondary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(12)
    .borderRadius(Radius.card)
    .backgroundColor($r('app.color.bg_card'))
    .onClick(() => {
      this.openNormalPreview(clip.date);
    })
  }

  @Builder
  flashbackCardBody(item: MemoryFlashbackItem<DailyClip>, isRoamOnly: boolean) {
    Row({ space: 12 }) {
      Stack() {
        ThumbImage({ path: this.thumbPath(item.clip.date), radius: 10 })
      }
      .width(52)
      .height(68)

      Column({ space: 4 }) {
        Row({ space: 5 }) {
          SymbolIcon({
            symbol: isRoamOnly ? $r('sys.symbol.wand_and_stars') : $r('sys.symbol.arrow_counterclockwise_clock'),
            iconSize: 14,
            color: $r('app.color.accent_text')
          })
          Text(isRoamOnly ? '回忆漫游' : (item.kind === 'year_ago' ? '那年今日' : '往月今日'))
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_text'))
          Text(item.badgeLabel)
            .fontSize(11)
            .fontColor($r('app.color.ink_secondary'))
            .fontFeature('"tnum" on')
        }
        Text(this.memoryDateTitle(item.clip.date))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .maxLines(1)
        Text(item.clip.caption
          ? item.clip.caption
          : (isRoamOnly ? '从已归档时光里随机抽一段记忆' : '轻点重温这一天的 1 秒记忆'))
          .fontSize(12)
          .fontColor($r('app.color.ink_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (isRoamOnly || this.store.clips.length >= 3) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            SymbolIcon({ symbol: $r('sys.symbol.shuffle'), iconSize: 15, color: $r('app.color.accent_text') })
            Text(isRoamOnly ? '漫游回忆' : '漫游')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent_text'))
          }
          .padding({ left: 12, right: 12 })
        }
        .height(44)
        .backgroundColor($r('app.color.accent_soft'))
        .borderRadius(22)
        .accessibilityText('随机漫游回忆')
        .onClick(() => {
          this.triggerRoamMemory();
        })
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(Radius.card)
    .backgroundColor($r('app.color.bg_card'))
    .onClick(() => {
      this.openFlashback(item, isRoamOnly);
    })
  }

  /**
   * 「那年今日 · 回忆漫游」情感回顾卡：
   * 优先展示往年/往月同日的珍贵瞬间；累计记录 >= 3 天时支持一键随机漫游过往记忆。
   */
  @Builder
  flashbackBanner() {
    if (this.onThisDayMemories().length > 0) {
      this.flashbackCardBody(this.onThisDayMemories()[0], false)
    } else if (this.featuredRoamMemory() !== null) {
      this.flashbackCardBody(this.featuredRoamMemory() as MemoryFlashbackItem<DailyClip>, true)
    }
  }

  private memoryDateTitle(dateKey: string): string {
    const curYear = this.todayKey().substring(0, 4);
    const d = Formats.parseKey(dateKey);
    if (dateKey.startsWith(curYear)) {
      return Formats.dayTitle(d);
    }
    return `${d.getFullYear()}年${Formats.dayTitle(d)}`;
  }

  @Builder
  timelineContent() {
    Scroll(this.timelineScroller) {
      Column({ space: 12 }) {
        this.statsCard(this.stats())
        if (this.onThisDayMemories().length > 0 || this.store.clips.length >= 3) {
          this.flashbackBanner()
        }

        // 原生 Search（显式指定深浅色字体、占位、图标、光标与边界色，杜绝深色模式隐身）
        Search({ value: this.searchQuery, placeholder: '搜索备注、日期、心情或标签' })
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.bg_card'))
          .fontColor($r('app.color.ink_primary'))
          .placeholderColor($r('app.color.ink_secondary'))
          .textFont({ size: 14 })
          .placeholderFont({ size: 14 })
          .searchIcon({ size: 18, color: $r('app.color.ink_secondary') })
          .cancelButton({
            style: CancelButtonStyle.INPUT,
            icon: { size: 18, color: $r('app.color.ink_secondary') }
          })
          .caretStyle({ width: 1.5, color: $r('app.color.accent') })
          .borderRadius(Radius.card)
          .border({ width: 1, color: $r('app.color.field_border') })
          .margin({ top: 0, bottom: 0 })
          .onChange((val: string) => {
            this.searchQuery = val;
          })

        // 心情与标签快速筛选
        Scroll() {
          Row({ space: 8 }) {
            ChoiceChip({
              label: '全部',
              selected: this.filterMood === '' && this.filterTag === '',
              onSelect: () => {
                this.filterMood = '';
                this.filterTag = '';
              }
            })
            ForEach(JOURNAL_MOODS, (m: string) => {
              ChoiceChip({
                label: m,
                selected: this.filterMood === m,
                onSelect: () => {
                  this.filterMood = this.filterMood === m ? '' : m;
                }
              })
            }, (m: string) => `fm_${m}`)
            ForEach(JOURNAL_TAGS, (t: string) => {
              ChoiceChip({
                label: `#${t}`,
                selected: this.filterTag === t,
                onSelect: () => {
                  this.filterTag = this.filterTag === t ? '' : t;
                }
              })
            }, (t: string) => `ft_${t}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        if (this.timelineClips().length === 0) {
          Column({ space: 8 }) {
            SymbolIcon({ symbol: $r('sys.symbol.calendar'), iconSize: 28, color: $r('app.color.ink_secondary') })
            Text(this.store.clips.length === 0 ? '还没有记录，点下方按钮记下今天' : '没有匹配的日记记录')
              .fontSize(14)
              .fontColor($r('app.color.ink_secondary'))
          }
          .width('100%')
          .padding({ top: 36, bottom: 36 })
          .alignItems(HorizontalAlign.Center)
        } else {
          ForEach(this.timelineClips(), (clip: DailyClip) => {
            this.memoryCard(clip)
          }, (clip: DailyClip) => `${clip.id}_${clip.updatedAt}`)
        }
      }
      .width('100%')
      .padding({ left: this.gutter(), right: this.gutter(), top: 10, bottom: 112 })
    }
    .layoutWeight(1)
    .width('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  calendarBody() {
    Column() {
      this.topBar()
      if (this.viewMode === 'calendar') {
        this.monthGridContent()
      } else {
        this.timelineContent()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  quickBar() {
    Row({ space: Space.m }) {
      Column({ space: 2 }) {
        Text(this.quickTitle())
          .fontSize(Type.title)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
          .maxLines(1)
        if (this.streak() >= 2) {
          Text(`已连续记录 ${this.streak()} 天`)
            .fontSize(12)
            .fontColor($r('app.color.accent_text'))
            .fontFeature('"tnum" on')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Button(this.todayDone() ? '预览' : '记 1 秒')
        .height(44)
        .padding({ left: Space.xl, right: Space.xl })
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.accent_solid'))
        .borderRadius(22)
        .onClick(() => this.onTodayAction())
    }
    .width('100%')
    .padding({ left: Space.l, right: Space.s, top: Space.s, bottom: Space.s })
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(Radius.card)
    .shadow({ radius: 16, color: Colors.cardShadow, offsetY: 6 })
    .onClick(() => this.onTodayAction())
  }

  private quickTitle(): string {
    if (this.todayDone()) {
      return '今日已记录';
    }
    return `记录今天 · ${Formats.dayTitle(new Date())}`;
  }

  private streak(): number {
    return streakCount(this.store.clips, this.todayKey());
  }

  private todayDone(): boolean {
    return this.store.clipOn(this.todayKey()) !== null;
  }

  @Builder
  emptyState() {
    Column() {
      Text('时光一秒')
        .fontSize(Type.h1)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
        .padding({ left: this.gutter(), right: this.gutter(), top: Space.m })
      EmptyState({
        title: '选一本，开始记今天的 1 秒',
        actions: this.templates(),
        onAction: (index: number) => {
          const actions = this.templates();
          this.createFromTemplate(actions[index].title);
        }
      }) {
        this.miniMonth()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  miniMonth() {
    Column({ space: Space.s / 2 + 2 }) {
      ForEach([0, 1, 2], (row: number) => {
        Row({ space: Space.s / 2 + 2 }) {
          ForEach([0, 1, 2, 3, 4, 5, 6], (col: number) => {
            Column()
              .width(30)
              .height(36)
              .borderRadius(10)
              .backgroundColor(this.miniFill(row, col))
              .border({
                width: row === 2 && col === 4 ? 1.5 : 0,
                color: $r('app.color.accent_text'),
                style: BorderStyle.Dashed
              })
          }, (col: number) => `${row}-${col}`)
        }
      }, (row: number) => `${row}`)
    }
    .accessibilityLevel('no')
  }

  private miniFill(row: number, col: number): ResourceColor {
    if (row === 2 && col === 4) {
      return $r('app.color.bg_card');
    }
    if ((row === 0 && col === 2) || (row === 1 && col === 5) || (row === 2 && col === 1)) {
      return $r('app.color.accent_soft');
    }
    return $r('app.color.cal_empty');
  }

  private templates(): QuickAction[] {
    const actions: QuickAction[] = [
      { title: `${new Date().getFullYear()} 每一天`, subtitle: '' },
      { title: '宝宝成长', subtitle: '' },
      { title: '猫咪日常', subtitle: '' },
      { title: '健身蜕变', subtitle: '' }
    ];
    return actions;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.store.ready && this.store.projects.length === 0) {
        this.emptyState()
      } else {
        this.calendarBody()
        Column() {
          this.quickBar()
        }
        .width('100%')
        .padding({ left: this.gutter(), right: this.gutter(), bottom: 12 })
      }
      ConfirmDialog({
        show: this.confirmDelete,
        title: '删除这一天的记录？',
        message: '这一天的切片、缩略图与微日记会从本机删除，且无法恢复。',
        confirmLabel: '删除',
        danger: true,
        onConfirm: async () => {
          const date = this.previewDate;
          this.confirmDelete = false;
          await this.store.deleteClip(date);
          ToastQueue.show('已删除');
        },
        onCancel: () => {
          this.confirmDelete = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
    .bindSheet(this.sheet !== '', this.sheetContent(), this.sheetOptions())
  }

  private sheetOptions(): SheetOptions {
    const isSource = this.sheet === 'source';
    const options: SheetOptions = {
      detents: isSource ? [SheetSize.FIT_CONTENT, SheetSize.LARGE] : [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_primary'),
      onWillDismiss: (action: DismissSheetAction) => {
        this.sheet = '';
        action.dismiss();
      }
    };
    return options;
  }

  @Builder
  sheetContent() {
    if (this.sheet === 'source') {
      this.sourceSheet()
    } else if (this.sheet === 'preview') {
      this.previewSheet()
    } else if (this.sheet === 'batch') {
      this.batchSheet()
    } else if (this.sheet === 'pro') {
      this.proGateSheet()
    }
  }

  @Builder
  sourceSheet() {
    SourceSheet({
      date: this.pickDate,
      dayTitle: Formats.dayTitle(Formats.parseKey(this.pickDate)),
      clipDurationLabel: Formats.durationLabel(this.project()?.clipDurationMs ?? 1000),
      onDismiss: () => {
        this.sheet = '';
      },
      onBatchPick: () => {
        this.startBatchBackfill();
      }
    })
  }

  @Builder
  batchSheet() {
    BatchBackfillSheet({
      candidates: this.batchCandidates,
      viewMonthKey: this.store.viewMonthKey,
      onRepick: () => {
        this.sheet = '';
        setTimeout(() => {
          this.startBatchBackfill();
        }, 260);
      },
      onConfirm: (slots: BatchAssignedSlot[], trimCenter: boolean) => {
        this.executeBatchBackfill(slots, trimCenter);
      }
    })
  }

  @Builder
  previewSheet() {
    DailyPreviewSheet({
      date: this.previewDate,
      flashbackLabel: this.previewFlashbackLabel,
      canRoamNext: this.previewFromRoam && this.store.clips.length >= 3,
      onRoamNext: () => {
        this.triggerRoamMemory();
      },
      onDismiss: () => {
        this.sheet = '';
      },
      onReplace: (date: string) => {
        this.pickDate = date;
        this.switchSheet('source');
      },
      onDelete: (date: string) => {
        this.previewDate = date;
        this.sheet = '';
        setTimeout(() => {
          this.confirmDelete = true;
        }, 280);
      }
    })
  }

  @Builder
  proGateSheet() {
    ProGateSheet({
      title: this.proGateTitle || 'Pro',
      highlight: '一次买断，永久解锁全部 Pro 能力',
      priceText: this.store.proPriceKnown ? this.store.proPrice : '',
      onUnlock: () => {
        this.sheet = '';
        setTimeout(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/ProPage' });
        }, 200);
      }
    })
  }
}
