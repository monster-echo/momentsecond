import { DailyClip } from './Types';
import { Formats } from './Formats';
import {
  elapsedDaysInMonthCount,
  recordedInMonthCount,
  recordedThisYearCount,
  streakCountOf
} from '../model/JournalLogic';

/** 日历网格里的一个格子。不在当月的日期只用来占位对齐。 */
export interface DayCell {
  key: string;
  dayOfMonth: number;
  inMonth: boolean;
  isToday: boolean;
  isFuture: boolean;
  clip: DailyClip | null;
}

/** 到今天为止连续记录的天数：今天还没记时，从昨天往前数。 */
export function streakCount(clips: DailyClip[], todayKey: string): number {
  return streakCountOf(clips.map((c: DailyClip): string => c.date), todayKey);
}

/**
 * 生成某个月（monthKey 是当月任意一天）的 7 列网格：周一开头，前后补空格。
 */
export function buildMonthCells(monthKey: string, clips: DailyClip[], todayKey: string): DayCell[] {
  const first = Formats.monthStart(Formats.parseKey(monthKey));
  const days = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate();
  const byDate: Record<string, DailyClip> = {};
  for (const clip of clips) {
    byDate[clip.date] = clip;
  }
  const cells: DayCell[] = [];
  const leading = (first.getDay() + 6) % 7;
  for (let i = 0; i < leading; i++) {
    cells.push({ key: `lead_${i}`, dayOfMonth: 0, inMonth: false, isToday: false, isFuture: false, clip: null });
  }
  for (let day = 1; day <= days; day++) {
    const date = new Date(first.getFullYear(), first.getMonth(), day);
    const key = Formats.dateKey(date);
    cells.push({
      key: key,
      dayOfMonth: day,
      inMonth: true,
      isToday: key === todayKey,
      isFuture: key > todayKey,
      clip: byDate[key] ?? null
    });
  }
  return cells;
}

/** 本月已记 x / y 天里的 y：当前月算到今天为止，其它月是整月天数。 */
export function elapsedDaysInMonth(monthKey: string, todayKey: string): number {
  return elapsedDaysInMonthCount(monthKey, todayKey);
}

export function recordedInMonth(clips: DailyClip[], monthKey: string): number {
  return recordedInMonthCount(clips.map((c: DailyClip): string => c.date), monthKey);
}

/** 年度「本年已记」数：严格按当年（YYYY-）统计从 1 月 1 日到今天的天数。 */
export function recordedThisYear(clips: DailyClip[], todayKey: string): number {
  return recordedThisYearCount(clips.map((c: DailyClip): string => c.date), todayKey);
}
