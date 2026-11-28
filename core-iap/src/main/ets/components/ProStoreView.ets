import { ProBadge } from 'core-shell';
import { IapProductDisplay } from '../IapService';

export interface ProBenefit {
  icon: Resource;
  title: string;
  desc: string;
}

/**
 * Pro 购买页的统一模板（设计规范 §4.2）：
 * 顶部插画区（各 App 自带）→ 标题 → 权益列表 → 免费 / Pro 对比（可折叠）→ 主按钮 → 恢复购买 → 脚注。
 * 本组件只负责展示与回调，不直接碰支付接口。
 */
@ComponentV2
export struct ProStoreView {
  @Param title: string = '';
  @Param subtitle: string = '一次买断 · 永久使用 · 无订阅';
  @Param benefits: ProBenefit[] = [];
  @Param comparison: string[] = [];
  @Param product: IapProductDisplay | undefined = undefined;
  /** 价格是否真的来自应用市场；未同步时主按钮不展示售价 */
  @Param priceKnown: boolean = false;
  @Param isPro: boolean = false;
  @Param busy: boolean = false;
  @Param iapSupported: boolean = true;
  @Param statusMsg: string = '';
  @BuilderParam hero: () => void = this.emptyHero;
  @Event onBuy: () => void = () => {};
  @Event onRestore: () => void = () => {};

  @Local comparisonOpen: boolean = false;

  @Builder
  emptyHero() {
  }

  private buyLabel(): string {
    if (this.busy) {
      return '正在拉起华为支付...';
    }
    if (this.isPro) {
      return '已激活永久买断权益';
    }
    if (!this.iapSupported) {
      return '当前设备不支持内购';
    }
    const price = this.priceKnown && this.product ? this.product.priceText : '';
    return price ? `${price} 立即解锁` : '立即解锁';
  }

  @Builder
  benefitRow(benefit: ProBenefit) {
    Row({ space: 12 }) {
      Column() {
        Image(benefit.icon)
          .width(24)
          .height(24)
          .fillColor($r('app.color.accent_strong'))
      }
      .width(44)
      .height(44)
      .borderRadius(14)
      .backgroundColor($r('app.color.accent_soft'))
      .justifyContent(FlexAlign.Center)

      Column({ space: 3 }) {
        Text(benefit.title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Text(benefit.desc)
          .fontSize(12)
          .lineHeight(17)
          .fontColor($r('app.color.ink_secondary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }

  build() {
    Column({ space: 16 }) {
      this.hero()

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .textAlign(TextAlign.Center)
        Text(this.subtitle)
          .fontSize(13)
          .fontColor($r('app.color.ink_secondary'))
          .textAlign(TextAlign.Center)
      }
      .width('100%')

      Column() {
        ForEach(this.benefits, (benefit: ProBenefit) => {
          this.benefitRow(benefit)
        }, (benefit: ProBenefit) => benefit.title)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.bg_card'))
      .borderRadius(20)

      if (this.comparison.length > 0) {
        Column({ space: 10 }) {
          Row() {
            Text('免费版与 Pro 对比')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink_primary'))
              .layoutWeight(1)
            Text(this.comparisonOpen ? '收起' : '展开')
              .fontSize(13)
              .fontColor($r('app.color.accent_text'))
          }
          .width('100%')
          .onClick(() => {
            this.comparisonOpen = !this.comparisonOpen;
          })
          if (this.comparisonOpen) {
            ForEach(this.comparison, (row: string) => {
              Text(row)
                .fontSize(13)
                .lineHeight(21)
                .fontColor($r('app.color.ink_secondary'))
                .width('100%')
            }, (row: string) => row)
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_card'))
        .borderRadius(20)
        .alignItems(HorizontalAlign.Start)
      }

      if (this.statusMsg) {
        Text(this.statusMsg)
          .fontSize(13)
          .lineHeight(20)
          .fontColor($r('app.color.ink_secondary'))
          .padding(12)
          .width('100%')
          .borderRadius(12)
          .backgroundColor($r('app.color.accent_soft'))
      }

      Button(this.buyLabel())
        .width('100%')
        .height(50)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .backgroundColor(this.isPro ? $r('app.color.pro_gold') : $r('app.color.accent_strong'))
        .borderRadius(16)
        .enabled(!this.busy && !this.isPro && this.iapSupported)
        .onClick(() => this.onBuy())

      if (!this.isPro && this.iapSupported) {
        Button('恢复购买')
          .width('100%')
          .height(44)
          .fontSize(15)
          .fontColor($r('app.color.ink_primary'))
          .backgroundColor(Color.Transparent)
          .borderRadius(14)
          .border({ width: 1, color: $r('app.color.line') })
          .enabled(!this.busy)
          .onClick(() => this.onRestore())
      }

      Text('同一华为账号下手机 / 平板 / 电脑通用 · 退款按华为应用市场规则')
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.ink_secondary'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 32 })
  }
}
