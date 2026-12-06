/**
 * 纯 TypeScript 日记与统计核心逻辑（零系统模块依赖，支持宿主机 Node 直接单测）。
 * 覆盖：单段时长汇算、心情/标签筛选、跨年安全的年度打卡与连续天数统计、
 * 历史月份/年份区间计算、字幕安全自动换行、Markdown 图文日记导出、
 * 相册批量补录日期解析与智能排期、那年今日与随机回忆漫游、正倒序合成与跨月章节分隔卡编排。
 */

export const JOURNAL_MOODS: string[] = ['开心', '平静', '充实', '治愈', '惊喜', '纪念'];

export const JOURNAL_TAGS: string[] = ['日常', '旅行', '美食', '家人', '萌宠', '成长'];

export const ALL_CLIP_DURATIONS_MS: number[] = [500, 1000, 1500, 2000, 3000];

export const FREE_CLIP_DURATIONS_MS: number[] = [500, 1000];

export const FREE_MAX_CLIP_DURATION_MS: number = 1000;

export interface JournalClipRecord {
  id: string;
  projectId: string;
  date: string;
  sourceType: 'video' | 'photo';
  durationMs: number;
  caption: string;
  mood: string;
  tag: string;
  mute: boolean;
  createdAt: number;
  updatedAt: number;
}

export interface JournalProjectMeta {
  id: string;
  name: string;
  aspectRatio: string;
  clipDurationMs: number;
}

export interface MonthlyHeatItem {
  month: number;
  recorded: number;
  totalDays: number;
  ratio: number;
}

export interface JournalStats {
  thisYearCount: number;
  totalCount: number;
  currentStreak: number;
  longestStreak: number;
  videoCount: number;
  photoCount: number;
  videoPercent: number;
  totalDurationMs: number;
  monthlyCounts: MonthlyHeatItem[];
}

export interface WeekDayDot {
  date: string;
  label: string;
  done: boolean;
  isToday: boolean;
}

export interface DateSpan {
  from: string;
  to: string;
}

const WEEKDAY_LABELS: string[] = ['日', '一', '二', '三', '四', '五', '六'];

export function isClipDurationAllowed(ms: number, isPro: boolean): boolean {
  if (ALL_CLIP_DURATIONS_MS.indexOf(ms) < 0) {
    return false;
  }
  return isPro || ms <= FREE_MAX_CLIP_DURATION_MS;
}

export function sanitizeClipDurationMs(ms: number, isPro: boolean, fallbackMs: number = 1000): number {
  if (ALL_CLIP_DURATIONS_MS.indexOf(ms) >= 0) {
    if (isPro || ms <= FREE_MAX_CLIP_DURATION_MS) {
      return ms;
    }
    return FREE_MAX_CLIP_DURATION_MS;
  }
  return fallbackMs > 0 ? fallbackMs : FREE_MAX_CLIP_DURATION_MS;
}

/** 有效单段时长：旧数据或未单独指定时（durationMs <= 0）回退项目默认单段时长。 */
export function resolveClipDurationMs(clipDurationMs: number, projectDurationMs: number): number {
  if (clipDurationMs > 0) {
    return clipDurationMs;
  }
  return projectDurationMs > 0 ? projectDurationMs : 1000;
}

export function sumClipsDurationMs(clips: JournalClipRecord[], projectDurationMs: number): number {
  let total = 0;
  for (let i = 0; i < clips.length; i++) {
    total += resolveClipDurationMs(clips[i].durationMs, projectDurationMs);
  }
  return total;
}

export function formatSecondsShort(totalMs: number): string {
  const secs = Math.max(0, totalMs) / 1000;
  const rounded = Math.round(secs * 10) / 10;
  return rounded % 1 === 0 ? rounded.toFixed(0) : rounded.toFixed(1);
}

export function dateKeyOf(date: Date): string {
  const m = (date.getMonth() + 1).toString().padStart(2, '0');
  const d = date.getDate().toString().padStart(2, '0');
  return `${date.getFullYear()}-${m}-${d}`;
}

export function parseDateKey(key: string): Date {
  const parts = key.split('-');
  const y = Number(parts[0]) || 2026;
  const m = (Number(parts[1]) || 1) - 1;
  const d = Number(parts[2]) || 1;
  return new Date(y, m, d);
}

export function monthStartOf(date: Date): Date {
  return new Date(date.getFullYear(), date.getMonth(), 1);
}

export function addDaysTo(date: Date, days: number): Date {
  const out = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  out.setDate(out.getDate() + days);
  return out;
}

export function daysInYearMonth(year: number, month1Based: number): number {
  return new Date(year, month1Based, 0).getDate();
}

export function weekdayLabelOf(key: string): string {
  const d = parseDateKey(key);
  return `周${WEEKDAY_LABELS[d.getDay()]}`;
}

export function streakCountOf(dates: string[], todayKey: string): number {
  const recorded = new Set<string>(dates);
  let cursor = parseDateKey(todayKey);
  if (!recorded.has(todayKey)) {
    cursor = addDaysTo(cursor, -1);
    if (!recorded.has(dateKeyOf(cursor))) {
      return 0;
    }
  }
  let streak = 0;
  while (recorded.has(dateKeyOf(cursor))) {
    streak += 1;
    cursor = addDaysTo(cursor, -1);
  }
  return streak;
}

