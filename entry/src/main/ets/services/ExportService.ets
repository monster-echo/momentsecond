import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ComposeClipSpec, ComposeOutroSpec } from 'libmomentmedia.so';
import { DailyClip, ExportOptions, ExportQuality, FrameSize, MomentProject } from '../common/Types';
import { AppConstants, BuiltinBgm, BUILTIN_BGMS } from '../common/Constants';
import { Formats } from '../common/Formats';
import { ClipFiles } from './ClipFiles';
import { StampRenderer } from './StampRenderer';
import { ComposeRequest, EngineComposeResult, MediaEngine, ProgressListener } from './MediaEngine';
import { FileOutput } from './FileOutput';

const TAG = 'MomentExport';

/** 旧的内置配乐标记：历史数据里可能存着它，仍解析到第一首内置曲目。 */
export const BGM_BUILTIN: string = 'builtin';

/** 新的内置配乐标记前缀：完整值为 `builtin:<id>`，按 id 定位曲目。 */
export const BGM_BUILTIN_PREFIX: string = 'builtin:';

/** 某首内置配乐在 ExportOptions.bgmUri 里的标记值。 */
export function builtinBgmMarker(id: string): string {
  return `${BGM_BUILTIN_PREFIX}${id}`;
}

/** 按标记（`builtin:<id>` 或旧的 `builtin`）解析回曲目；不是内置标记则返回 null。 */
export function builtinBgmByMarker(marker: string): BuiltinBgm | null {
  if (marker === BGM_BUILTIN) {
    return BUILTIN_BGMS.length > 0 ? BUILTIN_BGMS[0] : null;
  }
  if (!marker.startsWith(BGM_BUILTIN_PREFIX)) {
    return null;
  }
  const id = marker.substring(BGM_BUILTIN_PREFIX.length);
  for (const bgm of BUILTIN_BGMS) {
    if (bgm.id === id) {
      return bgm;
    }
  }
  return null;
}

/** bgmUri 是否指向内置配乐（内置曲目对免费用户开放，不算 Pro 能力）。 */
export function isBuiltinBgm(marker: string): boolean {
  return builtinBgmByMarker(marker) !== null;
}

/** 一次合成的完整输入：切片、叠加层、片尾、配乐与音量。 */
export interface ComposePlan {
  width: number;
  height: number;
  fps: number;
  clips: ComposeClipSpec[];
  outro: ComposeOutroSpec | null;
  bgmPath: string;
  audio: 'keep' | 'mute';
  originalVolume: number;
  bgmVolume: number;
}

