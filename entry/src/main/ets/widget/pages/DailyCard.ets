const storage = new LocalStorage();

/**
 * 「今日一秒」2×2 服务卡片：今天是否已记录 + 连续天数 + 最近一帧缩略图。
 * 数据全部来自主进程写入的 FormBindingData，卡片自身不取数；点整卡回到应用直接开始记录。
 * 背景与文字色写死（不随深浅色切换）：必须在任何壁纸上都可读。
 */
@Entry(storage)
@Component
struct DailyCard {
  @LocalStorageProp('projectName') projectName: string = '时光一秒';
  @LocalStorageProp('todayDone') todayDone: boolean = false;
  @LocalStorageProp('streak') streak: number = 0;
  @LocalStorageProp('dayTitle') dayTitle: string = '';
  @LocalStorageProp('hasThumb') hasThumb: boolean = false;

  @State preferMemory: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column({ space: 6 }) {
        Text(this.projectName)
          .fontSize(12)
          .fontColor('#7E6B57')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: 10 }) {
          Column({ space: 6 }) {
            Text(this.todayDone ? '今天已记录' : '今天还没记录')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#33291F')
              .maxLines(1)
            Text(`连续 ${this.streak} 天`)
              .fontSize(13)
              .fontColor(this.streak > 0 ? '#B54A1A' : '#7E6B57')
            Text(this.todayDone ? `${this.dayTitle} 的一秒已存好` : '点一下，记录今天的 1 秒')
              .fontSize(12)
              .fontColor('#7E6B57')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Center)

          if (this.hasThumb) {
            Stack() {
              Image('memory://thumb')
                .width(64)
                .height(64)
                .objectFit(ImageFit.Cover)
                .borderRadius(14)
            }
            .width(64)
            .height(64)
            .backgroundColor('#F3E9DC')
            .borderRadius(14)
            .clip(true)
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .padding(14)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#FBF4EC')
    .borderRadius(24)
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: {
          action: 'record'
        }
      });
    })
  }
}
