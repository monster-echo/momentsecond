import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Control, Radius, Space, SymbolIcon, ThemeManager, ToastHost, ToastQueue, Type } from 'core-shell';
import { Colors } from '../common/Colors';
import { AppConstants } from '../common/Constants';
import { Formats } from '../common/Formats';
import { FitMode, FrameSize, IngestRequest, TrimPageParams } from '../common/Types';
import { JOURNAL_MOODS, JOURNAL_TAGS, resolveClipDurationMs } from '../model/JournalLogic';
import { AppStore } from '../services/AppStore';
import { EngineJobs, MediaEngine, PhotoMotion, RenderClipRequest } from '../services/MediaEngine';
import { PhotoDecoder } from '../services/PhotoDecoder';
import { ClipFiles } from '../services/ClipFiles';
import { BusyOverlay } from '../components/BusyOverlay';
import { ClipPlayer } from '../components/ClipPlayer';
import { ProGateSheet } from '../components/ProGateSheet';

const TAG = 'MomentTrim';

interface MotionChoice {
  key: PhotoMotion;
  label: string;
}

const MOTION_CHOICES: MotionChoice[] = [
  { key: 'zoomIn', label: '缓慢推进' },
  { key: 'zoomOut', label: '缓慢拉远' },
  { key: 'panLeft', label: '向左摇移' },
  { key: 'panRight', label: '向右摇移' },
  { key: 'still', label: '静止' }
];

/**
 * 片段截取与微日记页（沉浸深色页）。
 * 视频：胶片条与滑杆定起点，支持 0.5s–3.0s、铺满裁切 / 模糊留白、原声开关；
 * 照片：支持 5 种运镜动效、铺满裁切 / 模糊留白、0.5s–3.0s，实时渲染低分辨率动态预览；
 * 同时支持记录当日心情、标签与 80 字微日记。
 */
