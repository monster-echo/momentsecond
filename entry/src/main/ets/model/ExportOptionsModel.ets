import { CompileOrder, ExportOptions, ExportQuality, FilmAudioMode, RangeMode, StampStyle } from '../common/Types';
import { Formats } from '../common/Formats';

/**
 * 合成选项的可观察模型。ExportOptions 只是普通接口，直接改它的字段界面不会刷新；
 * 页面里持有这个 @ObservedV2 类，交给服务层时再转成普通对象。
 */
@ObservedV2
export class ExportOptionsModel {
  @Trace rangeMode: RangeMode = 'month';
  @Trace selectedMonthKey: string = '';
  @Trace selectedYear: number = 2026;
  @Trace rangeFrom: string = '';
  @Trace rangeTo: string = '';
  @Trace filterMood: string = '';
  @Trace filterTag: string = '';
  @Trace order: CompileOrder = 'asc';
  @Trace showMonthDividers: boolean = false;
  @Trace quality: ExportQuality = '720p';
  @Trace stamp: StampStyle = 'none';
  @Trace showCaption: boolean = true;
  @Trace showIntro: boolean = false;
  @Trace introTitle: string = '';
  @Trace audio: FilmAudioMode = 'keep';
  @Trace originalVolume: number = 1.0;
  @Trace bgmUri: string = '';
  @Trace bgmTitle: string = '';
  @Trace bgmVolume: number = 0.6;
  @Trace withOutro: boolean = true;

  static create(now: Date = new Date()): ExportOptionsModel {
    const model = new ExportOptionsModel();
    const monthStart = Formats.dateKey(Formats.monthStart(now));
    model.selectedMonthKey = monthStart;
    model.selectedYear = now.getFullYear();
    model.rangeFrom = monthStart;
    model.rangeTo = Formats.dateKey(now);
    return model;
  }

  toOptions(): ExportOptions {
    const options: ExportOptions = {
      rangeMode: this.rangeMode,
      selectedMonthKey: this.selectedMonthKey,
      selectedYear: this.selectedYear,
      rangeFrom: this.rangeFrom,
      rangeTo: this.rangeTo,
      filterMood: this.filterMood,
      filterTag: this.filterTag,
      order: this.order,
      showMonthDividers: this.showMonthDividers,
      quality: this.quality,
      stamp: this.stamp,
      showCaption: this.showCaption,
      showIntro: this.showIntro,
      introTitle: this.introTitle,
      audio: this.audio,
      originalVolume: this.originalVolume,
      bgmUri: this.bgmUri,
      bgmTitle: this.bgmTitle,
      bgmVolume: this.bgmVolume,
      withOutro: this.withOutro
    };
    return options;
  }
}
