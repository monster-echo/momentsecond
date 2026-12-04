import { Want, common } from '@kit.AbilityKit';
import { ConfirmDialog, Control, ModalOverlay, Radius, SectionTitle, SettingsGroup, SettingsRow, Space, SymbolIcon, ToastQueue, Type } from 'core-shell';
import { AppConstants } from '../common/Constants';
import { Formats } from '../common/Formats';
import { AppStore, ProPrice } from '../services/AppStore';
import { BackupPreview, BackupService } from '../services/BackupService';
import { ClipFiles } from '../services/ClipFiles';
import { ProGateSheet } from '../components/ProGateSheet';

/** Tab 3：我的 / 设置与本地备份。设置项的顺序遵循全系列统一的设置页结构。 */
@ComponentV2
export struct MeView {
  @Local section: string = '';
  @Local store: AppStore = AppStore.getInstance();
  @Local priceText: string = '';
  @Local priceKnown: boolean = false;
  @Local restorePreview: BackupPreview | null = null;
  /** 当前打开的半屏面板：'' / restore / pro。 */
  @Local sheet: string = '';
  @Local showClearCache: boolean = false;
  @Local working: boolean = false;

  aboutToAppear(): void {
    if (!this.store.isPro && this.priceText === '') {
      this.store.queryProPrice(this.abilityContext()).then((price: ProPrice) => {
        this.priceText = price.priceText;
        this.priceKnown = price.known;
      }).catch(() => {
      });
    }
  }

  private themeKeys(): string[] {
    return ['system', 'light', 'dark'];
  }

  private themeLabels(): string[] {
    return ['跟随系统', '浅色', '深色'];
  }

