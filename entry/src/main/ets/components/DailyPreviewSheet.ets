import { SheetHeader, ToastQueue } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { FrameSize } from '../common/Types';
import { Formats } from '../common/Formats';
import { ClipFiles } from '../services/ClipFiles';
import { AppStore } from '../services/AppStore';
import { ClipPlayer } from './ClipPlayer';

/** 当日预览与备注（半屏面板）：回看这一天的 1 秒，改备注，替换或删除。 */
@ComponentV2
export struct DailyPreviewSheet {
  @Local store: AppStore = AppStore.getInstance();
  @Param date: string = '';
  @Local draft: string = '';
  @Event onDismiss: () => void = () => {};
  @Event onReplace: (date: string) => void = () => {};
  @Event onDelete: (date: string) => void = () => {};

  aboutToAppear(): void {
    const clip = this.store.clipOn(this.date);
    this.draft = clip ? clip.caption : '';
  }

  private clipPath(): string {
    const project = this.store.currentProject();
    const context = this.store.context;
    if (!project || !context) {
      return '';
    }
    return ClipFiles.clipPath(context, project.id, this.date);
  }

  /**
   * 播放窗按画幅比例定尺寸，并保证面板一屏放得下（播放窗 + 备注 + 三个按钮）：
   * 竖屏片取满可用高度，横屏片取满可用宽度。
   */
  private playerSize(): FrameSize {
    const project = this.store.currentProject();
    const fallback: FrameSize = { width: 1080, height: 1920 };
    const aspect = project ? Formats.frameSize(project.aspectRatio, '1080p') : fallback;
    const maxWidth = Math.min(this.store.windowWidthVp - 64, 440);
    const maxHeight = Math.max(220, Math.min(520, this.store.windowHeightVp - 330));
    const scale = Math.min(maxWidth / aspect.width, maxHeight / aspect.height);
    const size: FrameSize = { width: Math.floor(aspect.width * scale), height: Math.floor(aspect.height * scale) };
    return size;
  }

  private headerTitle(): string {
    return `${Formats.dayTitle(Formats.parseKey(this.date))} 的 1 秒`;
  }

  private async saveCaption(): Promise<void> {
    await this.store.setCaption(this.date, this.draft);
    ToastQueue.show('备注已保存');
  }

  build() {
    Column({ space: 14 }) {
      SheetHeader({ title: this.headerTitle() })
      Stack() {
        ClipPlayer({ srcPath: this.clipPath() })
      }
      .width(this.playerSize().width)
      .height(this.playerSize().height)
      .borderRadius(20)
      .clip(true)
      .backgroundColor($r('app.color.media_bg'))

      Stack({ alignContent: Alignment.BottomEnd }) {
        TextArea({ text: this.draft, placeholder: '今日一句（可选）' })
          .height(84)
          .fontSize(15)
          .fontColor($r('app.color.ink_primary'))
          .placeholderColor($r('app.color.ink_secondary'))
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(14)
          .padding({ left: 14, right: 14, top: 10, bottom: 22 })
          .maxLength(AppConstants.CAPTION_MAX)
          .onChange((value: string) => {
            this.draft = value;
          })
        Text(`${this.draft.length}/${AppConstants.CAPTION_MAX}`)
          .fontSize(12)
          .fontColor($r('app.color.ink_secondary'))
          .margin({ right: 12, bottom: 6 })
          .fontFeature('"tnum" on')
          .accessibilityLevel('no')
      }
      .width('100%')

      Row({ space: 12 }) {
        Button('替换')
          .layoutWeight(1)
          .height(44)
          .fontSize(15)
          .fontColor($r('app.color.accent_text'))
          .backgroundColor($r('app.color.accent_soft'))
          .borderRadius(14)
          .onClick(() => this.onReplace(this.date))
        Button('保存备注')
          .layoutWeight(1)
          .height(44)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.accent_strong'))
          .borderRadius(14)
          .onClick(() => {
            this.saveCaption();
          })
        Button('删除')
          .layoutWeight(1)
          .height(44)
          .fontSize(15)
          .fontColor($r('app.color.danger'))
          .backgroundColor($r('app.color.bg_card'))
          .borderRadius(14)
          .onClick(() => this.onDelete(this.date))
      }
      .width('100%')
      Blank().height(24)
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
  }
}
