import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Radius, SheetHeader, Space, Type } from 'core-shell';
import { MediaPickers } from '../services/MediaPickers';
import { TrimPageParams } from '../common/Types';

/** 「记录这一天」的三种素材入口：选视频 / 选照片 / 拍照。 */
@ComponentV2
export struct SourceSheet {
  @Param date: string = '';
  @Param dayTitle: string = '';
  @Param clipDurationLabel: string = '1.0s';
  @Event onDismiss: () => void = () => {};

  private async openTrim(sourceUri: string, sourceType: 'video' | 'photo'): Promise<void> {
    if (!sourceUri) {
      return;
    }
    const params: TrimPageParams = { date: this.date, sourceUri: sourceUri, sourceType: sourceType };
    this.getUIContext().getRouter().pushUrl({ url: 'pages/TrimPage', params: params });
  }

  private pick(kind: string): void {
    this.onDismiss();
    // 让半屏面板先收起，再拉系统选择器，否则两层弹窗会叠在一起
    setTimeout(async () => {
      try {
        if (kind === 'video') {
          await this.openTrim(await MediaPickers.pickVideo(), 'video');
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
        Image(icon)
          .width(22)
          .height(22)
          .fillColor($r('app.color.accent_strong'))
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
      Image($r('app.media.ic_shell_chevron_right'))
        .width(16)
        .height(16)
        .fillColor($r('app.color.ink_secondary'))
        .accessibilityLevel('no')
    }
    .width('100%')
    .height(68)
    .padding({ left: Space.l, right: Space.l })
    .borderRadius(Radius.card)
    .backgroundColor($r('app.color.bg_card'))
    .onClick(() => this.pick(kind))
  }

  build() {
    Column({ space: Space.m }) {
      SheetHeader({ title: `记录 ${this.dayTitle}` })
      this.option($r('app.media.ic_shell_film'), '选视频', `截取 ${this.clipDurationLabel}`, 'video')
      this.option($r('app.media.ic_shell_photo'), '选照片', '自动加缓慢推近', 'photo')
      this.option($r('app.media.ic_shell_camera'), '拍照', '系统相机', 'camera')
      Blank().height(Space.xl)
    }
    .width('100%')
    .padding({ left: Space.l, right: Space.l })
  }
}