/** 导出成片：准备叠加层 → 引擎合成 → 存相册 / 分享。 */
export class ExportService {
  /** 把内置配乐落一份到缓存（rawfile 不能直接以路径交给引擎）。 */
  static builtinBgmPath(context: common.Context, bgm: BuiltinBgm): string {
    const path = `${ClipFiles.cacheDir(context)}/${bgm.rawfile}`;
    if (fs.accessSync(path)) {
      return path;
    }
    try {
      const bytes = context.resourceManager.getRawFileContentSync(bgm.rawfile);
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, bytes.buffer);
      fs.closeSync(file);
      return path;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'builtin bgm missing %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /**
   * 把导出选项翻译成引擎输入。limit > 0 时只取前 limit 段（预览用）。
   * stamps 是同步渲染的 PNG：每段一张，落在缓存目录，导出结束后统一清理。
   */
  static async preparePlan(context: common.Context, project: MomentProject, clips: DailyClip[],
    options: ExportOptions, quality: ExportQuality, limit: number = 0): Promise<ComposePlan> {
    const size: FrameSize = Formats.exportSize(project.aspectRatio, quality);
    const plan: ComposePlan = {
      width: size.width,
      height: size.height,
      fps: AppConstants.FPS,
      clips: [],
      outro: null,
      bgmPath: '',
      audio: 'keep',
      originalVolume: options.originalVolume,
      bgmVolume: options.bgmVolume
    };
    const taken = limit > 0 ? clips.slice(0, limit) : clips;
    for (const clip of taken) {
      const spec: ComposeClipSpec = {
        path: ClipFiles.clipPath(context, project.id, clip.date),
        durationMs: project.clipDurationMs
      };
      if (options.stamp !== 'none') {
        const stamp = await StampRenderer.renderStamp(context, options.stamp, clip.date, clip.caption, size.width,
          size.height);
        if (stamp) {
          spec.overlay = stamp.path;
          spec.overlayX = stamp.x;
          spec.overlayY = stamp.y;
        }
      }
      plan.clips.push(spec);
    }
    if (options.withOutro && limit === 0) {
      const image = await StampRenderer.renderOutro(context, size.width, size.height);
      if (image) {
        const outro: ComposeOutroSpec = { image: image, durationMs: 1000 };
        plan.outro = outro;
      }
    }
    if (options.audio === 'bgm') {
      const builtin: BuiltinBgm | null = builtinBgmByMarker(options.bgmUri);
      plan.bgmPath = builtin ? ExportService.builtinBgmPath(context, builtin) : options.bgmUri;
      // 配乐模式下原声音量为 0 时直接按静音处理，省掉一遍解码
      plan.audio = options.originalVolume <= 0 ? 'mute' : 'keep';
    } else {
      plan.audio = options.audio === 'mute' ? 'mute' : 'keep';
    }
    return plan;
  }

  static async compose(context: common.Context, plan: ComposePlan, outPath: string, jobId: number,
    onProgress?: ProgressListener): Promise<EngineComposeResult> {
    const request: ComposeRequest = {
      outPath: outPath,
      width: plan.width,
      height: plan.height,
      fps: plan.fps,
      clips: plan.clips,
      audio: plan.audio,
      originalVolume: plan.originalVolume,
      bgmVolume: plan.bgmVolume,
      bgmFadeOutMs: 1500
    };
    if (plan.bgmPath) {
      request.bgm = plan.bgmPath;
    }
    if (plan.outro && plan.outro.image) {
      request.outro = plan.outro;
    }
    return MediaEngine.compose(jobId, request, onProgress);
  }

  /**
   * 保存到系统相册：弹系统的「创建媒体资产」确认框，用户选完相册后把文件拷进去。
   * 不需要任何权限。用户取消、或设备不支持时返回 false。
   */
  static async saveToGallery(context: common.Context, filePath: string, title: string): Promise<boolean> {
    try {
      const helper = photoAccessHelper.getPhotoAccessHelper(context);
      const srcUri = fileUri.getUriFromPath(filePath);
      const configs: photoAccessHelper.PhotoCreationConfig[] = [{
        title: title,
        fileNameExtension: 'mp4',
        photoType: photoAccessHelper.PhotoType.VIDEO
      }];
      const targets = await helper.showAssetsCreationDialog([srcUri], configs);
      if (!targets || targets.length === 0) {
        return false;
      }
      FileOutput.writeToUri(filePath, targets[0]);
      return true;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'saveToGallery failed %{public}s', JSON.stringify(e));
      return false;
    }
  }

  /** 电脑 / 平板上没有相册时的兜底：走系统文件保存面板。返回 false 表示用户取消。 */
  static async saveByPicker(context: common.Context, filePath: string, fileName: string): Promise<boolean> {
    try {
      const options: picker.DocumentSaveOptions = { newFileNames: [fileName] };
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (uris.length === 0) {
        return false;
      }
      FileOutput.writeToUri(filePath, uris[0]);
      return true;
    } catch (e) {
      hilog.info(0x0001, TAG, 'saveByPicker ended %{public}s', JSON.stringify(e));
      return false;
    }
  }

  /** 系统分享面板。 */
  static async share(context: common.UIAbilityContext, filePath: string, title: string): Promise<boolean> {
    try {
      const record: systemShare.SharedRecord = {
        utd: uniformTypeDescriptor.UniformDataType.MPEG4,
        content: fileUri.getUriFromPath(filePath),
        title: title,
        description: ''
      };
      const data = new systemShare.SharedData(record);
      const controller = new systemShare.ShareController(data);
      await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
      return true;
    } catch (e) {
      hilog.info(0x0001, TAG, 'share ended %{public}s', JSON.stringify(e));
      return false;
    }
  }

  /** 成片文件名：时光一秒_2026年11月_19天.mp4 */
  static filmTitle(projectName: string, from: string, to: string, count: number): string {
    const suffix = from === to ? Formats.dayTitle(Formats.parseKey(from)) : `${Formats.dayTitle(Formats.parseKey(from))}-${Formats.dayTitle(Formats.parseKey(to))}`;
    return `${projectName}_${suffix}_${count}天`;
  }
}
