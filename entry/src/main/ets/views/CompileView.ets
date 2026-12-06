import { ChoiceChip, Control, Radius, SectionTitle, SettingsGroup, Space, SymbolIcon, ToastQueue, Type } from 'core-shell';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BuiltinBgm, BUILTIN_BGMS } from '../common/Constants';
import { Formats } from '../common/Formats';
import { CompileOrder, DailyClip, ExportQuality, FrameSize, RangeMode, StampStyle } from '../common/Types';
import { ExportOptionsModel } from '../model/ExportOptionsModel';
import {
  availableRecordedMonths,
  availableRecordedYears,
  buildCompileSequence,
  countDistinctMonths,
  filterJournalClips,
  formatSecondsShort,
  JOURNAL_MOODS,
  JOURNAL_TAGS,
  sumCompileSequenceDurationMs
} from '../model/JournalLogic';
import { AppStore } from '../services/AppStore';
import {
  builtinBgmByMarker,
  builtinBgmMarker,
  ExportService,
  isBuiltinBgm,
  isProBgmChoice
} from '../services/ExportService';
import { EngineJobs } from '../services/MediaEngine';
import { MediaPickers } from '../services/MediaPickers';
import { ClipFiles } from '../services/ClipFiles';
import { ClipPlayer } from '../components/ClipPlayer';
import { ProGateSheet } from '../components/ProGateSheet';
import { ThumbImage } from '../components/ThumbImage';

const TAG = 'MomentCompile';

interface RangeInfo {
  from: string;
  to: string;
  clips: DailyClip[];
}

/** 预览最多合成前 10 段、720P：一整年的片子没必要为了看一眼重编一遍。 */
const PREVIEW_LIMIT: number = 10;

/**
 * Tab 2：合成工坊。
 * 支持选择任意已记录月份/年份、独立起止日期按钮（消除连续 DatePicker 子窗口竞争）、
 * 标签/心情过滤、独立备注字幕开关、可选片头标题卡、4 首原创内置配乐与实时试听。
 */
@ComponentV2
export struct CompileView {
  @Local store: AppStore = AppStore.getInstance();
  @Local options: ExportOptionsModel = ExportOptionsModel.create();
  @Local previewPath: string = '';
  @Local previewing: boolean = false;
  @Local exporting: boolean = false;
  @Local resultPath: string = '';
  @Local resultTitle: string = '';
  @Local resultSeconds: number = 0;
  @Local showProGate: boolean = false;
  @Local proGateTitle: string = '';
  @Local range: RangeInfo = { from: '', to: '', clips: [] };
  @Local bgmPlaying: boolean = false;

  private bgmPlayer: media.AVPlayer | null = null;
  private bgmFd: number = -1;

  aboutToAppear(): void {
    this.refreshRange();
  }

  aboutToDisappear(): void {
    this.stopBgmPreview();
  }

  /** 入库 / 删除之后重新数一遍，旧预览也作废。 */
  @Monitor('store.clips')
  onClipsChanged(): void {
    this.refreshRange();
    this.previewPath = '';
  }

  @Monitor(
    'options.rangeMode',
    'options.selectedMonthKey',
    'options.selectedYear',
    'options.rangeFrom',
    'options.rangeTo',
    'options.filterMood',
    'options.filterTag',
    'options.order',
    'options.showMonthDividers',
    'store.tab'
  )
  onRangeChanged(): void {
    if (this.store.tab !== 2) {
      this.stopBgmPreview();
    }
    this.refreshRange();
  }

  @Monitor('options.audio', 'options.bgmUri')
  onAudioChoiceChanged(): void {
    this.stopBgmPreview();
    this.previewPath = '';
  }

  @Monitor('options.bgmVolume')
  onBgmVolumeChanged(): void {
    if (this.bgmPlayer && this.bgmPlaying) {
      try {
        this.bgmPlayer.setVolume(this.options.bgmVolume);
      } catch (_e) {
        // ignore
      }
    }
  }

  private refreshRange(): void {
    const now = new Date();
    const span = Formats.rangeFor(this.options.toOptions(), now);
    const inSpan = Formats.clipsInRange(this.store.clips, span.from, span.to);
    const descending = this.options.order === 'desc';
    const filtered = filterJournalClips(inSpan, '', this.options.filterMood, this.options.filterTag, descending);
    this.range = {
      from: span.from,
      to: span.to,
      clips: filtered
    };
  }

