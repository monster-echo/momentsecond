import { suite, ok, eq } from './harness';
import {
  availableRecordedMonths,
  availableRecordedYears,
  BATCH_BACKFILL_MAX,
  BatchMediaCandidate,
  buildCompileSequence,
  buildJournalStats,
  countDistinctMonths,
  daysBetweenKeys,
  elapsedDaysInMonthCount,
  extractMediaDisplayName,
  filterJournalClips,
  findOnThisDayClips,
  formatJournalMarkdown,
  formatSecondsShort,
  inferMediaTypeFromUri,
  isClipDurationAllowed,
  JournalClipRecord,
  longestStreakOf,
  maxOverlayBoxWidth,
  monthRangeFor,
  parseDateFromMediaHint,
  pickRandomMemory,
  planBatchBackfill,
  recentSevenDayDots,
  recordedInMonthCount,
  recordedThisYearCount,
  resolveClipDurationMs,
  sanitizeClipDurationMs,
  sortClipsForCompile,
  streakCountOf,
  sumClipsDurationMs,
  sumCompileSequenceDurationMs,
  unfilledDaysInMonth,
  wrapCaptionLines,
  yearRangeFor
} from '../entry/src/main/ets/model/JournalLogic';

function makeClip(
  date: string,
  durationMs: number = 0,
  sourceType: 'video' | 'photo' = 'video',
  mood: string = '',
  tag: string = '',
  caption: string = ''
): JournalClipRecord {
  return {
    id: `id_${date}`,
    projectId: 'p1',
    date: date,
    sourceType: sourceType,
    durationMs: durationMs,
    caption: caption,
    mood: mood,
    tag: tag,
    mute: false,
    createdAt: 1000,
    updatedAt: 2000
  };
}

suite('per-clip duration & pro gating', () => {
  ok(isClipDurationAllowed(500, false), '0.5s allowed for Free');
  ok(isClipDurationAllowed(1000, false), '1.0s allowed for Free');
  ok(!isClipDurationAllowed(1500, false), '1.5s gated for Free');
  ok(!isClipDurationAllowed(2000, false), '2.0s gated for Free');
  ok(!isClipDurationAllowed(3000, false), '3.0s gated for Free');
  ok(isClipDurationAllowed(3000, true), '3.0s allowed for Pro');

  eq(sanitizeClipDurationMs(500, false, 1000), 500, 'Free preserves 0.5s choice');
  eq(sanitizeClipDurationMs(3000, false, 1000), 1000, 'Free clamps 3.0s back to 1.0s');
  eq(sanitizeClipDurationMs(2000, true, 1000), 2000, 'Pro keeps 2.0s choice');

  eq(resolveClipDurationMs(0, 1500), 1500, 'legacy 0ms falls back to project default');
  eq(resolveClipDurationMs(500, 1500), 500, 'explicit per-clip duration overrides project default');

  const clips = [
    makeClip('2026-12-01', 500),
    makeClip('2026-12-02', 0),
    makeClip('2026-12-03', 3000),
    makeClip('2026-12-04', 1500)
  ];
  eq(sumClipsDurationMs(clips, 1000), 6000, 'sums mixed per-clip & fallback durations');
  eq(formatSecondsShort(6000), '6', 'integer seconds formatting');
  eq(formatSecondsShort(4500), '4.5', 'half-second formatting');
});

