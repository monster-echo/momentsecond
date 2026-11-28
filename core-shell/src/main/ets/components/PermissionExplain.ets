import { ModalOverlay } from './ModalOverlay';

/** 申请权限或调用系统能力前的说明浮层：图标 + 「我们需要 X，用于 Y，仅在本机使用」。 */
@ComponentV2
export struct PermissionExplain {
  @Param show: boolean = false;
  @Param icon: Resource | undefined = undefined;
  @Param title: string = '';
  @Param reason: string = '';
  @Param confirmLabel: string = '继续';
  @Param cancelLabel: string = '暂不';
  @Event onConfirm: () => void = () => {};
  @Event onCancel: () => void = () => {};

  build() {
    ModalOverlay({
      show: this.show,
      onClose: () => this.onCancel()
    }) {
      Column({ space: 14 }) {
        if (this.icon) {
          Column() {
            Image(this.icon)
              .width(28)
              .height(28)
              .fillColor($r('app.color.accent_strong'))
          }
          .width(60)
          .height(60)
          .borderRadius(30)
          .backgroundColor($r('app.color.accent_soft'))
          .justifyContent(FlexAlign.Center)
        }
        Text(this.title)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .textAlign(TextAlign.Center)
          .width('100%')
        Text(this.reason)
          .fontSize(14)
          .lineHeight(22)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')
        Row({ space: 12 }) {
          Button(this.cancelLabel)
            .layoutWeight(1)
            .height(44)
            .fontSize(15)
            .fontColor($r('app.color.ink_primary'))
            .backgroundColor($r('app.color.bg_primary'))
            .borderRadius(14)
            .onClick(() => this.onCancel())
          Button(this.confirmLabel)
            .layoutWeight(1)
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent_strong'))
            .borderRadius(14)
            .onClick(() => this.onConfirm())
        }
        .width('100%')
        .margin({ top: 2 })
      }
      .width('100%')
    }
  }
}