  private distinctMonthsInRange(): number {
    return countDistinctMonths(this.range.clips);
  }

  private selectOrder(order: CompileOrder): void {
    if (this.options.order === order) {
      return;
    }
    this.options.order = order;
    this.previewPath = '';
  }

  private recordedMonths(): string[] {
    const dates = this.store.clips.map((c: DailyClip): string => c.date);
    return availableRecordedMonths(dates, Formats.todayKey());
  }

  private recordedYears(): number[] {
    const dates = this.store.clips.map((c: DailyClip): string => c.date);
    return availableRecordedYears(dates, Formats.todayKey());
  }

  private usedTags(): string[] {
    const present = new Set<string>();
    for (const c of this.store.clips) {
      if (c.tag) {
        present.add(c.tag);
      }
    }
    return JOURNAL_TAGS.filter((t: string): boolean => present.has(t));
  }

  private usedMoods(): string[] {
    const present = new Set<string>();
    for (const c of this.store.clips) {
      if (c.mood) {
        present.add(c.mood);
      }
    }
    return JOURNAL_MOODS.filter((m: string): boolean => present.has(m));
  }

  private needPro(title: string): boolean {
    if (this.store.isPro) {
      return false;
    }
    this.proGateTitle = title;
    this.showProGate = true;
    return true;
  }

  private selectRange(mode: RangeMode): void {
    this.options.rangeMode = mode;
    this.previewPath = '';
  }

  /** 独立选择起或止日期（单次只弹一个系统日期选择器，彻底消除连续弹窗竞争）。 */
  private pickSingleDate(which: 'from' | 'to'): void {
    const currentKey = which === 'from' ? this.options.rangeFrom : this.options.rangeTo;
    const initial = currentKey ? Formats.parseKey(currentKey) : new Date();
    DatePickerDialog.show({
      selected: initial,
      end: new Date(),
      onAccept: (value: DatePickerResult) => {
        const month = (value.month ?? 0) + 1;
        const key = `${value.year}-${month.toString().padStart(2, '0')}-${(value.day ?? 1).toString().padStart(2, '0')}`;
        if (which === 'from') {
          this.options.rangeFrom = key;
          if (this.options.rangeTo < key) {
            this.options.rangeTo = key;
          }
        } else {
          this.options.rangeTo = key;
          if (this.options.rangeFrom > key) {
            this.options.rangeFrom = key;
          }
        }
        this.options.rangeMode = 'custom';
        this.previewPath = '';
      }
    });
  }

  private selectQuality(quality: ExportQuality): void {
    if (quality !== '720p' && this.needPro(quality === '4k' ? '4K 超清导出' : '1080P 高清导出')) {
      return;
    }
    this.options.quality = quality;
  }

  private selectStamp(style: StampStyle): void {
    if ((style === 'film' || style === 'hand') && this.needPro(style === 'film' ? '复古胶片时间码' : '手写体日期')) {
      return;
    }
    this.options.stamp = style;
    this.previewPath = '';
  }

  private selectAudio(mode: string): void {
    if (mode === 'keep' || mode === 'mute') {
      this.options.audio = mode;
      return;
    }
    if (this.needPro('导入本机音乐做配乐')) {
      return;
    }
    MediaPickers.pickAudio(this.store.requireContext()).then((uri: string) => {
      if (!uri) {
        return;
      }
      this.options.audio = 'bgm';
      this.options.bgmUri = uri;
      this.options.bgmTitle = '本机音乐';
    });
  }

  private selectBuiltin(bgm: BuiltinBgm): void {
    if (bgm.isPro && this.needPro(`「${bgm.title}」配乐`)) {
      return;
    }
    this.options.audio = 'bgm';
    this.options.bgmUri = builtinBgmMarker(bgm.id);
    this.options.bgmTitle = bgm.title;
  }