suite('calendar, cross-year recordedThisYear & streak stats', () => {
  const dates = [
    '2025-11-29',
    '2025-11-30',
    '2025-12-01',
    '2026-01-01',
    '2026-01-02',
    '2026-12-04',
    '2026-12-05'
  ];
  eq(recordedThisYearCount(dates, '2026-12-06'), 4, 'excludes 2025 clips when counting 2026');
  eq(streakCountOf(dates, '2026-12-06'), 2, 'counts yesterday+day-before when today not recorded yet');
  eq(streakCountOf(dates, '2026-12-08'), 0, 'streak breaks when both today and yesterday missing');
  eq(longestStreakOf(dates), 3, 'finds 3-day streak across Nov 29 - Dec 1, 2025');
  eq(recordedInMonthCount(dates, '2026-12-01'), 2, 'recorded days in Dec 2026');
  eq(elapsedDaysInMonthCount('2026-12-01', '2026-12-06'), 6, 'elapsed days in current month');
  eq(elapsedDaysInMonthCount('2026-11-01', '2026-12-06'), 30, 'elapsed days in past month');

  const clips = [
    makeClip('2025-12-31', 1000, 'photo', '纪念', '家人', '跨年夜'),
    makeClip('2026-12-05', 1500, 'video', '开心', '旅行', '海边日落'),
    makeClip('2026-12-06', 500, 'video', '治愈', '萌宠', '小猫打哈欠')
  ];
  const stats = buildJournalStats(clips, '2026-12-06', 1000);
  eq(stats.thisYearCount, 2, 'stats.thisYearCount only counts 2026');
  eq(stats.totalCount, 3, 'stats.totalCount includes all years');
  eq(stats.currentStreak, 2, 'current streak is 2');
  eq(stats.videoPercent, 67, '2 of 3 clips are video -> 67%');
  eq(stats.monthlyCounts.length, 12, '12 monthly heatmap buckets');
  eq(stats.monthlyCounts[11].recorded, 2, 'December bucket has 2 clips');

  const dots = recentSevenDayDots(['2026-12-05', '2026-12-06'], '2026-12-06');
  eq(dots.length, 7, '2x4 widget gets 7 day dots');
  ok(dots[6].isToday && dots[6].done, 'last dot is today and marked done');
  ok(dots[5].done && !dots[4].done, 'yesterday done, 2 days ago empty');
});

suite('search, mood/tag filter, historical month/year & markdown export', () => {
  const clips = [
    makeClip('2025-08-15', 1000, 'photo', '惊喜', '旅行', '新疆赛里木湖的蓝冰'),
    makeClip('2026-05-01', 2000, 'video', '开心', '美食', '街角新开的烘焙店'),
    makeClip('2026-12-06', 1500, 'video', '平静', '日常', '冬日窗边的热咖啡')
  ];
  eq(filterJournalClips(clips, '咖啡', '', '', true).length, 1, 'keyword search matches caption');
  eq(filterJournalClips(clips, '', '开心', '', true).length, 1, 'mood filter matches');
  eq(filterJournalClips(clips, '', '', '旅行', false)[0].date, '2025-08-15', 'tag filter matches');

  const dates = clips.map((c: JournalClipRecord): string => c.date);
  const months = availableRecordedMonths(dates, '2026-12-06');
  eq(months, ['2026-12-01', '2026-05-01', '2025-08-01'], 'historical recorded months sorted desc');
  const years = availableRecordedYears(dates, '2026-12-06');
  eq(years, [2026, 2025], 'historical recorded years sorted desc');

  eq(monthRangeFor('2025-08-01', '2026-12-06'), { from: '2025-08-01', to: '2025-08-31' }, 'past month full span');
  eq(monthRangeFor('2026-12-01', '2026-12-06'), { from: '2026-12-01', to: '2026-12-06' }, 'current month capped at today');
  eq(yearRangeFor(2025, '2026-12-06'), { from: '2025-01-01', to: '2025-12-31' }, 'past year full span');

  const md = formatJournalMarkdown(
    { id: 'p1', name: '我的生活', aspectRatio: '9:16', clipDurationMs: 1000 },
    clips,
    '2026-12-06'
  );
  ok(md.indexOf('# 我的生活 · 时光日记') >= 0, 'Markdown contains project title');
  ok(md.indexOf('#旅行') >= 0 && md.indexOf('心情：惊喜') >= 0, 'Markdown includes mood and tag');
  ok(md.indexOf('> 冬日窗边的热咖啡') >= 0, 'Markdown includes blockquote caption');
});

suite('safe 2-line subtitle wrapping & portrait frame bounds', () => {
  const maxBox720 = maxOverlayBoxWidth(720);
  ok(maxBox720 <= 720 - 64, '720p portrait overlay box strictly <= videoWidth - 64px');

  // Monospace mock measurer: CJK = 20px, ASCII = 10px
  const mockMeasure = (s: string): number => {
    let w = 0;
    for (const ch of Array.from(s)) {
      w += ch.charCodeAt(0) > 127 ? 20 : 10;
    }
    return w;
  };

  const shortLines = wrapCaptionLines('晴朗的一天', 240, mockMeasure, 2);
  eq(shortLines, ['晴朗的一天'], 'short note stays single line');

  const mediumNote = '今天带小狗去公园草坪奔跑了一下午特别开心';
  const twoLines = wrapCaptionLines(mediumNote, 220, mockMeasure, 2);
  eq(twoLines.length, 2, 'medium note wraps cleanly into 2 lines');
  ok(mockMeasure(twoLines[0]) <= 220 && mockMeasure(twoLines[1]) <= 220, 'both wrapped lines fit within maxWidth');

  const eightyCharNote =
    '这是一段足足有八十个字左右的超长每日微日记备注测试用来验证在七二零竖屏导出画幅下字幕绝不会溢出屏幕边界并且会在第二行末尾优雅截断补上省略号确保观影体验干净利落';
  const clamped = wrapCaptionLines(eightyCharNote, 300, mockMeasure, 2);
  eq(clamped.length, 2, '80-char note capped at max 2 lines');
  ok(clamped[1].endsWith('…'), 'overflowing 2nd line ends with ellipsis');
  ok(mockMeasure(clamped[0]) <= 300 && mockMeasure(clamped[1]) <= 300, 'clamped lines never exceed maxWidth');
});

