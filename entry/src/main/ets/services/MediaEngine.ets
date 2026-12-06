import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import momentMedia from 'libmomentmedia.so';
import {
  ComposeClipSpec,
  ComposeOutroSpec,
  ComposeSpec,
  MediaInfo,
  MediaSource,
  PhotoSpec,
  RenderClipSpec
} from 'libmomentmedia.so';

const DOMAIN = 0x0001;
const TAG = 'MomentEngine';

export interface EngineRenderResult {
  ok: boolean;
  cancelled: boolean;
  error: string;
  frames: number;
  durationMs: number;
  width: number;
  height: number;
  videoEncoder: string;
  softwareEncoder: boolean;
  elapsedMs: number;
}

export interface EngineComposeResult {
  ok: boolean;
  cancelled: boolean;
  error: string;
  clips: number;
  frames: number;
  durationMs: number;
  videoCopied: boolean;
  videoEncoder: string;
  softwareEncoder: boolean;
  elapsedMs: number;
}

/** 媒体引擎的错误：cancelled 区分「用户取消」和真正的失败。 */
export class EngineError extends Error {
  cancelled: boolean;

  constructor(message: string, cancelled: boolean = false) {
    super(message);
    this.name = 'EngineError';
    this.cancelled = cancelled;
  }
}

/** 一张已解码的照片：RGBA 像素 + 行跨度。 */
export interface EnginePhoto {
  data: ArrayBuffer;
  width: number;
  height: number;
  /** 每行字节数 */
  stride: number;
  motion: PhotoMotion;
}

/** 归一化一段切片的请求：输入用路径或系统 URI 表示。 */
export interface RenderClipRequest {
  outPath: string;
  width: number;
  height: number;
  fps: number;
  videoBitrate?: number;
  durationMs: number;
  video?: string;
  startMs?: number;
  photo?: EnginePhoto;
  fit?: 'cover' | 'blur';
  mute?: boolean;
}

export interface ComposeRequest {
  outPath: string;
  width: number;
  height: number;
  fps: number;
  videoBitrate?: number;
  clips: ComposeClipSpec[];
  intro?: ComposeOutroSpec;
  outro?: ComposeOutroSpec;
  audio?: 'keep' | 'mute';
  originalVolume?: number;
  bgm?: string;
  bgmVolume?: number;
  bgmFadeOutMs?: number;
}

export type ProgressListener = (progress: number) => void;

/** 照片动效：缓慢推进 / 缓慢拉远 / 向左摇移 / 向右摇移 / 静止。 */
export type PhotoMotion = 'zoomIn' | 'zoomOut' | 'panLeft' | 'panRight' | 'still';

interface InspectRequest {
  jobId: number;
  source: MediaSource;
}

/**
 * 一路输入：沙盒路径直接交给引擎；相册 / 文件选择器返回的 URI 先打开成 fd
 * （引擎在调用当场 dup 一份，这里的句柄用完即关）。
 */
class SourceHandle {
  readonly source: MediaSource;
  private readonly fd: number;

  private constructor(source: MediaSource, fd: number) {
    this.source = source;
    this.fd = fd;
  }

  static open(target: string): SourceHandle {
    if (target.startsWith('/')) {
      return new SourceHandle({ path: target }, -1);
    }
    const file = fs.openSync(target, fs.OpenMode.READ_ONLY);
    return new SourceHandle({ fd: file.fd }, file.fd);
  }

  close(): void {
    if (this.fd >= 0) {
      try {
        fs.closeSync(this.fd);
      } catch (_e) {
        // 关闭失败不影响结果
      }
    }
  }
}

/** 引擎任务编号：取消时按编号找到对应任务。 */
export class EngineJobs {
  private static next: number = 1;

  static newId(): number {
    const id = EngineJobs.next;
    EngineJobs.next += 1;
    return id;
  }

  static cancel(jobId: number): void {
    try {
      momentMedia.cancel(jobId);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'cancel failed %{public}s', JSON.stringify(e));
    }
  }
}

export class MediaEngine {
  static probe(): string {
    return momentMedia.probe();
  }

