import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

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

  /** 选一首本机音乐做配乐（文件选择器）。 */
  static async pickAudio(context: common.Context): Promise<string> {
    try {
      const options: picker.DocumentSelectOptions = { maxSelectNumber: 1 };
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
