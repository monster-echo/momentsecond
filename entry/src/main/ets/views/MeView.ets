import { bundleManager, Want, common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  ConfirmDialog,
  Control,
  ModalOverlay,
  Radius,
  SectionTitle,
  SettingsGroup,
  SettingsRow,
  Space,
  SymbolIcon,
  ToastQueue,
  Type
} from 'core-shell';
import { Colors } from '../common/Colors';
import { AppConstants } from '../common/Constants';
import { Formats } from '../common/Formats';
import { WebDavConfig } from '../model/SyncProtocol';
import { AppStore, ProPrice } from '../services/AppStore';
import { BackupPreview, BackupService } from '../services/BackupService';
import { ClipFiles } from '../services/ClipFiles';
import { WebDavSync } from '../services/WebDavSync';
import { ProGateSheet } from '../components/ProGateSheet';

/** Tab 3：我的 / 设置、本地备份与可选 WebDAV 日记云同步。 */
@ComponentV2
export struct MeView {
  @Local store: AppStore = AppStore.getInstance();
  @Local webdav: WebDavSync = WebDavSync.getInstance();
  @Local appVersion: string = AppConstants.APP_VERSION;
  @Local restorePreview: BackupPreview | null = null;
  @Local confirmOverwriteRestore: boolean = false;
  /** 当前打开的半屏面板：'' / pro。 */
  @Local sheet: string = '';
  @Local showClearCache: boolean = false;
  @Local working: boolean = false;
  @Local davUrl: string = '';
  @Local davUser: string = '';
  @Local davPass: string = '';
  @Local davTesting: boolean = false;

  aboutToAppear(): void {
    this.appVersion = this.resolveBundleVersion();
    this.webdav.ensureLoaded(this.store);
    this.davUrl = this.webdav.config.url;
    this.davUser = this.webdav.config.username;
    this.davPass = this.webdav.config.password;
    if (!this.store.isPro && !this.store.proPriceKnown) {
      this.store.queryProPrice(this.abilityContext()).then((_price: ProPrice) => {
      }).catch(() => {
      });
    }
  }

