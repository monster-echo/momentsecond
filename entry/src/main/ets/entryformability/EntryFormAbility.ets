import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FormSnapshotStore } from 'core-widget';

const LOG_TAG: string = 'MomentFormAbility';
const PREFS_NAME: string = 'moment_prefs';

/** 快照里只有可跨进程的纯数据：缩略图用路径表示，fd 由卡片进程自己打开。 */
class SnapshotData {
  projectName: string = '时光一秒';
  todayDone: boolean = false;
  streak: number = 0;
  dayTitle: string = '';
  thumbPath: string = '';
  hasThumb: boolean = false;
}

/** formImages 需要「有明确声明类型」的对象；卡片侧固定用 memory://thumb 引用。 */
class ThumbImageHolder {
  thumb: number = -1;
}

class CardPayload {
  projectName: string = '时光一秒';
  todayDone: boolean = false;
  streak: number = 0;
  dayTitle: string = '';
  hasThumb: boolean = false;
  formImages?: ThumbImageHolder;
}

/**
 * 「今日一秒」桌面卡片的数据提供方。
 *
 * 卡片进程里任何一次 onAddForm 卡住都会让桌面留白，所以这里只做一次同步的偏好读取，
 * 不碰数据库、不发起引擎任务；数据由主进程在每次入库 / 删除后写入快照并主动推送。
 */
export default class EntryFormAbility extends FormExtensionAbility {
  private thumbFd: number = -1;
  private thumbPath: string = '';

  private readSnapshot(): SnapshotData {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(this.context, { name: PREFS_NAME });
      const raw: string = store.getSync('widget_snapshot', '') as string;
      if (raw) {
        return JSON.parse(raw) as SnapshotData;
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
    payload.dayTitle = data.dayTitle;
    const fd = data.hasThumb && data.thumbPath ? this.openThumb(data.thumbPath) : -1;
    payload.hasThumb = fd >= 0;
    if (fd >= 0) {
      const holder = new ThumbImageHolder();
      holder.thumb = fd;
      payload.formImages = holder;
    }
    return formBindingData.createFormBindingData(payload);
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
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

  onAcquireFormState(want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }
}
