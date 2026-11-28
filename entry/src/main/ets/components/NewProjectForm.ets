import { ChoiceChip, Control, Radius, Space, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { Formats } from '../common/Formats';
import { ArchiveQuality, AspectRatio } from '../common/Types';
import { AppStore } from '../services/AppStore';

/** 新建项目本：名称 + 画幅 + 单段时长 + 归档画质。 */
@ComponentV2
export struct NewProjectForm {
  @Local store: AppStore = AppStore.getInstance();
  @Param aspect: AspectRatio = '9:16';
  @Param durationMs: number = 1000;
  @Param quality: ArchiveQuality = '1080p';
  @Param name: string = '';
  @Param errorText: string = '';
  @Param busy: boolean = false;
  @Event onName: (value: string) => void = () => {};
  @Event onAspect: (value: AspectRatio) => void = () => {};
  @Event onDuration: (value: number) => void = () => {};
  @Event onQuality: (value: ArchiveQuality) => void = () => {};
  @Event onSubmit: () => void = () => {};

  @Builder
  sectionLabel(text: string) {
    Text(text)
      .fontSize(Type.caption)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')
      .margin({ top: Space.l, bottom: Space.s })
  }

  build() {
    Column({ space: 10 }) {
      TextInput({ text: this.name, placeholder: '项目本名称' })
        .height(Control.button)
        .fontSize(Type.title)
        .fontColor($r('app.color.ink_primary'))
        .placeholderColor($r('app.color.ink_secondary'))
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius(Radius.card)
        .border({ width: 1, color: $r('app.color.line') })
        .maxLength(20)
        .onChange((value: string) => this.onName(value))

      this.sectionLabel('画幅')
      Row({ space: 8 }) {
        ForEach(['9:16', '16:9', '1:1'] as AspectRatio[], (item: AspectRatio) => {
          ChoiceChip({
            label: Formats.aspectLabel(item),
            selected: this.aspect === item,
            onSelect: () => this.onAspect(item)
          })
        }, (item: AspectRatio) => item)
      }
      .width('100%')

      this.sectionLabel('单段时长')
      Row({ space: 8 }) {
        ForEach([1000, 1500, 2000], (item: number) => {
          ChoiceChip({
            label: Formats.durationLabel(item),
            selected: this.durationMs === item,
            isPro: !this.store.isPro && item > AppConstants.FREE_MAX_CLIP_MS,
            onSelect: () => this.onDuration(item)
          })
        }, (item: number) => `${item}`)
      }
      .width('100%')

      this.sectionLabel('归档画质')
      Row({ space: 8 }) {
        ForEach(['1080p', '4k'] as ArchiveQuality[], (item: ArchiveQuality) => {
          ChoiceChip({
            label: item === '4k' ? '4K 超清' : '1080P 高清',
            selected: this.quality === item,
            isPro: !this.store.isPro && item === '4k',
            onSelect: () => this.onQuality(item)
          })
        }, (item: ArchiveQuality) => item)
      }
      .width('100%')

      if (this.errorText) {
        Text(this.errorText)
          .fontSize(13)
          .fontColor($r('app.color.danger'))
          .width('100%')
      }
      Button(this.busy ? '正在创建…' : '创建项目本')
        .width('100%')
        .height(Control.button)
        .fontSize(Type.title)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.accent_strong'))
        .borderRadius(Radius.card)
        .enabled(!this.busy)
        .margin({ top: Space.m })
        .onClick(() => this.onSubmit())
      Blank().height(Space.xl)
    }
    .width('100%')
    .padding({ left: Space.l, right: Space.l })
    .alignItems(HorizontalAlign.Start)
  }
}
