import { ProBadge } from './ProBadge';
import { Control, Radius, Space, Type } from '../Layout';

/** 分组小标题（caption 字号，次要文字色）。 */
@ComponentV2
export struct SectionTitle {
  @Param text: string = '';
  @Param inset: number = 16;

  build() {
    Text(this.text)
      .fontSize(Type.caption)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')
      .padding({ left: this.inset, right: this.inset, top: Space.xl, bottom: Space.s })
      .accessibilityLevel('no')
  }
}

/** 设置分组卡片：圆角 20 的卡片底，内容由调用方用 SettingsRow 填充。 */
@ComponentV2
export struct SettingsGroup {
  @BuilderParam content: () => void = this.emptyContent;
  @Param inset: number = 16;

  @Builder
  emptyContent() {
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .padding({ left: this.inset, right: this.inset })
    .backgroundColor($r('app.color.bg_card'))
    .borderRadius(Radius.card)
  }
}

/**
 * 设置行：标题 + 副标题，右侧三选一——数值文字、开关、箭头。
 * 行高不小于 48，整行可点；标记 Pro 的行在标题右侧带金色角标。
 */
@ComponentV2
export struct SettingsRow {
  @Param title: string = '';
  @Param subtitle: string = '';
  /** 行首图标：能用一个图形说清的入口就不再配副标题 */
  @Param icon: Resource | null = null;
  @Param valueText: string = '';
  @Param showArrow: boolean = false;
  @Param showToggle: boolean = false;
  @Param toggleOn: boolean = false;
  @Local toggleState: boolean = false;
  @Param isPro: boolean = false;
  /** 危险操作：标题变红，不带箭头 */
  @Param danger: boolean = false;
  @Param rowEnabled: boolean = true;
  @Param isLast: boolean = false;
  /** 返回的 Promise 完成后开关才与 toggleOn 对齐：处理失败时自动拨回原位。 */
  @Event onToggle: (on: boolean) => Promise<void> = () => Promise.resolve();
  @Event onRowClick: () => void = () => {};

  aboutToAppear(): void {
    this.toggleState = this.toggleOn;
  }

  @Monitor('toggleOn')
  onToggleParamChanged(): void {
    this.toggleState = this.toggleOn;
  }

  build() {
    Row({ space: Space.m }) {
      if (this.icon) {
        Image(this.icon)
          .width(Control.icon)
          .height(Control.icon)
          .fillColor($r('app.color.ink_secondary'))
          .accessibilityLevel('no')
      }
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(this.title)
            .fontSize(Type.title)
            .fontColor(this.danger ? $r('app.color.danger') : $r('app.color.ink_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.isPro) {
            ProBadge()
          }
        }
        if (this.subtitle) {
          Text(this.subtitle)
            .fontSize(Type.caption)
            .lineHeight(17)
            .fontColor($r('app.color.ink_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.showToggle) {
        Toggle({ type: ToggleType.Switch, isOn: this.toggleState!! })
          .selectedColor($r('app.color.accent_strong'))
          .enabled(this.rowEnabled)
          .accessibilityText(this.title)
          .onChange(async (on: boolean) => {
            await this.onToggle(on);
            // 以父级状态为准：授权被拒、登记失败时开关拨回原位
            this.toggleState = this.toggleOn;
          })
      } else if (this.valueText) {
        Text(this.valueText)
          .fontSize(14)
          .fontColor($r('app.color.ink_secondary'))
          .maxLines(1)
          .flexShrink(1)
      }

      if (this.showArrow) {
        Image($r('app.media.ic_shell_chevron_right'))
          .width(16)
          .height(16)
          .fillColor($r('app.color.ink_secondary'))
          .accessibilityLevel('no')
      }
    }
    .width('100%')
    .constraintSize({ minHeight: Control.row })
    .padding({ top: Space.s, bottom: Space.s })
    .border({ width: { bottom: this.isLast ? 0 : 0.6 }, color: $r('app.color.line') })
    .opacity(this.rowEnabled ? 1 : 0.5)
    .onClick(() => {
      if (this.rowEnabled) {
        this.onRowClick();
      }
    })
  }
}