  private async toggleBgmPreview(): Promise<void> {
    if (this.bgmPlaying) {
      await this.stopBgmPreview();
      return;
    }
    if (this.options.audio !== 'bgm' || !this.options.bgmUri) {
      return;
    }
    const context = this.store.requireContext();
    const builtin = builtinBgmByMarker(this.options.bgmUri);
    const target = builtin ? ExportService.builtinBgmPath(context, builtin) : this.options.bgmUri;
    if (!target) {
      ToastQueue.show('配乐文件暂不可用');
      return;
    }
    await this.stopBgmPreview();
    try {
      const file = fs.openSync(target, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      this.bgmFd = file.fd;
      const player = await media.createAVPlayer();
      this.bgmPlayer = player;
      player.on('stateChange', (state: string) => {
        if (state === 'initialized') {
          player.prepare();
        } else if (state === 'prepared') {
          player.loop = true;
          player.setVolume(this.options.bgmVolume);
          player.play();
          this.bgmPlaying = true;
        } else if (state === 'completed' || state === 'stopped' || state === 'released' || state === 'error') {
          this.bgmPlaying = false;
        }
      });
      player.on('error', (err: Object) => {
        hilog.warn(0x0001, TAG, 'bgm preview error %{public}s', JSON.stringify(err));
        this.bgmPlaying = false;
      });
      player.fdSrc = { fd: this.bgmFd, offset: 0, length: stat.size };
    } catch (e) {
      hilog.warn(0x0001, TAG, 'start bgm preview failed %{public}s', JSON.stringify(e));
      await this.stopBgmPreview();
      ToastQueue.show('无法试听该音频文件');
    }
  }

  private async stopBgmPreview(): Promise<void> {
    this.bgmPlaying = false;
    const player = this.bgmPlayer;
    this.bgmPlayer = null;
    if (player) {
      try {
        player.off('stateChange');
        player.off('error');
        await player.reset();
        await player.release();
      } catch (_e) {
        // ignore
      }
    }
    if (this.bgmFd >= 0) {
      try {
        fs.closeSync(this.bgmFd);
      } catch (_e) {
        // ignore
      }
      this.bgmFd = -1;
    }
  }

  private frameSize(): FrameSize {
    const project = this.store.currentProject();
    return Formats.exportSize(project ? project.aspectRatio : '9:16', '720p');
  }

  private heroWidth(): number {
    const size = this.frameSize();
    const maxWidth = Math.min(this.store.windowWidthVp - 64, 520);
    const maxHeight = this.store.windowHeightVp * 0.36;
    const byHeight = Math.round(maxHeight * size.width / size.height);
    return Math.min(maxWidth, byHeight);
  }

  private heroHeight(): number {
    const size = this.frameSize();
    return Math.round(this.heroWidth() * size.height / size.width);
  }

  private posterPath(): string {
    const project = this.store.currentProject();
    const context = this.store.context;
    if (!project || !context || this.range.clips.length === 0) {
      return '';
    }
    return ClipFiles.thumbPath(context, project.id, this.range.clips[0].date);
  }

  private clipMs(): number {
    const project = this.store.currentProject();
    return project ? project.clipDurationMs : 1000;
  }

  private totalClipsMs(): number {
    const seq = buildCompileSequence(this.range.clips, this.options.order, this.options.showMonthDividers);
    const clipsMs = sumCompileSequenceDurationMs(seq, this.clipMs());
    const introMs = this.options.showIntro && this.range.clips.length > 0 ? 1500 : 0;
    return clipsMs + introMs;
  }

  private rangeLabel(): string {
    const info = this.range;
    if (info.clips.length === 0) {
      return '';
    }
    return `${info.clips.length} 段 · ${formatSecondsShort(this.totalClipsMs())} 秒`;
  }

  private previewLabel(): string {
    if (this.previewing) {
      return '正在生成预览…';
    }
    const suffix = this.range.clips.length > PREVIEW_LIMIT ? `（前 ${PREVIEW_LIMIT} 段）` : '';
    return this.previewPath ? `重新预览${suffix}` : `生成预览${suffix}`;
  }

  private async makePreview(): Promise<void> {
    const project = this.store.currentProject();
    if (!project || this.range.clips.length === 0 || this.previewing) {
      return;
    }
    await this.stopBgmPreview();
    this.previewing = true;
    ToastQueue.show('正在生成预览…');
    try {
      const plan = await ExportService.preparePlan(this.store.requireContext(), project, this.range.clips,
        this.options.toOptions(), '720p', PREVIEW_LIMIT);
      const outPath = ClipFiles.tempFile(this.store.requireContext(), 'mp4');
      await ExportService.compose(this.store.requireContext(), plan, outPath, EngineJobs.newId());
      this.previewPath = outPath;
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
    this.previewing = false;
  }

  private assertExportAllowed(): boolean {
    if (this.options.quality !== '720p' && !this.store.isPro) {
      this.needPro(this.options.quality === '4k' ? '4K 超清导出' : '1080P 高清导出');
      return false;
    }
    if ((this.options.stamp === 'film' || this.options.stamp === 'hand') && !this.store.isPro) {
      this.needPro('复古胶片 / 手写体时间戳');
      return false;
    }
    if (this.options.audio === 'bgm' && isProBgmChoice(this.options.bgmUri) && !this.store.isPro) {
      this.needPro('Pro 配乐与本机音乐导入');
      return false;
    }
    return true;
  }

  private async exportFilm(): Promise<void> {
    const project = this.store.currentProject();
    if (!project || this.exporting) {
      return;
    }
    if (this.range.clips.length === 0) {
      ToastQueue.show('这个区间还没有记录，先去记几天吧');
      return;
    }
    if (!this.assertExportAllowed()) {
      return;
    }
    await this.stopBgmPreview();
    const context = this.store.requireContext();
    this.exporting = true;
    this.store.busy = true;
    this.store.busyText = `正在合成 ${this.range.clips.length} 段…`;
    this.store.progress = 0;
    try {
      const plan = await ExportService.preparePlan(context, project, this.range.clips, this.options.toOptions(),
        this.options.quality);
      const outPath = ClipFiles.tempFile(context, 'mp4');
      await ExportService.compose(context, plan, outPath, EngineJobs.newId(), (p: number): void => {
        this.store.progress = p;
        this.store.busyText = `正在合成 ${Math.round(p * 100)}%`;
      });
      this.resultPath = outPath;
      this.resultTitle = ExportService.filmTitle(project.name, this.range.from, this.range.to, this.range.clips.length);
      const seq = buildCompileSequence(this.range.clips, this.options.order, this.options.showMonthDividers);
      const clipsMs = sumCompileSequenceDurationMs(seq, this.clipMs());
      const extraMs = (plan.intro ? plan.intro.durationMs : 0) + (plan.outro ? plan.outro.durationMs : 0);
      this.resultSeconds = (clipsMs + extraMs) / 1000;
      this.store.busyText = '正在保存到相册…';
      const saved = await ExportService.saveToGallery(context, outPath, this.resultTitle);
      this.store.busy = false;
      ToastQueue.show(saved ? '已保存到相册' : '成片已生成，点下方按钮保存或分享');
    } catch (e) {
      this.store.busy = false;
      ToastQueue.show(this.store.describeError(e));
    }
    this.exporting = false;
  }

  private async saveResult(usePicker: boolean): Promise<void> {
    if (!this.resultPath) {
      return;
    }
    const context = this.store.requireContext();
    const saved = usePicker
      ? await ExportService.saveByPicker(context, this.resultPath, `${this.resultTitle}.mp4`)
      : await ExportService.saveToGallery(context, this.resultPath, this.resultTitle);
    ToastQueue.show(saved ? '已保存' : '已取消');
  }

  private async shareResult(): Promise<void> {
    if (!this.resultPath) {
      return;
    }
    await ExportService.share(this.getUIContext().getHostContext() as common.UIAbilityContext, this.resultPath,
      this.resultTitle);
  }

  @Builder
  audioChip(mode: string, label: string, pro: boolean) {
    Row() {
      ChoiceChip({
        label: label,
        selected: this.audioSelected(mode),
        isPro: pro && !this.store.isPro,
        onSelect: () => this.selectAudio(mode)
      })
    }
    .margin({ right: 8, bottom: 8 })
  }

  @Builder
  volumeRow(label: string, value: number, onChange: (value: number) => void) {
    Row({ space: 12 }) {
      Text(label)
        .fontSize(14)
        .fontColor($r('app.color.ink_primary'))
        .width(64)
      Slider({ value: value, min: 0, max: 100, step: 5, style: SliderStyle.OutSet })
        .layoutWeight(1)
        .selectedColor($r('app.color.accent_solid'))
        .trackThickness(3)
        .onChange((next: number) => onChange(next))
      Text(`${value}%`)
        .fontSize(12)
        .fontColor($r('app.color.ink_secondary'))
        .width(40)
        .textAlign(TextAlign.End)
        .fontFeature('"tnum" on')
    }
    .width('100%')
    .height(44)
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: 12 }) {
          Row() {
            Text('合成影片')
              .fontSize(Type.h1)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink_primary'))
          }
          .width('100%')
          .padding({ top: Space.m })

          // 预览卡
          Column({ space: Space.m }) {
            if (this.range.clips.length === 0) {
              Stack({ alignContent: Alignment.Center }) {
                Column({ space: Space.m }) {
                  SymbolIcon({ symbol: $r('sys.symbol.calendar'), iconSize: 30, color: $r('app.color.ink_secondary') })
                  Text('该筛选区间暂无片段')
                    .fontSize(Type.title)
                    .fontColor($r('app.color.ink_primary'))
                  Text('去日历记下今天，或切换月份/筛选条件')
                    .fontSize(Type.caption)
                    .fontColor($r('app.color.accent_text'))
                }
              }
              .width(this.heroWidth())
              .height(this.heroHeight())
              .borderRadius(Radius.card)
              .backgroundColor($r('app.color.cal_empty'))
              .onClick(() => this.store.setTab(0))
            } else {
              Stack({ alignContent: Alignment.BottomStart }) {
                if (this.previewPath) {
                  ClipPlayer({ srcPath: this.previewPath })
                } else {
                  ThumbImage({ path: this.posterPath(), radius: 16 })
                  SymbolIcon({ symbol: $r('sys.symbol.play_fill'), iconSize: 46, color: Color.White })
                    .position({ x: '50%', y: '50%' })
                    .translate({ x: -23, y: -23 })
                }
                Text(this.rangeLabel())
                  .fontSize(Type.caption)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .backgroundColor($r('app.color.cover_scrim'))
                  .padding({ left: Space.s, right: Space.s, top: Space.xs, bottom: Space.xs })
                  .borderRadius(8)
                  .margin(Space.m)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width(this.heroWidth())
              .height(this.heroHeight())
              .borderRadius(Radius.card)
              .clip(true)
              .onClick(() => {
                if (!this.previewPath && !this.previewing) {
                  this.makePreview();
                }
              })

              Button(this.previewLabel())
                .height(44)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.accent_text'))
                .backgroundColor($r('app.color.accent_soft'))
                .borderRadius(22)
                .padding({ left: 16, right: 16 })
                .enabled(!this.previewing)
                .onClick(() => {
                  if (!this.previewing) {
                    this.makePreview();
                  }
                })
            }
          }
          .width('100%')
          .padding({ top: Space.s, bottom: Space.s })

          // 合成区间与标签筛选
          SettingsGroup() {
            SectionTitle({ text: '合成区间', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(['month', 'year', 'custom'] as RangeMode[], (mode: RangeMode) => {
                Row() {
                  ChoiceChip({
                    label: this.rangeChipLabel(mode),
                    selected: this.options.rangeMode === mode,
                    onSelect: () => this.selectRange(mode)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (mode: RangeMode) => mode)
            }

            if (this.options.rangeMode === 'month') {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.recordedMonths(), (mKey: string) => {
                    ChoiceChip({
                      label: Formats.monthTitle(Formats.parseKey(mKey)),
                      selected: this.options.selectedMonthKey === mKey,
                      onSelect: () => {
                        this.options.selectedMonthKey = mKey;
                        this.previewPath = '';
                      }
                    })
                  }, (mKey: string) => mKey)
                }
                .padding({ bottom: 8 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            } else if (this.options.rangeMode === 'year') {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.recordedYears(), (yr: number) => {
                    ChoiceChip({
                      label: `${yr}年`,
                      selected: this.options.selectedYear === yr,
                      onSelect: () => {
                        this.options.selectedYear = yr;
                        this.previewPath = '';
                      }
                    })
                  }, (yr: number) => `${yr}`)
                }
                .padding({ bottom: 8 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            } else {
              Row({ space: 10 }) {
                Button(`开始: ${this.options.rangeFrom}`)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink_primary'))
                  .backgroundColor($r('app.color.bg_primary'))
                  .border({ width: 1, color: $r('app.color.field_border') })
                  .borderRadius(12)
                  .onClick(() => this.pickSingleDate('from'))
                Button(`结束: ${this.options.rangeTo}`)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink_primary'))
                  .backgroundColor($r('app.color.bg_primary'))
                  .border({ width: 1, color: $r('app.color.field_border') })
                  .borderRadius(12)
                  .onClick(() => this.pickSingleDate('to'))
              }
              .width('100%')
              .padding({ bottom: 10 })
            }

            if (this.usedTags().length > 0 || this.usedMoods().length > 0) {
              SectionTitle({ text: '按标签或心情筛选', inset: 0 })
              Scroll() {
                Row({ space: 8 }) {
                  ChoiceChip({
                    label: '全部',
                    selected: this.options.filterTag === '' && this.options.filterMood === '',
                    onSelect: () => {
                      this.options.filterTag = '';
                      this.options.filterMood = '';
                      this.previewPath = '';
                    }
                  })
                  ForEach(this.usedTags(), (t: string) => {
                    ChoiceChip({
                      label: `#${t}`,
                      selected: this.options.filterTag === t,
                      onSelect: () => {
                        this.options.filterTag = this.options.filterTag === t ? '' : t;
                        this.previewPath = '';
                      }
                    })
                  }, (t: string) => `ctag_${t}`)
                  ForEach(this.usedMoods(), (m: string) => {
                    ChoiceChip({
                      label: m,
                      selected: this.options.filterMood === m,
                      onSelect: () => {
                        this.options.filterMood = this.options.filterMood === m ? '' : m;
                        this.previewPath = '';
                      }
                    })
                  }, (m: string) => `cmood_${m}`)
                }
                .padding({ bottom: 10 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            SectionTitle({ text: '排列顺序', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              Row() {
                ChoiceChip({
                  label: '时间正序（过去→现在）',
                  selected: this.options.order === 'asc',
                  onSelect: () => this.selectOrder('asc')
                })
              }
              .margin({ right: 8, bottom: 8 })
              Row() {
                ChoiceChip({
                  label: '时间倒序（现在→过去）',
                  selected: this.options.order === 'desc',
                  onSelect: () => this.selectOrder('desc')
                })
              }
              .margin({ right: 8, bottom: 8 })
            }
          }

          // 导出画质
          SettingsGroup() {
            SectionTitle({ text: '导出画质', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.qualityOptions(), (quality: ExportQuality) => {
                Row() {
                  ChoiceChip({
                    label: quality === '720p' ? '720P' : Formats.qualityLabel(quality),
                    selected: this.options.quality === quality,
                    isPro: !this.store.isPro && quality !== '720p',
                    onSelect: () => this.selectQuality(quality)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (quality: ExportQuality) => quality)
            }
          }

          // 角标、字幕、片头片尾与配乐
          SettingsGroup() {
            SectionTitle({ text: '日期角标', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(['none', 'minimal', 'film', 'hand'] as StampStyle[], (style: StampStyle) => {
                Row() {
                  ChoiceChip({
                    label: this.stampLabel(style),
                    selected: this.options.stamp === style,
                    isPro: !this.store.isPro && (style === 'film' || style === 'hand'),
                    onSelect: () => this.selectStamp(style)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (style: StampStyle) => style)
            }

            Row({ space: Space.m }) {
              Text('显示当日备注字幕')
                .fontSize(Type.title)
                .fontColor($r('app.color.ink_primary'))
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.options.showCaption })
                .selectedColor($r('app.color.accent_solid'))
                .onChange((on: boolean) => {
                  this.options.showCaption = on;
                  this.previewPath = '';
                })
            }
            .width('100%')
            .constraintSize({ minHeight: Control.row })
            .border({ width: { bottom: 0.6 }, color: $r('app.color.line') })

            Row({ space: Space.m }) {
              Text('片头标题卡（1.5 秒）')
                .fontSize(Type.title)
                .fontColor($r('app.color.ink_primary'))
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.options.showIntro })
                .selectedColor($r('app.color.accent_solid'))
                .onChange((on: boolean) => {
                  this.options.showIntro = on;
                  this.previewPath = '';
                })
            }
            .width('100%')
            .constraintSize({ minHeight: Control.row })

            if (this.options.showIntro) {
              TextInput({
                text: this.options.introTitle,
                placeholder: `片头标题（默认：${this.store.currentProject()?.name ?? '时光一秒'}）`
              })
                .height(44)
                .width('100%')
                .fontSize(14)
                .fontColor($r('app.color.ink_primary'))
                .placeholderColor($r('app.color.ink_secondary'))
                .caretColor($r('app.color.accent'))
                .backgroundColor($r('app.color.bg_primary'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.field_border') })
                .maxLength(28)
                .margin({ bottom: 8 })
                .onChange((val: string) => {
                  this.options.introTitle = val;
                  this.previewPath = '';
                })
            }

            if (this.distinctMonthsInRange() >= 2) {
              Row({ space: Space.m }) {
                Column({ space: 2 }) {
                  Text('跨月章节分隔卡（1.0 秒）')
                    .fontSize(Type.title)
                    .fontColor($r('app.color.ink_primary'))
                  Text('跨月自动插入「年份 · 月份 · 瞬间数」章节卡')
                    .fontSize(12)
                    .fontColor($r('app.color.ink_secondary'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.options.showMonthDividers })
                  .selectedColor($r('app.color.accent_solid'))
                  .onChange((on: boolean) => {
                    this.options.showMonthDividers = on;
                    this.previewPath = '';
                  })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
              .constraintSize({ minHeight: Control.row })
              .border({ width: { top: 0.6 }, color: $r('app.color.line') })
            }

            SectionTitle({ text: '配乐', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              this.audioChip('keep', '保留原声', false)
              this.audioChip('mute', '静音', false)
              ForEach(BUILTIN_BGMS, (bgm: BuiltinBgm) => {
                Row() {
                  ChoiceChip({
                    label: bgm.title,
                    selected: this.builtinSelected(bgm),
                    isPro: !this.store.isPro && bgm.isPro,
                    onSelect: () => this.selectBuiltin(bgm)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (bgm: BuiltinBgm) => bgm.id)
              this.audioChip('device', '本机音乐', true)
            }

            if (this.options.audio === 'bgm') {
              Row({ space: 10 }) {
                SymbolIcon({
                  symbol: $r('sys.symbol.music'),
                  iconSize: 18,
                  color: $r('app.color.accent_text')
                })
                Text(`当前曲目：${this.options.bgmTitle || '未选择'}`)
                  .fontSize(13)
                  .fontColor($r('app.color.ink_primary'))
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 4 }) {
                    SymbolIcon({
                      symbol: this.bgmPlaying ? $r('sys.symbol.stop_circle') : $r('sys.symbol.play_fill'),
                      iconSize: 16,
                      color: $r('app.color.accent_text')
                    })
                    Text(this.bgmPlaying ? '停止试听' : '试听配乐')
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.accent_text'))
                  }
                  .padding({ left: 12, right: 12 })
                }
                .height(44)
                .backgroundColor($r('app.color.accent_soft'))
                .borderRadius(14)
                .onClick(() => {
                  this.toggleBgmPreview();
                })
              }
              .width('100%')
              .padding({ bottom: 6 })
            }

            if (this.options.audio !== 'mute') {
              this.volumeRow('原声音量', Math.round(this.options.originalVolume * 100),
                (value: number) => {
                  this.options.originalVolume = value / 100;
                })
            }
            if (this.options.audio === 'bgm') {
              this.volumeRow('配乐音量', Math.round(this.options.bgmVolume * 100), (value: number) => {
                this.options.bgmVolume = value / 100;
              })
            }

            Row({ space: Space.m }) {
              Text('片尾署名')
                .fontSize(Type.title)
                .fontColor($r('app.color.ink_primary'))
                .layoutWeight(1)
              if (this.store.isPro) {
                Toggle({ type: ToggleType.Switch, isOn: this.options.withOutro })
                  .selectedColor($r('app.color.accent_solid'))
                  .onChange((on: boolean) => {
                    this.options.withOutro = on;
                  })
              } else {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 4 }) {
                    SymbolIcon({ symbol: $r('sys.symbol.lock'), iconSize: 16, color: $r('app.color.pro_gold') })
                    Text('PRO')
                      .fontSize(12)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.pro_gold'))
                  }
                  .padding({ left: 10, right: 10 })
                }
                .height(44)
                .backgroundColor(Color.Transparent)
                .onClick(() => {
                  this.needPro('关闭片尾署名');
                })
              }
            }
            .width('100%')
            .constraintSize({ minHeight: Control.row })
          }

          // 导出操作
          if (this.exporting) {
            Column({ space: 8 }) {
              Progress({ value: this.store.progress * 100, total: 100, type: ProgressType.Linear })
                .width('100%')
                .color($r('app.color.accent_solid'))
              Text(this.store.busyText)
                .fontSize(13)
                .fontColor($r('app.color.ink_secondary'))
            }
            .width('100%')
            .padding({ top: 6, bottom: 6 })
          } else {
            Row({ space: Space.m }) {
              Button(this.exporting ? '合成中…' : '合成并保存')
                .layoutWeight(1)
                .height(Control.button)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color.White)
                .backgroundColor($r('app.color.accent_solid'))
                .borderRadius(Radius.card)
                .enabled(this.range.clips.length > 0)
                .onClick(() => {
                  this.exportFilm();
                })
            }
            .width('100%')
          }

          if (this.resultPath && !this.exporting) {
            Column({ space: 10 }) {
              Text(`成片已生成：${this.resultTitle} · ${formatSecondsShort(this.resultSeconds * 1000)} 秒`)
                .fontSize(13)
                .fontColor($r('app.color.ink_secondary'))
                .width('100%')
              Row({ space: 10 }) {
                Button('保存到相册')
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.accent_text'))
                  .backgroundColor($r('app.color.accent_soft'))
                  .borderRadius(14)
                  .onClick(() => {
                    this.saveResult(false);
                  })
                Button('分享')
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .backgroundColor($r('app.color.accent_solid'))
                  .borderRadius(14)
                  .onClick(() => {
                    this.shareResult();
                  })
                Button('存为文件')
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.ink_primary'))
                  .backgroundColor($r('app.color.bg_primary'))
                  .border({ width: 1, color: $r('app.color.line') })
                  .borderRadius(14)
                  .onClick(() => {
                    this.saveResult(true);
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(16)
          }
          Blank().height(32)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 16 })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
    .bindSheet(this.showProGate, this.proGateContent(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_primary'),
      onWillDismiss: (action: DismissSheetAction) => {
        this.showProGate = false;
        action.dismiss();
      }
    })
  }

  @Builder
  proGateContent() {
    ProGateSheet({
      title: this.proGateTitle || 'Pro',
      highlight: '一次买断，永久解锁全部 Pro 能力',
      priceText: this.store.proPriceKnown ? this.store.proPrice : '',
      onUnlock: () => {
        this.showProGate = false;
        setTimeout(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/ProPage' });
        }, 200);
      }
    })
  }

  private rangeChipLabel(mode: RangeMode): string {
    if (mode === 'month') {
      return '按月';
    }
    return mode === 'year' ? '按年' : '自定义区间';
  }

  private qualityOptions(): ExportQuality[] {
    const project = this.store.currentProject();
    const list: ExportQuality[] = ['720p', '1080p'];
    if (project && project.archiveQuality === '4k') {
      list.push('4k');
    }
    return list;
  }

  private stampLabel(style: StampStyle): string {
    if (style === 'minimal') {
      return '极简细体';
    }
    if (style === 'film') {
      return '复古胶片';
    }
    return style === 'hand' ? '手写体' : '无';
  }

  private audioSelected(mode: string): boolean {
    if (mode === 'device') {
      return this.options.audio === 'bgm' && !isBuiltinBgm(this.options.bgmUri);
    }
    return this.options.audio === mode;
  }

  private builtinSelected(bgm: BuiltinBgm): boolean {
    if (this.options.audio !== 'bgm') {
      return false;
    }
    const current: BuiltinBgm | null = builtinBgmByMarker(this.options.bgmUri);
    return current !== null && current.id === bgm.id;
  }
}
