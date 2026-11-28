/** 跟随系统 / 浅色 / 深色。 */
export type ThemeMode = 'system' | 'light' | 'dark';

/** 一多断点：sm 手机、md 折叠屏与竖屏平板、lg 平板横屏与 2in1。 */
export type BreakpointType = 'sm' | 'md' | 'lg';

export class ThemeModes {
  static parse(raw: string): ThemeMode {
    return raw === 'light' || raw === 'dark' ? raw : 'system';
  }
}
