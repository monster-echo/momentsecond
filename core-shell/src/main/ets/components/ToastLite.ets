/** 底部轻提示（2 秒）。全 App 只挂一个 ToastHost，业务代码调用 ToastQueue.show 即可。 */
@ObservedV2
export class ToastState {
  @Trace text: string = '';
  @Trace seq: number = 0;

  /** 惰性创建：@ObservedV2 单例不能在静态字段里直接 new，否则 @Trace 变化不会通知界面。 */
  private static instance: ToastState | null = null;

  static get(): ToastState {
    if (!ToastState.instance) {
      ToastState.instance = new ToastState();
    }
    return ToastState.instance;
  }
}

export class ToastQueue {
  static show(message: string): void {
    const state = ToastState.get();
    state.text = message;
    state.seq += 1;
  }
}

@ComponentV2
export struct ToastHost {
  @Local state: ToastState = ToastState.get();
  @Local visible: boolean = false;
  private hideTimer: number = -1;

  @Monitor('state.seq')
  onSeqChanged(): void {
    this.visible = true;
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
    }
    this.hideTimer = setTimeout(() => {
      this.visible = false;
      this.hideTimer = -1;
    }, 2000);
  }

  aboutToDisappear(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.visible) {
        Text(this.state.text)
          .fontSize(14)
          .fontColor(Color.White)
          .backgroundColor('#E633291F')
          .borderRadius(12)
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .margin({ bottom: 96 })
          .maxLines(2)
          .textAlign(TextAlign.Center)
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
          .accessibilityLevel('no')
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .accessibilityLevel('no-hide-descendants')
  }
}