  private resolveBundleVersion(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return info.versionName || AppConstants.APP_VERSION;
    } catch (_e) {
      return AppConstants.APP_VERSION;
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

  private canImport(): boolean {
    const preview = this.restorePreview;
    if (!preview) {
      return false;
    }
    const exists = this.store.projects.some((p) => p.id === preview.manifest.project.id);
    return exists || this.store.canAddProject();
  }

  private requestOverwriteRestore(): void {
    const preview = this.restorePreview;
    if (!preview || this.working) {
      return;
    }
    if (!this.canImport()) {
      this.closeRestore();
      setTimeout(() => {
        this.sheet = 'pro';
      }, 180);
      return;
    }
    this.confirmOverwriteRestore = true;
  }

  private applyRestore(overwrite: boolean): void {
    const preview = this.restorePreview;
    if (!preview || this.working) {
      return;
    }
    if (!this.canImport()) {
      this.closeRestore();
      setTimeout(() => {
        this.sheet = 'pro';
      }, 180);
      return;
    }
    this.confirmOverwriteRestore = false;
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

  private currentDavDraft(): WebDavConfig {
    return {
      enabled: this.davUrl.trim().length > 0,
      url: this.davUrl.trim(),
      username: this.davUser.trim(),
      password: this.davPass,
      lastSyncAt: this.webdav.config.lastSyncAt,
      lastStatus: this.webdav.config.lastStatus
    };
  }

  private async testWebDav(): Promise<void> {
    if (this.davTesting || this.webdav.syncing) {
      return;
    }
    const cfg = this.currentDavDraft();
    this.webdav.saveConfig(this.store, cfg);
    this.davTesting = true;
    const res = await this.webdav.testConnection(cfg);
    this.davTesting = false;
    ToastQueue.show(res.message);
  }

  private async syncWebDavNow(): Promise<void> {
    if (this.davTesting || this.webdav.syncing) {
      return;
    }
    const cfg = this.currentDavDraft();
    this.webdav.saveConfig(this.store, cfg);
    const res = await this.webdav.syncNow(this.store);
    ToastQueue.show(res.message);
  }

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
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, AppConstants.SUPPORT_EMAIL);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        ToastQueue.show(`已复制邮箱：${AppConstants.SUPPORT_EMAIL}`);
      }).catch(() => {
        ToastQueue.show(`联系邮箱：${AppConstants.SUPPORT_EMAIL}`);
      });
    } catch (_e) {
      ToastQueue.show(`联系邮箱：${AppConstants.SUPPORT_EMAIL}`);
    }
    const req: Want = {
      action: 'ohos.want.action.sendToData',
      uri: `mailto:${AppConstants.SUPPORT_EMAIL}?subject=` + encodeURIComponent('时光一秒 反馈')
    };
    this.abilityContext().startAbility(req).catch(() => {
      // 模拟器或未安装邮件客户端时已复制剪贴板兜底
    });
  }

  /** 清晰区分当前项目本已记天数与全部项目本沙盒总占用。 */
  private storageLabel(): string {
    const curDays = this.store.clips.length;
    const allDays = this.store.totalRecordedDays();
    const totalSize = Formats.bytes(this.store.storageBytes);
    if (this.store.projects.length > 1) {
      return `当前本 ${curDays} 天（共 ${allDays} 天）· 总占用 ${totalSize}`;
    }
    return `当前本 ${curDays} 天 · 总占用 ${totalSize}`;
  }

  @Builder
  proCard() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Text(this.store.isPro ? '已解锁 Pro' : '解锁 Pro')
          .fontSize(Type.h3)
          .fontWeight(FontWeight.Bold)
          .fontColor(Colors.proCardTitle)
          .layoutWeight(1)
        SymbolIcon({ symbol: $r('sys.symbol.wand_and_stars'), iconSize: 26, color: Colors.proCardIcon })
      }
      .width('100%')
      Text(this.store.isPro
        ? '无限项目本 · 4K 无水印 · 全部角标与配乐 · 1.5s–3s'
        : '无限项目本 · 4K 无水印 · 胶片角标 · 1.5s / 2s / 3s')
        .fontSize(Type.caption)
        .lineHeight(18)
        .fontColor(Colors.proCardSub)
        .width('100%')
      if (!this.store.isPro) {
        Row({ space: Space.s }) {
          Text(this.store.proPriceKnown ? this.store.proPrice : '一次买断')
            .fontSize(Type.title)
            .fontWeight(FontWeight.Bold)
            .fontColor(Colors.proCardTitle)
          if (this.store.proPriceKnown) {
            Text('永久')
              .fontSize(Type.caption)
              .fontColor(Colors.proCardSub)
          }
        }
        .width('100%')
        .margin({ top: Space.xs })
      }
    }
    .width('100%')
    .padding(Space.l)
    .borderRadius(Radius.card)
    .linearGradient({ angle: 135, colors: [[Colors.proCardStart, 0], [Colors.proCardEnd, 1]] })
    .alignItems(HorizontalAlign.Start)
    .margin({ bottom: Space.m })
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
    .height(48)
    .margin({ top: Space.xs })
    .onClick((): void => { this.store.meSection = ''; })
    .accessibilityText('返回我的')
  }

  @Builder
  webDavGroup() {
    SectionTitle({ text: 'WebDAV 日记云同步（可选）' })
    SettingsGroup() {
      Column({ space: 10 }) {
        Text('仅同步项目本与每日文字日记元数据（心情、标签、备注），视频切片保留在本地。')
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')

        TextInput({ text: this.davUrl, placeholder: 'https://dav.jianguoyun.com/dav/moment/' })
          .height(46)
          .width('100%')
          .fontSize(14)
          .fontColor($r('app.color.ink_primary'))
          .placeholderColor($r('app.color.ink_secondary'))
          .caretColor($r('app.color.accent'))
          .backgroundColor($r('app.color.bg_primary'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.field_border') })
          .onChange((val: string) => {
            this.davUrl = val;
          })

        TextInput({ text: this.davUser, placeholder: 'WebDAV 账号（选填）' })
          .height(46)
          .width('100%')
          .fontSize(14)
          .fontColor($r('app.color.ink_primary'))
          .placeholderColor($r('app.color.ink_secondary'))
          .caretColor($r('app.color.accent'))
          .backgroundColor($r('app.color.bg_primary'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.field_border') })
          .onChange((val: string) => {
            this.davUser = val;
          })

        TextInput({ text: this.davPass, placeholder: '应用专用密码（选填）' })
          .type(InputType.Password)
          .height(46)
          .width('100%')
          .fontSize(14)
          .fontColor($r('app.color.ink_primary'))
          .placeholderColor($r('app.color.ink_secondary'))
          .caretColor($r('app.color.accent'))
          .backgroundColor($r('app.color.bg_primary'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.field_border') })
          .onChange((val: string) => {
            this.davPass = val;
          })

        Row({ space: 10 }) {
          Button(this.davTesting ? '测试中…' : '测试连接')
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(14)
            .enabled(!this.davTesting && !this.webdav.syncing)
            .onClick(() => {
              this.testWebDav();
            })

          Button(this.webdav.syncing ? '同步中…' : '立即同步日记')
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent_solid'))
            .borderRadius(14)
            .enabled(!this.davTesting && !this.webdav.syncing)
            .onClick(() => {
              this.syncWebDavNow();
            })
        }
        .width('100%')

        if (this.webdav.config.lastStatus) {
          Text(this.webdav.config.lastStatus)
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.ink_secondary'))
            .width('100%')
        }
      }
      .width('100%')
      .padding({ top: 14, bottom: 14 })
    }
  }

  @Builder
  sectionView() {
    Column({ space: 4 }) {
      if (this.store.meSection === 'appearance') {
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
      } else if (this.store.meSection === 'data') {
        this.sectionHeader('数据')
        SectionTitle({ text: '存储' })
        SettingsGroup() {
          SettingsRow({ title: '本机存储', icon: $r('sys.symbol.film'), valueText: this.storageLabel() })
          SettingsRow({ title: '清理预览与临时文件', icon: $r('sys.symbol.trash'), valueText: Formats.bytes(ClipFiles.cacheBytes(this.store.requireContext())), showArrow: true, isLast: true, onRowClick: () => { this.showClearCache = true; } })
        }
        SectionTitle({ text: '整本 ZIP 备份' })
        SettingsGroup() {
          SettingsRow({ title: '备份导出', icon: $r('sys.symbol.arrow_up_to_line'), showArrow: true, onRowClick: () => { this.exportBackup(); } })
          SettingsRow({ title: '从备份恢复', icon: $r('sys.symbol.arrow_down_to_line'), showArrow: true, isLast: true, onRowClick: () => { this.pickRestore(); } })
        }
        this.webDavGroup()
      } else {
        this.sectionHeader('关于')
        SettingsGroup() {
          if (AppConstants.APP_GALLERY_ID) {
            SettingsRow({ title: '给个好评', icon: $r('sys.symbol.star'), showArrow: true, onRowClick: () => { this.rate(); } })
          }
          SettingsRow({ title: '联系我们', icon: $r('sys.symbol.envelope'), valueText: AppConstants.SUPPORT_EMAIL, showArrow: true, onRowClick: () => this.contact() })
          SettingsRow({ title: '隐私政策', icon: $r('sys.symbol.lock_shield'), showArrow: true, onRowClick: () => this.openPage('pages/LegalDocPage', 'privacy') })
          SettingsRow({ title: '用户协议', icon: $r('sys.symbol.doc_plaintext'), showArrow: true, onRowClick: () => this.openPage('pages/LegalDocPage', 'agreement') })
          SettingsRow({ title: '许可声明', icon: $r('sys.symbol.doc_plaintext'), showArrow: true, onRowClick: () => this.openPage('pages/LegalDocPage', 'licenses') })
          SettingsRow({ title: '版本', valueText: `v${this.appVersion}`, isLast: true })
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
          if (this.store.meSection === '') {
            Text('我的')
              .fontSize(Type.h1)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink_primary'))
              .width('100%')
              .padding({ top: Space.m, bottom: Space.l })
            this.proCard()

            SettingsGroup() {
              SettingsRow({ title: '外观', icon: $r('sys.symbol.paintpalette'), showArrow: true,
                onRowClick: (): void => { this.store.meSection = 'appearance'; } })
              SettingsRow({ title: '数据', icon: $r('sys.symbol.archivebox'), showArrow: true,
                onRowClick: (): void => { this.store.meSection = 'data'; } })
              SettingsRow({ title: '关于', icon: $r('sys.symbol.info_circle'), showArrow: true, isLast: true,
                onRowClick: (): void => { this.store.meSection = 'about'; } })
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
        show: this.restorePreview !== null && !this.confirmOverwriteRestore,
        onClose: () => this.closeRestore()
      }) {
        this.restoreSheet()
      }

      ConfirmDialog({
        show: this.confirmOverwriteRestore,
        title: '确认整本覆盖？',
        message: '将先清空目标项目本在本机的全部视频切片与微日记，再用备份包内容替换，此操作无法撤销。',
        confirmLabel: '确认覆盖',
        danger: true,
        onConfirm: () => {
          this.applyRestore(true);
        },
        onCancel: () => {
          this.confirmOverwriteRestore = false;
        }
      })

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

  private closeRestore(): void {
    this.confirmOverwriteRestore = false;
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
          Button('合并缺失日期')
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
            .backgroundColor($r('app.color.danger_solid'))
            .borderRadius(14)
            .onClick(() => this.requestOverwriteRestore())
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
      priceText: this.store.proPriceKnown ? this.store.proPrice : '',
      onUnlock: () => {
        this.sheet = '';
        setTimeout(() => this.openPage('pages/ProPage'), 200);
      }
    })
  }
}
