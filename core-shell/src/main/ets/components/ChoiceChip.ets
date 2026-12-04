import { Control, Space, Type } from '../Layout';
import { SymbolIcon } from './SymbolIcon';

/**
 * 选项胶囊：选中时实底 + 白字，未选中白底描边。
 * 带 Pro 标记的选项允许预览选中态的样式，但点击只会回调 onSelect，由调用方决定是否拦截。
 */
@ComponentV2
export struct ChoiceChip {
  @Param label: string = '';
  @Param selected: boolean = false;
  @Param isPro: boolean = false;
  @Param chipEnabled: boolean = true;
  @Event onSelect: () => void = () => {};

  build() {
    Row({ space: Space.xs }) {
      Text(this.label)
        .fontSize(Type.body)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.selected ? Color.White : $r('app.color.ink_primary'))
      if (this.isPro) {
        SymbolIcon({
          symbol: $r('sys.symbol.lock'),
          iconSize: 15,
          color: this.selected ? Color.White : $r('app.color.pro_gold')
        })
      }
    }
    .height(Control.chip)
    .padding({ left: Space.l, right: Space.l })
    .borderRadius(Control.chip / 2)
    .backgroundColor(this.selected ? $r('app.color.accent_strong') : $r('app.color.bg_card'))
    .border({ width: 1, color: this.selected ? $r('app.color.accent_strong') : $r('app.color.line') })
    .opacity(this.chipEnabled ? 1 : 0.5)
    .accessibilityText(this.label)
    .accessibilitySelected(this.selected)
    .onClick(() => {
      if (this.chipEnabled) {
        this.onSelect();
      }
    })
  }
}