suite('batch backfill media date parsing & smart slot assignment', () => {
  eq(inferMediaTypeFromUri('file://media/Photo/12/VID_20261120_120000.mp4'), 'video', 'mp4 URI inferred as video');
  eq(inferMediaTypeFromUri('file://media/Photo/15/IMG_20261121_093000.heic'), 'photo', 'heic URI inferred as photo');
  eq(extractMediaDisplayName('file://media/Photo/15/IMG_20261121.jpg'), 'IMG_20261121.jpg', 'extracts basename');

  eq(
    parseDateFromMediaHint('file://media/Photo/12/IMG_1733011200_001/IMG_20261128_183012.jpg', 0, '2026-12-06'),
    '2026-11-28',
    'parses YYYYMMDD_HHmmss from camera filename before parent segment epoch'
  );
  eq(
    parseDateFromMediaHint('file://media/Photo/8/VID20261115091530.mp4', 0, '2026-12-06'),
    '2026-11-15',
    'parses compact 14-digit YYYYMMDDHHmmss filename'
  );
  eq(
    parseDateFromMediaHint('file://media/Photo/9/clip_2026-11-09_edit.mov', 0, '2026-12-06'),
    '2026-11-09',
    'parses hyphenated YYYY-MM-DD filename'
  );

  // Invalid calendar day Feb 30 falls back to mtime (seconds since 1970)
  const fallbackSec = Math.floor(new Date(2026, 10, 12, 14, 0, 0).getTime() / 1000);
  eq(
    parseDateFromMediaHint('file://media/Photo/1/IMG_2026-02-30.jpg', fallbackSec, '2026-12-06'),
    '2026-11-12',
    'invalid Feb 30 falls back to POSIX seconds mtime'
  );

  const msStamp = new Date(2026, 10, 18, 10, 30, 0).getTime();
  eq(
    parseDateFromMediaHint(`file://media/Photo/3/mmexport${msStamp}.jpg`, 0, '2026-12-06'),
    '2026-11-18',
    'parses 13-digit millisecond WeChat export timestamp'
  );

  const unfilledDec = unfilledDaysInMonth('2026-12-01', '2026-12-04', new Set<string>(['2026-12-02']));
  eq(unfilledDec, ['2026-12-01', '2026-12-03', '2026-12-04'], 'lists unfilled days up to today');

  // Smart fill: same-day duplicates & existing-day conflict slot into unfilled days of viewed month
  const batchCandidates: BatchMediaCandidate[] = [
    { uri: 'file://media/IMG_20261202_090000.jpg', sourceType: 'photo', mtime: 0 }, // conflicts with existing 12-02
    { uri: 'file://media/VID_20261203_120000.mp4', sourceType: 'video', mtime: 0 }, // matches empty 12-03
    { uri: 'file://media/IMG_20261203_180000.jpg', sourceType: 'photo', mtime: 0 }, // duplicate 12-03 in same batch
    { uri: 'file://media/IMG_20261205_080000.jpg', sourceType: 'photo', mtime: 0 }, // matches empty 12-05
    { uri: 'file://media/unknown_a.jpg', sourceType: 'photo', mtime: 0 },           // no date -> fills remaining Dec slot
    { uri: 'file://media/unknown_b.jpg', sourceType: 'photo', mtime: 0 },           // fills last Dec slot
    { uri: 'file://media/overflow_prev.jpg', sourceType: 'photo', mtime: 0 }        // Dec 1..6 full -> overflows to 2026-11-30
  ];
  const smartPlan = planBatchBackfill(batchCandidates, ['2026-12-02'], '2026-12-01', '2026-12-06', 'smart_fill');
  eq(smartPlan.activeSlots.length, 7, 'all 7 items scheduled without loss in smart_fill');
  eq(smartPlan.overwriteCount, 0, 'smart_fill never overwrites existing clips');
  eq(smartPlan.videoCount, 1, 'counts 1 video');
  eq(smartPlan.photoCount, 6, 'counts 6 photos');
  eq(smartPlan.slots[0].assignedDate, '2026-12-01', 'conflicting 12-02 item smart-slotted to 12-01');
  eq(smartPlan.slots[1].assignedDate, '2026-12-03', 'unclaimed 12-03 item keeps exact date');
  eq(smartPlan.slots[1].reason, 'matched', 'marked as matched');
  eq(smartPlan.slots[2].assignedDate, '2026-12-04', 'second 12-03 item smart-slotted to 12-04');
  eq(smartPlan.slots[4].assignedDate, '2026-12-06', 'fills remaining Dec 06 slot');
  eq(smartPlan.slots[5].assignedDate, '2026-11-30', 'first month overflow steps cleanly into Nov 30');
  eq(smartPlan.slots[6].assignedDate, '2026-11-29', 'second month overflow steps cleanly into Nov 29');

  // Overwrite mode vs Skip mode
  const overwritePlan = planBatchBackfill(batchCandidates.slice(0, 2), ['2026-12-02'], '2026-12-01', '2026-12-06', 'overwrite');
  eq(overwritePlan.overwriteCount, 1, 'overwrite mode marks existing 12-02 as overwrite');
  eq(overwritePlan.slots[0].status, 'overwrite', 'slot 0 status is overwrite');

  const skipPlan = planBatchBackfill(batchCandidates.slice(0, 3), ['2026-12-02'], '2026-12-01', '2026-12-06', 'skip');
  eq(skipPlan.activeSlots.length, 1, 'skip mode only keeps non-conflicting unique date 12-03');
  eq(skipPlan.skipCount, 2, 'skip mode skips both existing conflict and batch duplicate');

  // Viewing historical month (Nov 2026) with photos downloaded today -> fills Nov slots
  const todayMtime = Math.floor(new Date(2026, 11, 6, 12, 0, 0).getTime() / 1000);
  const histPlan = planBatchBackfill(
    [
      { uri: 'file://media/save1.jpg', sourceType: 'photo', mtime: todayMtime },
      { uri: 'file://media/save2.jpg', sourceType: 'photo', mtime: todayMtime }
    ],
    ['2026-11-01'],
    '2026-11-01',
    '2026-12-06',
    'smart_fill'
  );
  eq(histPlan.slots[0].assignedDate, '2026-11-02', 'historical month view backfills Nov 02 instead of today');
  eq(histPlan.slots[1].assignedDate, '2026-11-03', 'second item backfills Nov 03');

  // 31-item cap
  const many: BatchMediaCandidate[] = [];
  for (let i = 0; i < 40; i++) {
    many.push({ uri: `file://media/p_${i}.jpg`, sourceType: 'photo', mtime: 0 });
  }
  eq(planBatchBackfill(many, [], '2026-10-01', '2026-12-06', 'smart_fill').slots.length, BATCH_BACKFILL_MAX, 'capped at 31');
});

