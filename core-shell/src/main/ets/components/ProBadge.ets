/** 金色 PRO 角标：白字压在深金底上（对比度 4.7:1）。 */
@ComponentV2
export struct ProBadge {
  @Param label: string = 'PRO';

  build() {
    Text(this.label)
      .fontSize(12)
      .fontWeight(FontWeight.Bold)
      .fontColor(Color.White)
      .padding({ left: 6, right: 6, top: 1, bottom: 1 })
      .borderRadius(6)
      .backgroundColor($r('app.color.pro_gold'))
      .accessibilityLevel('no')
  }
}
