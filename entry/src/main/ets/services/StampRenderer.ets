import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { LengthMetricsUnit } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { StampStyle } from '../common/Types';
import { Formats } from '../common/Formats';
import { ClipFiles } from './ClipFiles';

const TAG = 'MomentStamp';

/** 一张叠在成片上的小图，以及它左上角在成片里的落点（单位是输出像素）。 */
export interface StampImage {
  path: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

interface StampStyleSpec {
  /** 日期文字大小，按成片高度的比例 */
  dateScale: number;
  family: string;
  weight: number | string;
  color: string;
  /** 是否带深色底板（胶片风） */
  plate: boolean;
  atTop: boolean;
}

/**
 * 日期时间戳与当日备注的渲染：FFmpeg 这套构建没有 drawtext（不带 freetype），
 * 所以用离屏 Canvas 画成一张透明底的 PNG，再由引擎 overlay 上去。
 */
export class StampRenderer {
  static async renderStamp(context: common.Context, style: StampStyle, dateKey: string, caption: string,
    frameWidth: number, frameHeight: number): Promise<StampImage | null> {
    if (style === 'none') {
      return null;
    }
    try {
      const spec = StampRenderer.specFor(style);
      const dateSize = Math.max(18, Math.round(frameHeight * spec.dateScale));
      const captionSize = Math.max(14, Math.round(dateSize * 0.64));
      const pad = Math.max(8, Math.round(dateSize * 0.55));
      const dateText = StampRenderer.dateText(style, dateKey);
      const captionText = caption.trim();

      // 先量尺寸再正式画：画布不能动态变大
      const probe = new OffscreenCanvasRenderingContext2D(8, 8, { antialias: true }, LengthMetricsUnit.PX);
      probe.font = `${spec.weight} ${dateSize}px ${spec.family}`;
      const dateWidth = probe.measureText(dateText).width;
      let captionWidth = 0;
      if (captionText) {
        probe.font = `${captionSize}px sans-serif`;
        captionWidth = probe.measureText(captionText).width;
      }
      const lineGap = Math.round(dateSize * 0.28);
      const width = Math.ceil(Math.max(dateWidth, captionWidth)) + pad * 2;
      const height = Math.ceil(pad * 2 + dateSize * 1.18 + (captionText ? lineGap + captionSize * 1.3 : 0));

      const canvas = new OffscreenCanvasRenderingContext2D(width, height, { antialias: true }, LengthMetricsUnit.PX);
      if (spec.plate) {
        canvas.fillStyle = 'rgba(20,16,14,0.72)';
        canvas.beginPath();
        canvas.roundRect(0, 0, width, height, Math.round(height * 0.2));
        canvas.fill();
      }
      canvas.textBaseline = 'middle';
      canvas.textAlign = 'left';
      canvas.font = `${spec.weight} ${dateSize}px ${spec.family}`;
      canvas.fillStyle = spec.color;
      if (!spec.plate) {
        // 直接压在画面上的字加一层柔和阴影，亮画面上也读得清
        canvas.shadowColor = 'rgba(0,0,0,0.55)';
        canvas.shadowBlur = Math.round(dateSize * 0.2);
        canvas.shadowOffsetY = Math.round(dateSize * 0.04);
      }
      canvas.fillText(dateText, pad, pad + dateSize * 0.59);
      if (captionText) {
        canvas.font = `${captionSize}px ${spec.family === 'MomentHand' ? 'MomentHand' : 'sans-serif'}`;
        canvas.fillStyle = spec.plate ? 'rgba(255,255,255,0.94)' : spec.color;
        canvas.fillText(captionText, pad, pad + dateSize * 1.18 + lineGap + captionSize * 0.65);
      }

      const path = ClipFiles.tempFile(context, 'png');
      if (!(await StampRenderer.saveCanvas(canvas, width, height, path))) {
        return null;
      }
      const margin = Math.round(frameWidth * 0.045);
      const image: StampImage = {
        path: path,
        x: margin,
        y: spec.atTop ? margin : frameHeight - height - Math.round(frameHeight * 0.05),
        width: width,
        height: height
      };
      return image;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'renderStamp failed %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /** 片尾署名卡：品牌色底 + 一句话，按输出分辨率画满一帧。 */
  static async renderOutro(context: common.Context, frameWidth: number, frameHeight: number): Promise<string> {
    const path = `${ClipFiles.cacheDir(context)}/outro_${frameWidth}x${frameHeight}.png`;
    if (fs.accessSync(path)) {
      return path;
    }
    try {
      const canvas = new OffscreenCanvasRenderingContext2D(frameWidth, frameHeight, { antialias: true },
        LengthMetricsUnit.PX);
      const gradient = canvas.createLinearGradient(0, 0, frameWidth, frameHeight);
      gradient.addColorStop(0, '#FF7A45');
      gradient.addColorStop(1, '#E8602A');
      canvas.fillStyle = gradient;
      canvas.fillRect(0, 0, frameWidth, frameHeight);
      canvas.fillStyle = '#FFFFFF';
      canvas.textAlign = 'center';
      canvas.textBaseline = 'middle';
      const titleSize = Math.round(frameHeight * 0.075);
      const sloganSize = Math.round(titleSize * 0.3);
      canvas.font = `bold ${titleSize}px sans-serif`;
      canvas.fillText('时光一秒', frameWidth / 2, frameHeight / 2 - titleSize * 0.5);
      canvas.font = `${sloganSize}px sans-serif`;
      canvas.fillStyle = 'rgba(255,255,255,0.9)';
      canvas.fillText('用每天的 1 秒，攒一部人生电影', frameWidth / 2, frameHeight / 2 + titleSize * 0.75);
      if (!(await StampRenderer.saveCanvas(canvas, frameWidth, frameHeight, path))) {
        return '';
      }
      return path;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'renderOutro failed %{public}s', JSON.stringify(e));
      return '';
    }
  }

  private static specFor(style: StampStyle): StampStyleSpec {
    const film: StampStyleSpec = {
      dateScale: 0.026,
      family: 'monospace',
      weight: 'bold',
      color: '#FFE2B5',
      plate: true,
      atTop: true
    };
    const hand: StampStyleSpec = {
      dateScale: 0.03,
      family: 'MomentHand',
      weight: 'normal',
      color: '#FFFFFF',
      plate: false,
      atTop: false
    };
    const minimal: StampStyleSpec = {
      dateScale: 0.024,
      family: 'sans-serif',
      weight: 'lighter',
      color: '#FFFFFF',
      plate: false,
      atTop: false
    };
    return style === 'film' ? film : style === 'hand' ? hand : minimal;
  }

  /** 胶片风用「'」分隔的橙底时间码，其余是 2026.11.28。 */
  private static dateText(style: StampStyle, dateKey: string): string {
    if (style === 'film') {
      const parts = dateKey.split('-');
      return `'${parts[0].substring(2)}'${parts[1]}'${parts[2]}`;
    }
    return Formats.stampDate(dateKey);
  }

  private static async saveCanvas(canvas: OffscreenCanvasRenderingContext2D, width: number, height: number,
    path: string): Promise<boolean> {
    let pixelMap: image.PixelMap | null = null;
    let packer: image.ImagePacker | null = null;
    try {
      pixelMap = canvas.getPixelMap(0, 0, width, height);
      // 离屏画布会把传入的尺寸当 vp 再乘屏幕密度（本机密度 3.25 时 720×1280 变成 2340×4160），
      // 而角标是按「成片像素」定位的，尺寸不归一下就会被裁掉。这里统一缩回目标像素尺寸。
      const info = pixelMap.getImageInfoSync();
      const scale = width / info.size.width;
      if (info.size.width !== width || info.size.height !== height) {
        await pixelMap.scale(scale, scale);
      }
      packer = image.createImagePacker();
      const option: image.PackingOption = { format: 'image/png', quality: 100 };
      const bytes: ArrayBuffer = await packer.packToData(pixelMap, option);
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, bytes);
      fs.closeSync(file);
      return true;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'saveCanvas failed %{public}s', JSON.stringify(e));
      return false;
    } finally {
      packer?.release();
      pixelMap?.release();
    }
  }
}
