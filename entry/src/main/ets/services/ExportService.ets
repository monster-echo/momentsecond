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
import {
  buildCompileSequence,
  MonthChapterDivider,
  resolveClipDurationMs,
  sortClipsForCompile
} from '../model/JournalLogic';
import { ClipFiles } from './ClipFiles';
import { StampRenderer } from './StampRenderer';
import { ComposeRequest, EngineComposeResult, EngineJobs, MediaEngine, ProgressListener } from './MediaEngine';
import { PhotoDecoder } from './PhotoDecoder';
import { FileOutput } from './FileOutput';

const TAG = 'MomentExport';

/** 旧的内置配乐标记：历史数据里可能存着它，自动平滑落到第一首原创配乐。 */
export const BGM_BUILTIN: string = 'builtin';

/** 内置配乐标记前缀：完整值为 `builtin:<id>`，按 id 定位曲目。 */
export const BGM_BUILTIN_PREFIX: string = 'builtin:';

export function builtinBgmMarker(id: string): string {
  return `${BGM_BUILTIN_PREFIX}${id}`;
}

/** 按标记（`builtin:<id>` 或旧的 `builtin` / `builtin:light`）解析回曲目；不是内置标记则返回 null。 */
export function builtinBgmByMarker(marker: string): BuiltinBgm | null {
  if (marker === BGM_BUILTIN || marker === 'builtin:light') {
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

export function isBuiltinBgm(marker: string): boolean {
  return builtinBgmByMarker(marker) !== null;
}

/** 当前选择的配乐是否需要 Pro 授权（Pro 内置曲目或本机自定义音频）。 */
export function isProBgmChoice(marker: string): boolean {
  if (!marker) {
    return false;
  }
  const builtin = builtinBgmByMarker(marker);
  if (builtin) {
    return builtin.isPro;
  }
  return true;
}

/** 一次合成的完整输入：片头、切片、叠加层、片尾、配乐与音量。 */
export interface ComposePlan {
  width: number;
  height: number;
  fps: number;
  clips: ComposeClipSpec[];
  intro: ComposeOutroSpec | null;
  outro: ComposeOutroSpec | null;
  bgmPath: string;
  audio: 'keep' | 'mute';
  originalVolume: number;
  bgmVolume: number;
}

/** 导出成片：准备片头/叠加层/片尾 → 引擎合成 → 存相册 / 分享。 */
export class ExportService {
  /** 把内置配乐落一份到缓存（rawfile 不能直接以路径交给引擎或 AVPlayer）。 */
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
   * 渲染并缓存 1.0 秒跨月章节分隔卡 MP4（同规格 + 静音音轨，支持流拷贝与重编码双路径）。
   */
  static async ensureChapterClip(
    context: common.Context,
    divider: MonthChapterDivider,
    size: FrameSize
  ): Promise<string> {
    const safeKey = divider.monthKey.replace(/[^0-9-]/g, '');
    const outPath =
      `${ClipFiles.cacheDir(context)}/chapter_clip_v1_${safeKey}_${divider.clipCount}_${size.width}x${size.height}.mp4`;
    try {
      if (fs.accessSync(outPath) && fs.statSync(outPath).size > 0) {
        return outPath;
      }
    } catch (_e) {
      // ignore and re-render
    }
    const pngPath = await StampRenderer.renderChapterDivider(
      context,
      divider.monthKey,
      divider.title,
      divider.subtitle,
      size.width,
      size.height
    );
    if (!pngPath) {
      return '';
    }
    try {
      const photo = await PhotoDecoder.decode(
        pngPath,
        { width: size.width, height: size.height, longSideLimit: Math.max(size.width, size.height) },
        'still'
      );
      await MediaEngine.renderClip(EngineJobs.newId(), {
        outPath: outPath,
        width: size.width,
        height: size.height,
        fps: AppConstants.FPS,
        durationMs: divider.durationMs,
        photo: photo,
        fit: 'cover',
        mute: true
      });
      return outPath;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'ensureChapterClip failed %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /**
   * 把导出选项翻译成引擎输入。limit > 0 时只取前 limit 段切片（预览用），支持正序/倒序与跨月章节分隔卡。
   */
  static async preparePlan(context: common.Context, project: MomentProject, clips: DailyClip[],
    options: ExportOptions, quality: ExportQuality, limit: number = 0): Promise<ComposePlan> {
    const size: FrameSize = Formats.exportSize(project.aspectRatio, quality);
    const plan: ComposePlan = {
      width: size.width,
      height: size.height,
      fps: AppConstants.FPS,
      clips: [],
      intro: null,
      outro: null,
      bgmPath: '',
      audio: 'keep',
      originalVolume: options.originalVolume,
      bgmVolume: options.bgmVolume
    };
    const sortedClips = sortClipsForCompile(clips, options.order);
    const sequence = buildCompileSequence(sortedClips, options.order, options.showMonthDividers, limit);
    for (const item of sequence) {
      if (item.kind === 'divider' && item.divider) {
        const chapterMp4 = await ExportService.ensureChapterClip(context, item.divider, size);
        if (chapterMp4) {
          plan.clips.push({
            path: chapterMp4,
            durationMs: item.divider.durationMs
          });
        }
        continue;
      }
      const clip = item.clip;
      if (!clip) {
        continue;
      }
      const clipDuration = resolveClipDurationMs(clip.durationMs, project.clipDurationMs);
      const spec: ComposeClipSpec = {
        path: ClipFiles.clipPath(context, project.id, clip.date),
        durationMs: clipDuration
      };
      if (options.stamp !== 'none' || (options.showCaption && clip.caption.trim().length > 0)) {
        const stamp = await StampRenderer.renderStamp(
          context,
          options.stamp,
          options.showCaption,
          clip.date,
          clip.caption,
          size.width,
          size.height
        );
        if (stamp) {
          spec.overlay = stamp.path;
          spec.overlayX = stamp.x;
          spec.overlayY = stamp.y;
        }
      }
      plan.clips.push(spec);
    }

    if (options.showIntro && sortedClips.length > 0) {
      const firstDate = Formats.stampDate(sortedClips[0].date);
      const lastDate = Formats.stampDate(sortedClips[sortedClips.length - 1].date);
      const rangeSub = firstDate === lastDate ? firstDate : `${firstDate} — ${lastDate}`;
      const countSub = `共 ${sortedClips.length} 个瞬间`;
      const customTitle = options.introTitle.trim() ? options.introTitle.trim() : project.name;
      const introImg = await StampRenderer.renderIntro(context, customTitle, rangeSub, countSub, size.width,
        size.height);
      if (introImg) {
        plan.intro = { image: introImg, durationMs: 1500 };
      }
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
    if (plan.intro && plan.intro.image) {
      request.intro = plan.intro;
    }
    if (plan.outro && plan.outro.image) {
      request.outro = plan.outro;
    }
    return MediaEngine.compose(jobId, request, onProgress);
  }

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

  static filmTitle(projectName: string, from: string, to: string, count: number): string {
    const suffix = from === to
      ? Formats.dayTitle(Formats.parseKey(from))
      : `${Formats.dayTitle(Formats.parseKey(from))}-${Formats.dayTitle(Formats.parseKey(to))}`;
    return `${projectName}_${suffix}_${count}天`;
  }
}