export function longestStreakOf(dates: string[]): number {
  if (dates.length === 0) {
    return 0;
  }
  const unique = Array.from(new Set<string>(dates)).sort();
  let best = 1;
  let current = 1;
  for (let i = 1; i < unique.length; i++) {
    const prevNext = dateKeyOf(addDaysTo(parseDateKey(unique[i - 1]), 1));
    if (unique[i] === prevNext) {
      current += 1;
      if (current > best) {
        best = current;
      }
    } else {
      current = 1;
    }
  }
  return best;
}

export function elapsedDaysInMonthCount(monthKey: string, todayKey: string): number {
  const first = monthStartOf(parseDateKey(monthKey));
  const total = daysInYearMonth(first.getFullYear(), first.getMonth() + 1);
  const ymPrefix = `${first.getFullYear()}-${(first.getMonth() + 1).toString().padStart(2, '0')}`;
  if (todayKey.startsWith(ymPrefix)) {
    return Number(todayKey.substring(8, 10));
  }
  return dateKeyOf(first) > todayKey ? 0 : total;
}

export function recordedInMonthCount(dates: string[], monthKey: string): number {
  const first = monthStartOf(parseDateKey(monthKey));
  const prefix = `${first.getFullYear()}-${(first.getMonth() + 1).toString().padStart(2, '0')}-`;
  let count = 0;
  for (let i = 0; i < dates.length; i++) {
    if (dates[i].startsWith(prefix)) {
      count += 1;
    }
  }
  return count;
}

/**
 * 年度「本年已记」天数：严格限定在 todayKey 所在年份（`YYYY-` 前缀）且不晚于今天，
 * 修复旧版未校验年份前缀导致往年切片被误计入本年的跨年统计缺陷。
 */
export function recordedThisYearCount(dates: string[], todayKey: string): number {
  if (todayKey.length < 5) {
    return 0;
  }
  const yearPrefix = todayKey.substring(0, 5);
  let count = 0;
  for (let i = 0; i < dates.length; i++) {
    const d = dates[i];
    if (d.startsWith(yearPrefix) && d <= todayKey) {
      count += 1;
    }
  }
  return count;
}

export function buildJournalStats(
  clips: JournalClipRecord[],
  todayKey: string,
  projectDurationMs: number
): JournalStats {
  const dates: string[] = [];
  let videoCount = 0;
  let photoCount = 0;
  for (let i = 0; i < clips.length; i++) {
    dates.push(clips[i].date);
    if (clips[i].sourceType === 'photo') {
      photoCount += 1;
    } else {
      videoCount += 1;
    }
  }
  const year = Number(todayKey.substring(0, 4)) || new Date().getFullYear();
  const monthly: MonthlyHeatItem[] = [];
  for (let m = 1; m <= 12; m++) {
    const prefix = `${year}-${m.toString().padStart(2, '0')}-`;
    let rec = 0;
    for (let i = 0; i < dates.length; i++) {
      if (dates[i].startsWith(prefix)) {
        rec += 1;
      }
    }
    const totalDays = daysInYearMonth(year, m);
    monthly.push({
      month: m,
      recorded: rec,
      totalDays: totalDays,
      ratio: totalDays > 0 ? Math.min(1, rec / totalDays) : 0
    });
  }
  const total = clips.length;
  const videoPercent = total > 0 ? Math.round((videoCount / total) * 100) : 0;
  return {
    thisYearCount: recordedThisYearCount(dates, todayKey),
    totalCount: total,
    currentStreak: streakCountOf(dates, todayKey),
    longestStreak: longestStreakOf(dates),
    videoCount: videoCount,
    photoCount: photoCount,
    videoPercent: videoPercent,
    totalDurationMs: sumClipsDurationMs(clips, projectDurationMs),
    monthlyCounts: monthly
  };
}

/** 最近 7 天（含今天，从 6 天前到今天顺排）打卡点位，供 2×4 桌面服务卡片展示。 */
export function recentSevenDayDots(dates: string[], todayKey: string): WeekDayDot[] {
  const set = new Set<string>(dates);
  const today = parseDateKey(todayKey);
  const out: WeekDayDot[] = [];
  for (let offset = -6; offset <= 0; offset++) {
    const d = addDaysTo(today, offset);
    const key = dateKeyOf(d);
    out.push({
      date: key,
      label: WEEKDAY_LABELS[d.getDay()],
      done: set.has(key),
      isToday: offset === 0
    });
  }
  return out;
}

/** 按关键词、心情、标签筛选切片，支持升序（合成）与降序（时间轴）。 */
export function filterJournalClips<T extends JournalClipRecord>(
  clips: T[],
  query: string,
  mood: string,
  tag: string,
  descending: boolean = true
): T[] {
  const q = query.trim().toLowerCase();
  const out: T[] = [];
  for (let i = 0; i < clips.length; i++) {
    const c = clips[i];
    if (mood && c.mood !== mood) {
      continue;
    }
    if (tag && c.tag !== tag) {
      continue;
    }
    if (q) {
      const hay = `${c.date} ${c.caption} ${c.mood} ${c.tag}`.toLowerCase();
      if (hay.indexOf(q) < 0) {
        continue;
      }
    }
    out.push(c);
  }
  out.sort((a: T, b: T): number => descending ? b.date.localeCompare(a.date) : a.date.localeCompare(b.date));
  return out;
}

