/**
 * Moment Second 媒体引擎（FFmpeg 8.0 / OpenHarmony ohcodec）。
 *
 * 约定：
 * - 输入源用 path（沙盒路径）或 fd（相册 URI 需要先 fs.open）；传 fd 时调用后应立刻关闭自己那一份。
 * - 耗时接口都返回 Promise<string>，内容是 JSON，由 ArkTS 侧的 MediaEngine 解析成下面的类型。
 */

/** 输入源：path 与 fd 二选一。 */
export interface MediaSource {
  path?: string;
  fd?: number;
}

export interface VideoStreamInfo {
  width: number;
  height: number;
  fps: number;
  rotation: number;
  codec: string;
  durationMs: number;
}

export interface AudioStreamInfo {
  codec: string;
  sampleRate: number;
  channels: number;
  durationMs: number;
}

export interface MediaInfo {
  durationMs: number;
  hasVideo: boolean;
  video: VideoStreamInfo | null;
  hasAudio: boolean;
  audio: AudioStreamInfo | null;
}

export interface OutputFormatSpec {
  width: number;
  height: number;
  fps: number;
  videoBitrate?: number;
}

export interface PhotoSpec {
  /** RGBA_8888 像素，方向已摆正 */
  data: ArrayBuffer;
  width: number;
  height: number;
  /** 每行字节数，默认 width × 4 */
  stride?: number;
  motion?: 'zoomIn' | 'zoomOut' | 'panLeft' | 'panRight' | 'still';
}

export interface RenderClipSpec {
  jobId: number;
  outPath: string;
  format: OutputFormatSpec;
  durationMs: number;
  /** 视频区间：从 startMs 开始截取 durationMs */
  video?: MediaSource;
  startMs?: number;
  /** 或者一张照片 */
  photo?: PhotoSpec;
  /** 铺满裁切（默认）或模糊填充 */
  fit?: 'cover' | 'blur';
  mute?: boolean;
}

export interface ComposeClipSpec {
  path: string;
  durationMs: number;
  /** 叠加层 PNG（日期角标 + 当日备注）的路径 */
  overlay?: string;
  overlayX?: number;
  overlayY?: number;
}

export interface ComposeOutroSpec {
  image: string;
  durationMs: number;
}

export interface ComposeSpec {
  jobId: number;
  outPath: string;
  format: OutputFormatSpec;
  clips: ComposeClipSpec[];
  intro?: ComposeOutroSpec;
  outro?: ComposeOutroSpec;
  /** keep 保留原声，mute 只留配乐或静音 */
  audio?: 'keep' | 'mute';
  originalVolume?: number;
  bgm?: MediaSource;
  bgmVolume?: number;
  bgmFadeOutMs?: number;
}

export const probe: () => string;
export const inspect: (spec: object) => Promise<string>;
export const renderClip: (spec: object, onProgress?: (progress: number) => void) => Promise<string>;
export const compose: (spec: object, onProgress?: (progress: number) => void) => Promise<string>;
export const cancel: (jobId: number) => void;
