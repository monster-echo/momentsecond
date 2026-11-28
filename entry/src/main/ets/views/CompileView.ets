import { ChoiceChip, Control, Radius, SectionTitle, SettingsGroup, Space, ToastQueue, Type } from 'core-shell';
import { common } from '@kit.AbilityKit';
import { Formats } from '../common/Formats';
import { DailyClip, ExportQuality, FrameSize, RangeMode, StampStyle } from '../common/Types';
import { ExportOptionsModel } from '../model/ExportOptionsModel';
import { AppStore } from '../services/AppStore';
import { ExportService, BGM_BUILTIN } from '../services/ExportService';
import { EngineJobs } from '../services/MediaEngine';
import { MediaPickers } from '../services/MediaPickers';
import { ClipFiles } from '../services/ClipFiles';
import { ClipPlayer } from '../components/ClipPlayer';
import { ProGateSheet } from '../components/ProGateSheet';
import { ThumbImage } from '../components/ThumbImage';

interface RangeInfo {
  from: string;
  to: string;
  clips: DailyClip[];
}

/** Tab 2：合成人生电影。区间 / 画质 / 时间戳 / 配乐在这里配，预览与导出都走同一套合成引擎。 */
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

  aboutToAppear(): void {
    this.refreshRange();
  }

  /** 入库 / 删除之后重新数一遍，旧预览也作废。 */
  @Monitor('store.clips')
  onClipsChanged(): void {
    this.refreshRange();
    this.previewPath = '';
  }

  @Monitor('options.rangeMode', 'options.rangeFrom', 'options.rangeTo', 'store.tab')
  onRangeChanged(): void {
    this.refreshRange();
  }

  private refreshRange(): void {
    const today = Formats.todayKey();
    const clips = this.store.clips;
    const info: RangeInfo = { from: '', to: '', clips: [] };
    if (this.options.rangeMode === 'month') {
      info.from = Formats.dateKey(Formats.monthStart(new Date()));
      info.to = today;
    } else if (this.options.rangeMode === 'year') {
      info.from = `${new Date().getFullYear()}-01-01`;
      info.to = today;
    } else {
      info.from = this.options.rangeFrom;
      info.to = this.options.rangeTo;
    }
    info.clips = Formats.clipsInRange(clips, info.from, info.to);
    this.range = info;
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
    if (mode !== 'custom') {
      this.options.rangeMode = mode;
      return;
    }
    this.pickDate('from');
  }

  /** 自定义区间：先后选起止两天，都不能晚于今天。 */
  private pickDate(which: string): void {
    const initial = Formats.parseKey(which === 'from' ? this.options.rangeFrom : this.options.rangeTo);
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
          this.pickDate('to');
        } else {
          this.options.rangeTo = key;
          if (this.options.rangeFrom > key) {
            this.options.rangeFrom = key;
          }
          this.options.rangeMode = 'custom';
        }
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
  }

  private selectAudio(mode: string): void {
    if (mode === 'keep') {
      this.options.audio = 'keep';
      return;
    }
    if (mode === 'mute') {
      this.options.audio = 'mute';
      return;
    }
    if (mode === 'builtin') {
      this.options.audio = 'bgm';
      this.options.bgmUri = BGM_BUILTIN;
      this.options.bgmTitle = '内置轻音乐';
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

  private frameSize(): FrameSize {
    const project = this.store.currentProject();
    return Formats.exportSize(project ? project.aspectRatio : '9:16', '720p');
  }

  /** 预览窗尺寸按画幅来：竖屏是窄高卡，横屏是宽卡，方形居中。 */
  private heroWidth(): number {
    const size = this.frameSize();
    const maxWidth = Math.min(this.store.windowWidthVp - 64, 520);
    // 以窗口高度的 38% 作为预览窗上限，给配置区和按钮留出位置
    const maxHeight = this.store.windowHeightVp * 0.38;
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

  private title(): string {
    if (this.options.rangeMode === 'month') {
      return `${new Date().getFullYear()}年 ${new Date().getMonth() + 1}月回顾`;
    }
    if (this.options.rangeMode === 'year') {
      return `${new Date().getFullYear()} 年度纪录片`;
    }
    return '我的片段合集';
  }

  private rangeLabel(): string {
    const info = this.range;
    if (info.clips.length === 0) {
      return '';
    }
    const seconds = info.clips.length * this.clipMs() / 1000;
    return `${info.clips.length} 天 · ${seconds % 1 === 0 ? seconds.toFixed(0) : seconds.toFixed(1)} 秒`;
  }

  private clipMs(): number {
    const project = this.store.currentProject();
    return project ? project.clipDurationMs : 1000;
  }

  private async makePreview(): Promise<void> {
    const project = this.store.currentProject();
    if (!project || this.range.clips.length === 0 || this.previewing) {
      return;
    }
    this.previewing = true;
    ToastQueue.show('正在生成预览…');
    try {
      // 预览只取前 10 段、720P：一整年的片子没必要为了预览重编一遍
      const plan = await ExportService.preparePlan(this.store.requireContext(), project, this.range.clips,
        this.options.toOptions(), '720p', 10);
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
    if (this.options.audio === 'bgm' && this.options.bgmUri !== BGM_BUILTIN && !this.store.isPro) {
      this.needPro('导入本机音乐做配乐');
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
      this.resultSeconds = this.range.clips.length * this.clipMs() / 1000 + (plan.outro ? 1 : 0);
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
  volumeRow(label: string, value: number, onChange: (value: number) => void) {
    Row({ space: 12 }) {
      Text(label)
        .fontSize(14)
        .fontColor($r('app.color.ink_primary'))
        .width(64)
      Slider({ value: value, min: 0, max: 100, step: 5, style: SliderStyle.OutSet })
        .layoutWeight(1)
        .selectedColor($r('app.color.accent_strong'))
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
    .height(40)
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

          // 预览卡：有片段时卡片本身就是预览入口；没有片段时直接指向日历
          Column({ space: Space.m }) {
            if (this.range.clips.length === 0) {
              Stack({ alignContent: Alignment.Center }) {
                Column({ space: Space.m }) {
                  Image($r('app.media.ic_shell_calendar'))
                    .width(28)
                    .height(28)
                    .fillColor($r('app.color.ink_secondary'))
                  Text('还没有片段')
                    .fontSize(Type.title)
                    .fontColor($r('app.color.ink_primary'))
                  Text('去日历记下今天')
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
                  Image($r('app.media.ic_shell_play'))
                    .width(44)
                    .height(44)
                    .fillColor('rgba(255,255,255,0.92)')
                    .position({ x: '50%', y: '50%' })
                    .translate({ x: -22, y: -22 })
                }
                Text(this.rangeLabel())
                  .fontSize(Type.caption)
                  .fontColor(Color.White)
                  .backgroundColor('rgba(20,16,14,0.55)')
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

              Text(this.previewing ? '正在生成预览…' : (this.previewPath ? '重新预览' : '点击画面生成预览'))
                .fontSize(Type.caption)
                .fontColor(this.previewPath ? $r('app.color.accent_text') : $r('app.color.ink_secondary'))
                .onClick(() => {
                  if (!this.previewing) {
                    this.makePreview();
                  }
                })
            }
          }
          .width('100%')
          .padding({ top: Space.m, bottom: Space.m })

          // 合成区间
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
                    isPro: quality !== '720p',
                    onSelect: () => this.selectQuality(quality)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (quality: ExportQuality) => quality)
            }
          }

          // 日期时间戳与配乐
          SettingsGroup() {
            SectionTitle({ text: '日期时间戳', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(['none', 'minimal', 'film', 'hand'] as StampStyle[], (style: StampStyle) => {
                Row() {
                  ChoiceChip({
                    label: this.stampLabel(style),
                    selected: this.options.stamp === style,
                    isPro: style === 'film' || style === 'hand',
                    onSelect: () => this.selectStamp(style)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (style: StampStyle) => style)
            }
            SectionTitle({ text: '配乐', inset: 0 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(['keep', 'mute', 'builtin', 'device'], (mode: string) => {
                Row() {
                  ChoiceChip({
                    label: this.audioLabel(mode),
                    selected: this.audioSelected(mode),
                    isPro: mode === 'device',
                    onSelect: () => this.selectAudio(mode)
                  })
                }
                .margin({ right: 8, bottom: 8 })
              }, (mode: string) => mode)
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
                  .selectedColor($r('app.color.accent_strong'))
                  .onChange((on: boolean) => {
                    this.options.withOutro = on;
                  })
              } else {
                Row({ space: Space.xs }) {
                  Text('1 秒')
                    .fontSize(Type.caption)
                    .fontColor($r('app.color.ink_secondary'))
                  Image($r('app.media.ic_shell_lock'))
                    .width(14)
                    .height(14)
                    .fillColor($r('app.color.pro_gold'))
                }
                .padding({ left: Space.s, right: Space.s, top: 4, bottom: 4 })
                .backgroundColor($r('app.color.accent_soft'))
                .borderRadius(10)
                .onClick(() => {
                  this.needPro('关闭片尾署名');
                })
              }
            }
            .width('100%')
            .constraintSize({ minHeight: Control.row })
          }

          // 操作
          if (this.exporting) {
            Column({ space: 8 }) {
              Progress({ value: this.store.progress * 100, total: 100, type: ProgressType.Linear })
                .width('100%')
                .color($r('app.color.accent_strong'))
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
                .backgroundColor($r('app.color.accent_strong'))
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
              Text(`成片已生成：${this.resultTitle} · ${Math.round(this.resultSeconds)} 秒`)
                .fontSize(13)
                .fontColor($r('app.color.ink_secondary'))
                .width('100%')
              Row({ space: 10 }) {
                Button('保存到相册')
                  .layoutWeight(1)
                  .height(42)
                  .fontSize(14)
                  .fontColor($r('app.color.accent_text'))
                  .backgroundColor($r('app.color.accent_soft'))
                  .borderRadius(14)
                  .onClick(() => {
                    this.saveResult(false);
                  })
                Button('分享')
                  .layoutWeight(1)
                  .height(42)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .backgroundColor($r('app.color.accent_strong'))
                  .borderRadius(14)
                  .onClick(() => {
                    this.shareResult();
                  })
                Button('存为文件')
                  .layoutWeight(1)
                  .height(42)
                  .fontSize(14)
                  .fontColor($r('app.color.ink_primary'))
                  .backgroundColor($r('app.color.bg_card'))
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
      detents: [SheetSize.MEDIUM],
      preferType: SheetType.BOTTOM,
      showClose: true,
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
      title: this.proGateTitle,
      highlight: '解锁后可用，一次买断永久使用',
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
      return '本月';
    }
    return mode === 'year' ? '本年' : '自定义';
  }

  private qualityOptions(): ExportQuality[] {
    const project = this.store.currentProject();
    const list: ExportQuality[] = ['720p', '1080p'];
    // 4K 只对 4K 归档的项目本开放：1080P 切片放大成 4K 没有意义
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

  private audioLabel(mode: string): string {
    if (mode === 'keep') {
      return '保留原声';
    }
    if (mode === 'mute') {
      return '静音';
    }
    return mode === 'builtin' ? '内置轻音乐' : '本机 BGM';
  }

  private audioSelected(mode: string): boolean {
    if (mode === 'builtin') {
      return this.options.audio === 'bgm' && this.options.bgmUri === BGM_BUILTIN;
    }
    if (mode === 'device') {
      return this.options.audio === 'bgm' && this.options.bgmUri !== BGM_BUILTIN;
    }
    return this.options.audio === mode;
  }
}