/** 提取已记录过的月份（`YYYY-MM-01`，始终包含当月，按时间倒序）。 */
export function availableRecordedMonths(dates: string[], todayKey: string): string[] {
  const curMonth = `${todayKey.substring(0, 7)}-01`;
  const set = new Set<string>([curMonth]);
  for (let i = 0; i < dates.length; i++) {
    if (dates[i].length >= 7) {
      set.add(`${dates[i].substring(0, 7)}-01`);
    }
  }
  return Array.from(set).sort((a: string, b: string): number => b.localeCompare(a));
}

/** 提取已记录过的年份（始终包含当年，按年份倒序）。 */
export function availableRecordedYears(dates: string[], todayKey: string): number[] {
  const curYear = Number(todayKey.substring(0, 4)) || new Date().getFullYear();
  const set = new Set<number>([curYear]);
  for (let i = 0; i < dates.length; i++) {
    const y = Number(dates[i].substring(0, 4));
    if (y >= 1970 && y <= 2100) {
      set.add(y);
    }
  }
  return Array.from(set).sort((a: number, b: number): number => b - a);
}

/** 指定月份的起止区间：当月截到今天，历史月份取整月。 */
export function monthRangeFor(monthKey: string, todayKey: string): DateSpan {
  const first = monthStartOf(parseDateKey(monthKey));
  const y = first.getFullYear();
  const m = first.getMonth() + 1;
  const from = `${y}-${m.toString().padStart(2, '0')}-01`;
  const lastDay = daysInYearMonth(y, m);
  const fullTo = `${y}-${m.toString().padStart(2, '0')}-${lastDay.toString().padStart(2, '0')}`;
  return {
    from: from,
    to: fullTo > todayKey ? todayKey : fullTo
  };
}

/** 指定年份的起止区间：当年截到今天，历史年份取整年。 */
export function yearRangeFor(year: number, todayKey: string): DateSpan {
  const from = `${year}-01-01`;
  const fullTo = `${year}-12-31`;
  return {
    from: from,
    to: fullTo > todayKey ? todayKey : fullTo
  };
}

/** 角标/字幕外框的最大允许像素宽度：严格 <= frameWidth - 64，保证左右至少各留 32px 安全边距。 */
export function maxOverlayBoxWidth(frameWidth: number): number {
  const sideMargin = Math.max(32, Math.round(frameWidth * 0.045));
  return Math.max(120, Math.min(frameWidth - 64, frameWidth - sideMargin * 2));
}

/**
 * 将长备注按测量宽度自动拆行，最多保留 `maxLines` 行，超出时在末行尾部安全截断并补 `…`。
 * 保证每一行的测量宽度都 <= maxWidth。
 */
export function wrapCaptionLines(
  text: string,
  maxWidth: number,
  measure: (segment: string) => number,
  maxLines: number = 2
): string[] {
  const cleaned = text.replace(/\r?\n+/g, ' ').replace(/\s+/g, ' ').trim();
  if (!cleaned || maxWidth <= 0 || maxLines <= 0) {
    return [];
  }
  const chars = Array.from(cleaned);
  const lines: string[] = [];
  let cursor = 0;

  while (cursor < chars.length && lines.length < maxLines) {
    const isLastAllowedLine = lines.length === maxLines - 1;
    let current = '';
    let nextIdx = cursor;

    while (nextIdx < chars.length) {
      const candidate = current + chars[nextIdx];
      if (measure(candidate) <= maxWidth || current.length === 0) {
        current = candidate;
        nextIdx += 1;
        if (measure(current) > maxWidth) {
          break;
        }
      } else {
        break;
      }
    }

    // 跳过行首多余空格
    if (nextIdx < chars.length && chars[nextIdx] === ' ') {
      nextIdx += 1;
    }

    if (isLastAllowedLine && nextIdx < chars.length) {
      // 需要省略号：回退末尾字符直到 `${trimmed}…` 严格不超宽
      const ellipsis = '…';
      let fitted = current.trimEnd();
      const fittedChars = Array.from(fitted);
      while (fittedChars.length > 1 && measure(fittedChars.join('') + ellipsis) > maxWidth) {
        fittedChars.pop();
      }
      fitted = fittedChars.join('').trimEnd() + ellipsis;
      lines.push(fitted);
      break;
    }

    lines.push(current.trimEnd());
    cursor = nextIdx;
  }

  return lines;
}

