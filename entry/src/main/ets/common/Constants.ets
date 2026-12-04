/** 一首内置配乐：id 稳定用于标记与旧数据迁移，title 是界面文案，rawfile 必须在 resources/rawfile 下真实存在。 */
export interface BuiltinBgm {
  id: string;
  title: string;
  rawfile: string;
}

/** 内置配乐目录。新增曲目只在这里追加，并在 licenses.md 补授权说明；不伪造素材。 */
export const BUILTIN_BGMS: BuiltinBgm[] = [
  { id: 'light', title: '轻音乐', rawfile: 'bgm_light.m4a' }
];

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
  /** 仅作 IapStore 查询失败时的本地兜底；界面只展示商店下发的价格，不直接引用它。 */
  static readonly PRO_PRICE_TEXT: string = '¥28';
  static readonly APP_VERSION: string = '1.0.2';
  static readonly POLICY_UPDATED_DATE: string = '2026年11月28日';

  /** 华为应用内支付的非消耗型商品；上架前在 AGC 配置同名商品并核对。 */
  static readonly IAP_PRO_PRODUCT_ID: string = 'moment_second_pro_lifetime';
  static readonly IAP_PRODUCT_TITLE: string = '时光一秒 Pro';

  /** 合规联系邮箱（隐私政策 / 用户协议统一使用） */
  static readonly SUPPORT_EMAIL: string = 'hello@zhongbei.tech';
  static readonly OPERATOR_NAME: string = '苏州终北科技有限公司';
  /** AGC 创建应用后分配的应用市场 ID，用于「给个好评」跳转；为空时该入口整行隐藏。 */
  static readonly APP_GALLERY_ID: string = '';
}