suite('On-This-Day & random memory roam flashbacks', () => {
  eq(daysBetweenKeys('2025-12-06', '2026-12-06'), 365, 'exact 365 days between non-leap Dec 6 dates');

  const clips = [
    makeClip('2024-12-06', 1000, 'video', '纪念', '家人', '两年前的初雪'),
    makeClip('2025-12-06', 1000, 'photo', '开心', '旅行', '去年的海边'),
    makeClip('2026-09-06', 1000, 'video', '治愈', '萌宠', '三个月前的猫咪'),
    makeClip('2026-11-06', 1000, 'photo', '平静', '日常', '上个月的银杏'),
    makeClip('2026-12-06', 1000, 'video', '开心', '日常', '今天刚拍的')
  ];

  const onThisDay = findOnThisDayClips(clips, '2026-12-06');
  eq(onThisDay.length, 4, 'matches 2 previous-year Dec 06 + 2 previous-month 06th clips, excluding today');
  eq(onThisDay[0].clip.date, '2025-12-06', 'most recent year_ago comes first');
  eq(onThisDay[0].badgeLabel, '1 年前的今天', '1-year flashback badge');
  eq(onThisDay[1].clip.date, '2024-12-06', '2-year match comes second');
  eq(onThisDay[1].badgeLabel, '2 年前的今天', '2-year flashback badge');
  eq(onThisDay[2].clip.date, '2026-11-06', '1-month match follows year matches');
  eq(onThisDay[2].badgeLabel, '1 个月前的今天', '1-month flashback badge');
  eq(onThisDay[3].badgeLabel, '3 个月前的今天', '3-month flashback badge');

  // Random memory roam requires >= 3 clips and avoids repeating excludeDate
  eq(pickRandomMemory(clips.slice(0, 2), '2026-12-06'), null, 'returns null when fewer than 3 clips');
  const roamA = pickRandomMemory(clips, '2026-12-06', '', 0.0);
  ok(roamA !== null && roamA.clip.date === '2024-12-06', 'deterministic unit=0 picks earliest past clip');
  eq(roamA ? roamA.badgeLabel : '', '730 天前的记忆', 'formats N days ago badge');

  const roamNoRepeat = pickRandomMemory(
    [makeClip('2026-12-01'), makeClip('2026-12-02'), makeClip('2026-12-06')],
    '2026-12-06',
    '2026-12-01',
    0.0
  );
  eq(roamNoRepeat ? roamNoRepeat.clip.date : '', '2026-12-02', 'excludes currently previewed clip so roam never repeats');
});