/** 生成项目的完整 Markdown 图文日记文本。 */
export function formatJournalMarkdown(
  project: JournalProjectMeta,
  clips: JournalClipRecord[],
  todayKey: string
): string {
  const stats = buildJournalStats(clips, todayKey, project.clipDurationMs);
  const sorted = clips.slice().sort((a: JournalClipRecord, b: JournalClipRecord): number =>
    b.date.localeCompare(a.date));

  const lines: string[] = [];
  lines.push(`# ${project.name} · 时光日记`);
  lines.push('');
  lines.push(`- 导出日期：${todayKey}`);
  lines.push(`- 画幅规格：${project.aspectRatio} · 默认单段 ${(project.clipDurationMs / 1000).toFixed(1)}s`);
  lines.push(`- 累计记录：${stats.totalCount} 天（本年 ${stats.thisYearCount} 天 · 合计时长 ${formatSecondsShort(stats.totalDurationMs)} 秒）`);
  lines.push(`- 打卡连击：当前连续 ${stats.currentStreak} 天 · 最长连续 ${stats.longestStreak} 天`);
  lines.push('');

  if (sorted.length === 0) {
    lines.push('_暂无已归档的每日记录。_');
    lines.push('');
    return lines.join('\n');
  }

  let currentMonth = '';
  for (let i = 0; i < sorted.length; i++) {
    const c = sorted[i];
    const ym = c.date.substring(0, 7);
    if (ym !== currentMonth) {
      currentMonth = ym;
      const parts = ym.split('-');
      lines.push(`## ${parts[0]} 年 ${Number(parts[1])} 月`);
      lines.push('');
    }
    const durLabel = `${(resolveClipDurationMs(c.durationMs, project.clipDurationMs) / 1000).toFixed(1)}s`;
    const typeLabel = c.sourceType === 'photo' ? '照片' : '视频';
    const badges: string[] = [`${typeLabel} ${durLabel}`];
    if (c.mood) {
      badges.push(`心情：${c.mood}`);
    }
    if (c.tag) {
      badges.push(`#${c.tag}`);
    }
    lines.push(`### ${c.date}（${weekdayLabelOf(c.date)}） · ${badges.join(' ｜ ')}`);
    if (c.caption.trim()) {
      lines.push('');
      lines.push(`> ${c.caption.trim()}`);
    }
    lines.push('');
  }
  return lines.join('\n');
}

// ---------------- 相册批量智能补录 ----------------

export type BatchConflictMode = 'smart_fill' | 'overwrite' | 'skip';

export interface BatchMediaCandidate {
  uri: string;
  sourceType: 'video' | 'photo';
  /** 文件修改时间（支持秒级或毫秒级 Unix 时间戳，未知传 0） */
  mtime: number;
  displayName?: string;
}

export interface BatchAssignedSlot {
  index: number;
  uri: string;
  displayName: string;
  sourceType: 'video' | 'photo';
  detectedDate: string;
  assignedDate: string;
  status: 'fill' | 'overwrite' | 'skip';
  reason: 'matched' | 'smart_slot' | 'overwrite' | 'skipped_conflict';
}

export interface BatchBackfillPlan {
  slots: BatchAssignedSlot[];
  activeSlots: BatchAssignedSlot[];
  fillCount: number;
  overwriteCount: number;
  skipCount: number;
  videoCount: number;
  photoCount: number;
}

export const BATCH_BACKFILL_MAX: number = 31;

const VIDEO_EXTS: string[] = ['.mp4', '.mov', '.m4v', '.mkv', '.webm', '.avi', '.3gp', '.ts'];
const PHOTO_EXTS: string[] = ['.jpg', '.jpeg', '.png', '.heic', '.heif', '.webp', '.bmp', '.gif', '.dng'];

function safeDecodeUri(raw: string): string {
  try {
    return decodeURIComponent(raw);
  } catch (_e) {
    return raw;
  }
}

/** 从相册或文件选择器 URI 提取可读文件名。 */
export function extractMediaDisplayName(uri: string): string {
  const clean = safeDecodeUri(uri).split('?')[0].split('#')[0];
  const parts = clean.split('/').filter((seg: string): boolean => seg.length > 0);
  if (parts.length === 0) {
    return '媒体素材';
  }
  return parts[parts.length - 1];
}

/** 根据 URI 路径特征与扩展名快速推断视频或照片类型；无法判断时返回 unknown。 */
export function inferMediaTypeFromUri(uri: string): 'video' | 'photo' | 'unknown' {
  const clean = safeDecodeUri(uri).split('?')[0].split('#')[0].toLowerCase();
  const base = extractMediaDisplayName(clean).toLowerCase();
  for (let i = 0; i < VIDEO_EXTS.length; i++) {
    if (base.endsWith(VIDEO_EXTS[i]) || clean.endsWith(VIDEO_EXTS[i])) {
      return 'video';
    }
  }
  for (let i = 0; i < PHOTO_EXTS.length; i++) {
    if (base.endsWith(PHOTO_EXTS[i]) || clean.endsWith(PHOTO_EXTS[i])) {
      return 'photo';
    }
  }
  if (base.startsWith('vid_') || base.startsWith('video_') || base.startsWith('screenrecord') ||
    clean.indexOf('/video/') >= 0) {
    return 'video';
  }
  if (base.startsWith('img_') || base.startsWith('photo_') || base.startsWith('screenshot') ||
    clean.indexOf('/image/') >= 0) {
    return 'photo';
  }
  return 'unknown';
}

