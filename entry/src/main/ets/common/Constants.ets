/** 一首内置配乐：id 稳定用于标记与旧数据迁移，title 是界面文案，rawfile 必须在 resources/rawfile 下真实存在。 */
export interface BuiltinBgm {
  id: string;
  title: string;
  rawfile: string;
  isPro: boolean;
}

/** 内置原创配乐目录（由 scripts/gen-bgm.py 确定性合成，见 legal/licenses.md）。 */
export const BUILTIN_BGMS: BuiltinBgm[] = [
  { id: 'morning', title: '清晨微光', rawfile: 'bgm_morning.m4a', isPro: false },
  { id: 'warm', title: '暖阳木吉', rawfile: 'bgm_warm.m4a', isPro: false },
  { id: 'musicbox', title: '八音盒记忆', rawfile: 'bgm_musicbox.m4a', isPro: true },
  { id: 'dusk', title: '晚风钢琴', rawfile: 'bgm_dusk.m4a', isPro: true }
];

export class AppConstants {
  static readonly BUNDLE_NAME: string = 'tech.zhongbei.momentsecond';
  static readonly DB_NAME: string = 'moment_second.db';
  static readonly PREFS_NAME: string = 'moment_prefs';
  /** 视频固定 30fps：拼接与硬编都按它对齐 */
  static readonly FPS: number = 30;
  /** 当日微日记备注上限 */
  static readonly CAPTION_MAX: number = 80;
  static readonly FREE_MAX_PROJECTS: number = 1;
  static readonly FREE_CLIP_DURATIONS: number[] = [500, 1000];
  static readonly FREE_MAX_CLIP_MS: number = 1000;
  static readonly PRO_CLIP_DURATIONS: number[] = [1500, 2000, 3000];
  static readonly ALL_CLIP_DURATIONS: number[] = [500, 1000, 1500, 2000, 3000];
  /** 仅作 IapStore 查询失败时的本地兜底；界面只展示商店下发的价格，不直接引用它。 */
  static readonly PRO_PRICE_TEXT: string = '¥28';
  static readonly APP_VERSION: string = '1.1.0';
  static readonly POLICY_UPDATED_DATE: string = '2026年12月6日';

  /** 华为应用内支付的非消耗型商品；上架前在 AGC 配置同名商品并核对。 */
  static readonly IAP_PRO_PRODUCT_ID: string = 'moment_second_pro_lifetime';
  static readonly IAP_PRODUCT_TITLE: string = '时光一秒 Pro';

  /** 合规联系邮箱（隐私政策 / 用户协议统一使用） */
  static readonly SUPPORT_EMAIL: string = 'hello@zhongbei.tech';
  static readonly OPERATOR_NAME: string = '苏州终北科技有限公司';
  /** AGC 创建应用后分配的应用市场 ID，用于「给个好评」跳转；为空时该入口整行隐藏。 */
  static readonly APP_GALLERY_ID: string = '';
}
