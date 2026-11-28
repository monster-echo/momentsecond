import { ChoiceChip } from './ChoiceChip';
import { Space, Type } from '../Layout';

/** 模板快捷项：只用到名字；副标题属于解释性文案，不展示。 */
export interface QuickAction {
  title: string;
  subtitle: string;
}

/**
 * 空状态：一张「本月怎么填」的格子示意 + 一句话 + 模板胶囊。
 * 首次启动不做多页引导轮播，直接给出可点的项目本模板。
 */
@ComponentV2
export struct EmptyState {
  @Param title: string = '';
  @Param actions: QuickAction[] = [];
  @BuilderParam illustration: () => void = this.emptyIllustration;
  @Event onAction: (index: number) => void = () => {};

  @Builder
  emptyIllustration() {
  }

  build() {
    Column({ space: Space.xl }) {
      this.illustration()
      Text(this.title)
        .fontSize(Type.h2)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_primary'))
        .textAlign(TextAlign.Center)
        .width('100%')
      if (this.actions.length > 0) {
        Grid() {
          ForEach(this.actions, (action: QuickAction, index: number) => {
            GridItem() {
              Row() {
                ChoiceChip({
                  label: action.title,
                  onSelect: () => this.onAction(index)
                })
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
            }
          }, (action: QuickAction) => action.title)
        }
        .columnsTemplate('1fr 1fr')
        .rowsGap(Space.s)
        .columnsGap(Space.s)
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: Space.l, right: Space.l, top: Space.xl, bottom: Space.xl })
  }
}
