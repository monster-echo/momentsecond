/**
 * 跨主题固定色板（用于离屏 Canvas 片头/片尾、窗口启动 Chrome、Pro 深色渐变卡与沉浸截取器微光）。
 * 常规界面语义色统一来自 resources/{base,dark}/element/color.json。
 */
export class Colors {
  static readonly lightBg: string = '#FBF4EC';
  static readonly lightInk: string = '#33291F';
  static readonly darkBg: string = '#1C1814';
  static readonly darkInk: string = '#F5ECE1';

  /** Pro 购买页头图与成片片头 / 片尾品牌深暖渐变（配白字 / 暖米白均 >= 4.66:1，白字 >= 5.30:1） */
  static readonly brandGradStart: string = '#B54A1A';
  static readonly brandGradEnd: string = '#7A2B0C';
  static readonly brandOnPrimary: string = '#FFFFFF';
  static readonly brandOnSecondary: string = '#FFF8F2';

  /** 「我的」顶部黑金 Pro 入口卡渐变 */
  static readonly proCardStart: string = '#3B2F23';
  static readonly proCardEnd: string = '#5A4530';
  static readonly proCardTitle: string = '#F7E6C4';
  static readonly proCardSub: string = '#E5D3B3';
  static readonly proCardIcon: string = '#E8B54A';

  /** 角标离屏画布色值 */
  static readonly filmAmber: string = '#FFE2B5';
  static readonly stampWhite: string = '#FFFFFF';
  static readonly stampPlate: string = 'rgba(20,16,14,0.78)';
  static readonly stampShadow: string = 'rgba(0,0,0,0.62)';

  /** 沉浸截取页（固定深色背景） */
  static readonly trimWindowStroke: string = '#FF8A5B';
  static readonly trimWindowFill: string = '#26FF8A5B';
  static readonly trimChipSelectedBg: string = '#3DFFFFFF';
  static readonly trimChipSelectedBorder: string = '#80FFFFFF';
  static readonly trimCloseBg: string = '#26FFFFFF';

  /** 浮层轻阴影与轻提示底板 */
  static readonly cardShadow: string = '#1433291F';
  static readonly toastBg: string = '#E633291F';
}
