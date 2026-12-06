import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display, window } from '@kit.ArkUI';
import { font } from '@kit.ArkUI';
import { IapService } from 'core-iap';
import { ThemeChrome, ThemeManager, ThemeMode } from 'core-shell';
import { Colors } from '../common/Colors';
import { AppStore } from '../services/AppStore';

const DOMAIN = 0x0001;

/**
 * 应用入口。负责：首帧前定主题、窗口尺寸（断点用）、初始化数据，以及桌面卡片的唤起意图。
 */
export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'MomentAbility', 'onCreate');
    const appContext = this.context.getApplicationContext();
    ThemeManager.init(appContext, new ThemeChrome(Colors.lightBg, Colors.lightInk, Colors.darkBg, Colors.darkInk));
    // 越早定色，窗口创建时资源限定词越可能已经切好，避免先浅后深闪一下
    AppStore.getInstance().applyBootTheme(appContext);
    this.registerFonts();
    this.intakeWant(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.intakeWant(want);
  }

  /** Pro「手写体」时间戳用的开源字体（Ma Shan Zheng，SIL OFL 1.1），随包内置。 */
  private registerFonts(): void {
    try {
      const options: font.FontOptions = {
        familyName: 'MomentHand',
        familySrc: '/rawfile/font_mashanzheng.ttf'
      };
      font.registerFont(options);
    } catch (e) {
      // 字体注册失败时「手写体」会回落到系统字体，不影响功能
      hilog.warn(DOMAIN, 'MomentAbility', 'registerFont failed: %{public}s', JSON.stringify(e));
    }
  }

  /** 桌面卡片或应用图标长按快捷方式唤起（支持 action / menuCode / shortcutId）：直达记录今天、浏览时间轴或合成短片。 */
  private intakeWant(want: Want): void {
    if (!want.parameters) {
      return;
    }
    const raw = want.parameters['action'] ?? want.parameters['menuCode'] ?? want.parameters['shortcutId'];
    if (typeof raw === 'string' && raw.length > 0) {
      AppStore.getInstance().handleLaunchAction(raw);
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.getMainWindow((err, win) => {
      // 回调的 err 在成功时也是一个 code=0 的对象，不能写成 if (!err && win)
      const errCode = err ? err.code : 0;
      if (errCode === 0 && win) {
        ThemeManager.attachWindow(win);
        // 窗口创建会把 colorMode 打回系统色，这里按用户偏好重新定一次
        ThemeManager.applyMode(AppStore.getInstance().themeMode as ThemeMode);
        try {
          const props = win.getWindowProperties();
          this.updateBreakpoint(props.windowRect.width, props.windowRect.height);
          win.on('windowSizeChange', (size) => {
            this.updateBreakpoint(size.width, size.height);
          });
        } catch (_e) {
          // Non-fatal
        }
      }
    });

    AppStore.getInstance().init(this.context).then(() => {
      const store = AppStore.getInstance();
      if (!store.isPro && IapService.isSupported()) {
        store.queryProPrice(this.context).catch(() => {
        });
      }
    }).catch((e: Error) => {
      hilog.error(DOMAIN, 'MomentAbility', 'store init failed: %{public}s', e.message);
    });

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'MomentAbility', 'Failed to load Index: %{public}s', JSON.stringify(err));
      }
    });
  }

  /** 断点只认窗口宽度（vp），由 Store 统一持有，V2 组件直接读。 */
  private updateBreakpoint(widthPx: number, heightPx: number): void {
    try {
      const info = display.getDefaultDisplaySync();
      const density = info.densityPixels > 0 ? info.densityPixels : 2;
      const store = AppStore.getInstance();
      store.windowWidthVp = Math.round(widthPx / density);
      store.windowHeightVp = Math.round(heightPx / density);
    } catch (_e) {
      // 保持默认值
    }
  }

  onWindowStageDestroy(): void {
  }
}
