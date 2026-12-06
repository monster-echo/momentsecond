import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Radius, SheetHeader, Space, SymbolIcon, Type } from 'core-shell';
import { MediaPickers } from '../services/MediaPickers';
import { TrimPageParams } from '../common/Types';

/** 「记录这一天」的五种素材入口：选视频 / 拍视频 / 选照片 / 拍照 / 批量补录。 */
@ComponentV2
export struct SourceSheet {
  @Param date: string = '';
  @Param dayTitle: string = '';
  @Param clipDurationLabel: string = '1.0s';
  @Event onDismiss: () => void = () => {};
  @Event onBatchPick: () => void = () => {};

  private async openTrim(sourceUri: string, sourceType: 'video' | 'photo'): Promise<void> {
    if (!sourceUri) {
      return;
    }
    const params: TrimPageParams = { date: this.date, sourceUri: sourceUri, sourceType: sourceType };
    this.getUIContext().getRouter().pushUrl({ url: 'pages/TrimPage', params: params });
  }

  private pick(kind: string): void {
    this.onDismiss();
    // 让半屏面板先收起，再拉系统选择器或系统相机，避免两层弹窗叠在一起
    setTimeout(async () => {
      try {
        if (kind === 'batch') {
          this.onBatchPick();
        } else if (kind === 'video') {
          await this.openTrim(await MediaPickers.pickVideo(), 'video');
        } else if (kind === 'recordVideo') {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
          await this.openTrim(await MediaPickers.takeVideo(context), 'video');
        } else if (kind === 'photo') {
          await this.openTrim(await MediaPickers.pickPhoto(), 'photo');
        } else {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
          await this.openTrim(await MediaPickers.takePhoto(context), 'photo');
        }
      } catch (e) {
        hilog.warn(0x0001, 'MomentSource', 'pick failed %{public}s', JSON.stringify(e));
      }
    }, 260);
  }

  @Builder
  option(icon: Resource, title: string, subtitle: string, kind: string) {
    Row({ space: Space.m }) {
      Column() {
        SymbolIcon({ symbol: icon, iconSize: 24, color: $r('app.color.accent_text') })
      }
      .width(44)
      .height(44)
      .borderRadius(12)
      .backgroundColor($r('app.color.accent_soft'))
      .justifyContent(FlexAlign.Center)
      Column({ space: 2 }) {
        Text(title)
          .fontSize(Type.title)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
        Text(subtitle)
          .fontSize(Type.caption)
          .fontColor($r('app.color.ink_secondary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      SymbolIcon({ symbol: $r('sys.symbol.chevron_right'), iconSize: 20, color: $r('app.color.ink_secondary') })
    }
    .width('100%')
    .height(64)
    .padding({ left: Space.l, right: Space.l })
    .borderRadius(Radius.card)
    .backgroundColor($r('app.color.bg_card'))
    .onClick(() => this.pick(kind))
  }

  build() {
    Column({ space: Space.s }) {
      SheetHeader({ title: `记录 ${this.dayTitle}` })
      this.option($r('sys.symbol.movie'), '选视频', `从相册截取 ${this.clipDurationLabel}`, 'video')
      this.option($r('sys.symbol.video'), '拍视频', '系统相机现录一段', 'recordVideo')
      this.option($r('sys.symbol.picture'), '选照片', '支持运镜与模糊留白', 'photo')
      this.option($r('sys.symbol.camera'), '拍照', '系统相机拍摄', 'camera')
      this.option($r('sys.symbol.rectangle_stack'), '批量补录', '多选最多 31 个照片或视频智能排期', 'batch')
      Blank().height(Space.xl)
    }
    .width('100%')
    .padding({ left: Space.l, right: Space.l })
  }
}
