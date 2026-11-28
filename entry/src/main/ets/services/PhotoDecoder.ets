import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { EnginePhoto, PhotoMotion } from './MediaEngine';

/** 画幅：项目本的输出尺寸，以及照片解码时的长边上限。 */
export interface FrameFormat {
  width: number;
  height: number;
  /** 照片长边上限：1080P 项目 2160，4K 项目 3840（给 Ken Burns 留出余量） */
  longSideLimit: number;
}

/**
 * 照片解码：用系统图像解码器解成 RGBA（方向已按 EXIF 摆正，HEIC 等格式也都认）。
 * 解码尺寸保证能盖满画幅，同时长边不超过上限，避免把 5000 万像素原图整个读进内存。
 */
export class PhotoDecoder {
  static async decode(target: string, format: FrameFormat, motion: PhotoMotion): Promise<EnginePhoto> {
    let imageSource: image.ImageSource | null = null;
    let pixelMap: image.PixelMap | null = null;
    let fd = -1;
    try {
      if (target.startsWith('/')) {
        imageSource = image.createImageSource(target);
      } else {
        fd = fs.openSync(target, fs.OpenMode.READ_ONLY).fd;
        imageSource = image.createImageSource(fd);
      }
      const info = await imageSource.getImageInfo(0);
      const sourceWidth = Math.max(1, info.size.width);
      const sourceHeight = Math.max(1, info.size.height);
      // 先按「盖满画幅」算缩放，不放大原图；再用长边上限压一压
      let scale = Math.min(1, Math.max(format.width / sourceWidth, format.height / sourceHeight));
      const longSide = Math.max(sourceWidth, sourceHeight) * scale;
      if (longSide > format.longSideLimit) {
        scale *= format.longSideLimit / longSide;
      }
      const width = Math.max(2, Math.round(sourceWidth * scale / 2) * 2);
      const height = Math.max(2, Math.round(sourceHeight * scale / 2) * 2);
      const options: image.DecodingOptions = {
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: { width: width, height: height }
      };
      pixelMap = await imageSource.createPixelMap(options);
      const decoded = pixelMap.getImageInfoSync();
      const byteCount = pixelMap.getPixelBytesNumber();
      const data = new ArrayBuffer(byteCount);
      await pixelMap.readPixelsToBuffer(data);
      // ImageInfo.stride 是每行的字节数（RGBA_8888 为 宽 × 4，可能带对齐）
      const strideBytes = decoded.stride && decoded.stride > 0 ? decoded.stride : decoded.size.width * 4;
      return {
        data: data,
        width: decoded.size.width,
        height: decoded.size.height,
        stride: strideBytes,
        motion: motion
      };
    } finally {
      pixelMap?.release();
      imageSource?.release();
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (_e) {
          // 关闭失败不影响结果
        }
      }
    }
  }
}
