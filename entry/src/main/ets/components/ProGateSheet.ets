import { SheetHeader } from 'core-shell';

/**
 * Pro 拦截面板：用户点到 Pro 功能时才弹。
 * 外观交给系统半模态（标题、关闭按钮、背景、圆角都由 bindSheet 提供），
 * 这里只放一句原因 + 主按钮，不再自带标题栏、角标和图标底板。
 */
@ComponentV2
export struct ProGateSheet {
  @Param title: string = 'Pro';
  @Param highlight: string = '一次买断，永久解锁';
  @Param priceText: string = '';
  @Event onUnlock: () => void = () => {};

  build() {
    Column() {
      SheetHeader({ title: this.title })
      Row() {
        SymbolGlyph($r('sys.symbol.lock_fill'))
          .fontSize(26)
          .fontColor([$r('app.color.accent_strong')])
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 8, bottom: 4 })

      Text(this.highlight)
        .fontSize(13)
        .fontColor($r('app.color.ink_secondary'))
        .width('100%')
        .padding({ bottom: 8 })

      Button(this.priceText ? `${this.priceText} 立即解锁` : '立即解锁')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(48)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.accent_strong'))
        .margin({ top: 24 })
        .onClick(() => this.onUnlock())

      Blank().height(16)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 4, bottom: 20 })
  }
}
