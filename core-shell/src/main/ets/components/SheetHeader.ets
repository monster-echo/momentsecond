/** 半模态面板的头部：拖动把手 + 标题 + 右侧可选操作。 */
@ComponentV2
export struct SheetHeader {
  @Param title: string = '';
  @Param rightLabel: string = '';
  @Event onRightAction: () => void = () => {};

  build() {
    Column({ space: 10 }) {
      Row()
        .width(36)
        .height(5)
        .borderRadius(3)
        .backgroundColor($r('app.color.ink_secondary'))
        .opacity(0.4)
        .margin({ top: 8 })
      Row() {
        Text(this.title)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .layoutWeight(1)
        if (this.rightLabel) {
          Button(this.rightLabel)
            .height(32)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(16)
            .onClick(() => this.onRightAction())
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .padding({ bottom: 12 })
  }
}
