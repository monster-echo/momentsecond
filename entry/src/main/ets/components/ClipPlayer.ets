import { media } from '@kit.MediaKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'MomentPlayer';

/**
 * 循环播放一个本地 MP4 的小窗（截取预览、成片预览、当日回看都用它）。
 * srcPath 变化时自动换源。组件只负责铺满父容器，尺寸与比例由父容器决定。
 */
@ComponentV2
export struct ClipPlayer {
  @Param srcPath: string = '';
  @Param paused: boolean = false;
  private player: media.AVPlayer | null = null;
  private fd: number = -1;
  private loadedPath: string = '';
  private controller: XComponentController = new XComponentController();
  private surfaceId: string = '';
  private readonly surfaceKey: string = `clip_${Date.now()}_${Math.floor(Math.random() * 1000000)}`;

  aboutToDisappear(): void {
    this.release();
  }

  @Monitor('srcPath')
  onSourceChanged(): void {
    this.reload();
  }

  @Monitor('paused')
  onPausedChanged(): void {
    if (!this.player) {
      return;
    }
    try {
      if (this.paused) {
        this.player.pause();
      } else {
        this.player.play();
      }
    } catch (e) {
      hilog.warn(0x0001, TAG, 'toggle failed %{public}s', JSON.stringify(e));
    }
  }

  private async release(): Promise<void> {
    const player = this.player;
    this.player = null;
    this.loadedPath = '';
    if (player) {
      try {
        player.off('stateChange');
        player.off('error');
        await player.reset();
        await player.release();
      } catch (e) {
        hilog.warn(0x0001, TAG, 'release failed %{public}s', JSON.stringify(e));
      }
    }
    if (this.fd >= 0) {
      try {
        fs.closeSync(this.fd);
      } catch (_e) {
        // 已被播放器关闭
      }
      this.fd = -1;
    }
  }

  private async reload(): Promise<void> {
    const target = this.srcPath;
    await this.release();
    if (!target || !this.surfaceId || !fs.accessSync(target)) {
      return;
    }
    try {
      const stat = fs.statSync(target);
      this.fd = fs.openSync(target, fs.OpenMode.READ_ONLY).fd;
      const player = await media.createAVPlayer();
      this.player = player;
      this.loadedPath = target;
      player.on('stateChange', (state: string) => {
        if (state === 'initialized') {
          // surfaceId 只能在 initialized 之后设置；在 idle 态设置会被判 5400102 并静默丢弃，画面就没有输出目标。
          try {
            player.surfaceId = this.surfaceId;
          } catch (e) {
            hilog.warn(0x0001, TAG, 'set surface failed %{public}s', JSON.stringify(e));
          }
          player.prepare();
        } else if (state === 'prepared') {
          player.loop = true;
          player.play();
        }
      });
      player.on('error', (err: Object) => {
        hilog.warn(0x0001, TAG, 'player error %{public}s', JSON.stringify(err));
      });
      player.fdSrc = { fd: this.fd, offset: 0, length: stat.size };
    } catch (e) {
      hilog.warn(0x0001, TAG, 'reload failed %{public}s', JSON.stringify(e));
    }
  }

  build() {
    Stack() {
      XComponent({ id: this.surfaceKey, type: XComponentType.SURFACE, controller: this.controller })
        .width('100%')
        .height('100%')
        .onLoad(() => {
          this.surfaceId = this.controller.getXComponentSurfaceId();
          this.reload();
        })
        .onDestroy(() => {
          this.release();
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.media_bg'))
  }
}
