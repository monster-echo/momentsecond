/**
 * 居中弹层外壳：半透明遮罩 + 圆角卡片，show 为 false 时整体不渲染。
 * 业务弹窗（确认框、权限说明、隐私同意）都把内容放进这里，由页面根 Stack 承载。
 */
@ComponentV2
export struct ModalOverlay {
  @Param show: boolean = false;
  /** 点遮罩是否回调 onClose；确认类弹窗传空回调即可屏蔽 */
  @Event onClose: () => void = () => {};
  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  emptyContent() {
  }

  build() {
    if (this.show) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.scrim'))
          .onClick(() => this.onClose())
        Column() {
          this.content()
        }
        .width('90%')
        .constraintSize({ maxWidth: 440 })
        .padding(24)
        .borderRadius(20)
        .backgroundColor($r('app.color.bg_card'))
        .accessibilityLevel('no')
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
    }
  }
}
