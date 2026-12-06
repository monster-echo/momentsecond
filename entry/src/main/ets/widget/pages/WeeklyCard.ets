const weeklyStorage = new LocalStorage();

interface WeekDotEntry {
  date: string;
  label: string;
  done: boolean;
  isToday: boolean;
}

const DEFAULT_WEEK_DOTS: WeekDotEntry[] = [
  { date: 'd0', label: '一', done: false, isToday: false },
  { date: 'd1', label: '二', done: false, isToday: false },
  { date: 'd2', label: '三', done: false, isToday: false },
  { date: 'd3', label: '四', done: false, isToday: false },
  { date: 'd4', label: '五', done: false, isToday: false },
  { date: 'd5', label: '六', done: false, isToday: false },
  { date: 'd6', label: '日', done: false, isToday: true }
];

/**
 * 「近七天打卡」2×4 桌面服务卡片：
 * 展示项目名称、连续打卡天数、近 7 天打卡圆点指示器、最新缩略图与一键记录快捷按钮。
 */
@Entry(weeklyStorage)
@Component
struct WeeklyCard {
  @LocalStorageProp('projectName') projectName: string = '时光一秒';
  @LocalStorageProp('todayDone') todayDone: boolean = false;
  @LocalStorageProp('streak') streak: number = 0;
  @LocalStorageProp('yearCount') yearCount: number = 0;
  @LocalStorageProp('dayTitle') dayTitle: string = '';
  @LocalStorageProp('hasThumb') hasThumb: boolean = false;
  @LocalStorageProp('weekDays') weekDays: WeekDotEntry[] = DEFAULT_WEEK_DOTS;

  private dots(): WeekDotEntry[] {
    return this.weekDays && this.weekDays.length === 7 ? this.weekDays : DEFAULT_WEEK_DOTS;
  }

  @Builder
  dotItem(item: WeekDotEntry) {
    Column({ space: 4 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(22)
          .height(22)
          .borderRadius(11)
          .backgroundColor(item.done ? '#B54A1A' : '#F3E9DC')
          .border({
            width: item.isToday && !item.done ? 1.5 : 0,
            color: '#A64114',
            style: BorderStyle.Dashed
          })
        if (item.done) {
          Text('✓')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
        }
      }
      .width(22)
      .height(22)

      Text(item.label)
        .fontSize(11)
        .fontWeight(item.isToday ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(item.isToday ? '#A64114' : '#6E5B49')
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Row({ space: 14 }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(this.projectName)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#33291F')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 132 })
          Text(this.streak > 0 ? `连续 ${this.streak} 天` : `本年 ${this.yearCount} 天`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor('#A64114')
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor('#1AFF7A45')
        }
        .width('100%')

        Row({ space: 2 }) {
          ForEach(this.dots(), (item: WeekDotEntry) => {
            this.dotItem(item)
          }, (item: WeekDotEntry) => `${item.date}_${item.done ? '1' : '0'}`)
        }
        .width('100%')

        Row({ space: 8 }) {
          Text(this.todayDone ? `${this.dayTitle} 已归档` : '记录今天的 1 秒')
            .fontSize(12)
            .fontColor('#6E5B49')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(this.todayDone ? '回看' : '记 1 秒')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor('#B54A1A')
        }
        .width('100%')
      }
      .layoutWeight(1)
      .height('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(HorizontalAlign.Start)

      if (this.hasThumb) {
        Stack() {
          Image('memory://thumb')
            .width(84)
            .height('100%')
            .objectFit(ImageFit.Cover)
            .borderRadius(16)
        }
        .width(84)
        .height('100%')
        .backgroundColor('#F3E9DC')
        .borderRadius(16)
        .clip(true)
      }
    }
    .width('100%')
    .height('100%')
    .padding(14)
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
