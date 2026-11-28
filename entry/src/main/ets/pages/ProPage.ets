import { common } from '@kit.AbilityKit';
import { IapService, IapProductDisplay, ProBenefit, ProStoreView } from 'core-iap';
import { AppTopBar, PageShell, ToastQueue } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { AppStore } from '../services/AppStore';

/** Pro 购买页：全系列统一模板，只换顶部插画与权益文案。 */
@Entry
@ComponentV2
struct ProPage {
  @Local store: AppStore = AppStore.getInstance();
  @Local products: IapProductDisplay[] = [];
  @Local priceKnown: boolean = false;
  @Local busy: boolean = false;
  @Local statusMsg: string = '';
  @Local iapSupported: boolean = IapService.isSupported();

  aboutToAppear(): void {
    if (!this.iapSupported) {
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.store.queryProPrice(context).then((price) => {
      this.products = [{
        productId: AppConstants.IAP_PRO_PRODUCT_ID,
        title: AppConstants.IAP_PRODUCT_TITLE,
        priceText: price.priceText,
        originalPriceText: '',
        description: ''
      }];
      this.priceKnown = price.known;
    }).catch(() => {
    });
  }

  onBackPress(): boolean {
    this.getUIContext().getRouter().back();
    return true;
  }

  private async buy(): Promise<void> {
    if (this.busy || this.store.isPro) {
      return;
    }
    this.busy = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.statusMsg = await this.store.purchasePro(context);
    this.busy = false;
    if (this.store.isPro) {
      ToastQueue.show('已解锁 Pro');
    }
  }

  private async restore(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.statusMsg = await this.store.restorePro(context);
    this.busy = false;
  }

  private benefits(): ProBenefit[] {
    const list: ProBenefit[] = [
      {
        icon: $r('app.media.ic_shell_archive'),
        title: '无限项目本',
        desc: '个人、宝宝、宠物、旅行分开记录，互不打扰'
      },
      {
        icon: $r('app.media.ic_shell_clapper'),
        title: '1080P / 4K 无水印高清合成',
        desc: '片尾不再带署名，细节留给自己'
      },
      {
        icon: $r('app.media.ic_shell_clock'),
        title: '复古胶片时间码与手写体日期',
        desc: '让成片像老电影，或像手账'
      },
      {
        icon: $r('app.media.ic_shell_music'),
        title: '导入本机音乐做配乐',
        desc: '原声与配乐分别调音量，片尾自动淡出'
      },
      {
        icon: $r('app.media.ic_shell_film'),
        title: '1.5s / 2s 片段时长',
        desc: '每个瞬间多留一点点'
      }
    ];
    return list;
  }

  @Builder
  hero() {
    Column({ space: 8 }) {
      Image($r('app.media.ic_shell_film'))
        .width(40)
        .height(40)
        .fillColor(Color.White)
      Text('一次买断 · 记录一生')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
      Text(`${AppConstants.PRO_PRICE_TEXT} 永久使用 · 同一华为账号下手机 / 平板 / 电脑通用`)
        .fontSize(13)
        .fontColor('rgba(255,255,255,0.92)')
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding({ top: 26, bottom: 26, left: 16, right: 16 })
    .borderRadius(22)
    .linearGradient({ angle: 135, colors: [['#E8602A', 0], ['#B54A1A', 1]] })
  }

  build() {
    Column() {
      AppTopBar({
        title: '解锁 Pro',
        showBack: true,
        onBack: () => this.getUIContext().getRouter().back()
      })
      PageShell({ maxWidth: 640 }) {
        Scroll() {
          ProStoreView({
            title: '解锁时光一秒 Pro',
            subtitle: '一次买断 · 永久使用 · 无订阅',
            benefits: this.benefits(),
            comparison: this.comparison(),
            product: this.products.length > 0 ? this.products[0] : undefined,
            priceKnown: this.priceKnown,
            isPro: this.store.isPro,
            busy: this.busy,
            iapSupported: this.iapSupported,
            statusMsg: this.statusMsg,
            onBuy: () => {
              this.buy();
            },
            onRestore: () => {
              this.restore();
            }
          }) {
            this.hero()
          }
        }
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
  }

  private comparison(): string[] {
    return [
      '日记本数量：免费 1 个，Pro 无限',
      '影片合成导出：免费 720P 并带片尾署名，Pro 1080P / 4K 无署名',
      '日期时间戳：免费极简细体，Pro 另有复古胶片与手写体',
      '配乐与时长：免费保留原声 / 静音 / 1.0s，Pro 可导入本机音乐并选 1.5s / 2s',
      '整本 ZIP 备份、永远无广告：免费与 Pro 相同'
    ];
  }
}
