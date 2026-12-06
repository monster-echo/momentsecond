/** 画幅：竖屏 / 横屏 / 方形，项目本创建后固定。 */
export type AspectRatio = '9:16' | '16:9' | '1:1';

/** 归档画质：切片入库时的分辨率档位。 */
export type ArchiveQuality = '1080p' | '4k';

/** 导出画质。 */
export type ExportQuality = '720p' | '1080p' | '4k';

export type ClipSource = 'video' | 'photo';

/** 画面适配：铺满裁切 / 模糊留白。 */
export type FitMode = 'cover' | 'blur';

/** 照片运镜动效：缓慢推进 / 缓慢拉远 / 向左摇移 / 向右摇移 / 静止。 */
export type PhotoMotionType = 'zoomIn' | 'zoomOut' | 'panLeft' | 'panRight' | 'still';

/** 日期时间戳样式：无 / 极简细体 / 复古胶片 / 手写体。 */
export type StampStyle = 'none' | 'minimal' | 'film' | 'hand';

/** 成片配乐：保留原声 / 静音 / 配乐（原声与配乐按音量混合）。 */
export type FilmAudioMode = 'keep' | 'mute' | 'bgm';

/** 合成区间：按月 / 按年 / 自定义。 */
export type RangeMode = 'month' | 'year' | 'custom';

/** 合成排列顺序：时间正序（过去→现在） / 时间倒序（现在→过去）。 */
export type CompileOrder = 'asc' | 'desc';

/** 一段日期区间（含两端），key 形如 2026-11-28。 */
export interface DateRange {
  from: string;
  to: string;
}

export interface FrameSize {
  width: number;
  height: number;
}

/** 项目本（日记本）：一个主题的时间线，画幅与默认单段时长在这里定。 */
export interface MomentProject {
  id: string;
  name: string;
  aspectRatio: AspectRatio;
  clipDurationMs: number;
  archiveQuality: ArchiveQuality;
  createdAt: number;
  updatedAt: number;
}

/** 某一天的切片与微日记。文件路径按「项目本 + 日期」推导，不落库。 */
export interface DailyClip {
  id: string;
  projectId: string;
  date: string;
  sourceType: ClipSource;
  /** 实际单段时长（毫秒）；历史记录为 0 时按所属项目本的 clipDurationMs 计。 */
  durationMs: number;
  caption: string;
  mood: string;
  tag: string;
  mute: boolean;
  createdAt: number;
  updatedAt: number;
}

/** 归一化一段切片的请求：来自截取页。 */
export interface IngestRequest {
  date: string;
  sourceUri: string;
  sourceType: ClipSource;
  durationMs: number;
  startMs: number;
  fit: FitMode;
  mute: boolean;
  caption: string;
  mood: string;
  tag: string;
  motion: PhotoMotionType;
}

/** 合成一部片的全部选项。 */
export interface ExportOptions {
  rangeMode: RangeMode;
  selectedMonthKey: string;
  selectedYear: number;
  rangeFrom: string;
  rangeTo: string;
  filterMood: string;
  filterTag: string;
  order: CompileOrder;
  showMonthDividers: boolean;
  quality: ExportQuality;
  stamp: StampStyle;
  showCaption: boolean;
  showIntro: boolean;
  introTitle: string;
  audio: FilmAudioMode;
  originalVolume: number;
  bgmUri: string;
  bgmTitle: string;
  bgmVolume: number;
  withOutro: boolean;
}

/** 截取页入参。 */
export interface TrimPageParams {
  date: string;
  sourceUri: string;
  sourceType: ClipSource;
}

/** 法务页入参：privacy / agreement / licenses。 */
export interface LegalDocParams {
  docType: string;
}