function buildValidDateKey(year: number, month1Based: number, day: number, maxYear: number): string {
  if (year < 1990 || year > maxYear || month1Based < 1 || month1Based > 12 || day < 1) {
    return '';
  }
  const maxDay = daysInYearMonth(year, month1Based);
  if (day > maxDay) {
    return '';
  }
  return `${year}-${month1Based.toString().padStart(2, '0')}-${day.toString().padStart(2, '0')}`;
}

function parseDateTokenFromSegment(segment: string, maxYear: number): string {
  // 1. 带分隔符：YYYY-MM-DD / YYYY_MM_DD / YYYY.MM.DD
  const sepRe = /(?:^|[^0-9])(199\d|20\d{2})[-._](0[1-9]|1[0-2])[-._](0[1-9]|[12]\d|3[01])(?:$|[^0-9])/;
  const sepMatch = sepRe.exec(segment);
  if (sepMatch) {
    const found = buildValidDateKey(Number(sepMatch[1]), Number(sepMatch[2]), Number(sepMatch[3]), maxYear);
    if (found) {
      return found;
    }
  }

  // 2. 紧凑 8 位日期或 14 位相机时间戳：IMG_20261128_183012 / IMG20261128183012
  const compactRe = /(?:^|[^0-9])(199\d|20[0-3]\d)(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?:[0-2]\d[0-5]\d[0-5]\d)?(?:$|[^0-9])/;
  const compactMatch = compactRe.exec(segment);
  if (compactMatch) {
    const found = buildValidDateKey(Number(compactMatch[1]), Number(compactMatch[2]), Number(compactMatch[3]), maxYear);
    if (found) {
      return found;
    }
  }

  // 3. 13 位毫秒级时间戳（如 mmexport1732780800000 / wx_camera_1732780800000）
  const msRe = /(?:^|[^0-9])(1[0-9]{12})(?:$|[^0-9])/;
  const msMatch = msRe.exec(segment);
  if (msMatch) {
    const d = new Date(Number(msMatch[1]));
    const found = buildValidDateKey(d.getFullYear(), d.getMonth() + 1, d.getDate(), maxYear);
    if (found) {
      return found;
    }
  }

  // 4. 10 位秒级时间戳（如 HarmonyOS 媒体库路径 IMG_1732867200_001）
  const secRe = /(?:^|[^0-9])(1[3-9][0-9]{8})(?:$|[^0-9])/;
  const secMatch = secRe.exec(segment);
  if (secMatch) {
    const d = new Date(Number(secMatch[1]) * 1000);
    const found = buildValidDateKey(d.getFullYear(), d.getMonth() + 1, d.getDate(), maxYear);
    if (found) {
      return found;
    }
  }

  return '';
}

/**
 * 从 URI / 文件名或文件修改时间（秒或毫秒）智能解析拍摄日期（`YYYY-MM-DD`）。
 * 优先解析文件名里的显式日期与时间戳，其次检查父级路径段，最后回退 `mtime`。
 */
export function parseDateFromMediaHint(uriOrName: string, mtimeValue: number = 0, todayKey: string = ''): string {
  const maxYear = todayKey.length >= 4 ? (Number(todayKey.substring(0, 4)) || 2026) + 1 : 2099;
  const clean = safeDecodeUri(uriOrName).split('?')[0].split('#')[0];
  const segments = clean.split('/').filter((s: string): boolean => s.length > 0);
  for (let i = segments.length - 1; i >= 0; i--) {
    const parsed = parseDateTokenFromSegment(segments[i], maxYear);
    if (parsed) {
      return parsed;
    }
  }
  if (mtimeValue > 0) {
    const ms = mtimeValue < 100000000000 ? mtimeValue * 1000 : mtimeValue;
    const d = new Date(ms);
    const fallback = buildValidDateKey(d.getFullYear(), d.getMonth() + 1, d.getDate(), maxYear);
    if (fallback) {
      return fallback;
    }
  }
  return '';
}

/** 返回指定浏览月份内（不晚于今天）尚未占用的日期列表（升序）。 */
export function unfilledDaysInMonth(monthKey: string, todayKey: string, occupied: Set<string>): string[] {
  const span = monthRangeFor(monthKey, todayKey);
  if (span.from > todayKey) {
    return [];
  }
  const out: string[] = [];
  let cursor = parseDateKey(span.from);
  const end = parseDateKey(span.to);
  while (dateKeyOf(cursor) <= dateKeyOf(end)) {
    const k = dateKeyOf(cursor);
    if (!occupied.has(k)) {
      out.push(k);
    }
    cursor = addDaysTo(cursor, 1);
  }
  return out;
}

interface SlotCursor {
  idx: number;
}

function nextFallbackUnfilledDate(
  monthSlots: string[],
  monthSlotCursorObj: SlotCursor,
  backwardAnchorKey: string,
  occupied: Set<string>
): string {
  while (monthSlotCursorObj.idx < monthSlots.length) {
    const candidate = monthSlots[monthSlotCursorObj.idx];
    monthSlotCursorObj.idx += 1;
    if (!occupied.has(candidate)) {
      return candidate;
    }
  }
  let cursor = parseDateKey(backwardAnchorKey);
  for (let guard = 0; guard < 3660; guard++) {
    const k = dateKeyOf(cursor);
    if (!occupied.has(k)) {
      return k;
    }
    cursor = addDaysTo(cursor, -1);
  }
  return '';
}