  private themeOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (const label of this.themeLabels()) {
      options.push({ value: label });
    }
    return options;
  }

  private themeIndex(): number {
    const index = this.themeKeys().indexOf(this.store.themeMode);
    return index >= 0 ? index : 0;
  }

  private abilityContext(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private openPage(url: string, docType: string = ''): void {
    this.getUIContext().getRouter().pushUrl({ url: url, params: { docType: docType } });
  }

  private async exportBackup(): Promise<void> {
    const project = this.store.currentProject();
    if (!project || this.working) {
      ToastQueue.show('还没有项目本');
      return;
    }
    this.working = true;
    try {
      const ok = await BackupService.exportProject(this.store.requireContext(), project, this.store.clips);
      ToastQueue.show(ok ? '备份已导出' : '已取消');
    } catch (e) {
      ToastQueue.show(`备份失败：${this.store.describeError(e)}`);
    }
    this.working = false;
  }

  private async pickRestore(): Promise<void> {
    try {
      const preview = await BackupService.pickAndPreview(this.store.requireContext());
      if (!preview) {
        return;
      }
      this.restorePreview = preview;
    } catch (e) {
      ToastQueue.show(this.store.describeError(e));
    }
  }

  /** 合并 / 覆盖都要落在同一个项目本里；备份对应的项目本不存在且免费版已用掉名额时，先拦在 Pro 上。 */
  private canImport(): boolean {
    const preview = this.restorePreview;
    if (!preview) {
      return false;
    }
    const exists = this.store.projects.some((p) => p.id === preview.manifest.project.id);
    return exists || this.store.canAddProject();
  }

  private applyRestore(overwrite: boolean): void {
    const preview = this.restorePreview;
    if (!preview || this.working) {
      return;
    }
    if (!this.canImport()) {
      // 先收起恢复弹层（顺带清掉解压出来的临时目录），再弹付费预览
      this.closeRestore();
      setTimeout(() => {
        this.sheet = 'pro';
      }, 180);
      return;
    }
    // 先收面板再落盘：导入会重建整个 Store，弹层留到最后会被重建打断
    this.restorePreview = null;
    setTimeout(() => {
      this.runImport(preview, overwrite);
    }, 180);
  }

  private async runImport(preview: BackupPreview, overwrite: boolean): Promise<void> {
    this.working = true;
    this.store.busy = true;
    this.store.busyCancellable = false;
    this.store.progress = 0;
    this.store.busyText = overwrite ? '正在覆盖恢复…' : '正在合并备份…';
    try {
      const count = await BackupService.applyImport(this.store.requireContext(), preview, overwrite,
        (done: number, total: number) => {
          this.store.progress = total > 0 ? done / total : 0;
          this.store.busyText = `正在恢复 ${done} / ${total} 天`;
        });
      await this.store.reloadProjects();
      ToastQueue.show(`已导入 ${count} 条记录`);
    } catch (e) {
      ToastQueue.show(`恢复失败：${this.store.describeError(e)}`);
    } finally {
      this.store.busy = false;
      this.store.busyCancellable = true;
      this.working = false;
      BackupService.cleanup(preview);
      this.restorePreview = null;
    }
  }

  /** 应用市场详情页需要 AGC 分配的应用 ID；为空时入口整行不渲染。 */
  private rate(): void {
    if (!AppConstants.APP_GALLERY_ID) {
      return;
    }
    const req: Want = {
      action: 'ohos.want.action.viewData',
      uri: `store://appgallery.huawei.com/app/detail?id=${AppConstants.APP_GALLERY_ID}`
    };
    this.abilityContext().startAbility(req).catch(() => {
      ToastQueue.show('暂不可用');
    });
  }

  private contact(): void {
    const req: Want = {
      action: 'ohos.want.action.sendToData',
      uri: `mailto:${AppConstants.SUPPORT_EMAIL}?subject=` + encodeURIComponent('时光一秒 反馈')
    };
    this.abilityContext().startAbility(req).catch(() => {
      ToastQueue.show(`请联系 ${AppConstants.SUPPORT_EMAIL}`);
    });
  }

  private storageLabel(): string {
    return `${this.store.clips.length} 天 · ${Formats.bytes(this.store.storageBytes)}`;
  }

  @Builder
  proCard() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(this.store.isPro ? '已解锁 Pro' : '解锁 Pro')
          .fontSize(Type.h3)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F7E6C4')
          .layoutWeight(1)
        SymbolIcon({ symbol: $r('sys.symbol.wand_and_stars'), iconSize: 26, color: '#E8B54A' })
      }
      .width('100%')
      Text(this.store.isPro
        ? '无限项目本 · 4K 无水印 · 全部时间戳 · 本机配乐'
        : '无限项目本 · 4K 无水印 · 胶片时间戳 · 1.5s / 2s')
        .fontSize(Type.caption)
        .lineHeight(18)
        .fontColor('rgba(247,230,196,0.88)')
        .width('100%')
      if (!this.store.isPro) {
        Row({ space: Space.s }) {
          // 商店价未知时只说买断方式，不展示写死的价格
          Text(this.priceKnown ? this.priceText : '一次买断')
            .fontSize(Type.title)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F7E6C4')
          if (this.priceKnown) {
            Text('永久')
              .fontSize(Type.caption)
              .fontColor('rgba(247,230,196,0.7)')
          }
        }
        .width('100%')
        .margin({ top: Space.xs })
      }
    }
    .width('100%')
    .padding(Space.l)
    .borderRadius(Radius.card)
    .linearGradient({ angle: 135, colors: [['#3B2F23', 0], ['#5A4530', 1]] })
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      if (!this.store.isPro) {
        this.openPage('pages/ProPage');
      }
    })
  }

  @Builder
  sectionHeader(title: string) {
    Row({ space: 6 }) {
      SymbolIcon({ symbol: $r('sys.symbol.chevron_left'), iconSize: 20, color: $r('app.color.ink_primary') })
      Text(title).fontSize(Type.h3).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
    }
    .width('100%')
    .height(44)
    .onClick((): void => { this.section = ''; })
    .accessibilityText('返回我的')
  }

  @Builder
  sectionView() {
    Column({ space: 4 }) {
      if (this.section === 'appearance') {
        this.sectionHeader('外观')
        SectionTitle({ text: '偏好' })
        SettingsGroup() {
          Row({ space: Space.m }) {
            Text('外观').fontSize(Type.title).fontColor($r('app.color.ink_primary')).layoutWeight(1)
            Select(this.themeOptions()).selected(this.themeIndex()).value(this.themeLabels()[this.themeIndex()])
              .font({ size: Type.body }).fontColor($r('app.color.ink_secondary'))
              .selectedOptionFontColor($r('app.color.accent_text')).selectedOptionBgColor($r('app.color.accent_soft'))
              .optionFont({ size: Type.body }).optionBgColor($r('app.color.bg_card')).menuBackgroundColor($r('app.color.bg_card'))
              .backgroundColor(Color.Transparent)
              .onSelect((index: number) => { this.store.setThemeMode(this.themeKeys()[index]); })
          }.width('100%').constraintSize({ minHeight: Control.row })
        }
        SectionTitle({ text: '提醒' })
        SettingsGroup() {
          SettingsRow({ title: '每日打卡提醒', icon: $r('sys.symbol.bell'), showToggle: true, toggleOn: this.store.reminderEnabled,
            isLast: !this.store.reminderEnabled,
            onToggle: async (on: boolean) => {
              const message = await this.store.setReminder(on, this.store.reminderHour, this.store.reminderMinute);
              if (message) ToastQueue.show(message);
            } })
          if (this.store.reminderEnabled) {
            SettingsRow({ title: '提醒时间', valueText: Formats.clockHM(this.store.reminderHour, this.store.reminderMinute), showArrow: true, isLast: true,
              onRowClick: () => {
                TimePickerDialog.show({ selected: new Date(2000, 0, 1, this.store.reminderHour, this.store.reminderMinute), useMilitaryTime: true,
                  onAccept: (value: TimePickerResult) => { this.store.setReminder(true, value.hour, value.minute).then((message: string) => { if (message) ToastQueue.show(message); }); } });
              } })
          }
        }
      } else if (this.section === 'data') {
        this.sectionHeader('数据')
        SectionTitle({ text: '存储' })
        SettingsGroup() {
          SettingsRow({ title: '切片占用', icon: $r('sys.symbol.film'), valueText: this.storageLabel() })
          SettingsRow({ title: '清理预览与临时文件', icon: $r('sys.symbol.trash'), valueText: Formats.bytes(ClipFiles.cacheBytes(this.store.requireContext())), showArrow: true, isLast: true, onRowClick: () => { this.showClearCache = true; } })
        }
        SectionTitle({ text: '数据' })
        SettingsGroup() {
          SettingsRow({ title: '备份导出', icon: $r('sys.symbol.arrow_up_to_line'), showArrow: true, onRowClick: () => { this.exportBackup(); } })
          SettingsRow({ title: '从备份恢复', icon: $r('sys.symbol.arrow_down_to_line'), showArrow: true, isLast: true, onRowClick: () => { this.pickRestore(); } })
        }
      } else {
        this.sectionHeader('关于')
        SettingsGroup() {
          if (AppConstants.APP_GALLERY_ID) {
            SettingsRow({ title: '给个好评', icon: $r('sys.symbol.star'), showArrow: true, onRowClick: () => { this.rate(); } })
          }
          SettingsRow({ title: '联系我们', icon: $r('sys.symbol.envelope'), showArrow: true, onRowClick: () => this.contact() })
          SettingsRow({ title: '隐私政策', icon: $r('sys.symbol.lock_shield'), showArrow: true, onRowClick: () => this.openPage('pages/LegalDocPage', 'privacy') })
          SettingsRow({ title: '用户协议', icon: $r('sys.symbol.doc_plaintext'), showArrow: true, onRowClick: () => this.openPage('pages/LegalDocPage', 'agreement') })
          SettingsRow({ title: '许可声明', icon: $r('sys.symbol.doc_plaintext'), showArrow: true, onRowClick: () => this.openPage('pages/LegalDocPage', 'licenses') })
          SettingsRow({ title: '版本', valueText: `v${AppConstants.APP_VERSION}`, isLast: true })
        }
      }
      Blank().height(32)
    }
    .width('100%')
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: 4 }) {
          Text('我的')
            .fontSize(Type.h1)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_primary'))
            .width('100%')
            .padding({ top: Space.m, bottom: Space.l })
          this.proCard()

          if (this.section === '') {
            SettingsGroup() {
              SettingsRow({ title: '外观', icon: $r('sys.symbol.paintpalette'), showArrow: true,
                onRowClick: (): void => { this.section = 'appearance'; } })
              SettingsRow({ title: '数据', icon: $r('sys.symbol.archivebox'), showArrow: true,
                onRowClick: (): void => { this.section = 'data'; } })
              SettingsRow({ title: '关于', icon: $r('sys.symbol.info_circle'), showArrow: true, isLast: true,
                onRowClick: (): void => { this.section = 'about'; } })
            }
            Blank().height(32)
          } else {
            this.sectionView()
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      ModalOverlay({
        show: this.restorePreview !== null,
        onClose: () => this.closeRestore()
      }) {
        this.restoreSheet()
      }

      ConfirmDialog({
        show: this.showClearCache,
        title: '清理临时文件？',
        message: '只清理预览与临时成片，已归档的切片不受影响。',
        confirmLabel: '清理',
        onConfirm: () => {
          ClipFiles.clearCache(this.store.requireContext());
          this.store.refreshStorage();
          this.showClearCache = false;
          ToastQueue.show('已清理');
        },
        onCancel: () => {
          this.showClearCache = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
    .bindSheet(this.sheet !== '', this.sheetContent(), this.sheetOptions())
  }

  private sheetOptions(): SheetOptions {
    const options: SheetOptions = {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      preferType: SheetType.BOTTOM,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.bg_primary'),
      onWillDismiss: (action: DismissSheetAction) => {
        this.sheet = '';
        action.dismiss();
      }
    };
    return options;
  }

  @Builder
  sheetContent() {
    this.proGateSheet()
  }

  /** 关掉恢复预览：解压出来的临时目录一并清掉。 */
  private closeRestore(): void {
    BackupService.cleanup(this.restorePreview);
    this.restorePreview = null;
  }

  @Builder
  restoreSheet() {
    Column({ space: 14 }) {
      Text('从备份恢复')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
      if (this.restorePreview) {
        Text(`项目本「${this.restorePreview.manifest.project.name}」 · ${Formats.aspectLabel(this.restorePreview.manifest.project.aspectRatio)}`)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')
        Text(`发现 ${this.restorePreview.clipCount} 条记录、${this.restorePreview.fileCount} 个媒体文件`)
          .fontSize(13)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')
        if (!this.canImport()) {
          Text('备份对应的项目本不在本机，免费版只有 1 个项目本的名额。解锁 Pro 后可直接导入。')
            .fontSize(13)
            .lineHeight(20)
            .fontColor($r('app.color.accent_text'))
            .width('100%')
        }
        Row({ space: 12 }) {
          Button('合并')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(14)
            .onClick(() => this.applyRestore(false))
          Button('整本覆盖')
            .layoutWeight(1)
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent_strong'))
            .borderRadius(14)
            .onClick(() => this.applyRestore(true))
        }
        .width('100%')
        Text('合并只补上本机还没有的日期；覆盖会先清空这个项目本。')
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  proGateSheet() {
    ProGateSheet({
      title: '无限项目本',
      highlight: '解锁后可直接导入为新的项目本',
      priceText: this.priceKnown ? this.priceText : '',
      onUnlock: () => {
        this.sheet = '';
        setTimeout(() => this.openPage('pages/ProPage'), 200);
      }
    })
  }
}
