import { ConfirmDialog, Control, EmptyState, Layout, QuickAction, Radius, Space, ToastQueue, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { buildMonthCells, DayCell, elapsedDaysInMonth, recordedInMonth, streakCount } from '../common/Calendar';
import { Formats } from '../common/Formats';
import { MomentProject } from '../common/Types';
import { AppStore } from '../services/AppStore';
import { ClipFiles } from '../services/ClipFiles';
import { DailyPreviewSheet } from '../components/DailyPreviewSheet';
import { ProjectSheet } from '../components/ProjectSheet';
import { ProGateSheet } from '../components/ProGateSheet';
import { SourceSheet } from '../components/SourceSheet';
import { ThumbImage } from '../components/ThumbImage';

/**
 * 首页：项目本日历网格。
 * 已记录的日期铺封面缩略图；今天没记录时是虚线高亮格；过去的空格子可随时补录；未来置灰不可点。
 */
@ComponentV2
export struct CalendarView {
  @Local store: AppStore = AppStore.getInstance();
  /** 当前打开的半屏面板：'' / projects / source / preview / pro。一个组件只能绑一个 bindSheet。 */
  @Local sheet: string = '';
  @Local pickDate: string = '';
  @Local previewDate: string = '';
  @Local confirmDelete: boolean = false;
  @Local proGateTitle: string = '';
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    if (!this.store.viewMonthKey) {
      this.store.viewMonthKey = Formats.dateKey(Formats.monthStart(new Date()));
    }
  }

  /** 桌面卡片 / 提醒点进来：直接开始记录今天。 */
  @Monitor('store.quickRecordRequest')
  onQuickRecord(): void {
    if (this.store.quickRecordRequest <= 0 || !this.store.ready) {
      return;
    }
    const today = Formats.todayKey();
    if (this.store.clipOn(today)) {
      this.previewDate = today;
      this.sheet = 'preview';
    } else {
      this.pickDate = today;
      this.sheet = 'source';
    }
  }

  private todayKey(): string {
    return Formats.todayKey();
  }

  private project(): MomentProject | null {
    return this.store.currentProject();
  }

  private cells(): DayCell[] {
    return buildMonthCells(this.store.viewMonthKey, this.store.clips, this.todayKey());
  }

  private gutter(): number {
    return Layout.pageGutter(Layout.resolveBreakpoint(this.store.windowWidthVp));
  }

  private cellWidth(): number {
    const available = Math.min(this.store.windowWidthVp - this.gutter() * 2, 640);
    return Math.floor((available - 36) / 7);
  }

  private cellHeight(): number {
    return Math.round(this.cellWidth() * 4 / 3);
  }

  private gridWidth(): number {
    return this.cellWidth() * 7 + 36;
  }

  private gridHeight(): number {
    const rows = Math.ceil(this.cells().length / 7);
    return rows * this.cellHeight() + (rows - 1) * 6;
  }

  private shiftMonth(delta: number): void {
    const first = Formats.monthStart(Formats.parseKey(this.store.viewMonthKey));
    this.store.viewMonthKey = Formats.dateKey(new Date(first.getFullYear(), first.getMonth() + delta, 1));
  }

  private isCurrentMonth(): boolean {
    return this.store.viewMonthKey === Formats.dateKey(Formats.monthStart(new Date()));
  }

  private onTodayAction(): void {
    const today = this.todayKey();
    if (this.store.clipOn(today)) {
      this.previewDate = today;
      this.sheet = 'preview';
    } else {
      this.pickDate = today;
      this.sheet = 'source';
    }
  }

  private async createFromTemplate(title: string): Promise<void> {
    try {
      await this.store.createProject(title, '9:16', AppConstants.FREE_MAX_CLIP_MS, '1080p');
      this.pickDate = this.todayKey();
      this.sheet = 'source';
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  /** 关掉面板；稍后再打开另一种（系统选择器等场景也要先收面板）。 */
  private closeSheet(): void {
    this.sheet = '';
  }

  private openProGate(title: string): Promise<void> {
    return this.switchSheet('pro', title);
  }

  private switchSheet(target: string, proTitle: string = ''): Promise<void> {
    return new Promise<void>((resolve) => {
      this.proGateTitle = proTitle;
      if (this.sheet === '') {
        this.sheet = target;
        resolve();
        return;
      }
      // 先收起当前面板再开下一个，两层半屏面板叠在一起会穿帮
      this.sheet = '';
      setTimeout(() => {
        this.sheet = target;
        resolve();
      }, 280);
    });
  }

  @Builder
  circleButton(icon: Resource, label: string, enabled: boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      Image(icon)
        .width(16)
        .height(16)
        .fillColor($r('app.color.ink_primary'))
    }
    .width(36)
    .height(36)
    .backgroundColor($r('app.color.bg_card'))
    .border({ width: 1, color: $r('app.color.line') })
    .opacity(enabled ? 1 : 0.35)
    .accessibilityText(label)
    .enabled(enabled)
    .onClick(action)
  }

  @Builder
  dateNumber(day: number, onPhoto: boolean) {
    Text(`${day}`)
      .fontSize(12)
      .fontWeight(FontWeight.Bold)
      .fontColor(onPhoto ? Color.White : $r('app.color.ink_secondary'))
      .fontFeature('"tnum" on')
      .padding({ left: onPhoto ? 5 : 0, right: onPhoto ? 5 : 0, top: onPhoto ? 2 : 0, bottom: onPhoto ? 2 : 0 })
      .backgroundColor(onPhoto ? 'rgba(20,16,14,0.68)' : Color.Transparent)
      .borderRadius(6)
  }

  @Builder
  dayCell(cell: DayCell) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!cell.inMonth) {
        Blank().backgroundColor(Color.Transparent)
      } else if (cell.clip) {
        Stack() {
          ThumbImage({ path: this.thumbPath(cell.clip.date) })
        }
        .width('100%')
        .height('100%')
        this.dateNumber(cell.dayOfMonth, true)
      } else if (cell.isToday) {
        Column({ space: 2 }) {
          Image($r('app.media.ic_shell_plus'))
            .width(22)
            .height(22)
            .fillColor($r('app.color.accent_text'))
          Text('今天')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.bg_card'))
        .border({ width: 1.5, color: $r('app.color.accent_strong'), style: BorderStyle.Dashed })
      } else {
        Blank().backgroundColor(cell.isFuture ? $r('app.color.cal_future') : $r('app.color.cal_empty'))
        Stack({ alignContent: Alignment.TopStart }) {
          this.dateNumber(cell.dayOfMonth, false)
        }
        .width('100%')
        .height('100%')
        .padding(6)
      }
    }
    .width(this.cellWidth())
    .height(this.cellHeight())
    .borderRadius(12)
    .clip(true)
    .onClick(() => {
      if (!cell.inMonth || cell.isFuture) {
        return;
      }
      if (cell.clip) {
        this.previewDate = cell.key;
        this.sheet = 'preview';
      } else {
        this.pickDate = cell.key;
        this.sheet = 'source';
      }
    })
  }

  /**
   * 格子的 ForEach key 必须带上当天记录的状态：只按日期做 key 时，入库 / 删除 / 替换后
   * key 没变，GridItem 不会重建，格子会停在「今天 ＋」的旧样子（翻月回来才恢复）。
   */
  private cellKey(cell: DayCell): string {
    if (cell.clip) {
      return `${cell.key}#${cell.clip.updatedAt}`;
    }
    return `${cell.key}#${cell.isToday ? 'today' : cell.isFuture ? 'future' : 'empty'}`;
  }

  private thumbPath(date: string): string {
    const project = this.project();
    const context = this.store.context;
    if (!project || !context) {
      return '';
    }
    return ClipFiles.thumbPath(context, project.id, date);
  }

  @Builder
  calendarBody() {
    Column() {
      // 顶栏：项目本切换胶囊 + 快捷合成
      Row() {
        Row({ space: 6 }) {
          Image($r('app.media.ic_shell_film'))
            .width(18)
            .height(18)
            .fillColor($r('app.color.ink_primary'))
          Text(this.project()?.name ?? '时光一秒')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
            .maxLines(1)
            .constraintSize({ maxWidth: 180 })
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Image($r('app.media.ic_shell_chevron_down'))
            .width(16)
            .height(16)
            .fillColor($r('app.color.ink_secondary'))
        }
        .height(44)
        .padding({ left: 14, right: 12 })
        .backgroundColor($r('app.color.bg_card'))
        .border({ width: 1, color: $r('app.color.line') })
        .borderRadius(22)
        .accessibilityText('切换项目本')
        .onClick(() => {
          this.sheet = 'projects';
        })
        Blank()
        if (this.streak() >= 2) {
          Text(`连续 ${this.streak()} 天`)
            .fontSize(Type.caption)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
            .fontFeature('"tnum" on')
        }
      }
      .width('100%')
      .padding({ left: this.gutter(), right: this.gutter(), top: 8 })

      // 月份切换 + 本月进度
      Row({ space: 6 }) {
        this.circleButton($r('app.media.ic_shell_back'), '上一个月', true, () => this.shiftMonth(-1))
        Text(Formats.monthTitle(Formats.parseKey(this.store.viewMonthKey)))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .fontFeature('"tnum" on')
          .padding({ left: 2, right: 2 })
        this.circleButton($r('app.media.ic_shell_chevron_right'), '下一个月', !this.isCurrentMonth(),
          () => this.shiftMonth(1))
        Blank()
        // 右侧只放一个胶囊，两个并排在窄屏上会溢出：翻到别的月份时，「回到今天」顶替本月统计
        if (!this.isCurrentMonth()) {
          Button('回到今天')
            .height(28)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(14)
            .onClick(() => this.store.jumpToToday())
        } else {
          Text(`本月已记 ${recordedInMonth(this.store.clips, this.store.viewMonthKey)} / ${elapsedDaysInMonth(this.store.viewMonthKey, this.todayKey())} 天`)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_text'))
            .fontFeature('"tnum" on')
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(12)
        }
      }
      .width('100%')
      .padding({ left: this.gutter(), right: this.gutter(), top: 12, bottom: 10 })

      // 星期表头
      Row() {
        ForEach(['一', '二', '三', '四', '五', '六', '日'], (label: string) => {
          Text(label)
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
        }, (label: string) => label)
      }
      .width(this.gridWidth())

      Scroll(this.scroller) {
        Column() {
          Grid() {
            ForEach(this.cells(), (cell: DayCell) => {
              GridItem() {
                this.dayCell(cell)
              }
            }, (cell: DayCell) => this.cellKey(cell))
          }
          .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr')
          .columnsGap(6)
          .rowsGap(6)
          .width(this.gridWidth())
          .height(this.gridHeight())

        }
        .width('100%')
        .padding({ top: Space.xs, bottom: 112 })
        .alignItems(HorizontalAlign.Center)
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  quickBar() {
    Row({ space: Space.m }) {
      Text(this.quickTitle())
        .fontSize(Type.title)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_primary'))
        .layoutWeight(1)
        .maxLines(1)
      Button(this.todayDone() ? '预览' : '记 1 秒')
        .height(Control.buttonSmall)
        .padding({ left: Space.xl, right: Space.xl })
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .backgroundColor($r('app.color.accent_strong'))
        .borderRadius(Control.buttonSmall / 2)
        .onClick(() => this.onTodayAction())
    }
    .width('100%')
    .padding({ left: Space.l, right: Space.s, top: Space.s, bottom: Space.s })
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(Radius.card)
    .shadow({ radius: 16, color: '#1433291F', offsetY: 6 })
  }

  private quickTitle(): string {
    if (this.todayDone()) {
      return '今日已记录';
    }
    return `记录今天 · ${Formats.dayTitle(new Date())}`;
  }

  private streak(): number {
    return streakCount(this.store.clips, this.todayKey());
  }

  private todayDone(): boolean {
    return this.store.clipOn(this.todayKey()) !== null;
  }

  @Builder
  emptyState() {
    Column() {
      Text('时光一秒')
        .fontSize(Type.h1)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
        .padding({ left: this.gutter(), right: this.gutter(), top: Space.m })
      Column() {
        EmptyState({
          title: '选一本，开始记今天的 1 秒',
          actions: this.templates(),
          onAction: (index: number) => {
            const actions = this.templates();
            this.createFromTemplate(actions[index].title);
          }
        }) {
          this.miniMonth()
        }
      }
      .layoutWeight(1)
      .width('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
  }

  /** 空状态的主图：本月格子示意——空白格、已记格、今天（虚线）各一。 */
  @Builder
  miniMonth() {
    Column({ space: Space.s / 2 + 2 }) {
      ForEach([0, 1, 2], (row: number) => {
        Row({ space: Space.s / 2 + 2 }) {
          ForEach([0, 1, 2, 3, 4, 5, 6], (col: number) => {
            Column()
              .width(30)
              .height(36)
              .borderRadius(10)
              .backgroundColor(this.miniFill(row, col))
              .border({
                width: row === 2 && col === 4 ? 1.5 : 0,
                color: $r('app.color.accent_strong'),
                style: BorderStyle.Dashed
              })
          }, (col: number) => `${row}-${col}`)
        }
      }, (row: number) => `${row}`)
    }
    .accessibilityLevel('no')
  }

  /** 示例格里：今天用虚线框（白底），另外几天用浅橙表示已记录，其余是空格样式。 */
  private miniFill(row: number, col: number): ResourceColor {
    if (row === 2 && col === 4) {
      return $r('app.color.bg_card');
    }
    if ((row === 0 && col === 2) || (row === 1 && col === 5) || (row === 2 && col === 1)) {
      return $r('app.color.accent_soft');
    }
    return $r('app.color.cal_empty');
  }

  private templates(): QuickAction[] {
    const actions: QuickAction[] = [
      { title: `${new Date().getFullYear() + 1} 每一天`, subtitle: '' },
      { title: '宝宝成长', subtitle: '' },
      { title: '猫咪日常', subtitle: '' },
      { title: '健身蜕变', subtitle: '' }
    ];
    return actions;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.store.ready && this.store.projects.length === 0) {
        this.emptyState()
      } else {
        this.calendarBody()
        Column() {
          this.quickBar()
        }
        .width('100%')
        .padding({ left: this.gutter(), right: this.gutter(), bottom: 12 })
      }
      ConfirmDialog({
        show: this.confirmDelete,
        title: '删除这一天的记录？',
        message: '这一天的 1 秒切片和缩略图会从本机删除，且无法恢复。',
        confirmLabel: '删除',
        danger: true,
        onConfirm: async () => {
          const date = this.previewDate;
          this.confirmDelete = false;
          await this.store.deleteClip(date);
          ToastQueue.show('已删除');
        },
        onCancel: () => {
          this.confirmDelete = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
    .bindSheet(this.sheet !== '', this.sheetContent(), this.sheetOptions())
  }

  /** 面板参数随内容变化：选素材面板用自己的标题栏（要带日期），其余用系统标题栏。 */
  private sheetOptions(): SheetOptions {
    const isSource = this.sheet === 'source';
    const options: SheetOptions = {
      detents: isSource ? [SheetSize.FIT_CONTENT, SheetSize.MEDIUM] : [SheetSize.FIT_CONTENT, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      showClose: !isSource,
      dragBar: isSource,
      backgroundColor: $r('app.color.bg_primary'),
      onWillDismiss: (action: DismissSheetAction) => {
        this.sheet = '';
        action.dismiss();
      }
    };
    if (this.sheet === 'projects') {
      options.title = { title: '我的项目本' };
    } else if (this.sheet === 'preview') {
      options.title = { title: `${Formats.dayTitle(Formats.parseKey(this.previewDate))} 的 1 秒` };
    } else if (this.sheet === 'pro') {
      options.title = { title: 'Pro' };
    }
    return options;
  }

  @Builder
  sheetContent() {
    if (this.sheet === 'projects') {
      this.ProjectSheet()
    } else if (this.sheet === 'source') {
      this.sourceSheet()
    } else if (this.sheet === 'preview') {
      this.previewSheet()
    } else if (this.sheet === 'pro') {
      this.proGateSheet()
    }
  }

  @Builder
  ProjectSheet() {
    ProjectSheet({
      onDismiss: () => {
        this.sheet = '';
      },
      onNeedPro: () => {
        this.switchSheet('pro', '无限项目本');
      }
    })
  }

  @Builder
  sourceSheet() {
    SourceSheet({
      date: this.pickDate,
      dayTitle: Formats.dayTitle(Formats.parseKey(this.pickDate)),
      clipDurationLabel: Formats.durationLabel(this.project()?.clipDurationMs ?? 1000),
      onDismiss: () => {
        this.sheet = '';
      }
    })
  }

  @Builder
  previewSheet() {
    DailyPreviewSheet({
      date: this.previewDate,
      onDismiss: () => {
        this.sheet = '';
      },
      onReplace: (date: string) => {
        this.pickDate = date;
        this.switchSheet('source');
      },
      onDelete: (date: string) => {
        this.previewDate = date;
        this.sheet = '';
        setTimeout(() => {
          this.confirmDelete = true;
        }, 280);
      }
    })
  }

  @Builder
  proGateSheet() {
    ProGateSheet({
      title: this.proGateTitle,
      highlight: '解锁后可用，一次买断永久使用',
      onUnlock: () => {
        this.sheet = '';
        setTimeout(() => {
          this.getUIContext().getRouter().pushUrl({ url: 'pages/ProPage' });
        }, 200);
      }
    })
  }
}
