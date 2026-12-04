/**
 * 页面顶栏：返回键 + 标题 / 副标题 + 右侧一个文字或图标操作。
 * 图标一律用系统 SymbolGlyph（`SymbolIcon`），不再用自绘 SVG。
 */
import { SymbolIcon } from './SymbolIcon';

@ComponentV2
export struct AppTopBar {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param showBack: boolean = true;
  @Param rightLabel: string = '';
  @Param rightIcon: Resource | undefined = undefined;
  /** 右侧按钮的无障碍说明，有图标按钮时必须给 */
  @Param rightA11y: string = '';
  /** 页面外层已自带留白时传 0，避免 header 内容比正文多缩进一圈 */
  @Param inset: number = 16;
  @Param transparent: boolean = false;
  /** 深色媒体页用：文字与图标换成浅色 */
  @Param onDark: boolean = false;
  @Event onBack: () => void = () => {};
  @Event onRightAction: () => void = () => {};

  build() {
    Row({ space: 10 }) {
      if (this.showBack) {
        Button({ type: ButtonType.Circle }) {
          SymbolIcon({
            symbol: $r('sys.symbol.chevron_left'),
            iconSize: 22,
            color: this.onDark ? Color.White : $r('app.color.ink_primary')
          })
        }
        .width(40)
        .height(40)
        .accessibilityText('返回')
        .backgroundColor(this.transparent ? Color.Transparent : $r('app.color.bg_card'))
        .borderRadius(20)
        .onClick(() => this.onBack())
      }

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.onDark ? Color.White : $r('app.color.ink_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle) {
          Text(this.subtitle)
            .fontSize(12)
            .fontColor(this.onDark ? $r('app.color.media_ink_dim') : $r('app.color.ink_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.rightIcon) {
        Button({ type: ButtonType.Circle }) {
          SymbolIcon({
            symbol: this.rightIcon,
            iconSize: 22,
            color: this.onDark ? Color.White : $r('app.color.ink_primary')
          })
        }
        .width(40)
        .height(40)
        .accessibilityText(this.rightA11y)
        .backgroundColor(this.transparent ? Color.Transparent : $r('app.color.bg_card'))
        .borderRadius(20)
        .onClick(() => this.onRightAction())
      } else if (this.rightLabel) {
        Button(this.rightLabel)
          .height(36)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.onDark ? Color.White : $r('app.color.accent_text'))
          .backgroundColor(this.transparent ? Color.Transparent : $r('app.color.accent_soft'))
          .borderRadius(18)
          .onClick(() => this.onRightAction())
      }
    }
    .width('100%')
    .padding({ left: this.inset, right: this.inset, top: 8, bottom: 8 })
  }
}
