import { formBindingData } from '@kit.FormKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FormBridge, FormSnapshotStore } from 'core-widget';
import { AppStore } from '../services/AppStore';
import { Formats } from '../common/Formats';
import { recordedThisYear, streakCount } from '../common/Calendar';
import { recentSevenDayDots, WeekDayDot } from '../model/JournalLogic';

const TAG = 'MomentWidget';

/** formImages 需要有明确声明类型的对象；卡片侧固定用 memory://thumb 引用。 */
export class ThumbImageHolder {
  thumb: number = -1;
}

/** 推给 2×2 与 2×4 服务卡片的数据：桌面进程只做展示，所有取数都在这里完成。 */
export interface CardPayload {
  projectName: string;
  todayDone: boolean;
  streak: number;
  yearCount: number;
  dayTitle: string;
  thumbPath: string;
  hasThumb: boolean;
  weekDays: WeekDayDot[];
  formImages?: ThumbImageHolder;
}

/** 服务卡片的唯一数据来源：主进程写入快照 + 主动推送，卡片进程只读快照。 */
export class WidgetPublisher {
  static buildPayload(store: AppStore, thumbFd: number): CardPayload {
    const project = store.currentProject();
    const now = new Date();
    const today = Formats.dateKey(now);
    const dates = store.clips.map((c): string => c.date);
    const payload: CardPayload = {
      projectName: project ? project.name : '时光一秒',
      todayDone: store.clipOn(today) !== null,
      streak: streakCount(store.clips, today),
      yearCount: recordedThisYear(store.clips, today),
      dayTitle: Formats.dayTitle(now),
      thumbPath: store.latestThumbPath(),
      hasThumb: false,
      weekDays: recentSevenDayDots(dates, today)
    };
    payload.hasThumb = payload.thumbPath !== '';
    if (thumbFd >= 0) {
      const holder = new ThumbImageHolder();
      holder.thumb = thumbFd;
      payload.formImages = holder;
    }
    return payload;
  }

  /** 把最新状态推给桌面上已添加的卡片；没有卡片时静默返回。 */
  static async publish(store: AppStore): Promise<number> {
    const context = store.context;
    if (!context) {
      return 0;
    }
    let thumbFd = -1;
    const thumb = store.latestThumbPath();
    if (thumb) {
      try {
        thumbFd = fs.openSync(thumb, fs.OpenMode.READ_ONLY).fd;
      } catch (_e) {
        thumbFd = -1;
      }
    }
    // 快照里不能带 fd：卡片进程拿到的编号在自己进程里没有意义，它只按路径自己开
    FormSnapshotStore.saveSnapshot(store.prefs, JSON.stringify(WidgetPublisher.buildPayload(store, -1)));
    const binding = formBindingData.createFormBindingData(WidgetPublisher.buildPayload(store, thumbFd));
    let updated = 0;
    try {
      updated = await FormBridge.updateAll(binding);
    } finally {
      if (thumbFd >= 0) {
        try {
          fs.closeSync(thumbFd);
        } catch (_e) {
          // 已被系统关闭
        }
      }
    }
    hilog.info(0x0001, TAG, 'published to %{public}d forms', updated);
    return updated;
  }
}