suite('chronological vs reverse compile order & monthly chapter dividers', () => {
  const multiMonthClips = [
    makeClip('2026-11-28', 1000),
    makeClip('2026-10-05', 1500),
    makeClip('2026-11-30', 1000),
    makeClip('2026-12-02', 2000)
  ];

  eq(countDistinctMonths(multiMonthClips), 3, 'counts 3 distinct YYYY-MM months');
  eq(
    sortClipsForCompile(multiMonthClips, 'asc').map((c: JournalClipRecord): string => c.date),
    ['2026-10-05', '2026-11-28', '2026-11-30', '2026-12-02'],
    'asc orders oldest to newest'
  );
  eq(
    sortClipsForCompile(multiMonthClips, 'desc').map((c: JournalClipRecord): string => c.date),
    ['2026-12-02', '2026-11-30', '2026-11-28', '2026-10-05'],
    'desc orders newest to oldest'
  );

  // Single-month never inserts chapter dividers even if toggle is true
  const singleMonthSeq = buildCompileSequence(
    [makeClip('2026-11-28', 1000), makeClip('2026-11-30', 1000)],
    'asc',
    true
  );
  eq(singleMonthSeq.length, 2, 'single-month compilation omits redundant chapter dividers');

  // Multi-month ascending with chapter dividers
  const ascSeq = buildCompileSequence(multiMonthClips, 'asc', true);
  eq(ascSeq.length, 7, '4 clips + 3 monthly chapter dividers');
  ok(ascSeq[0].kind === 'divider' && ascSeq[0].divider?.title === '2026 · 10月', 'Oct chapter header first');
  eq(ascSeq[0].divider?.subtitle, '1 个瞬间', 'Oct moment count');
  ok(ascSeq[2].kind === 'divider' && ascSeq[2].divider?.title === '2026 · 11月', 'Nov chapter header before Nov clips');
  eq(ascSeq[2].divider?.subtitle, '2 个瞬间', 'Nov moment count is 2');
  ok(ascSeq[5].kind === 'divider' && ascSeq[5].divider?.title === '2026 · 12月', 'Dec chapter header before Dec clip');
  eq(sumCompileSequenceDurationMs(ascSeq, 1000), 5500 + 3000, 'sums 5.5s clips + 3x 1.0s chapter dividers = 8500ms');

  // Multi-month descending with preview limit=2 still reports full Nov count (2 个瞬间)
  const descPreviewSeq = buildCompileSequence(multiMonthClips, 'desc', true, 2);
  eq(descPreviewSeq.length, 4, 'preview of top 2 clips across Dec & Nov gets 2 dividers + 2 clips');
  eq(descPreviewSeq[0].divider?.title, '2026 · 12月', 'desc starts with Dec chapter');
  eq(descPreviewSeq[2].divider?.title, '2026 · 11月', 'second chapter is Nov');
  eq(descPreviewSeq[2].divider?.subtitle, '2 个瞬间', 'chapter card preserves full-selection Nov count even in preview');
});
