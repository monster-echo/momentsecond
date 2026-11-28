/** 沙盒缩略图：有文件就显示，没有就回落到占位色块。路径用 file:// 前缀交给 Image。 */
@ComponentV2
export struct ThumbImage {
  @Param path: string = '';
  @Param radius: number = 12;

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.thumb_placeholder'))
      if (this.path) {
        Image(`file://${this.path}`)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .draggable(false)
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius(this.radius)
    .clip(true)
    .accessibilityLevel('no')
  }
}
