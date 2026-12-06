import { Layout, SymbolIcon, ToastHost } from 'core-shell';
import { AppStore } from '../services/AppStore';
import { CalendarView } from '../views/CalendarView';
import { ProjectView } from '../views/ProjectView';
import { CompileView } from '../views/CompileView';
import { MeView } from '../views/MeView';
import { BusyOverlay } from '../components/BusyOverlay';

interface TabSpec {
  index: number;
  label: string;
  icon: Resource;
}

/**
 * 应用根页面：四个 Tab（日历 / 项目 / 合成 / 我的）。
 * 页签内容用 Tabs 承载（切换时保留各页状态），页签栏自绘：Tabs 自带的 tabBar 不跟随 V2 状态刷新。
 * 手机与竖屏平板用底部页签；平板横屏和 2in1 把页签栏移到左侧。
 */
@Entry
@ComponentV2
struct Index {
  @Local store: AppStore = AppStore.getInstance();
  private controller: TabsController = new TabsController();

  aboutToAppear(): void {
    if (this.store.tab !== 0) {
      this.controller.changeIndex(this.store.tab);
    }
  }

  @Monitor('store.tab')
  onTabChanged(): void {
    this.controller.changeIndex(this.store.tab);
  }

  onBackPress(): boolean {
    if (this.store.tab === 3 && this.store.meSection !== '') {
      this.store.meSection = '';
      return true;
    }
    if (this.store.tab !== 0) {
      this.store.setTab(0);
      return true;
    }
    return false;
  }

  private tabs(): TabSpec[] {
    const list: TabSpec[] = [
      { index: 0, label: '日历', icon: $r('sys.symbol.calendar') },
      { index: 1, label: '项目', icon: $r('sys.symbol.film') },
      { index: 2, label: '合成', icon: $r('sys.symbol.movie') },
      { index: 3, label: '我的', icon: $r('sys.symbol.person') }
    ];
    return list;
  }

  private useSideNav(): boolean {
    return Layout.useSideNav(Layout.resolveBreakpoint(this.store.windowWidthVp));
  }

  @Builder
  tabItem(spec: TabSpec) {
    Column({ space: 3 }) {
      SymbolIcon({
        symbol: spec.icon,
        iconSize: 26,
        color: this.store.tab === spec.index ? $r('app.color.accent_text') : $r('app.color.ink_secondary'),
        weight: this.store.tab === spec.index ? FontWeight.Medium : FontWeight.Normal
      })
      Text(spec.label)
        .fontSize(11)
        .fontWeight(this.store.tab === spec.index ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(this.store.tab === spec.index ? $r('app.color.accent_text') : $r('app.color.ink_secondary'))
    }
    .width(this.useSideNav() ? 88 : '25%')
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
        ProjectView()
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
}
