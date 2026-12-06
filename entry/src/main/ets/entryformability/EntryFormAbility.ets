import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { dateKeyOf, recentSevenDayDots, WeekDayDot } from '../model/JournalLogic';

const LOG_TAG: string = 'MomentFormAbility';
const PREFS_NAME: string = 'moment_prefs';

/** 快照里只有可跨进程的纯数据：缩略图用路径表示，fd 由卡片进程自己打开。 */
class SnapshotData {
  projectName: string = '时光一秒';
  todayDone: boolean = false;
  streak: number = 0;
  yearCount: number = 0;
  dayTitle: string = '';
  thumbPath: string = '';
  hasThumb: boolean = false;
  weekDays: WeekDayDot[] = recentSevenDayDots([], dateKeyOf(new Date()));
}

/** formImages 需要「有明确声明类型」的对象；卡片侧固定用 memory://thumb 引用。 */
class ThumbImageHolder {
  thumb: number = -1;
}

class CardPayload {
  projectName: string = '时光一秒';
  todayDone: boolean = false;
  streak: number = 0;
  yearCount: number = 0;
  dayTitle: string = '';
  hasThumb: boolean = false;
  weekDays: WeekDayDot[] = [];
  formImages?: ThumbImageHolder;
}

/**
 * 「今日一秒」(2×2) 与「近七天打卡」(2×4) 桌面服务卡片的数据提供方。
 */
export default class EntryFormAbility extends FormExtensionAbility {
  private thumbFd: number = -1;
  private thumbPath: string = '';

  private readSnapshot(): SnapshotData {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(this.context, { name: PREFS_NAME });
      const raw: string = store.getSync('widget_snapshot', '') as string;
      if (raw) {
        const parsed = JSON.parse(raw) as SnapshotData;
        if (!Array.isArray(parsed.weekDays) || parsed.weekDays.length === 0) {
          parsed.weekDays = recentSevenDayDots([], dateKeyOf(new Date()));
        }
        if (typeof parsed.yearCount !== 'number') {
          parsed.yearCount = 0;
        }
        return parsed;
      }
    } catch (e) {
      hilog.warn(0x0001, LOG_TAG, 'read snapshot failed: %{public}s', JSON.stringify(e));
    }
    return new SnapshotData();
  }

  /** 同一进程内复用句柄，避免卡片频繁刷新时反复开关文件。 */
  private openThumb(path: string): number {
    if (!path) {
      return -1;
    }
    if (this.thumbFd >= 0 && this.thumbPath === path) {
      return this.thumbFd;
    }
    this.closeThumb();
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      this.thumbFd = file.fd;
      this.thumbPath = path;
      return this.thumbFd;
    } catch (e) {
      hilog.warn(0x0001, LOG_TAG, 'open thumb failed: %{public}s', JSON.stringify(e));
      return -1;
    }
  }

  private closeThumb(): void {
    if (this.thumbFd < 0) {
      return;
    }
    try {
      fs.closeSync(this.thumbFd);
    } catch (_e) {
      // Ignore
    }
    this.thumbFd = -1;
    this.thumbPath = '';
  }

  private toBinding(data: SnapshotData): formBindingData.FormBindingData {
    const payload = new CardPayload();
    payload.projectName = data.projectName;
    payload.todayDone = data.todayDone;
    payload.streak = data.streak;
    payload.yearCount = data.yearCount;
    payload.dayTitle = data.dayTitle;
    payload.weekDays = data.weekDays;
    const fd = data.hasThumb && data.thumbPath ? this.openThumb(data.thumbPath) : -1;
    payload.hasThumb = fd >= 0;
    if (fd >= 0) {
      const holder = new ThumbImageHolder();
      holder.thumb = fd;
      payload.formImages = holder;
    }
    return formBindingData.createFormBindingData(payload);
  }

  onAddForm(_want: Want): formBindingData.FormBindingData {
    return this.toBinding(this.readSnapshot());
  }

  onUpdateForm(formId: string): void {
    const binding = this.toBinding(this.readSnapshot());
    formProvider.updateForm(formId, binding).catch((e: Error) => {
      hilog.warn(0x0001, LOG_TAG, 'updateForm failed: %{public}s', e.message);
    });
  }

  onFormEvent(formId: string, message: string): void {
    if (message === 'refresh') {
      this.onUpdateForm(formId);
    }
  }

  onRemoveForm(formId: string): void {
    this.closeThumb();
    hilog.info(0x0001, LOG_TAG, 'form removed: %{public}s', formId);
  }

  onAcquireFormState(_want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }
}
