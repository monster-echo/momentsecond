import { ChoiceChip, Radius, SheetHeader, Space, SymbolIcon, Type } from 'core-shell';
import { Formats } from '../common/Formats';
import { DailyClip } from '../common/Types';
import {
  BatchAssignedSlot,
  BatchBackfillPlan,
  BatchConflictMode,
  BatchMediaCandidate,
  planBatchBackfill
} from '../model/JournalLogic';
import { AppStore } from '../services/AppStore';

/**
 * 相册批量智能补录确认面板（半屏 Sheet）：
 * 预览多选照片/视频的日期识别结果，支持切换「智能排期 / 按原日期覆盖 / 跳过已有日期」与视频截取位置。
 */
@ComponentV2
export struct BatchBackfillSheet {
  @Local store: AppStore = AppStore.getInstance();
  @Param candidates: BatchMediaCandidate[] = [];
  @Param viewMonthKey: string = '';
  @Event onConfirm: (slots: BatchAssignedSlot[], trimCenter: boolean) => void = () => {};
  @Event onRepick: () => void = () => {};

  @Local mode: BatchConflictMode = 'smart_fill';
  @Local trimCenter: boolean = true;

  private existingDates(): string[] {
    return this.store.clips.map((c: DailyClip): string => c.date);
  }

  private currentPlan(): BatchBackfillPlan {
    const monthKey = this.viewMonthKey || Formats.dateKey(Formats.monthStart(new Date()));
    return planBatchBackfill(this.candidates, this.existingDates(), monthKey, Formats.todayKey(), this.mode);
  }

  private hasVideos(): boolean {
    for (let i = 0; i < this.candidates.length; i++) {
      if (this.candidates[i].sourceType === 'video') {
        return true;
      }
    }
    return false;
  }

  private summarySubtitle(plan: BatchBackfillPlan): string {
    const parts: string[] = [`视频 ${plan.videoCount} · 照片 ${plan.photoCount}`];
    if (plan.overwriteCount > 0) {
      parts.push(`覆盖 ${plan.overwriteCount} 天`);
    }
    if (plan.skipCount > 0) {
      parts.push(`跳过 ${plan.skipCount} 项`);
    }
    return parts.join(' ｜ ');
  }

  private slotOriginLabel(slot: BatchAssignedSlot): string {
    const typeText = slot.sourceType === 'video' ? '视频' : '照片';
    if (!slot.detectedDate) {
      return `${typeText} · 未识别拍摄日`;
    }
    return `${typeText} · 原日期 ${slot.detectedDate}`;
  }

  private slotTargetBadge(slot: BatchAssignedSlot): string {
    if (slot.status === 'skip' || !slot.assignedDate) {
      return '跳过冲突';
    }
    const dayLabel = Formats.dayTitle(Formats.parseKey(slot.assignedDate));
    const curYear = Formats.todayKey().substring(0, 4);
    const fullDay = slot.assignedDate.startsWith(curYear)
      ? dayLabel
      : `${slot.assignedDate.substring(0, 4)}年${dayLabel}`;
    if (slot.status === 'overwrite') {
      return `${fullDay} · 覆盖`;
    }
    if (slot.reason === 'smart_slot') {
      return `${fullDay} · 顺延`;
    }
    return fullDay;
  }

  @Builder
  slotRow(slot: BatchAssignedSlot) {
    Row({ space: 10 }) {
      Column() {
        SymbolIcon({
          symbol: slot.sourceType === 'video' ? $r('sys.symbol.movie') : $r('sys.symbol.picture'),
          iconSize: 18,
          color: $r('app.color.accent_text')
        })
      }
      .width(36)
      .height(36)
      .borderRadius(10)
      .backgroundColor($r('app.color.accent_soft'))
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Text(slot.displayName)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.slotOriginLabel(slot))
          .fontSize(11)
          .fontColor($r('app.color.ink_secondary'))
          .fontFeature('"tnum" on')
          .maxLines(1)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text(this.slotTargetBadge(slot))
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(slot.status === 'skip'
          ? $r('app.color.ink_secondary')
          : slot.status === 'overwrite'
            ? $r('app.color.danger_text')
            : $r('app.color.accent_text'))
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .borderRadius(8)
        .backgroundColor(slot.status === 'skip' ? $r('app.color.cal_empty') : $r('app.color.accent_soft'))
        .fontFeature('"tnum" on')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(12)
    .backgroundColor($r('app.color.bg_card'))
    .opacity(slot.status === 'skip' ? 0.65 : 1)
  }

  build() {
    Column({ space: 12 }) {
      SheetHeader({ title: '相册批量补录' })

      Column({ space: 4 }) {
        Text(`已选 ${this.candidates.length} 项素材 · 即将补录 ${this.currentPlan().activeSlots.length} 天`)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .fontFeature('"tnum" on')
        Text(this.summarySubtitle(this.currentPlan()))
          .fontSize(12)
          .fontColor($r('app.color.ink_secondary'))
          .fontFeature('"tnum" on')
      }
      .width('100%')
      .padding(14)
      .borderRadius(Radius.card)
      .backgroundColor($r('app.color.bg_card'))
      .alignItems(HorizontalAlign.Start)

      Column({ space: 6 }) {
        Text('同日与已有记录处理')
          .fontSize(Type.caption)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')
        Scroll() {
          Row({ space: 8 }) {
            ChoiceChip({
              label: '智能填补空缺',
              selected: this.mode === 'smart_fill',
              onSelect: () => {
                this.mode = 'smart_fill';
              }
            })
            ChoiceChip({
              label: '按原日期覆盖',
              selected: this.mode === 'overwrite',
              onSelect: () => {
                this.mode = 'overwrite';
              }
            })
            ChoiceChip({
              label: '跳过已有日期',
              selected: this.mode === 'skip',
              onSelect: () => {
                this.mode = 'skip';
              }
            })
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')

      if (this.hasVideos()) {
        Column({ space: 6 }) {
          Text('视频自动截取位置')
            .fontSize(Type.caption)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_secondary'))
            .width('100%')
          Row({ space: 8 }) {
            ChoiceChip({
              label: '视频居中段',
              selected: this.trimCenter,
              onSelect: () => {
                this.trimCenter = true;
              }
            })
            ChoiceChip({
              label: '视频开头段',
              selected: !this.trimCenter,
              onSelect: () => {
                this.trimCenter = false;
              }
            })
          }
          .width('100%')
        }
        .width('100%')
      }

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.currentPlan().slots, (slot: BatchAssignedSlot) => {
            this.slotRow(slot)
          }, (slot: BatchAssignedSlot) => `${slot.index}_${slot.status}_${slot.assignedDate}`)
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Row({ space: Space.m }) {
        Button('重新选择')
          .width(112)
          .height(46)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_text'))
          .backgroundColor($r('app.color.accent_soft'))
          .borderRadius(14)
          .onClick(() => {
            this.onRepick();
          })

        Button(this.currentPlan().activeSlots.length > 0
          ? `开始补录（${this.currentPlan().activeSlots.length} 天）`
          : '没有可补录的日期')
          .layoutWeight(1)
          .height(46)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.accent_solid'))
          .borderRadius(14)
          .enabled(this.currentPlan().activeSlots.length > 0)
          .opacity(this.currentPlan().activeSlots.length > 0 ? 1 : 0.45)
          .onClick(() => {
            const active = this.currentPlan().activeSlots;
            if (active.length > 0) {
              this.onConfirm(active, this.trimCenter);
            }
          })
      }
      .width('100%')
      .padding({ bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
  }
}
