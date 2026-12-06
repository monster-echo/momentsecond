import { AppConstants } from './Constants';
import {
  ArchiveQuality,
  AspectRatio,
  DailyClip,
  DateRange,
  ExportOptions,
  ExportQuality,
  FrameSize
} from './Types';
import { monthRangeFor, yearRangeFor } from '../model/JournalLogic';

/** 画幅 → 各档位分辨率，以及免费 / Pro 的档位规则。 */
export class Formats {
  static frameSize(aspect: AspectRatio, quality: ArchiveQuality): FrameSize {
    // 长边 / 短边：1080P 档是 1920 × 1080，4K 档是 3840 × 2160；方形取短边
    const longSide = quality === '4k' ? 3840 : 1920;
    const shortSide = quality === '4k' ? 2160 : 1080;
    if (aspect === '16:9') {
      const size: FrameSize = { width: longSide, height: Math.round(longSide * 9 / 16 / 2) * 2 };
      return size;
    }
    if (aspect === '9:16') {
      const size: FrameSize = { width: Math.round(shortSide / 2) * 2, height: longSide };
      return size;
    }
    const size: FrameSize = { width: shortSide, height: shortSide };
    return size;
  }

  static exportSize(aspect: AspectRatio, quality: ExportQuality): FrameSize {
    const base: FrameSize = Formats.frameSize(aspect, quality === '720p' ? '1080p' : (quality as ArchiveQuality));
    if (quality !== '720p') {
      return base;
    }
    const scale = 2 / 3;
    const size: FrameSize = {
      width: Math.round(base.width * scale / 2) * 2,
      height: Math.round(base.height * scale / 2) * 2
    };
    return size;
  }

  /** 照片解码长边上限：给 Ken Burns 留出约 2 倍余量。 */
  static photoLongSideLimit(quality: ArchiveQuality): number {
    return quality === '4k' ? 3840 : 2160;
  }

  static aspectLabel(aspect: AspectRatio): string {
    if (aspect === '16:9') {
      return '16:9 横屏';
    }
    if (aspect === '1:1') {
      return '1:1 方形';
    }
    return '9:16 竖屏';
  }

  /** 可选的单段时长（毫秒）：免费 0.5s / 1.0s，Pro 另有 1.5s / 2.0s / 3.0s。 */
  static clipDurations(isPro: boolean): number[] {
    return isPro ? AppConstants.ALL_CLIP_DURATIONS.slice() : AppConstants.FREE_CLIP_DURATIONS.slice();
  }

  static durationLabel(ms: number): string {
    return `${(ms / 1000).toFixed(1)}s`;
  }

  static qualityLabel(quality: ExportQuality): string {
    return quality === '4k' ? '4K' : quality.toUpperCase();
  }

  static dateKey(date: Date): string {
    const m = (date.getMonth() + 1).toString().padStart(2, '0');
    const d = date.getDate().toString().padStart(2, '0');
    return `${date.getFullYear()}-${m}-${d}`;
  }

  /** YYYY-MM-DD → 本地 0 点。 */
  static parseKey(key: string): Date {
    const parts = key.split('-');
    return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]));
  }

  static monthStart(date: Date): Date {
    return new Date(date.getFullYear(), date.getMonth(), 1);
  }

  static addDays(date: Date, days: number): Date {
    const out = new Date(date.getTime());
    out.setDate(out.getDate() + days);
    return out;
  }

  /** b - a 的整天数。 */
  static daysBetween(a: Date, b: Date): number {
    const ua = new Date(a.getFullYear(), a.getMonth(), a.getDate()).getTime();
    const ub = new Date(b.getFullYear(), b.getMonth(), b.getDate()).getTime();
    return Math.round((ub - ua) / 86400000);
  }

  static monthTitle(date: Date): string {
    return `${date.getFullYear()}年 ${date.getMonth() + 1}月`;
  }

  /** 11月28日 */
  static dayTitle(date: Date): string {
    return `${date.getMonth() + 1}月${date.getDate()}日`;
  }

  /** 2026.11.28 */
  static stampDate(key: string): string {
    return key.replace(/-/g, '.');
  }

  /** 00:04.2 */
  static clock(ms: number): string {
    const total = Math.max(0, ms);
    const minutes = Math.floor(total / 60000);
    const seconds = Math.floor((total % 60000) / 1000);
    const tenth = Math.floor((total % 1000) / 100);
    return `${minutes.toString().padStart(2, '0')}:${seconds.toString().padStart(2, '0')}.${tenth}`;
  }

  static todayKey(now: Date = new Date()): string {
    return Formats.dateKey(now);
  }

  /** 1234567 → 1.2 MB；不足 1 MB 显示 KB。 */
  static bytes(size: number): string {
    if (size < 1024 * 1024) {
      return `${Math.max(1, Math.round(size / 1024))} KB`;
    }
    if (size < 1024 * 1024 * 1024) {
      return `${(size / 1024 / 1024).toFixed(1)} MB`;
    }
    return `${(size / 1024 / 1024 / 1024).toFixed(2)} GB`;
  }

  /** 21:00 */
  static clockHM(hour: number, minute: number): string {
    return `${hour.toString().padStart(2, '0')}:${minute.toString().padStart(2, '0')}`;
  }

  /** 区间内的切片（按日期升序）。自定义区间两端都算在内。 */
  static clipsInRange(clips: DailyClip[], from: string, to: string): DailyClip[] {
    return clips.filter((c: DailyClip) => c.date >= from && c.date <= to)
      .sort((a: DailyClip, b: DailyClip) => a.date.localeCompare(b.date));
  }

  static rangeFor(options: ExportOptions, now: Date = new Date()): DateRange {
    const today = Formats.dateKey(now);
    if (options.rangeMode === 'month') {
      const mKey = options.selectedMonthKey ? options.selectedMonthKey : Formats.dateKey(Formats.monthStart(now));
      const span = monthRangeFor(mKey, today);
      return { from: span.from, to: span.to };
    }
    if (options.rangeMode === 'year') {
      const yr = options.selectedYear > 0 ? options.selectedYear : now.getFullYear();
      const span = yearRangeFor(yr, today);
      return { from: span.from, to: span.to };
    }
    const range: DateRange = { from: options.rangeFrom, to: options.rangeTo };
    return range;
  }
}
