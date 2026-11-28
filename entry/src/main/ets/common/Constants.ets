export class AppConstants {
  static readonly BUNDLE_NAME: string = 'tech.zhongbei.momentsecond';
  static readonly DB_NAME: string = 'moment_second.db';
  static readonly PREFS_NAME: string = 'moment_prefs';
  /** 视频固定 30fps：拼接与硬编都按它对齐 */
  static readonly FPS: number = 30;
  /** 当日一句话备注上限 */
  static readonly CAPTION_MAX: number = 30;
  static readonly FREE_MAX_PROJECTS: number = 1;
  static readonly FREE_MAX_CLIP_MS: number = 1000;
  static readonly PRO_CLIP_DURATIONS: number[] = [1500, 2000];
  static readonly PRO_PRICE_TEXT: string = '¥28';
  static readonly APP_VERSION: string = '1.0.0';
  static readonly POLICY_UPDATED_DATE: string = '2026年11月28日';

  /** 华为应用内支付的非消耗型商品；上架前在 AGC 配置同名商品并核对。 */
  static readonly IAP_PRO_PRODUCT_ID: string = 'moment_second_pro_lifetime';
  static readonly IAP_PRODUCT_TITLE: string = '时光一秒 Pro';

  /** 合规联系邮箱（隐私政策 / 用户协议统一使用） */
  static readonly SUPPORT_EMAIL: string = 'hello@zhongbei.tech';
  static readonly OPERATOR_NAME: string = '苏州终北科技有限公司';
  /** AGC 创建应用后分配的应用市场 ID，用于「给我们好评」跳转；为空时入口只提示。 */
  static readonly APP_GALLERY_ID: string = '';
}
