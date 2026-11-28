import { ModalOverlay } from '../components/ModalOverlay';

/** 首启隐私弹窗的文案，由各 App 按自己的信息处理情况填写。 */
export interface PrivacyConsentText {
  appName: string;
  tagline: string;
  points: string[];
}

/**
 * 首启隐私协议同意弹窗（审核要求：政策全文可点击查看，同意按钮独立且默认不勾选）。
 */
@ComponentV2
export struct PrivacyConsentDialog {
  @Param show: boolean = false;
  @Param text: PrivacyConsentText = { appName: '', tagline: '', points: [] };
  @BuilderParam logo: () => void = this.emptyLogo;
  @Event onAccept: () => void = () => {};
  @Event onDecline: () => void = () => {};
  @Event onOpenDoc: (docType: string) => void = () => {};

  @Builder
  emptyLogo() {
  }

  build() {
    ModalOverlay({
      show: this.show,
      onClose: () => {}
    }) {
      Column({ space: 16 }) {
        Row({ space: 12 }) {
          this.logo()
          Column({ space: 2 }) {
            Text(`欢迎使用${this.text.appName}`)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink_primary'))
            Text(this.text.tagline)
              .fontSize(12)
              .fontColor($r('app.color.ink_secondary'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        Column({ space: 10 }) {
          Text('隐私与权限说明')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink_primary'))
          ForEach(this.text.points, (point: string, index: number) => {
            Text(`${index + 1}. ${point}`)
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.ink_secondary'))
              .width('100%')
          }, (point: string) => point)
          Text() {
            Span('点击阅读并同意 ')
            Span('《用户协议》')
              .fontColor($r('app.color.accent_text'))
              .onClick(() => this.onOpenDoc('agreement'))
            Span(' 与 ')
            Span('《隐私政策》')
              .fontColor($r('app.color.accent_text'))
              .onClick(() => this.onOpenDoc('privacy'))
          }
          .fontSize(13)
          .lineHeight(20)
          .fontColor($r('app.color.ink_secondary'))
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(14)
        .backgroundColor($r('app.color.bg_primary'))
        .alignItems(HorizontalAlign.Start)

        Row({ space: 12 }) {
          Button('暂不使用')
            .layoutWeight(1)
            .height(44)
            .fontSize(15)
            .fontColor($r('app.color.ink_secondary'))
            .backgroundColor($r('app.color.bg_primary'))
            .borderRadius(14)
            .onClick(() => this.onDecline())
          Button('同意并继续')
            .layoutWeight(1)
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.accent_strong'))
            .borderRadius(14)
            .onClick(() => this.onAccept())
        }
        .width('100%')
      }
      .width('100%')
    }
  }
}
