import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Ids } from 'core-storage';
import { SandboxDirs } from 'core-storage';

const TAG = 'MomentFiles';

/**
 * 沙盒里的媒体文件布局：
 *   files/moment/projects/<项目本 id>/clips/<YYYY-MM-DD>.mp4
 *   files/moment/projects/<项目本 id>/thumbs/<YYYY-MM-DD>.jpg
 * 入库即归一化：切片已经是统一分辨率 / 30fps / H.264+AAC 的 MP4，合成时不用二次转码。
 */
export class ClipFiles {
  static root(context: common.Context): string {
    const dir = `${context.filesDir}/moment`;
    SandboxDirs.ensureDir(dir);
    return dir;
  }

  static cacheDir(context: common.Context): string {
    const dir = `${ClipFiles.root(context)}/cache`;
    SandboxDirs.ensureDir(dir);
    return dir;
  }

  static projectsDir(context: common.Context): string {
    const dir = `${ClipFiles.root(context)}/projects`;
    SandboxDirs.ensureDir(dir);
    return dir;
  }

  static projectDir(context: common.Context, projectId: string): string {
    const dir = `${ClipFiles.projectsDir(context)}/${projectId}`;
    SandboxDirs.ensureDir(`${dir}/clips`);
    SandboxDirs.ensureDir(`${dir}/thumbs`);
    return dir;
  }

  static clipPath(context: common.Context, projectId: string, date: string): string {
    return `${ClipFiles.projectDir(context, projectId)}/clips/${date}.mp4`;
  }

  static thumbPath(context: common.Context, projectId: string, date: string): string {
    return `${ClipFiles.projectDir(context, projectId)}/thumbs/${date}.jpg`;
  }

  /** 最近一天的缩略图：项目本封面、服务卡片都用它。 */
  static latestThumb(context: common.Context, projectId: string, datesDesc: string[]): string {
    for (const date of datesDesc) {
      const path = ClipFiles.thumbPath(context, projectId, date);
      if (SandboxDirs.fileExists(path)) {
        return path;
      }
    }
    return '';
  }

  static deleteProjectFiles(context: common.Context, projectId: string): void {
    SandboxDirs.removeQuietly(`${ClipFiles.projectsDir(context)}/${projectId}`);
  }

  static deleteClipFiles(context: common.Context, projectId: string, date: string): void {
    SandboxDirs.removeQuietly(ClipFiles.clipPath(context, projectId, date));
    SandboxDirs.removeQuietly(ClipFiles.thumbPath(context, projectId, date));
  }

  /** 清掉预览、角标、临时成片等缓存。 */
  static clearCache(context: common.Context): void {
    SandboxDirs.clearDir(ClipFiles.cacheDir(context));
  }

  static cacheBytes(context: common.Context): number {
    return SandboxDirs.dirSizeBytes(`${ClipFiles.root(context)}/cache`);
  }

  /** 整个 App 的沙盒占用（切片 + 缩略图 + 缓存）。 */
  static storageBytes(context: common.Context): number {
    return SandboxDirs.dirSizeBytes(ClipFiles.root(context));
  }

  /** 一个随机的缓存文件路径。 */
  static tempFile(context: common.Context, extension: string): string {
    return `${ClipFiles.cacheDir(context)}/${Ids.newId()}.${extension}`;
  }

  /**
   * 用系统取帧器给切片出一张日历缩略图（约 360 宽的 JPEG）。
   * 失败时静默：日历格子会回落到占位色块，不影响切片本身。
   */
  static async makeThumb(context: common.Context, clipPath: string, thumbPath: string,
    width: number, height: number): Promise<void> {
    let generator: media.AVImageGenerator | null = null;
    let pixelMap: image.PixelMap | null = null;
    let packer: image.ImagePacker | null = null;
    let fd = -1;
    try {
      const stat = fs.statSync(clipPath);
      fd = fs.openSync(clipPath, fs.OpenMode.READ_ONLY).fd;
      generator = await media.createAVImageGenerator();
      generator.fdSrc = { fd: fd, offset: 0, length: stat.size };
      const targetWidth = width >= height ? 480 : 360;
      const targetHeight = Math.round(targetWidth * height / width / 2) * 2;
      const params: media.PixelMapParams = { width: targetWidth, height: targetHeight };
      pixelMap = await generator.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST, params);
      packer = image.createImagePacker();
      const option: image.PackingOption = { format: 'image/jpeg', quality: 82 };
      const bytes: ArrayBuffer = await packer.packToData(pixelMap, option);
      const file = fs.openSync(thumbPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, bytes);
      fs.closeSync(file);
    } catch (e) {
      hilog.warn(0x0001, TAG, 'makeThumb failed %{public}s', JSON.stringify(e));
    } finally {
      packer?.release();
      pixelMap?.release();
      if (generator) {
        await generator.release();
      }
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (_e) {
          // 已被取帧器关闭
        }
      }
    }
  }
}