/**
 * 为多选相册素材（最多 31 项）生成智能补录排期方案：
 * - `smart_fill`（默认推荐）：若识别出的过去/今日日期尚未占用则直接对齐原日期；
 *   若多张素材同天、日期在未来/当天导入至历史月、或目标日已有记录，则自动顺延填入当前浏览月份的未记录空位（溢出时继续向前补齐空日）。
 * - `overwrite`：优先按识别出的原日期入库并允许覆盖已有记录；同批重复日期自动顺延填入当月空位。
 * - `skip`：严格仅入库未占用的原日期，冲突项标记为 `skip`。
 */
export function planBatchBackfill(
  candidates: BatchMediaCandidate[],
  existingDates: string[],
  viewMonthKey: string,
  todayKey: string,
  mode: BatchConflictMode = 'smart_fill'
): BatchBackfillPlan {
  const limited = candidates.slice(0, BATCH_BACKFILL_MAX);
  const existingSet = new Set<string>(existingDates);
  const occupied = new Set<string>(existingDates);
  const monthPrefix = viewMonthKey.length >= 7 ? viewMonthKey.substring(0, 7) : todayKey.substring(0, 7);
  const viewingHistoricalMonth = !todayKey.startsWith(monthPrefix) && `${monthPrefix}-01` < todayKey;
  const monthSpan = monthRangeFor(`${monthPrefix}-01`, todayKey);
  const backwardAnchor = monthSpan.to <= todayKey ? monthSpan.to : todayKey;
  const monthSlots = unfilledDaysInMonth(`${monthPrefix}-01`, todayKey, occupied);
  const cursorRef: SlotCursor = { idx: 0 };

  const slots: BatchAssignedSlot[] = [];
  for (let i = 0; i < limited.length; i++) {
    const item = limited[i];
    const name = item.displayName && item.displayName.trim()
      ? item.displayName.trim()
      : extractMediaDisplayName(item.uri);
    const detected = parseDateFromMediaHint(item.uri, item.mtime, todayKey);
    const validPastOrToday = detected.length === 10 && detected <= todayKey;

    if (mode === 'overwrite') {
      if (validPastOrToday && !(viewingHistoricalMonth && detected === todayKey)) {
        const claimedEarlierInBatch = occupied.has(detected) && !existingSet.has(detected);
        if (!claimedEarlierInBatch) {
          const isOverwrite = existingSet.has(detected);
          occupied.add(detected);
          slots.push({
            index: i,
            uri: item.uri,
            displayName: name,
            sourceType: item.sourceType,
            detectedDate: detected,
            assignedDate: detected,
            status: isOverwrite ? 'overwrite' : 'fill',
            reason: isOverwrite ? 'overwrite' : 'matched'
          });
          continue;
        }
      }
      const fallback = nextFallbackUnfilledDate(monthSlots, cursorRef, backwardAnchor, occupied);
      if (fallback) {
        occupied.add(fallback);
        slots.push({
          index: i,
          uri: item.uri,
          displayName: name,
          sourceType: item.sourceType,
          detectedDate: detected,
          assignedDate: fallback,
          status: 'fill',
          reason: 'smart_slot'
        });
      } else {
        slots.push({
          index: i,
          uri: item.uri,
          displayName: name,
          sourceType: item.sourceType,
          detectedDate: detected,
          assignedDate: '',
          status: 'skip',
          reason: 'skipped_conflict'
        });
      }
      continue;
    }

    if (mode === 'skip') {
      if (validPastOrToday && !occupied.has(detected)) {
        occupied.add(detected);
        slots.push({
          index: i,
          uri: item.uri,
          displayName: name,
          sourceType: item.sourceType,
          detectedDate: detected,
          assignedDate: detected,
          status: 'fill',
          reason: 'matched'
        });
      } else {
        slots.push({
          index: i,
          uri: item.uri,
          displayName: name,
          sourceType: item.sourceType,
          detectedDate: detected,
          assignedDate: '',
          status: 'skip',
          reason: 'skipped_conflict'
        });
      }
      continue;
    }

    // smart_fill 模式：真实未占用日期优先保留（若正在浏览历史月份且素材修改时间恰好是今天，则优先填补所看历史月）
    const preferHistoricalMonthSlot = viewingHistoricalMonth && detected === todayKey;
    if (validPastOrToday && !preferHistoricalMonthSlot && !occupied.has(detected)) {
      occupied.add(detected);
      slots.push({
        index: i,
        uri: item.uri,
        displayName: name,
        sourceType: item.sourceType,
        detectedDate: detected,
        assignedDate: detected,
        status: 'fill',
        reason: 'matched'
      });
      continue;
    }

    const smartDate = nextFallbackUnfilledDate(monthSlots, cursorRef, backwardAnchor, occupied);
    if (smartDate) {
      occupied.add(smartDate);
      slots.push({
        index: i,
        uri: item.uri,
        displayName: name,
        sourceType: item.sourceType,
        detectedDate: detected,
        assignedDate: smartDate,
        status: 'fill',
        reason: 'smart_slot'
      });
    } else {
      slots.push({
        index: i,
        uri: item.uri,
        displayName: name,
        sourceType: item.sourceType,
        detectedDate: detected,
        assignedDate: '',
        status: 'skip',
        reason: 'skipped_conflict'
      });
    }
  }

  const activeSlots: BatchAssignedSlot[] = [];
  let fillCount = 0;
  let overwriteCount = 0;
  let skipCount = 0;
  let videoCount = 0;
  let photoCount = 0;
  for (let i = 0; i < slots.length; i++) {
    const s = slots[i];
    if (s.status === 'skip' || !s.assignedDate) {
      skipCount += 1;
      continue;
    }
    activeSlots.push(s);
    if (s.status === 'overwrite') {
      overwriteCount += 1;
    } else {
      fillCount += 1;
    }
    if (s.sourceType === 'photo') {
      photoCount += 1;
    } else {
      videoCount += 1;
    }
  }

  return {
    slots: slots,
    activeSlots: activeSlots,
    fillCount: fillCount,
    overwriteCount: overwriteCount,
    skipCount: skipCount,
    videoCount: videoCount,
    photoCount: photoCount
  };
}

