import { PrefsStore } from 'core-storage';

/**
 * Pro 买断权益的本机状态：只存「是否已解锁 + 命中的商品 ID」，不存任何订单信息。
 * 换机 / 重装后靠 IapService.restorePurchases 重新点亮。
 */
export class ProLicense {
  private static readonly KEY_LICENSED = 'pro_licensed';
  private static readonly KEY_PRODUCT = 'pro_product_id';

  static isPro(prefs: PrefsStore): boolean {
    return prefs.getBool(ProLicense.KEY_LICENSED, false);
  }

  static productId(prefs: PrefsStore): string {
    return prefs.getString(ProLicense.KEY_PRODUCT, '');
  }

  static grant(prefs: PrefsStore, productId: string): void {
    prefs.put(ProLicense.KEY_LICENSED, true);
    prefs.put(ProLicense.KEY_PRODUCT, productId);
    prefs.flush().catch(() => {
    });
  }

  static revoke(prefs: PrefsStore): void {
    prefs.remove(ProLicense.KEY_LICENSED);
    prefs.remove(ProLicense.KEY_PRODUCT);
    prefs.flush().catch(() => {
    });
  }
}
