import { AppStore } from '../services/AppStore';

/** 录入 / 合成期间的整屏遮罩：一句话 + 进度 + 取消。 */
@ComponentV2
export struct BusyOverlay {
  @Local store: AppStore = AppStore.getInstance();
  @Param cancelLabel: string = '取消';
  @Param onCancel: () => void = () => {};

  build() {
    if (this.store.busy) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.scrim'))
        Column({ space: 16 }) {
          Progress({ value: this.store.progress * 100, total: 100, type: ProgressType.Ring })
            .width(64)
            .height(64)
            .color($r('app.color.accent'))
            .style({ strokeWidth: 6 })
          Text(this.store.busyText)
            .fontSize(15)
            .fontColor(Color.White)
            .maxLines(2)
            .textAlign(TextAlign.Center)
          Text(`${Math.round(this.store.progress * 100)}%`)
            .fontSize(12)
            .fontColor('rgba(255,255,255,0.72)')
            .fontFeature('"tnum" on')
          if (this.store.busyCancellable) {
            Button(this.cancelLabel)
              .height(44)
              .padding({ left: 24, right: 24 })
              .fontSize(14)
              .fontColor(Color.White)
              .backgroundColor('rgba(255,255,255,0.18)')
              .borderRadius(22)
              .onClick(() => this.onCancel())
          }
        }
        .width('76%')
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Block)
    }
  }
}
