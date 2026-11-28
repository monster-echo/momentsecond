import { util } from '@kit.ArkTS';
import { AppTopBar, LegalBlock, LegalDocView, PageShell, parseLegalMarkdown } from 'core-shell';
import { LegalDocParams } from '../common/Types';

/**
 * 法务全文：隐私政策 / 用户协议 / 开源许可。
 * 正文随包内置（resources/rawfile/legal/*.md），不依赖网络，也不跳浏览器。
 */
@Entry
@ComponentV2
struct LegalDocPage {
  @Local docType: string = 'privacy';
  @Local blocks: LegalBlock[] = [];

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as LegalDocParams | undefined;
    if (params && params.docType) {
      this.docType = params.docType;
    }
    this.blocks = this.loadBlocks();
  }

  onBackPress(): boolean {
    this.getUIContext().getRouter().back();
    return true;
  }

  private title(): string {
    return this.docType === 'agreement' ? '用户协议' : this.docType === 'licenses' ? '开源许可' : '隐私政策';
  }

  private loadBlocks(): LegalBlock[] {
    const name = this.docType === 'agreement' ? 'legal/terms.md'
      : this.docType === 'licenses' ? 'legal/licenses.md' : 'legal/privacy.md';
    try {
      const raw = getContext(this).resourceManager.getRawFileContentSync(name);
      const text = util.TextDecoder.create('utf-8').decodeToString(raw);
      return parseLegalMarkdown(text);
    } catch (_e) {
      const fallback: LegalBlock[] = [{ kind: 'p', text: '文本缺失，请更新到最新版本。' }];
      return fallback;
    }
  }

  build() {
    Column() {
      AppTopBar({
        title: this.title(),
        subtitle: '时光一秒',
        showBack: true,
        onBack: () => this.getUIContext().getRouter().back()
      })
      PageShell({ maxWidth: 760 }) {
        Scroll() {
          Column() {
            LegalDocView({ blocks: this.blocks })
            Blank().height(40)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 20, right: 20, top: 12 })
        }
        .width('100%')
        .height('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_primary'))
  }
}
