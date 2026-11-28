import { common } from '@kit.AbilityKit';
import { Layout, PrivacyConsentDialog, PrivacyConsentText, ToastHost } from 'core-shell';
import { AppStore } from '../services/AppStore';
import { CalendarView } from '../views/CalendarView';
import { CompileView } from '../views/CompileView';
import { MeView } from '../views/MeView';
import { BusyOverlay } from '../components/BusyOverlay';

interface TabSpec {
  index: number;
  label: string;
  icon: Resource;
}

/**
 * 应用根页面：三个 Tab（日历 / 合成 / 我的）。
 * 页签内容用 Tabs 承载（切换时保留各页状态），页签栏自绘：Tabs 自带的 tabBar 不跟随 V2 状态刷新。
 * 手机与竖屏平板用底部页签；平板横屏和 2in1 把页签栏移到左侧。
 */
@Entry
@ComponentV2
struct Index {
  @Local store: AppStore = AppStore.getInstance();
  @Local showPrivacy: boolean = false;
  private controller: TabsController = new TabsController();

  aboutToAppear(): void {
    // 隐私协议同意弹窗使用系统要求的标准样式，且只在首启出现
    if (!this.store.privacyAccepted) {
      this.showPrivacy = true;
    }
  }

  @Monitor('store.tab')
  onTabChanged(): void {
    this.controller.changeIndex(this.store.tab);
  }

  onBackPress(): boolean {
    if (this.store.tab !== 0) {
      this.store.setTab(0);
      return true;
    }
    return false;
  }

  private tabs(): TabSpec[] {
    const list: TabSpec[] = [
      { index: 0, label: '日历', icon: $r('app.media.ic_shell_calendar') },
      { index: 1, label: '合成', icon: $r('app.media.ic_shell_clapper') },
      { index: 2, label: '我的', icon: $r('app.media.ic_shell_user') }
    ];
    return list;
  }

  private useSideNav(): boolean {
    return Layout.useSideNav(Layout.resolveBreakpoint(this.store.windowWidthVp));
  }

  @Builder
  tabItem(spec: TabSpec) {
    Column({ space: 3 }) {
      Image(spec.icon)
        .width(24)
        .height(24)
        .fillColor(this.store.tab === spec.index ? $r('app.color.accent_text') : $r('app.color.ink_secondary'))
      Text(spec.label)
        .fontSize(11)
        .fontWeight(this.store.tab === spec.index ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(this.store.tab === spec.index ? $r('app.color.accent_text') : $r('app.color.ink_secondary'))
    }
    .width(this.useSideNav() ? 88 : '33.33%')
    .height(this.useSideNav() ? 64 : 56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(this.useSideNav() ? 20 : 0)
    .backgroundColor(this.store.tab === spec.index && this.useSideNav() ? $r('app.color.accent_soft')
      : Color.Transparent)
    .accessibilityText(spec.label)
    .accessibilitySelected(this.store.tab === spec.index)
    .onClick(() => {
      this.store.setTab(spec.index);
    })
  }

  @Builder
  tabBar() {
    if (this.useSideNav()) {
      Column() {
        ForEach(this.tabs(), (spec: TabSpec) => {
          this.tabItem(spec)
        }, (spec: TabSpec) => `${spec.index}`)
      }
      .width(88)
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      Row() {
        ForEach(this.tabs(), (spec: TabSpec) => {
          this.tabItem(spec)
        }, (spec: TabSpec) => `${spec.index}`)
      }
      .width('100%')
      .height(56)
    }
  }

  @Builder
  appLogo() {
    Image($r('app.media.startIcon'))
      .width(44)
      .height(44)
      .borderRadius(12)
  }

  build() {
    Stack() {
      if (this.useSideNav()) {
        Row() {
          Column() {
            Stack({ alignContent: Alignment.Top }) {
              this.tabBar()
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_card'))
          }
          .width(88)
          .height('100%')
          this.pages()
        }
        .width('100%')
        .height('100%')
      } else {
        Column() {
          this.pages()
          Stack({ alignContent: Alignment.Top }) {
            Column()
              .width('100%')
              .height(0.6)
              .backgroundColor($r('app.color.line'))
            this.tabBar()
          }
          .width('100%')
          .backgroundColor($r('app.color.bar_glass'))
        }
        .width('100%')
        .height('100%')
      }

      PrivacyConsentDialog({
        show: this.showPrivacy,
        text: this.consentText(),
        onAccept: () => {
          this.store.acceptPrivacy();
          this.showPrivacy = false;
        },
        onDecline: () => {
          this.showPrivacy = false;
          (this.getUIContext().getHostContext() as common.UIAbilityContext).terminateSelf();
        },
        onOpenDoc: (docType: string) => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/LegalDocPage', params: { docType: docType } });
        }
      }) {
        this.appLogo()
      }

      BusyOverlay({ cancelLabel: '取消', onCancel: () => this.store.cancelIngest() })
      ToastHost()
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
  }

  @Builder
  pages() {
    Tabs({ controller: this.controller, barPosition: BarPosition.End, index: this.store.tab }) {
      TabContent() {
        CalendarView()
      }

      TabContent() {
        CompileView()
      }

      TabContent() {
        MeView()
      }
    }
    .scrollable(false)
    .barHeight(0)
    .backgroundColor($r('app.color.bg_primary'))
    .animationDuration(160)
    .onChange((index: number) => {
      this.store.tab = index;
    })
    .onAnimationStart((_index: number, targetIndex: number) => {
      this.store.tab = targetIndex;
    })
    .layoutWeight(1)
  }

  private consentText(): PrivacyConsentText {
    const text: PrivacyConsentText = {
      appName: '时光一秒',
      tagline: '每天 1 秒照片 / 视频，纯本地合成年度人生纪录片',
      points: [
        '你选择的视频与照片只在本机读取、裁切和合成，不会上传到任何服务器。',
        '切片与成片保存在应用沙盒；我们不设云端副本，也没有账号体系。',
        '网络只在购买 Pro 时由华为应用内支付使用。',
        '每日提醒、相册保存、备份导出都由系统能力在你确认后完成。'
      ]
    };
    return text;
  }
}
