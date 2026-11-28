/**
 * 独立页面的通用窗体：只做「宽度上限 + 居中」。
 * 不加任何 padding，页面自己的留白与顶栏保持一致；宽屏时内容在两侧留白。
 */
@ComponentV2
export struct PageShell {
  /** 内容宽度上限；<=0 时铺满 */
  @Param maxWidth: number = 760;
  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  emptyContent() {
  }

  build() {
    Row() {
      Column() {
        this.content()
      }
      .width('100%')
      .height('100%')
      .constraintSize({ maxWidth: this.maxWidth > 0 ? this.maxWidth : '100%' })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }
}
