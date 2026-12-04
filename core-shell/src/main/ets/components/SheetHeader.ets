/**
 * 半模态面板的头部：标题 + 右侧可选操作。
 * 拖动把手由系统 bindSheet(dragBar: true) 统一绘制；一旦设了系统 title 系统就不再画把手，
 * 所以全系列都不设系统 title，标题统一由本组件承载。
 */
@ComponentV2
export struct SheetHeader {
  @Param title: string = '';
  @Param rightLabel: string = '';
  @Event onRightAction: () => void = () => {};

  build() {
    Row({ space: 8 }) {
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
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
    .padding({ top: 8, bottom: 12 })
  }
}
