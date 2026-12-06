import { common } from '@kit.AbilityKit';
import { IapService, IapProductDisplay, ProBenefit, ProStoreView } from 'core-iap';
import { AppTopBar, PageShell, SymbolIcon, ToastQueue } from 'core-shell';
import { Colors } from '../common/Colors';
import { AppConstants } from '../common/Constants';
import { AppStore } from '../services/AppStore';

/** Pro 购买页：全系列统一模板，支持商品查询重试、自动静默恢复与已购订单自动恢复。 */
@Entry
@ComponentV2
struct ProPage {
  @Local store: AppStore = AppStore.getInstance();
  @Local products: IapProductDisplay[] = [];
  @Local priceKnown: boolean = false;
  @Local loading: boolean = false;
  @Local busy: boolean = false;
  @Local statusMsg: string = '';
  @Local iapSupported: boolean = IapService.isSupported();

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    if (!this.iapSupported) {
      this.loading = false;
      return;
    }
    this.loading = true;
    this.statusMsg = '';
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const price = await this.store.queryProPrice(context);
      this.products = [{
        productId: AppConstants.IAP_PRO_PRODUCT_ID,
        title: AppConstants.IAP_PRODUCT_TITLE,
        priceText: price.priceText,
        originalPriceText: '',
        description: ''
      }];
      this.priceKnown = price.known;
      this.loading = false;

      if (!this.store.isPro && this.iapSupported) {
        const silent = await this.store.restorePro(context);
        if (silent.success) {
          this.statusMsg = silent.message;
          ToastQueue.show('已自动恢复 Pro 权益');
          return;
        }
      }

      if (!price.known && price.error) {
        this.statusMsg = price.error;
      }
    } catch (_e) {
      this.loading = false;
      this.priceKnown = false;
      this.statusMsg = '商品信息加载失败，请稍后重试';
    }
  }

  onBackPress(): boolean {
    this.getUIContext().getRouter().back();
    return true;
  }

  private async buy(): Promise<void> {
    if (this.busy || this.store.isPro || !this.iapSupported) {
      return;
    }
    this.busy = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res = await this.store.purchasePro(context);
    this.busy = false;
    this.statusMsg = res.message;
    if (res.success) {
      ToastQueue.show('已解锁 Pro');
    } else if (res.alreadyOwned) {
      await this.restore();
    }
  }

  private async restore(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res = await this.store.restorePro(context);
    this.statusMsg = res.message;
    this.busy = false;
    if (res.success) {
      ToastQueue.show('已恢复 Pro 权益');
    }
  }

  private benefits(): ProBenefit[] {
    const list: ProBenefit[] = [
      {
        icon: $r('sys.symbol.archivebox'),
        title: '无限项目本',
        desc: '个人、宝宝、萌宠、旅行独立归档，互不打扰'
      },
      {
        icon: $r('sys.symbol.film'),
        title: '1080P / 4K 无水印高清合成',
        desc: '可自由关闭片尾署名，保留画面每一处细节'
      },
      {
        icon: $r('sys.symbol.clock'),
        title: '复古胶片时间码与手写体角标',
        desc: '支持独立字幕开关与片头标题卡定制'
      },
      {
        icon: $r('sys.symbol.music'),
        title: '全套原创配乐与本机音乐混音',
        desc: '解锁全部内置曲目并支持导入本机音频，原声配乐独立混音'
      },
      {
        icon: $r('sys.symbol.timer'),
        title: '1.5s / 2.0s / 3.0s 片段时长',
        desc: '不止 1 秒，为重要瞬间留足呼吸空间'
      }
    ];
    return list;
  }

  @Builder
  hero() {
    Column({ space: 8 }) {
      SymbolIcon({ symbol: $r('sys.symbol.film'), iconSize: 44, color: Colors.brandOnPrimary })
      Text('一次买断 · 记录一生')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor(Colors.brandOnPrimary)
      Text(this.priceKnown && this.products.length > 0
        ? `${this.products[0].priceText} 永久使用 · 三端通用`
        : '永久使用 · 三端通用')
        .fontSize(13)
        .fontColor(Colors.brandOnSecondary)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding({ top: 26, bottom: 26, left: 16, right: 16 })
    .borderRadius(22)
    .linearGradient({ angle: 135, colors: [[Colors.brandGradStart, 0], [Colors.brandGradEnd, 1]] })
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
            subtitle: '一次买断 · 永久使用',
            benefits: this.benefits(),
            product: this.products.length > 0 ? this.products[0] : undefined,
            priceKnown: this.priceKnown,
            loading: this.loading,
            isPro: this.store.isPro,
            busy: this.busy,
            iapSupported: this.iapSupported,
            statusMsg: this.statusMsg,
            onBuy: () => {
              this.buy();
            },
            onRestore: () => {
              this.restore();
            },
            onRetry: () => {
              this.load();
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
}