  /** 读取媒体信息；打不开或没有画面时抛 EngineError。 */
  static async inspect(target: string): Promise<MediaInfo> {
    const handle = SourceHandle.open(target);
    try {
      const request: InspectRequest = { jobId: 0, source: handle.source };
      const raw: string = await momentMedia.inspect(request);
      const parsed = JSON.parse(raw) as Record<string, Object>;
      if (parsed['ok'] !== true || !parsed['info']) {
        throw new EngineError(`${parsed['error'] ?? '无法读取媒体信息'}`);
      }
      return parsed['info'] as MediaInfo;
    } finally {
      handle.close();
    }
  }

  /** 归一化一段切片：视频区间 或 一张照片 → 统一规格的 MP4。 */
  static async renderClip(jobId: number, request: RenderClipRequest,
    onProgress?: ProgressListener): Promise<EngineRenderResult> {
    const handle = request.video ? SourceHandle.open(request.video) : undefined;
    try {
      const spec: RenderClipSpec = {
        jobId: jobId,
        outPath: request.outPath,
        format: {
          width: request.width,
          height: request.height,
          fps: request.fps,
          videoBitrate: request.videoBitrate ?? 0
        },
        durationMs: request.durationMs,
        startMs: request.startMs ?? 0,
        fit: request.fit ?? 'cover',
        mute: request.mute ?? false
      };
      if (handle) {
        spec.video = handle.source;
      }
      if (request.photo) {
        const photo: PhotoSpec = {
          data: request.photo.data,
          width: request.photo.width,
          height: request.photo.height,
          stride: request.photo.stride,
          motion: request.photo.motion
        };
        spec.photo = photo;
      }
      const started = Date.now();
      const raw: string = await momentMedia.renderClip(spec, MediaEngine.wrapProgress(onProgress));
      const result = MediaEngine.parseRender(raw);
      hilog.info(DOMAIN, TAG, 'renderClip ok frames=%{public}d enc=%{public}s engineMs=%{public}d totalMs=%{public}d',
        result.frames, result.videoEncoder, result.elapsedMs, Date.now() - started);
      return result;
    } finally {
      handle?.close();
    }
  }

  /** 拼接成片。 */
  static async compose(jobId: number, request: ComposeRequest,
    onProgress?: ProgressListener): Promise<EngineComposeResult> {
    const handle = request.bgm ? SourceHandle.open(request.bgm) : undefined;
    try {
      const spec: ComposeSpec = {
        jobId: jobId,
        outPath: request.outPath,
        format: {
          width: request.width,
          height: request.height,
          fps: request.fps,
          videoBitrate: request.videoBitrate ?? 0
        },
        clips: request.clips,
        audio: request.audio ?? 'keep',
        originalVolume: request.originalVolume ?? 1.0,
        bgmVolume: request.bgmVolume ?? 0.6,
        bgmFadeOutMs: request.bgmFadeOutMs ?? 1500
      };
      if (handle) {
        spec.bgm = handle.source;
      }
      if (request.intro) {
        spec.intro = request.intro;
      }
      if (request.outro) {
        spec.outro = request.outro;
      }
      const started = Date.now();
      const raw: string = await momentMedia.compose(spec, MediaEngine.wrapProgress(onProgress));
      const result = MediaEngine.parseCompose(raw);
      hilog.info(DOMAIN, TAG, 'compose ok clips=%{public}d frames=%{public}d copied=%{public}s enc=%{public}s engineMs=%{public}d totalMs=%{public}d',
        result.clips, result.frames, `${result.videoCopied}`, result.videoEncoder, result.elapsedMs,
        Date.now() - started);
      return result;
    } finally {
      handle?.close();
    }
  }

  private static wrapProgress(onProgress?: ProgressListener): ((progress: number) => void) | undefined {
    return onProgress ? (progress: number): void => {
      onProgress(progress);
    } : undefined;
  }

  private static parseRender(raw: string): EngineRenderResult {
    const result = JSON.parse(raw) as EngineRenderResult;
    if (!result.ok) {
      throw new EngineError(result.error || '切片处理失败', result.cancelled);
    }
    return result;
  }

  private static parseCompose(raw: string): EngineComposeResult {
    const result = JSON.parse(raw) as EngineComposeResult;
    if (!result.ok) {
      throw new EngineError(result.error || '合成失败', result.cancelled);
    }
    return result;
  }
}
