/**
 * 统一图标：一律走系统 SymbolGlyph（鸿蒙要求图标用 HM Symbol，不再用自绘位图/SVG）。
 * 尺寸按 fontSize 控制，颜色用 fontColor 数组；单色渲染避免多色符号出现彩色描边。
 */
@ComponentV2
export struct SymbolIcon {
  @Param symbol: Resource = $r('sys.symbol.circle');
  @Param iconSize: number = 20;
  @Param color: ResourceColor = $r('app.color.ink_primary');
  @Param weight: FontWeight = FontWeight.Normal;

  build() {
    SymbolGlyph(this.symbol)
      .fontSize(this.iconSize)
      .fontColor([this.color])
      .fontWeight(this.weight)
      .renderingStrategy(SymbolRenderingStrategy.SINGLE)
      .accessibilityLevel('no')
  }
}
