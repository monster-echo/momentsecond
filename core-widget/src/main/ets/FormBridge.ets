import { formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * 桌面卡片桥接：主进程把数据推给「正在桌面上运行」的全部卡片。
 * 用系统枚举代替自己记账：用户在桌面删卡片时应用收不到通知，自己记的 id 会越积越多。
 */
export class FormBridge {
  /** 桌面上正在运行的卡片；拿不到（没有卡片 / 无权限）时返回空数组。 */
  static async runningForms(): Promise<formInfo.RunningFormInfo[]> {
    try {
      return await formProvider.getPublishedRunningFormInfos();
    } catch (e) {
      hilog.debug(0x0001, 'CoreWidget', 'no running forms: %{public}s', JSON.stringify(e));
      return [];
    }
  }

  /** 把同一份数据推给所有运行中的卡片，返回成功更新的数量。 */
  static async updateAll(binding: formBindingData.FormBindingData): Promise<number> {
    const forms = await FormBridge.runningForms();
    let updated = 0;
    for (const form of forms) {
      try {
        await formProvider.updateForm(form.formId, binding);
        updated += 1;
      } catch (e) {
        hilog.warn(0x0001, 'CoreWidget', 'updateForm failed %{public}s', JSON.stringify(e));
      }
    }
    return updated;
  }
}
