import { common, Configuration, ConfigurationConstant, EnvironmentCallback } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ThemeMode } from './Types';

/**
 * 窗口底色与系统栏前景的明暗两套固定值。
 *
 * 不走 resourceManager.getColorSync：setColorMode 之后立刻取资源拿到的是旧配置的解析结果（竞态），
 * 所以系列 App 在接入时把自己的页面底色写死在这里。
 */
export class ThemeChrome {
  lightBackground: string;
  lightForeground: string;
  darkBackground: string;
  darkForeground: string;

  constructor(lightBackground: string, lightForeground: string, darkBackground: string,
    darkForeground: string) {
    this.lightBackground = lightBackground;
    this.lightForeground = lightForeground;
    this.darkBackground = darkBackground;
    this.darkForeground = darkForeground;
  }
}

/**
 * 主题管理：把用户偏好落到 ApplicationContext.setColorMode，
 * 资源限定词（resources/base 与 resources/dark 的 color.json）随之自动刷新全 UI。
 * 窗口底层背景与系统栏颜色在配置变更落地后（EnvironmentCallback）同步。
 */
export class ThemeManager {
  private static appContext: common.ApplicationContext | null = null;
  private static mainWindow: window.Window | null = null;
  private static chrome: ThemeChrome = new ThemeChrome('#FFFFFF', '#000000', '#000000', '#FFFFFF');
  /** 当前生效的深浅；null = 跟随系统且尚未解析 */
  private static effectiveDark: boolean | null = null;
  /** 沉浸页（媒体页）期间系统栏钉死，不随主题回调变化 */
  private static immersive: boolean = false;
  private static immersiveChrome: ThemeChrome = new ThemeChrome('#000000', '#FFFFFF', '#000000', '#FFFFFF');

  /** 在 Ability.onCreate 里尽早调用；重复调用安全（环境回调只挂一次）。 */
  static init(appContext: common.ApplicationContext, chrome: ThemeChrome): void {
    if (ThemeManager.appContext === appContext) {
      ThemeManager.chrome = chrome;
      return;
    }
    ThemeManager.appContext = appContext;
    ThemeManager.chrome = chrome;
    try {
      const envCallback: EnvironmentCallback = {
        onConfigurationUpdated: (config: Configuration) => {
          hilog.info(0x0001, 'CoreShell', 'config colorMode=%{public}d', config.colorMode ?? -1);
          ThemeManager.onEffectiveModeChanged(config);
        },
        onMemoryLevel: () => {
        }
      };
      appContext.on('environment', envCallback);
    } catch (_e) {
      // Non-fatal
    }
  }

  /** 窗口创建后绑定：窗口背景与系统栏从这里开始才有着落。 */
  static attachWindow(mainWindow: window.Window | null): void {
    ThemeManager.mainWindow = mainWindow;
  }

  static applyMode(mode: ThemeMode): void {
    const colorMode = mode === 'light'
      ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
      : mode === 'dark'
        ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    try {
      ThemeManager.appContext?.setColorMode(colorMode);
    } catch (_e) {
      // Non-fatal
    }
    if (mode === 'light') {
      ThemeManager.effectiveDark = false;
      ThemeManager.applyChrome(false);
    } else if (mode === 'dark') {
      ThemeManager.effectiveDark = true;
      ThemeManager.applyChrome(true);
    } else {
      // 跟随系统：等待 EnvironmentCallback 带着解析后的 colorMode 回调再上色
      ThemeManager.effectiveDark = null;
      ThemeManager.restoreChrome();
    }
    AppStorage.setOrCreate('themeMode', mode);
  }

  /** 当前是否按深色渲染（跟随系统且回调未到时，按资源解析结果判断）。 */
  static isDark(): boolean {
    return ThemeManager.effectiveDark !== null ? ThemeManager.effectiveDark : ThemeManager.resolveDark();
  }

  /** 退出沉浸页后，按当前主题恢复窗口与系统栏。 */
  static restoreChrome(): void {
    ThemeManager.immersive = false;
    ThemeManager.applyChrome(ThemeManager.resolveDark());
  }

  /**
   * 媒体页沉浸：窗口背景与系统栏钉成给定颜色（默认纯黑），退出后调用 restoreChrome。
   * 解决浅色主题下媒体页顶部状态栏 / 底部导航条区域透出浅色窗口底的问题。
   */
  static setImmersive(active: boolean, background: string = '#000000', foreground: string = '#FFFFFF'): void {
    if (active) {
      ThemeManager.immersive = true;
      ThemeManager.immersiveChrome = new ThemeChrome(background, foreground, background, foreground);
      ThemeManager.applyChrome(ThemeManager.isDark());
    } else {
      ThemeManager.restoreChrome();
    }
  }

  private static onEffectiveModeChanged(config: Configuration): void {
    if (config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
      ThemeManager.effectiveDark = true;
    } else if (config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) {
      ThemeManager.effectiveDark = false;
    }
    if (ThemeManager.immersive) {
      return;
    }
    ThemeManager.applyChrome(ThemeManager.resolveDark());
  }

  private static resolveDark(): boolean {
    if (ThemeManager.effectiveDark !== null) {
      return ThemeManager.effectiveDark;
    }
    // 跟随系统且回调未到：此时应用模式 == 系统模式，资源解析结果可信
    const rm = ThemeManager.appContext?.resourceManager;
    if (rm) {
      try {
        const bg = rm.getColorSync($r('app.color.bg_primary').id) & 0xFFFFFF;
        const light = parseInt(ThemeManager.chrome.lightBackground.slice(1), 16);
        return bg !== light;
      } catch (_e) {
        // fall through
      }
    }
    return false;
  }

  private static applyChrome(dark: boolean): void {
    const win = ThemeManager.mainWindow;
    if (!win) {
      return;
    }
    const palette = ThemeManager.immersive ? ThemeManager.immersiveChrome : ThemeManager.chrome;
    const bg = dark ? palette.darkBackground : palette.lightBackground;
    const fg = dark ? palette.darkForeground : palette.lightForeground;
    try {
      win.setWindowBackgroundColor(bg);
      win.setWindowSystemBarProperties({
        statusBarColor: bg,
        statusBarContentColor: fg,
        navigationBarColor: bg,
        navigationBarContentColor: fg
      }).catch(() => {
      });
    } catch (_e) {
      // Non-fatal
    }
  }
}