@Entry
@ComponentV2
struct TrimPage {
  @Local store: AppStore = AppStore.getInstance();
  @Local params: TrimPageParams = { date: '', sourceUri: '', sourceType: 'video' };
  @Local sourceDurationMs: number = 0;
  @Local startMs: number = 0;
  @Local clipMs: number = 1000;
  @Local fit: FitMode = 'cover';
  @Local mute: boolean = false;
  @Local motion: PhotoMotion = 'zoomIn';
  @Local caption: string = '';
  @Local mood: string = '';
  @Local tag: string = '';
  @Local frames: string[] = [];
  @Local previewPath: string = '';
  @Local previewing: boolean = false;
  @Local loading: boolean = true;
  @Local showProGate: boolean = false;
  @Local stripBase: number = 0;
  private jobId: number = -1;
  private previewTimer: number = -1;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as TrimPageParams | undefined;
    if (params && params.date) {
      this.params = params;
    }
    ThemeManager.setImmersive(true);
    const project = this.store.currentProject();
    const defaultMs = project ? project.clipDurationMs : AppConstants.FREE_MAX_CLIP_MS;
    const existing = this.store.clipOn(this.params.date);
    if (existing) {
      const candidate = resolveClipDurationMs(existing.durationMs, defaultMs);
      this.clipMs = (!this.store.isPro && candidate > AppConstants.FREE_MAX_CLIP_MS)
        ? AppConstants.FREE_MAX_CLIP_MS
        : candidate;
      this.caption = existing.caption;
      this.mood = existing.mood;
      this.tag = existing.tag;
      this.mute = existing.mute;
    } else {
      this.clipMs = defaultMs;
    }
    if (this.isVideo()) {
      this.loadVideo();
    } else {
      this.loading = false;
      this.schedulePreview();
    }
  }

  aboutToDisappear(): void {
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
      this.previewTimer = -1;
    }
    this.jobId = -1;
    if (this.previewPath) {
      SandboxCleaner.removeLater(this.previewPath);
    }
    ThemeManager.setImmersive(false);
  }

  onBackPress(): boolean {
    this.getUIContext().getRouter().back();
    return true;
  }

  private isVideo(): boolean {
    return this.params.sourceType === 'video';
  }

  private title(): string {
    return `${this.isVideo() ? '截取' : '生成'} ${Formats.durationLabel(this.clipMs)} · ${Formats.dayTitle(Formats.parseKey(this.params.date))}`;
  }

  private maxStart(): number {
    return Math.max(0, this.sourceDurationMs - this.clipMs - 80);
  }

  private async loadVideo(): Promise<void> {
    this.loading = true;
    try {
      const info = await MediaEngine.inspect(this.params.sourceUri);
      this.sourceDurationMs = info.durationMs;
      this.startMs = Math.min(1000, this.maxStart());
      await this.loadFrames(info.video?.width ?? 16, info.video?.height ?? 9);
      this.loading = false;
      this.schedulePreview();
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
      setTimeout(() => {
        this.getUIContext().getRouter().back();
      }, 1500);
    }
  }

  /** 胶片条：整段视频等距取 10 帧缩略图。 */
  private async loadFrames(width: number, height: number): Promise<void> {
    const context = this.store.requireContext();
    const count = 10;
    const list: string[] = [];
    const targetWidth = width >= height ? 192 : 108;
    const targetHeight = Math.round(targetWidth * height / width / 2) * 2;
    let fd = -1;
    let size = 0;
    try {
      const stat = fs.statSync(this.params.sourceUri);
      size = stat.size;
      fd = fs.openSync(this.params.sourceUri, fs.OpenMode.READ_ONLY).fd;
      for (let i = 0; i < count; i++) {
        const at = Math.round((i + 0.5) / count * this.sourceDurationMs * 1000);
        const generator = await media.createAVImageGenerator();
        let pixelMap: image.PixelMap | null = null;
        let packer: image.ImagePacker | null = null;
        try {
          generator.fdSrc = { fd: fd, offset: 0, length: size };
          const params: media.PixelMapParams = { width: targetWidth, height: targetHeight };
          pixelMap = await generator.fetchFrameByTime(at, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST, params);
          packer = image.createImagePacker();
          const option: image.PackingOption = { format: 'image/jpeg', quality: 70 };
          const bytes: ArrayBuffer = await packer.packToData(pixelMap, option);
          const path = ClipFiles.tempFile(context, 'jpg');
          const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          fs.writeSync(file.fd, bytes);
          fs.closeSync(file);
          list.push(`file://${path}`);
        } catch (e) {
          hilog.warn(0x0001, TAG, 'frame %{public}d failed %{public}s', i, JSON.stringify(e));
        } finally {
          packer?.release();
          pixelMap?.release();
          await generator.release();
        }
      }
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (_e) {
          // 已被取帧器关闭
        }
      }
    }
    this.frames = list;
  }

  private setStart(ms: number): void {
    const snapped = Math.round(ms / 10) * 10;
    this.startMs = Math.min(Math.max(0, snapped), this.maxStart());
    this.schedulePreview();
  }

  private schedulePreview(): void {
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
    }
    this.previewTimer = setTimeout(() => {
      this.previewTimer = -1;
      this.renderPreview();
    }, 280);
  }

  private async renderPreview(): Promise<void> {
    if (this.loading || !this.params.sourceUri) {
      return;
    }
    const project = this.store.currentProject();
    const aspect = project ? project.aspectRatio : '9:16';
    const context = this.store.requireContext();
    const size = Formats.frameSize(aspect, '1080p');
    const previewSize: FrameSize = {
      width: Math.max(2, Math.round(size.width / 2 / 2) * 2),
      height: Math.max(2, Math.round(size.height / 2 / 2) * 2)
    };
    const outPath = ClipFiles.tempFile(context, 'mp4');
    const jobId = EngineJobs.newId();
    this.jobId = jobId;
    this.previewing = true;
    try {
      let request: RenderClipRequest;
      if (this.isVideo()) {
        request = {
          outPath: outPath,
          width: previewSize.width,
          height: previewSize.height,
          fps: AppConstants.FPS,
          durationMs: this.clipMs,
          video: this.params.sourceUri,
          startMs: this.startMs,
          fit: this.fit,
          mute: this.mute
        };
      } else {
        const photo = await PhotoDecoder.decode(
          this.params.sourceUri,
          { width: previewSize.width, height: previewSize.height, longSideLimit: 1280 },
          this.motion
        );
        request = {
          outPath: outPath,
          width: previewSize.width,
          height: previewSize.height,
          fps: AppConstants.FPS,
          durationMs: this.clipMs,
          photo: photo,
          fit: this.fit
        };
      }
      await MediaEngine.renderClip(jobId, request);
      if (this.jobId !== jobId) {
        if (fs.accessSync(outPath)) {
          fs.unlinkSync(outPath);
        }
        return;
      }
      const previous = this.previewPath;
      this.previewPath = outPath;
      if (previous) {
        SandboxCleaner.removeLater(previous);
      }
    } catch (e) {
      if (this.jobId === jobId) {
        hilog.warn(0x0001, TAG, 'preview failed: %{public}s', (e as Error).message);
      }
    } finally {
      if (this.jobId === jobId) {
        this.previewing = false;
        this.jobId = -1;
      }
    }
  }

  private setClipDuration(ms: number): void {
    if (!this.store.isPro && ms > AppConstants.FREE_MAX_CLIP_MS) {
      this.showProGate = true;
      return;
    }
    this.clipMs = ms;
    if (this.isVideo()) {
      this.setStart(this.startMs);
    } else {
      this.schedulePreview();
    }
  }

  private stripWidth(): number {
    return Math.max(200, this.store.windowWidthVp - 36);
  }

  private windowLeft(): number {
    return this.sourceDurationMs > 0 ? this.startMs / this.sourceDurationMs * this.stripWidth() : 0;
  }

  private windowWidth(): number {
    const natural = this.sourceDurationMs > 0 ? this.clipMs / this.sourceDurationMs * this.stripWidth() : 60;
    return Math.max(36, natural);
  }

  private previewHeight(): number {
    const project = this.store.currentProject();
    const fallback: FrameSize = { width: 1080, height: 1920 };
    const size = project ? Formats.frameSize(project.aspectRatio, '1080p') : fallback;
    const maxWidth = this.store.windowWidthVp - 52;
    const maxHeight = Math.max(190, Math.min(340, this.store.windowHeightVp * 0.36));
    let height = maxHeight;
    let width = height * size.width / size.height;
    if (width > maxWidth) {
      width = maxWidth;
      height = width * size.height / size.width;
    }
    return Math.round(height);
  }

  private previewWidth(): number {
    const project = this.store.currentProject();
    const fallback: FrameSize = { width: 1080, height: 1920 };
    const size = project ? Formats.frameSize(project.aspectRatio, '1080p') : fallback;
    return Math.round(this.previewHeight() * size.width / size.height);
  }

  private async confirm(): Promise<void> {
    if (this.store.busy) {
      return;
    }
    const request: IngestRequest = {
      date: this.params.date,
      sourceUri: this.params.sourceUri,
      sourceType: this.params.sourceType,
      durationMs: this.clipMs,
      startMs: this.startMs,
      fit: this.fit,
      mute: this.mute,
      caption: this.caption,
      mood: this.mood,
      tag: this.tag,
      motion: this.motion
    };
    try {
      if (this.isVideo()) {
        await this.store.ingestVideo(request);
      } else {
        await this.store.ingestPhoto(request);
      }
      ToastQueue.show(`已归档 ${Formats.dayTitle(Formats.parseKey(this.params.date))}（${Formats.durationLabel(this.clipMs)}）`);
      this.getUIContext().getRouter().back();
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  @Builder
  darkChip(label: string, selected: boolean, pro: boolean, action: () => void) {
    Row({ space: 4 }) {
      Text(label)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(selected ? $r('app.color.media_ink') : $r('app.color.media_ink_dim'))
      if (pro) {
        Text('PRO')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(5)
          .backgroundColor($r('app.color.pro_gold'))
      }
    }
    .height(36)
    .padding({ left: 12, right: 12 })
    .borderRadius(18)
    .backgroundColor(selected ? Colors.trimChipSelectedBg : $r('app.color.media_field'))
    .border({ width: 1, color: selected ? Colors.trimChipSelectedBorder : $r('app.color.media_line') })
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  photoStaticPreview() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.fit === 'blur') {
        Image(this.params.sourceUri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .blur(26)
          .opacity(0.85)
        Image(this.params.sourceUri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
      } else {
        Image(this.params.sourceUri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
      }
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      Column() {
        // 顶栏
        Row() {
          Button({ type: ButtonType.Circle }) {
            SymbolIcon({ symbol: $r('sys.symbol.xmark'), iconSize: 20, color: $r('app.color.media_ink') })
          }
          .width(44)
          .height(44)
          .backgroundColor(Colors.trimCloseBg)
          .accessibilityText('关闭')
          .onClick(() => this.getUIContext().getRouter().back())
          Blank()
          Text(this.title())
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.media_ink'))
          Blank()
          Column().width(44)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 4 })

        // 预览窗
        Column() {
          Stack({ alignContent: Alignment.Center }) {
            if (this.previewPath && !this.previewing) {
              ClipPlayer({ srcPath: this.previewPath })
            } else if (this.isVideo()) {
              Stack({ alignContent: Alignment.Center }) {
                Column().width('100%').height('100%').backgroundColor($r('app.color.media_field'))
                if (this.frames.length > 0) {
                  Image(this.frames[0])
                    .width('100%')
                    .height('100%')
                    .objectFit(this.fit === 'blur' ? ImageFit.Contain : ImageFit.Cover)
                    .opacity(0.55)
                }
                Progress({ value: 24, total: 100, type: ProgressType.Ring })
                  .width(36)
                  .height(36)
                  .color($r('app.color.accent'))
                  .style({ strokeWidth: 3 })
              }
              .width('100%')
              .height('100%')
            } else {
              this.photoStaticPreview()
            }
          }
          .width(this.previewWidth())
          .height(this.previewHeight())
          .borderRadius(Radius.sheet)
          .clip(true)
          .backgroundColor($r('app.color.media_bg'))
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: Space.xs, bottom: Space.s })

        // 控制与微日记面板（可纵向滚动，适配小屏与横屏）
        Scroll() {
          Column({ space: 10 }) {
            if (this.isVideo()) {
              Stack({ alignContent: Alignment.Start }) {
                Row({ space: 2 }) {
                  ForEach(this.frames, (frame: string, index: number) => {
                    Image(frame)
                      .layoutWeight(1)
                      .height('100%')
                      .objectFit(ImageFit.Cover)
                      .borderRadius(6)
                  }, (frame: string, index: number) => `${index}_${frame}`)
                }
                .width(this.stripWidth())
                .height(48)
                .borderRadius(12)
                .clip(true)
                Column()
                  .width(this.windowWidth())
                  .height(48)
                  .borderRadius(10)
                  .border({ width: 2.5, color: Colors.trimWindowStroke })
                  .backgroundColor(Colors.trimWindowFill)
                  .position({ x: this.windowLeft(), y: 0 })
              }
              .width(this.stripWidth())
              .height(48)
              .borderRadius(12)
              .backgroundColor($r('app.color.media_line'))
              .clip(true)
              .gesture(
                PanGesture({ direction: PanDirection.Horizontal, distance: 2 })
                  .onActionStart(() => {
                    this.stripBase = this.startMs;
                  })
                  .onActionUpdate((event: GestureEvent) => {
                    this.setStart(this.stripBase + event.offsetX / this.stripWidth() * this.sourceDurationMs);
                  })
              )

              Row({ space: 10 }) {
                Text(Formats.clock(this.startMs))
                  .fontSize(12)
                  .fontColor($r('app.color.media_ink_dim'))
                  .fontFeature('"tnum" on')
                Slider({ value: this.startMs, min: 0, max: Math.max(10, this.maxStart()), step: 10,
                  style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .selectedColor(Colors.trimWindowStroke)
                  .trackThickness(3)
                  .onChange((value: number) => this.setStart(value))
                Text(Formats.clock(this.startMs + this.clipMs))
                  .fontSize(12)
                  .fontColor($r('app.color.media_ink'))
                  .fontFeature('"tnum" on')
              }
              .width('100%')
            }

            // 单段时长（视频与照片统一支持 0.5s / 1.0s / 1.5s / 2.0s / 3.0s）
            Scroll() {
              Row({ space: 8 }) {
                ForEach(AppConstants.ALL_CLIP_DURATIONS, (ms: number) => {
                  this.darkChip(
                    Formats.durationLabel(ms),
                    this.clipMs === ms,
                    !this.store.isPro && ms > AppConstants.FREE_MAX_CLIP_MS,
                    () => this.setClipDuration(ms)
                  )
                }, (ms: number) => `${ms}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            // 画幅适配与原声 / 照片运镜
            if (this.isVideo()) {
              Scroll() {
                Row({ space: 8 }) {
                  this.darkChip('铺满裁切', this.fit === 'cover', false, () => {
                    this.fit = 'cover';
                    this.schedulePreview();
                  })
                  this.darkChip('模糊留白', this.fit === 'blur', false, () => {
                    this.fit = 'blur';
                    this.schedulePreview();
                  })
                  this.darkChip('保留原声', !this.mute, false, () => {
                    this.mute = false;
                    this.schedulePreview();
                  })
                  this.darkChip('静音', this.mute, false, () => {
                    this.mute = true;
                    this.schedulePreview();
                  })
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            } else {
              Scroll() {
                Row({ space: 8 }) {
                  this.darkChip('铺满裁切', this.fit === 'cover', false, () => {
                    this.fit = 'cover';
                    this.schedulePreview();
                  })
                  this.darkChip('模糊留白', this.fit === 'blur', false, () => {
                    this.fit = 'blur';
                    this.schedulePreview();
                  })
                  ForEach(MOTION_CHOICES, (item: MotionChoice) => {
                    this.darkChip(item.label, this.motion === item.key, false, () => {
                      this.motion = item.key;
                      this.schedulePreview();
                    })
                  }, (item: MotionChoice) => item.key)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            // 心情选择
            Scroll() {
              Row({ space: 8 }) {
                ForEach(JOURNAL_MOODS, (m: string) => {
                  this.darkChip(m, this.mood === m, false, () => {
                    this.mood = this.mood === m ? '' : m;
                  })
                }, (m: string) => `mood_${m}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            // 标签选择
            Scroll() {
              Row({ space: 8 }) {
                ForEach(JOURNAL_TAGS, (t: string) => {
                  this.darkChip(`#${t}`, this.tag === t, false, () => {
                    this.tag = this.tag === t ? '' : t;
                  })
                }, (t: string) => `tag_${t}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            TextInput({ text: this.caption, placeholder: '今日一句（可选，最多 80 字）' })
              .height(44)
              .fontSize(14)
              .fontColor($r('app.color.media_ink'))
              .placeholderColor($r('app.color.media_ink_dim'))
              .caretColor($r('app.color.accent'))
              .backgroundColor($r('app.color.media_field'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.media_field_border') })
              .padding({ left: 12, right: 12 })
              .maxLength(AppConstants.CAPTION_MAX)
              .onChange((value: string) => {
                this.caption = value;
              })

            Button(this.store.busy ? '正在入库…' : '确认入库')
              .width('100%')
              .height(Control.button)
              .fontSize(Type.title)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .backgroundColor($r('app.color.accent_solid'))
              .borderRadius(Radius.card)
              .enabled(!this.store.busy && !this.loading)
              .onClick(() => {
                this.confirm();
              })
          }
          .width('100%')
          .padding({ left: Space.l, right: Space.l, top: Space.m, bottom: Space.xl })
        }
        .layoutWeight(1)
        .width('100%')
        .backgroundColor($r('app.color.media_panel'))
        .borderRadius({ topLeft: Radius.sheet, topRight: Radius.sheet })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.media_bg'))

      BusyOverlay({ onCancel: () => this.store.cancelIngest() })
      ToastHost()
    }
    .width('100%')
    .height('100%')
    .bindSheet(this.showProGate, this.proGateSheet(), {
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
  proGateSheet() {
    ProGateSheet({
      title: '1.5s / 2s / 3s 片段时长',
      highlight: '解锁后每一段可以留住更完整的瞬间',
      priceText: this.store.proPriceKnown ? this.store.proPrice : '',
      onUnlock: () => {
        this.showProGate = false;
        setTimeout(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/ProPage' });
        }, 200);
      }
    })
  }
}

/** 临时文件的延迟清理：播放器换源是异步的，立刻删会让旧源读到空文件。 */
class SandboxCleaner {
  static removeLater(path: string): void {
    setTimeout(() => {
      try {
        if (fs.accessSync(path)) {
          fs.unlinkSync(path);
        }
      } catch (_e) {
        // 下次启动时 ClipFiles.clearCache 会兜底
      }
    }, 1500);
  }
}
