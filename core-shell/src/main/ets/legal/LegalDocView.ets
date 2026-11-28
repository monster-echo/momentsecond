import { LegalBlock } from './LegalMarkdown';

/** 协议正文渲染：标题 / 列表 / 段落，随包内置，不依赖网络。 */
@ComponentV2
export struct LegalDocView {
  @Param blocks: LegalBlock[] = [];

  @Builder
  blockRow(block: LegalBlock) {
    if (block.kind === 'h2') {
      Text(block.text)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
        .margin({ top: 18, bottom: 4 })
    } else if (block.kind === 'h3') {
      Text(block.text)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
        .margin({ top: 12, bottom: 2 })
    } else if (block.kind === 'li') {
      Row({ space: 8 }) {
        Text('•')
          .fontSize(14)
          .lineHeight(23)
          .fontColor($r('app.color.ink_secondary'))
        Text(block.text)
          .fontSize(14)
          .lineHeight(23)
          .fontColor($r('app.color.ink_secondary'))
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({ top: 2, bottom: 2 })
    } else if (block.kind === 'gap') {
      Blank().height(10)
    } else {
      Text(block.text)
        .fontSize(14)
        .lineHeight(23)
        .fontColor($r('app.color.ink_secondary'))
        .width('100%')
    }
  }

  build() {
    Column({ space: 2 }) {
      ForEach(this.blocks, (b: LegalBlock, i: number) => {
        this.blockRow(b)
      }, (b: LegalBlock, i: number) => `${i}_${b.kind}_${b.text}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
