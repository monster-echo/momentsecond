import { AppStore } from '../services/AppStore';
import { ProjectSheet } from '../components/ProjectSheet';

/** 项目本独立页：只管理项目（切换、新建、删除、备份），不再从日历半屏弹出。 */
@ComponentV2
export struct ProjectView {
  @Local store: AppStore = AppStore.getInstance();

  build() {
    Column() {
      Text('我的项目本')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
        .padding({ left: 20, right: 20, top: 14, bottom: 6 })

      Scroll() {
        ProjectSheet({
          embedded: true,
          onDismiss: (): void => {
            this.store.setTab(0);
          },
          onNeedPro: (): void => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/ProPage' });
          }
        })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
  }
}
