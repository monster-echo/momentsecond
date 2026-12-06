import { ChoiceChip, SheetHeader, Space, SymbolIcon, ToastQueue, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { FrameSize } from '../common/Types';
import { Formats } from '../common/Formats';
import { JOURNAL_MOODS, JOURNAL_TAGS, resolveClipDurationMs } from '../model/JournalLogic';
import { ClipFiles } from '../services/ClipFiles';
import { AppStore } from '../services/AppStore';
import { ClipPlayer } from './ClipPlayer';

/** 当日预览与微日记编辑（半屏面板）：回看这一天的片段，修改心情、标签与今日一句，替换或删除。 */
@ComponentV2
export struct DailyPreviewSheet {
  @Local store: AppStore = AppStore.getInstance();
  @Param date: string = '';
  @Param flashbackLabel: string = '';
  @Param canRoamNext: boolean = false;
  @Local draft: string = '';
  @Local mood: string = '';
  @Local tag: string = '';
  @Event onDismiss: () => void = () => {};
  @Event onReplace: (date: string) => void = () => {};
  @Event onDelete: (date: string) => void = () => {};
  @Event onRoamNext: () => void = () => {};

  aboutToAppear(): void {
    this.syncFromClip();
  }

  @Monitor('date')
  onDateChanged(): void {
    this.syncFromClip();
  }

  private syncFromClip(): void {
    const clip = this.store.clipOn(this.date);
    this.draft = clip ? clip.caption : '';
    this.mood = clip ? clip.mood : '';
    this.tag = clip ? clip.tag : '';
  }

  private clipPath(): string {
    const project = this.store.currentProject();
    const context = this.store.context;
    if (!project || !context) {
      return '';
    }
    return ClipFiles.clipPath(context, project.id, this.date);
  }

  private playerSize(): FrameSize {
    const project = this.store.currentProject();
    const fallback: FrameSize = { width: 1080, height: 1920 };
    const aspect = project ? Formats.frameSize(project.aspectRatio, '1080p') : fallback;
    const maxWidth = Math.min(this.store.windowWidthVp - 64, 420);
    const maxHeight = Math.max(180, Math.min(380, this.store.windowHeightVp - 440));
    const scale = Math.min(maxWidth / aspect.width, maxHeight / aspect.height);
    const size: FrameSize = { width: Math.floor(aspect.width * scale), height: Math.floor(aspect.height * scale) };
    return size;
  }

  private headerTitle(): string {
    const clip = this.store.clipOn(this.date);
    const project = this.store.currentProject();
    const ms = resolveClipDurationMs(clip ? clip.durationMs : 0, project ? project.clipDurationMs : 1000);
    return `${Formats.dayTitle(Formats.parseKey(this.date))} · ${Formats.durationLabel(ms)}`;
  }

  private async saveJournal(): Promise<void> {
    await this.store.updateClipJournal(this.date, this.draft, this.mood, this.tag);
    ToastQueue.show('日记已保存');
  }

  @Builder
  chipScroller(label: string, options: string[], current: string, onToggle: (val: string) => void) {
    Column({ space: 6 }) {
      Text(label)
        .fontSize(Type.caption)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_secondary'))
        .width('100%')
      Scroll() {
        Row({ space: 8 }) {
          ForEach(options, (item: string) => {
            ChoiceChip({
              label: item,
              selected: current === item,
              onSelect: () => {
                onToggle(current === item ? '' : item);
              }
            })
          }, (item: string) => item)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        SheetHeader({ title: this.headerTitle() })
        if (this.flashbackLabel.length > 0) {
          Row({ space: 8 }) {
            Row({ space: 5 }) {
              SymbolIcon({
                symbol: $r('sys.symbol.arrow_counterclockwise_clock'),
                iconSize: 15,
                color: $r('app.color.accent_text')
              })
              Text(this.flashbackLabel)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.accent_text'))
                .fontFeature('"tnum" on')
            }
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(12)
            .backgroundColor($r('app.color.accent_soft'))

            Blank()

            if (this.canRoamNext) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 4 }) {
                  SymbolIcon({ symbol: $r('sys.symbol.shuffle'), iconSize: 15, color: $r('app.color.accent_text') })
                  Text('换一段回忆')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.accent_text'))
                }
                .padding({ left: 12, right: 12 })
              }
              .height(44)
              .backgroundColor($r('app.color.accent_soft'))
              .borderRadius(22)
              .onClick(() => {
                this.onRoamNext();
              })
            }
          }
          .width('100%')
        }
        Stack() {
          ClipPlayer({ srcPath: this.clipPath() })
        }
        .width(this.playerSize().width)
        .height(this.playerSize().height)
        .borderRadius(20)
        .clip(true)
        .backgroundColor($r('app.color.media_bg'))

        this.chipScroller('心情（可选）', JOURNAL_MOODS, this.mood, (val: string) => {
          this.mood = val;
        })

        this.chipScroller('标签（可选）', JOURNAL_TAGS, this.tag, (val: string) => {
          this.tag = val;
        })

        Stack({ alignContent: Alignment.BottomEnd }) {
          TextArea({ text: this.draft, placeholder: '今日一句（可选，最多 80 字）' })
            .height(92)
            .fontSize(15)
            .fontColor($r('app.color.ink_primary'))
            .placeholderColor($r('app.color.ink_secondary'))
            .caretColor($r('app.color.accent'))
            .backgroundColor($r('app.color.bg_card'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.field_border') })
            .padding({ left: 14, right: 14, top: 10, bottom: 24 })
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

        Row({ space: Space.m }) {
          Button('替换')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.accent_text'))
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(14)
            .onClick(() => this.onReplace(this.date))
          Button('保存日记')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent_solid'))
            .borderRadius(14)
            .onClick(() => {
              this.saveJournal();
            })
          Button('删除')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.danger'))
            .backgroundColor($r('app.color.bg_card'))
            .border({ width: 1, color: $r('app.color.line') })
            .borderRadius(14)
            .onClick(() => this.onDelete(this.date))
        }
        .width('100%')
        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
