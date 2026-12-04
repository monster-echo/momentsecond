import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Control, Radius, Space, SymbolIcon, ThemeManager, ToastHost, ToastQueue, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { AppError } from '../common/AppError';
import { Formats } from '../common/Formats';
import { FitMode, FrameSize, IngestRequest, TrimPageParams } from '../common/Types';
import { AppStore } from '../services/AppStore';
import { EngineJobs, MediaEngine, PhotoMotion, RenderClipRequest } from '../services/MediaEngine';
import { ClipFiles } from '../services/ClipFiles';
import { BusyOverlay } from '../components/BusyOverlay';
import { ClipPlayer } from '../components/ClipPlayer';
import { ProGateSheet } from '../components/ProGateSheet';

const TAG = 'MomentTrim';

/**
 * 1 秒片段截取器（沉浸深色页）。
 * 视频：预览窗循环播放选中的片段、胶片条与滑杆定起点；照片：选动效。
 * 预览直接走引擎归一化（低分辨率），所见即入库所得。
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
    this.clipMs = project ? project.clipDurationMs : AppConstants.FREE_MAX_CLIP_MS;
    // 替换当天的切片时带上原来那句备注：备注属于「这一天」，不该因为换素材被清掉
    const existing = this.store.clipOn(this.params.date);
    if (existing) {
      this.caption = existing.caption;
      this.mute = existing.mute;
    }
    if (this.isVideo()) {
      this.loadVideo();
    } else {
      this.loading = false;
    }
  }

  aboutToDisappear(): void {
    // 取消还在排队的预览；正在跑的预览让它自己跑完并把临时文件清掉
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
    return this.isVideo()
      ? `截取 ${Formats.durationLabel(this.clipMs)} · ${Formats.dayTitle(Formats.parseKey(this.params.date))}`
      : `这一秒 · ${Formats.dayTitle(Formats.parseKey(this.params.date))}`;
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
    }, 320);
  }

  private async renderPreview(): Promise<void> {
    if (!this.isVideo() || this.loading) {
      return;
    }
    const project = this.store.currentProject();
    if (!project) {
      return;
    }
    const context = this.store.requireContext();
    const size = Formats.frameSize(project.aspectRatio, '1080p');
    // 预览用一半分辨率：快，也足以看清构图与起止帧
    const previewSize: FrameSize = {
      width: Math.max(2, Math.round(size.width / 2 / 2) * 2),
      height: Math.max(2, Math.round(size.height / 2 / 2) * 2)
    };
    const outPath = ClipFiles.tempFile(context, 'mp4');
    const jobId = EngineJobs.newId();
    this.jobId = jobId;
    this.previewing = true;
    try {
      const request: RenderClipRequest = {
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
      await MediaEngine.renderClip(jobId, request);
      if (this.jobId !== jobId) {
        // 期间用户又动了滑杆：这一版已经过时
        fs.unlinkSync(outPath);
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
    this.setStart(this.startMs);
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

  /** 预览窗尺寸：按画幅比例，占住面板之外的剩余高度。 */
  private previewHeight(): number {
    const project = this.store.currentProject();
    const fallback: FrameSize = { width: 1080, height: 1920 };
    const size = project ? Formats.frameSize(project.aspectRatio, '1080p') : fallback;
    const maxWidth = this.store.windowWidthVp - 52;
    const maxHeight = Math.max(240, this.store.windowHeightVp - 560);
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
      startMs: this.startMs,
      fit: this.fit,
      mute: this.mute,
      caption: this.caption,
      motion: this.motion
    };
    try {
      if (this.isVideo()) {
        await this.store.ingestVideo(request);
      } else {
        await this.store.ingestPhoto(request);
      }
      ToastQueue.show(`已归档 ${Formats.dayTitle(Formats.parseKey(this.params.date))} 的 1 秒切片`);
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
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(5)
          .backgroundColor($r('app.color.pro_gold'))
      }
    }
    .height(34)
    .padding({ left: 12, right: 12 })
    .borderRadius(17)
    .backgroundColor(selected ? '#3DFFFFFF' : $r('app.color.media_field'))
    .border({ width: 1, color: selected ? '#66FFFFFF' : $r('app.color.media_line') })
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  sectionLabel(text: string, right: string) {
    Row() {
      Text(text)
        .fontSize(13)
        .fontColor($r('app.color.media_ink_dim'))
      Blank()
      Text(right)
        .fontSize(13)
        .fontColor($r('app.color.media_ink'))
        .fontFeature('"tnum" on')
    }
    .width('100%')
  }

  build() {
    Stack() {
      Column() {
        // 顶栏
        Row() {
          Button({ type: ButtonType.Circle }) {
            SymbolIcon({ symbol: $r('sys.symbol.xmark'), iconSize: 20, color: $r('app.color.media_ink') })
          }
          .width(40)
          .height(40)
          .backgroundColor('#26FFFFFF')
          .accessibilityText('关闭')
          .onClick(() => this.getUIContext().getRouter().back())
          Blank()
          Text(this.title())
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.media_ink'))
          Blank()
          Column().width(40)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 4 })

        // 预览窗：容器吃掉剩余高度，画面按画幅居中
        Column() {
          Stack({ alignContent: Alignment.Center }) {
          if (this.isVideo()) {
            if (this.previewPath && !this.previewing) {
              ClipPlayer({ srcPath: this.previewPath })
            } else {
              // 还在出预览：先用胶片条的第一帧占位
              Stack({ alignContent: Alignment.Center }) {
                Column().width('100%').height('100%').backgroundColor($r('app.color.media_field'))
                if (this.frames.length > 0) {
                  Image(this.frames[0])
                    .width('100%')
                    .height('100%')
                    .objectFit(ImageFit.Cover)
                    .opacity(0.5)
                }
                Progress({ value: 24, total: 100, type: ProgressType.Ring })
                  .width(36)
                  .height(36)
                  .color($r('app.color.accent'))
                  .style({ strokeWidth: 3 })
              }
              .width('100%')
              .height('100%')
            }
          } else {
            Image(this.params.sourceUri)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
          }
        }
        .width(this.previewWidth())
        .height(this.previewHeight())
        .borderRadius(Radius.sheet)
        .clip(true)
        .backgroundColor($r('app.color.media_bg'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ top: Space.xs, bottom: Space.m })

        // 控制面板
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
              .height(52)
              .borderRadius(12)
              .clip(true)
              Column()
                .width(this.windowWidth())
                .height(52)
                .borderRadius(10)
                .border({ width: 2.5, color: '#FF8A5B' })
                .backgroundColor('#26FF8A5B')
                .position({ x: this.windowLeft(), y: 0 })
            }
            .width(this.stripWidth())
            .height(52)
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
                .selectedColor('#FF8A5B')
                .trackThickness(3)
                .onChange((value: number) => this.setStart(value))
              Text(Formats.clock(this.startMs + this.clipMs))
                .fontSize(12)
                .fontColor($r('app.color.media_ink'))
                .fontFeature('"tnum" on')
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach([1000, 1500, 2000], (ms: number) => {
                Row() {
                  this.darkChip(Formats.durationLabel(ms), this.clipMs === ms,
                    !this.store.isPro && ms > AppConstants.FREE_MAX_CLIP_MS, () => this.setClipDuration(ms))
                }
                .margin({ right: 8, bottom: 8 })
              }, (ms: number) => `${ms}`)
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              Row() {
                this.darkChip('保留原声', !this.mute, false, () => {
                  this.mute = false;
                  this.schedulePreview();
                })
              }
              .margin({ right: 8, bottom: 8 })
              Row() {
                this.darkChip('静音', this.mute, false, () => {
                  this.mute = true;
                  this.schedulePreview();
                })
              }
              .margin({ right: 8, bottom: 8 })
              Row() {
                this.darkChip('铺满裁切', this.fit === 'cover', false, () => {
                  this.fit = 'cover';
                  this.schedulePreview();
                })
              }
              .margin({ right: 8, bottom: 8 })
              Row() {
                this.darkChip('模糊填充', this.fit === 'blur', false, () => {
                  this.fit = 'blur';
                  this.schedulePreview();
                })
              }
              .margin({ right: 8, bottom: 8 })
            }
            .width('100%')
          } else {
            this.sectionLabel('照片动效', '')
            Row({ space: 8 }) {
              this.darkChip('缓慢推进', this.motion === 'zoomIn', false, () => {
                this.motion = 'zoomIn';
              })
              this.darkChip('缓慢拉远', this.motion === 'zoomOut', false, () => {
                this.motion = 'zoomOut';
              })
              this.darkChip('静止', this.motion === 'still', false, () => {
                this.motion = 'still';
              })
            }
            .width('100%')
          }

          TextInput({ text: this.caption, placeholder: '今日一句（可选）' })
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.media_ink'))
            .placeholderColor('#8AC8BDB3')
            .caretColor('#FF8A5B')
            .backgroundColor($r('app.color.media_field'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.media_line') })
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
            .backgroundColor($r('app.color.accent_strong'))
            .borderRadius(Radius.card)
            .enabled(!this.store.busy && !this.loading)
            .onClick(() => {
              this.confirm();
            })
        }
        .width('100%')
        .padding({ left: Space.l, right: Space.l, top: Space.l, bottom: Space.xl })
        .backgroundColor($r('app.color.media_panel'))
        .borderRadius({ topLeft: Radius.sheet, topRight: Radius.sheet })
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
      title: '1.5s / 2s 片段时长',
      highlight: '解锁后每一段可以更长一点',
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