// ---------------- 那年今日 · 回忆漫游 ----------------

export interface MemoryFlashbackItem<T extends JournalClipRecord = JournalClipRecord> {
  clip: T;
  kind: 'year_ago' | 'month_ago' | 'random';
  daysAgo: number;
  badgeLabel: string;
}

/** 两个 `YYYY-MM-DD` 日期之间的整天数差（`toKey - fromKey`，UTC 安全无夏令时偏差）。 */
export function daysBetweenKeys(fromKey: string, toKey: string): number {
  const f = fromKey.split('-');
  const t = toKey.split('-');
  const utcFrom = Date.UTC(Number(f[0]) || 2026, (Number(f[1]) || 1) - 1, Number(f[2]) || 1);
  const utcTo = Date.UTC(Number(t[0]) || 2026, (Number(t[1]) || 1) - 1, Number(t[2]) || 1);
  return Math.round((utcTo - utcFrom) / 86400000);
}

/**
 * 查找「那年今日 / 往月今日」回顾切片：
 * 1. 往年同月同日（`MM-DD` 相同且年份 < 今年）→ `N 年前的今天`
 * 2. 往月同日（`DD` 相同且年月 < 当月）→ `N 个月前的今天`
 */
export function findOnThisDayClips<T extends JournalClipRecord>(
  clips: T[],
  todayKey: string
): MemoryFlashbackItem<T>[] {
  if (todayKey.length < 10) {
    return [];
  }
  const todayYear = Number(todayKey.substring(0, 4));
  const todayMonth = Number(todayKey.substring(5, 7));
  const todayMonthDay = todayKey.substring(5, 10);
  const todayDay = todayKey.substring(8, 10);
  const todayYm = todayKey.substring(0, 7);

  const yearMatches: MemoryFlashbackItem<T>[] = [];
  const monthMatches: MemoryFlashbackItem<T>[] = [];

  for (let i = 0; i < clips.length; i++) {
    const c = clips[i];
    if (c.date.length < 10 || c.date >= todayKey) {
      continue;
    }
    const cYear = Number(c.date.substring(0, 4));
    const cMonth = Number(c.date.substring(5, 7));
    const cMonthDay = c.date.substring(5, 10);
    const cDay = c.date.substring(8, 10);
    const cYm = c.date.substring(0, 7);
    const daysAgo = Math.max(1, daysBetweenKeys(c.date, todayKey));

    if (cMonthDay === todayMonthDay && cYear < todayYear) {
      const yearsDiff = Math.max(1, todayYear - cYear);
      yearMatches.push({
        clip: c,
        kind: 'year_ago',
        daysAgo: daysAgo,
        badgeLabel: `${yearsDiff} 年前的今天`
      });
    } else if (cDay === todayDay && cYm < todayYm) {
      const monthsDiff = Math.max(1, (todayYear - cYear) * 12 + (todayMonth - cMonth));
      monthMatches.push({
        clip: c,
        kind: 'month_ago',
        daysAgo: daysAgo,
        badgeLabel: `${monthsDiff} 个月前的今天`
      });
    }
  }

  yearMatches.sort((a: MemoryFlashbackItem<T>, b: MemoryFlashbackItem<T>): number =>
    b.clip.date.localeCompare(a.clip.date));
  monthMatches.sort((a: MemoryFlashbackItem<T>, b: MemoryFlashbackItem<T>): number =>
    b.clip.date.localeCompare(a.clip.date));
  return yearMatches.concat(monthMatches);
}

/**
 * 随机漫游一段过往记忆（要求当前项目累计已记 >= 3 天）：
 * 优先从早于今天的记录中抽取，且在候选 >= 2 条时自动避开 `excludeDate`，保证连续点击不重复。
 */
