import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  BATCH_BACKFILL_MAX,
  BatchMediaCandidate,
  extractMediaDisplayName,
  inferMediaTypeFromUri
} from '../model/JournalLogic';
import { MediaEngine } from './MediaEngine';

const TAG = 'MomentPickers';

/** 系统选择器与相机：都是安全组件，不需要申请任何权限；用户取消时返回空串。 */
export class MediaPickers {
  static async pickVideo(): Promise<string> {
    try {
      const result = await new photoAccessHelper.PhotoViewPicker().select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE,
        maxSelectNumber: 1,
        // 要原片：不带这一项系统可能给转码后的低清副本
        isOriginalSupported: true,
        isPreviewForSingleSelectionSupported: false,
        isEditSupported: false
      });
      return result.photoUris.length > 0 ? result.photoUris[0] : '';
    } catch (e) {
      // 用户直接关掉选择器也会走到这里，不算错误
      hilog.info(0x0001, TAG, 'pickVideo ended: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  static async pickPhoto(): Promise<string> {
    try {
      const result = await new photoAccessHelper.PhotoViewPicker().select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
        maxSelectNumber: 1,
        isOriginalSupported: true,
        isPreviewForSingleSelectionSupported: false,
        isEditSupported: false
      });
      return result.photoUris.length > 0 ? result.photoUris[0] : '';
    } catch (e) {
      hilog.info(0x0001, TAG, 'pickPhoto ended: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /**
   * 相册批量多选（最多 31 个照片或视频）：通过系统安全选择器完成，零存储权限。
   * 用户取消时返回空数组。
   */
  static async pickBatchMedia(maxCount: number = BATCH_BACKFILL_MAX): Promise<string[]> {
    try {
      const cap = Math.max(1, Math.min(BATCH_BACKFILL_MAX, maxCount));
      const result = await new photoAccessHelper.PhotoViewPicker().select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE,
        maxSelectNumber: cap,
        isOriginalSupported: true,
        isPreviewForSingleSelectionSupported: false,
        isEditSupported: false
      });
      return result.photoUris ? result.photoUris.slice(0, cap) : [];
    } catch (e) {
      hilog.info(0x0001, TAG, 'pickBatchMedia ended: %{public}s', JSON.stringify(e));
      return [];
    }
  }

  /**
   * 为多选 URI 列表读取修改时间戳与媒体类型（视频 / 照片），供批量补录排期预览使用。
   */
  static async inspectBatchCandidates(uris: string[]): Promise<BatchMediaCandidate[]> {
    const out: BatchMediaCandidate[] = [];
    for (let i = 0; i < uris.length; i++) {
      const uri = uris[i];
      if (!uri) {
        continue;
      }
      let mtime = 0;
      let fd = -1;
      try {
        fd = fs.openSync(uri, fs.OpenMode.READ_ONLY).fd;
        const stat = fs.statSync(fd);
        mtime = stat.mtime;
      } catch (_e) {
        mtime = 0;
      } finally {
        if (fd >= 0) {
          try {
            fs.closeSync(fd);
          } catch (_closeErr) {
            // ignore
          }
        }
      }

      let detectedType = inferMediaTypeFromUri(uri);
      if (detectedType === 'unknown') {
        try {
          const info = await MediaEngine.inspect(uri);
          detectedType = info.hasVideo && info.durationMs > 200 ? 'video' : 'photo';
        } catch (_e) {
          detectedType = 'photo';
        }
      }

      out.push({
        uri: uri,
        sourceType: detectedType === 'video' ? 'video' : 'photo',
        mtime: mtime,
        displayName: extractMediaDisplayName(uri)
      });
    }
    return out;
  }

  /** 调起系统相机直接录制一段视频，返回视频 URI。 */
  static async takeVideo(context: common.Context): Promise<string> {
    try {
      const profile: cameraPicker.PickerProfile = { cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK };
      const result = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.VIDEO], profile);
      return result.resultUri ?? '';
    } catch (e) {
      hilog.info(0x0001, TAG, 'takeVideo ended: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /** 调起系统相机拍一张照片，返回这张照片的相册 URI。 */
  static async takePhoto(context: common.Context): Promise<string> {
    try {
      const profile: cameraPicker.PickerProfile = { cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK };
      const result = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO], profile);
      return result.resultUri ?? '';
    } catch (e) {
      hilog.info(0x0001, TAG, 'takePhoto ended: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /** 选一首本机音乐做配乐（文件选择器，显式声明常见音频后缀过滤器）。 */
  static async pickAudio(context: common.Context): Promise<string> {
    try {
      const options: picker.DocumentSelectOptions = {
        maxSelectNumber: 1,
        fileSuffixFilters: [
          '音频文件 (.mp3,.m4a,.aac,.wav,.flac)|.mp3,.m4a,.aac,.wav,.flac',
          'MP3 (.mp3)|.mp3',
          'M4A / AAC (.m4a,.aac)|.m4a,.aac',
          'WAV / FLAC (.wav,.flac)|.wav,.flac'
        ]
      };
      const uris = await new picker.DocumentViewPicker(context).select(options);
      return uris.length > 0 ? uris[0] : '';
    } catch (e) {
      hilog.info(0x0001, TAG, 'pickAudio ended: %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /** 把 URI 指向的文件复制进缓存，返回缓存路径；失败返回空串。 */
  static copyToCache(uri: string, cachePath: string): string {
    try {
      if (fs.accessSync(cachePath)) {
        fs.unlinkSync(cachePath);
      }
      fs.copyFileSync(uri, cachePath);
      return cachePath;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'copyToCache failed %{public}s', JSON.stringify(e));
      return '';
    }
  }
}
