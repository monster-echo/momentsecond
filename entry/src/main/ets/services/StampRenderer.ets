import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { LengthMetricsUnit } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Colors } from '../common/Colors';
import { StampStyle } from '../common/Types';
import { Formats } from '../common/Formats';
import { maxOverlayBoxWidth, wrapCaptionLines } from '../model/JournalLogic';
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
 * 日期时间戳、当日备注字幕、片头标题卡与片尾署名卡的离屏渲染：
 * FFmpeg 这套构建不带 freetype，统一用离屏 Canvas 画成 PNG 再由引擎叠加或成段。
 */
export class StampRenderer {
  /**
   * 渲染单段叠加层：支持「仅日期角标」「仅当日备注字幕」「日期角标 + 当日备注字幕」三种独立组合。
   * 备注字幕严格在 `frameWidth - 64px` 内自动换行（最多 2 行，超出补省略号），绝不越出竖屏/横屏画幅。
   */
  static async renderStamp(
    context: common.Context,
    style: StampStyle,
    showCaption: boolean,
    dateKey: string,
    caption: string,
    frameWidth: number,
    frameHeight: number
  ): Promise<StampImage | null> {
    const hasDate = style !== 'none';
    const captionRaw = showCaption ? caption.trim() : '';
    if (!hasDate && !captionRaw) {
      return null;
    }
    try {
      const effectiveStyle: StampStyle = hasDate ? style : 'minimal';
      const spec = StampRenderer.specFor(effectiveStyle);
      const dateSize = Math.max(18, Math.round(frameHeight * spec.dateScale));
      const captionSize = Math.max(15, Math.round(dateSize * 0.68));
      const pad = Math.max(10, Math.round(dateSize * 0.55));
      const margin = Math.max(32, Math.round(frameWidth * 0.045));
      const maxBoxW = maxOverlayBoxWidth(frameWidth);
      const maxTextW = Math.max(80, maxBoxW - pad * 2);

      const probe = new OffscreenCanvasRenderingContext2D(8, 8, { antialias: true }, LengthMetricsUnit.PX);
      let dateText = '';
      let dateWidth = 0;
      if (hasDate) {
        dateText = StampRenderer.dateText(style, dateKey);
        probe.font = `${spec.weight} ${dateSize}px ${spec.family}`;
        dateWidth = Math.min(maxTextW, probe.measureText(dateText).width);
      }

      const captionFontFamily = spec.family === 'MomentHand' ? 'MomentHand' : 'sans-serif';
      let captionLines: string[] = [];
      let maxCaptionW = 0;
      if (captionRaw) {
        probe.font = `${captionSize}px ${captionFontFamily}`;
        captionLines = wrapCaptionLines(
          captionRaw,
          maxTextW,
          (seg: string): number => probe.measureText(seg).width,
          2
        );
        for (const line of captionLines) {
          const w = probe.measureText(line).width;
          if (w > maxCaptionW) {
            maxCaptionW = w;
          }
        }
      }

      const lineGap = Math.round(dateSize * 0.28);
      const captionLineH = Math.round(captionSize * 1.34);
      const dateBlockH = hasDate ? Math.round(dateSize * 1.18) : 0;
      const captionBlockH = captionLines.length > 0
        ? (hasDate ? lineGap : 0) + captionLines.length * captionLineH
        : 0;
      const width = Math.min(maxBoxW, Math.ceil(Math.max(dateWidth, maxCaptionW)) + pad * 2);
      const height = Math.max(24, Math.ceil(pad * 2 + dateBlockH + captionBlockH));

      const canvas = new OffscreenCanvasRenderingContext2D(width, height, { antialias: true }, LengthMetricsUnit.PX);
      // 胶片风或纯字幕（当字幕较长时用柔和暗底保证浅色画面可读性）
      const usePlate = spec.plate || (!hasDate && captionLines.length > 0);
      if (usePlate) {
        canvas.fillStyle = Colors.stampPlate;
        canvas.beginPath();
        canvas.roundRect(0, 0, width, height, Math.min(18, Math.round(height * 0.22)));
        canvas.fill();
      }
      canvas.textBaseline = 'middle';
      canvas.textAlign = 'left';
      if (!usePlate) {
        canvas.shadowColor = Colors.stampShadow;
        canvas.shadowBlur = Math.round(dateSize * 0.22);
        canvas.shadowOffsetY = Math.round(dateSize * 0.05);
      }

      let cursorY = pad;
      if (hasDate) {
        canvas.font = `${spec.weight} ${dateSize}px ${spec.family}`;
        canvas.fillStyle = spec.color;
        canvas.fillText(dateText, pad, cursorY + dateBlockH * 0.5);
        cursorY += dateBlockH + (captionLines.length > 0 ? lineGap : 0);
      }
      if (captionLines.length > 0) {
        canvas.font = `${captionSize}px ${captionFontFamily}`;
        canvas.fillStyle = usePlate ? Colors.stampWhite : spec.color;
        for (let i = 0; i < captionLines.length; i++) {
          canvas.fillText(captionLines[i], pad, cursorY + i * captionLineH + captionLineH * 0.5);
        }
      }

      const path = ClipFiles.tempFile(context, 'png');
      if (!(await StampRenderer.saveCanvas(canvas, width, height, path))) {
        return null;
      }
      const atTop = hasDate && spec.atTop;
      const out: StampImage = {
        path: path,
        x: margin,
        y: atTop ? margin : Math.max(margin, frameHeight - height - Math.round(frameHeight * 0.05)),
        width: width,
        height: height
      };
      return out;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'renderStamp failed %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /** 片头标题卡（1.5 秒）：深暖品牌渐变（>= 5.0:1 对比度）+ 项目标题 + 日期区间 + 片段数。 */
  static async renderIntro(
    context: common.Context,
    title: string,
    rangeSubtitle: string,
    countSubtitle: string,
    frameWidth: number,
    frameHeight: number
  ): Promise<string> {
    const path = ClipFiles.tempFile(context, 'png');
    try {
      const canvas = new OffscreenCanvasRenderingContext2D(frameWidth, frameHeight, { antialias: true },
        LengthMetricsUnit.PX);
      const gradient = canvas.createLinearGradient(0, 0, frameWidth, frameHeight);
      gradient.addColorStop(0, Colors.brandGradStart);
      gradient.addColorStop(1, Colors.brandGradEnd);
      canvas.fillStyle = gradient;
      canvas.fillRect(0, 0, frameWidth, frameHeight);

      const titleSize = Math.max(26, Math.round(Math.min(frameWidth, frameHeight) * 0.068));
      const subSize = Math.max(15, Math.round(titleSize * 0.42));
      const maxTitleW = Math.max(160, frameWidth - 96);

      canvas.textAlign = 'center';
      canvas.textBaseline = 'middle';
      canvas.font = `bold ${titleSize}px sans-serif`;
      const titleLines = wrapCaptionLines(
        title.trim() || '时光一秒',
        maxTitleW,
        (seg: string): number => canvas.measureText(seg).width,
        2
      );
      const titleLineH = Math.round(titleSize * 1.3);
      const centerY = frameHeight / 2;
      const startY = centerY - ((titleLines.length - 1) * titleLineH) / 2 - titleSize * 0.55;

      canvas.fillStyle = Colors.brandOnPrimary;
      for (let i = 0; i < titleLines.length; i++) {
        canvas.fillText(titleLines[i], frameWidth / 2, startY + i * titleLineH);
      }

      const afterTitleY = startY + (titleLines.length - 1) * titleLineH + titleSize * 0.95;
      canvas.font = `${subSize}px sans-serif`;
      canvas.fillStyle = Colors.brandOnSecondary;
      if (rangeSubtitle) {
        canvas.fillText(rangeSubtitle, frameWidth / 2, afterTitleY);
      }
      if (countSubtitle) {
        canvas.fillText(countSubtitle, frameWidth / 2, afterTitleY + Math.round(subSize * 1.65));
      }

      if (!(await StampRenderer.saveCanvas(canvas, frameWidth, frameHeight, path))) {
        return '';
      }
      return path;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'renderIntro failed %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /** 片尾署名卡：深暖品牌渐变（>= 5.0:1 对比度）+ 应用名与简短标语。 */
  static async renderOutro(context: common.Context, frameWidth: number, frameHeight: number): Promise<string> {
    const path = `${ClipFiles.cacheDir(context)}/outro_v2_${frameWidth}x${frameHeight}.png`;
    if (fs.accessSync(path)) {
      return path;
    }
    try {
      const canvas = new OffscreenCanvasRenderingContext2D(frameWidth, frameHeight, { antialias: true },
        LengthMetricsUnit.PX);
      const gradient = canvas.createLinearGradient(0, 0, frameWidth, frameHeight);
      gradient.addColorStop(0, Colors.brandGradStart);
      gradient.addColorStop(1, Colors.brandGradEnd);
      canvas.fillStyle = gradient;
      canvas.fillRect(0, 0, frameWidth, frameHeight);

      canvas.fillStyle = Colors.brandOnPrimary;
      canvas.textAlign = 'center';
      canvas.textBaseline = 'middle';
      const titleSize = Math.max(26, Math.round(Math.min(frameWidth, frameHeight) * 0.072));
      const sloganSize = Math.max(14, Math.round(titleSize * 0.36));
      canvas.font = `bold ${titleSize}px sans-serif`;
      canvas.fillText('时光一秒', frameWidth / 2, frameHeight / 2 - titleSize * 0.45);
      canvas.font = `${sloganSize}px sans-serif`;
      canvas.fillStyle = Colors.brandOnSecondary;
      canvas.fillText('每天 1 秒 · 记录时光', frameWidth / 2, frameHeight / 2 + titleSize * 0.65);
      if (!(await StampRenderer.saveCanvas(canvas, frameWidth, frameHeight, path))) {
        return '';
      }
      return path;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'renderOutro failed %{public}s', JSON.stringify(e));
      return '';
    }
  }

  /**
   * 跨月章节分隔卡（1.0 秒）：深暖品牌渐变（>= 5.30:1 对比度）+ 月份章节标题（如 `2026 · 11月`）+ 瞬间数。
   */
  static async renderChapterDivider(
    context: common.Context,
    ymKey: string,
    title: string,
    countSubtitle: string,
    frameWidth: number,
    frameHeight: number
  ): Promise<string> {
    const safeKey = ymKey.replace(/[^0-9-]/g, '');
    const safeCount = countSubtitle.replace(/[^0-9]/g, '') || '0';
    const path = `${ClipFiles.cacheDir(context)}/chapter_v1_${safeKey}_${safeCount}_${frameWidth}x${frameHeight}.png`;
    if (fs.accessSync(path)) {
      return path;
    }
    try {
      const canvas = new OffscreenCanvasRenderingContext2D(frameWidth, frameHeight, { antialias: true },
        LengthMetricsUnit.PX);
      const gradient = canvas.createLinearGradient(0, 0, frameWidth, frameHeight);
      gradient.addColorStop(0, Colors.brandGradStart);
      gradient.addColorStop(1, Colors.brandGradEnd);
      canvas.fillStyle = gradient;
      canvas.fillRect(0, 0, frameWidth, frameHeight);

      const minDim = Math.min(frameWidth, frameHeight);
      const titleSize = Math.max(26, Math.round(minDim * 0.068));
      const subSize = Math.max(15, Math.round(titleSize * 0.44));
      const centerY = frameHeight / 2;

      canvas.textAlign = 'center';
      canvas.textBaseline = 'middle';
      canvas.font = `bold ${titleSize}px sans-serif`;
      canvas.fillStyle = Colors.brandOnPrimary;
      canvas.fillText(title, frameWidth / 2, centerY - titleSize * 0.52);

      // 装饰细横线，突出胶片章节感
      const ruleHalfW = Math.max(28, Math.round(minDim * 0.06));
      const ruleY = Math.round(centerY + titleSize * 0.14);
      canvas.strokeStyle = Colors.brandOnSecondary;
      canvas.lineWidth = Math.max(2, Math.round(minDim * 0.003));
      canvas.beginPath();
      canvas.moveTo(frameWidth / 2 - ruleHalfW, ruleY);
      canvas.lineTo(frameWidth / 2 + ruleHalfW, ruleY);
      canvas.stroke();

      canvas.font = `${subSize}px sans-serif`;
      canvas.fillStyle = Colors.brandOnSecondary;
      canvas.fillText(countSubtitle, frameWidth / 2, centerY + titleSize * 0.72);

      if (!(await StampRenderer.saveCanvas(canvas, frameWidth, frameHeight, path))) {
        return '';
      }
      return path;
    } catch (e) {
      hilog.warn(0x0001, TAG, 'renderChapterDivider failed %{public}s', JSON.stringify(e));
      return '';
    }
  }

  private static specFor(style: StampStyle): StampStyleSpec {
    const film: StampStyleSpec = {
      dateScale: 0.026,
      family: 'monospace',
      weight: 'bold',
      color: Colors.filmAmber,
      plate: true,
      atTop: true
    };
    const hand: StampStyleSpec = {
      dateScale: 0.03,
      family: 'MomentHand',
      weight: 'normal',
      color: Colors.stampWhite,
      plate: false,
      atTop: false
    };
    const minimal: StampStyleSpec = {
      dateScale: 0.024,
      family: 'sans-serif',
      weight: 'normal',
      color: Colors.stampWhite,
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
