import { PrefsStore } from 'core-storage';

/**
 * 卡片数据快照：主进程写入，FormExtensionAbility 进程只读。
 * 卡片进程里任何一次 onAddForm 卡住都会让桌面留白，所以这里只做一次同步读。
 */
export class FormSnapshotStore {
  private static readonly KEY_SNAPSHOT = 'widget_snapshot';
  private static readonly KEY_FORMS = 'widget_form_ids';
  private static readonly KEY_READY = 'widget_ready';

  /** 主进程：写入快照并标记就绪。 */
  static saveSnapshot(prefs: PrefsStore, json: string): void {
    prefs.put(FormSnapshotStore.KEY_SNAPSHOT, json);
    prefs.put(FormSnapshotStore.KEY_READY, true);
  }

  /** 卡片进程：读快照；从未写入过时返回空串。 */
  static readSnapshot(prefs: PrefsStore): string {
    if (!prefs.getBool(FormSnapshotStore.KEY_READY, false)) {
      return '';
    }
    return prefs.getString(FormSnapshotStore.KEY_SNAPSHOT, '');
  }

  static addFormId(prefs: PrefsStore, formId: string): void {
    const ids = prefs.getStringSet(FormSnapshotStore.KEY_FORMS);
    if (!ids.includes(formId)) {
      ids.push(formId);
      prefs.putStringSet(FormSnapshotStore.KEY_FORMS, ids);
    }
  }

  static removeFormId(prefs: PrefsStore, formId: string): void {
    const ids = prefs.getStringSet(FormSnapshotStore.KEY_FORMS).filter((id: string) => id !== formId);
    prefs.putStringSet(FormSnapshotStore.KEY_FORMS, ids);
  }

  static formIds(prefs: PrefsStore): string[] {
    return prefs.getStringSet(FormSnapshotStore.KEY_FORMS);
  }
}
