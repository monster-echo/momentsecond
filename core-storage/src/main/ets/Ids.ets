import { util } from '@kit.ArkTS';

/** 标识与日期小工具：全系列 App 共用，不依赖任何业务类型。 */
export class Ids {
  /** 32 位小写 UUID（去掉连字符），适合做文件名与数据库主键。 */
  static newId(): string {
    return util.generateRandomUUID(true).replace(/-/g, '');
  }
}

export class Dates {
  /** 本地时区的 YYYY-MM-DD。 */
  static keyOf(date: Date): string {
    const m = (date.getMonth() + 1).toString().padStart(2, '0');
    const d = date.getDate().toString().padStart(2, '0');
    return `${date.getFullYear()}-${m}-${d}`;
  }

  static todayKey(now: Date = new Date()): string {
    return Dates.keyOf(now);
  }

  /** YYYY-MM-DD → 本地时区当天 0 点；格式不对返回 null。 */
  static parseKey(key: string): Date | null {
    const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(key);
    if (!match) {
      return null;
    }
    const year = Number(match[1]);
    const month = Number(match[2]);
    const day = Number(match[3]);
    if (month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    return new Date(year, month - 1, day);
  }

  static addDays(date: Date, days: number): Date {
    const out = new Date(date.getTime());
    out.setDate(out.getDate() + days);
    return out;
  }

  /** b - a 的整天数（按本地 0 点计算）。 */
  static daysBetween(a: Date, b: Date): number {
    const ua = new Date(a.getFullYear(), a.getMonth(), a.getDate()).getTime();
    const ub = new Date(b.getFullYear(), b.getMonth(), b.getDate()).getTime();
    return Math.round((ub - ua) / 86400000);
  }

  /** 周一 = 0 … 周日 = 6，和日历网格的第一列对齐。 */
  static weekdayIndex(date: Date): number {
    return (date.getDay() + 6) % 7;
  }

  static daysInMonth(year: number, month1Based: number): number {
    return new Date(year, month1Based, 0).getDate();
  }
}
