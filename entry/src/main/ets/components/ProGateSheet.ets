import { ProBadge } from 'core-shell';

/**
 * 付费预览（半屏 ProSheet）：用户点到 Pro 功能时才弹，绝不在启动或首页主动弹。
 * 只做预览与引流，「解锁」由调用方决定是直接拉支付还是进购买页。
 */
@ComponentV2
export struct ProGateSheet {
  @Param title: string = '这是 Pro 功能';
  @Param highlight: string = '';
  @Param priceText: string = '';
  @Event onUnlock: () => void = () => {};

  @Builder
  perk(icon: Resource, text: string) {
    Row({ space: 10 }) {
      Image(icon)
        .width(20)
        .height(20)
        .fillColor($r('app.color.accent_text'))
      Text(text)
        .fontSize(14)
        .fontColor($r('app.color.ink_primary'))
        .layoutWeight(1)
    }
    .width('100%')
    .height(40)
  }

  build() {
    Column({ space: 16 }) {
      Row({ space: 10 }) {
        Column() {
          Image($r('app.media.ic_shell_sparkle'))
            .width(26)
            .height(26)
            .fillColor($r('app.color.pro_gold'))
        }
        .width(52)
        .height(52)
        .borderRadius(18)
        .backgroundColor($r('app.color.accent_soft'))
        .justifyContent(FlexAlign.Center)
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(this.title)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink_primary'))
            ProBadge()
          }
          Text(this.highlight)
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Column({ space: 2 }) {
        this.perk($r('app.media.ic_shell_archive'), '无限项目本：个人、宝宝、宠物、旅行分开记录')
        this.perk($r('app.media.ic_shell_clapper'), '1080P / 4K 高清导出，去掉片尾署名')
        this.perk($r('app.media.ic_shell_clock'), '复古胶片时间码与手写体日期')
        this.perk($r('app.media.ic_shell_music'), '导入本机音乐做配乐、1.5s / 2s 片段时长')
      }
      .width('100%')

      Text('一次买断 · 永久使用 · 无订阅')
        .fontSize(12)
        .fontColor($r('app.color.ink_secondary'))
      Button(this.priceText ? `${this.priceText} 立即解锁` : '立即解锁')
        .width('100%')
        .height(48)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.accent_strong'))
        .borderRadius(16)
        .onClick(() => this.onUnlock())
      Blank().height(16)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8 })
  }
}