export function pickRandomMemory<T extends JournalClipRecord>(
  clips: T[],
  todayKey: string,
  excludeDate: string = '',
  randomUnit?: number
): MemoryFlashbackItem<T> | null {
  if (clips.length < 3) {
    return null;
  }
  const pastClips = clips.filter((c: T): boolean => c.date < todayKey);
  const basePool = pastClips.length > 0 ? pastClips : clips.slice();
  const filteredPool = excludeDate
    ? basePool.filter((c: T): boolean => c.date !== excludeDate)
    : basePool;
  const pool = filteredPool.length > 0 ? filteredPool : basePool;
  if (pool.length === 0) {
    return null;
  }
  const sortedPool = pool.slice().sort((a: T, b: T): number => a.date.localeCompare(b.date));
  const r = typeof randomUnit === 'number' && randomUnit >= 0 && randomUnit < 1
    ? randomUnit
    : Math.random();
  const idx = Math.min(sortedPool.length - 1, Math.floor(r * sortedPool.length));
  const chosen = sortedPool[idx];
  const daysAgo = Math.max(0, daysBetweenKeys(chosen.date, todayKey));
  const badgeLabel = daysAgo <= 0 ? '今天的记忆' : `${daysAgo} 天前的记忆`;
  return {
    clip: chosen,
    kind: 'random',
    daysAgo: daysAgo,
    badgeLabel: badgeLabel
  };
}

// ---------------- 合成排序（正序 / 倒序）与跨月章节分隔卡 ----------------

export type CompileOrderMode = 'asc' | 'desc';

export const CHAPTER_DIVIDER_DURATION_MS: number = 1000;

export interface MonthChapterDivider {
  monthKey: string;
  year: number;
  month: number;
  clipCount: number;
  title: string;
  subtitle: string;
  durationMs: number;
}

export interface CompileSequenceItem<T extends JournalClipRecord = JournalClipRecord> {
  kind: 'clip' | 'divider';
  clip?: T;
  divider?: MonthChapterDivider;
}

/** 统计待合成切片跨越的不同年月（`YYYY-MM`）个数，>= 2 时可开启跨月章节分隔卡。 */
export function countDistinctMonths(clips: JournalClipRecord[]): number {
  const months = new Set<string>();
  for (let i = 0; i < clips.length; i++) {
    if (clips[i].date.length >= 7) {
      months.add(clips[i].date.substring(0, 7));
    }
  }
  return months.size;
}

/** 按 `asc`（过去→现在）或 `desc`（现在→过去）排列待合成切片。 */
export function sortClipsForCompile<T extends JournalClipRecord>(clips: T[], order: CompileOrderMode): T[] {
  return clips.slice().sort((a: T, b: T): number =>
    order === 'desc' ? b.date.localeCompare(a.date) : a.date.localeCompare(b.date));
}

/**
 * 构建合成序列：支持正序/倒序排列，并在跨越 >= 2 个月份且开启 `showMonthDividers` 时，
 * 为每个月份章节前插入 1.0s 的章节分隔卡（如 `2026 · 11月` / `18 个瞬间`）。
 */
export function buildCompileSequence<T extends JournalClipRecord>(
  clips: T[],
  order: CompileOrderMode,
  showMonthDividers: boolean,
  limit: number = 0
): CompileSequenceItem<T>[] {
  const sorted = sortClipsForCompile(clips, order);
  if (sorted.length === 0) {
    return [];
  }
  const monthCounts: Record<string, number> = {};
  const monthSet = new Set<string>();
  for (let i = 0; i < sorted.length; i++) {
    const ym = sorted[i].date.substring(0, 7);
    monthSet.add(ym);
    monthCounts[ym] = (monthCounts[ym] ?? 0) + 1;
  }
  const insertDividers = showMonthDividers && monthSet.size >= 2;
  const taken = limit > 0 ? sorted.slice(0, limit) : sorted;
  const out: CompileSequenceItem<T>[] = [];
  let currentYm = '';

  for (let i = 0; i < taken.length; i++) {
    const clip = taken[i];
    const ym = clip.date.substring(0, 7);
    if (insertDividers && ym !== currentYm) {
      currentYm = ym;
      const parts = ym.split('-');
      const yr = Number(parts[0]) || 2026;
      const mo = Number(parts[1]) || 1;
      const cnt = monthCounts[ym] ?? 1;
      out.push({
        kind: 'divider',
        divider: {
          monthKey: ym,
          year: yr,
          month: mo,
          clipCount: cnt,
          title: `${yr} · ${mo}月`,
          subtitle: `${cnt} 个瞬间`,
          durationMs: CHAPTER_DIVIDER_DURATION_MS
        }
      });
    }
    out.push({
      kind: 'clip',
      clip: clip
    });
  }
  return out;
}

/** 汇算合成序列（含切片与跨月章节分隔卡，不含片头片尾）的总时长（毫秒）。 */
export function sumCompileSequenceDurationMs<T extends JournalClipRecord>(
  sequence: CompileSequenceItem<T>[],
  projectDurationMs: number
): number {
  let total = 0;
  for (let i = 0; i < sequence.length; i++) {
    const item = sequence[i];
    if (item.kind === 'divider' && item.divider) {
      total += item.divider.durationMs;
    } else if (item.kind === 'clip' && item.clip) {
      total += resolveClipDurationMs(item.clip.durationMs, projectDurationMs);
    }
  }
  return total;
}
