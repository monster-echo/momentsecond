import { BreakpointType } from './Types';

/**
 * 间距 / 圆角 / 控件高度 / 字号：全系列只用这几档，页面里不再写零散数字。
 * 间距按 4 的倍数递进；圆角按「缩略图 < 卡片 < 半屏面板」三级。
 */
export class Space {
  static readonly xs: number = 4;
  static readonly s: number = 8;
  static readonly m: number = 12;
  static readonly l: number = 16;
  static readonly xl: number = 24;
  static readonly xxl: number = 32;
}

export class Radius {
  /** 缩略图、日期格子、小色块 */
  static readonly thumb: number = 12;
  /** 卡片、分组、输入框 */
  static readonly card: number = 16;
  /** 半屏面板、全屏对话框 */
  static readonly sheet: number = 24;
}

export class Control {
  /** 主按钮 */
  static readonly button: number = 48;
  /** 次级按钮、面板内操作 */
  static readonly buttonSmall: number = 40;
  /** 选项胶囊 */
  static readonly chip: number = 36;
  /** 设置行最小高度（触控下限 48） */
  static readonly row: number = 56;
  static readonly icon: number = 20;
  static readonly iconSmall: number = 16;
}

/** 字号阶梯（ratio≈1.2）：12 / 14 / 16 / 19 / 23 / 28。 */
export class Type {
  static readonly caption: number = 12;
  static readonly body: number = 14;
  static readonly title: number = 16;
  static readonly h3: number = 19;
  static readonly h2: number = 23;
  static readonly h1: number = 28;
}

/** 断点与页面留白（设计规范 v1.1 §2.3 / §3）。 */
export class Layout {
  static readonly GUTTER: number = Space.l;
  static readonly GUTTER_WIDE: number = Space.xl;
  static readonly RADIUS: number = Radius.card;
  static readonly TOUCH_MIN: number = 48;

  /** 断点只认窗口宽度：sm < 600 ≤ md < 840 ≤ lg。 */
  static resolveBreakpoint(widthVp: number): BreakpointType {
    if (widthVp >= 840) {
      return 'lg';
    }
    if (widthVp >= 600) {
      return 'md';
    }
    return 'sm';
  }

  /** 页面左右留白：手机 16，平板 24。 */
  static pageGutter(bp: BreakpointType): number {
    return bp === 'sm' ? Layout.GUTTER : Layout.GUTTER_WIDE;
  }

  /** 网格列数：手机 1 列、折叠屏 2 列、平板 3 列。 */
  static gridColumns(bp: BreakpointType): number {
    return bp === 'sm' ? 1 : bp === 'md' ? 2 : 3;
  }

  /** 是否使用左侧导航栏（平板横屏 / 2in1）。 */
  static useSideNav(bp: BreakpointType): boolean {
    return bp === 'lg';
  }
}
