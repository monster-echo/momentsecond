import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConstants } from '../common/Constants';

const TAG = 'MomentReminder';

/** 每日打卡提醒：系统代理提醒，到点由系统弹通知，断网可用；换机后需要重新设置。 */
export class ReminderService {
  private static reminderId: number = -1;

  static setReminderId(id: number): void {
    ReminderService.reminderId = id;
  }

  static getReminderId(): number {
    return ReminderService.reminderId;
  }

  static async enable(context: common.Context, hour: number, minute: number): Promise<void> {
    // 代理提醒走通知渠道：先拿到「允许通知」，再登记一个社交类渠道
    if (!notificationManager.isNotificationEnabledSync()) {
      await notificationManager.requestEnableNotification(context as common.UIAbilityContext);
    }
    // 用户刚点完「允许」时开关会晚一拍才生效，此时发布会被判「通知未开启」
    for (let attempt = 0; attempt < 6 && !notificationManager.isNotificationEnabledSync(); attempt++) {
      await ReminderService.pause(150);
    }
    const slot: notificationManager.NotificationSlot = {
      notificationType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      desc: '每日记录提醒'
    };
    await reminderAgentManager.addNotificationSlot(slot);
    await ReminderService.disable();
    // 本应用只会有这一条提醒；本地记录的 id 丢失时（如换机、重装），顺手清掉系统里残留的旧提醒
    try {
      await reminderAgentManager.cancelAllReminders();
    } catch (_e) {
      // 没有残留时忽略
    }

    const wantAgent: reminderAgentManager.WantAgent = {
      pkgName: AppConstants.BUNDLE_NAME,
      abilityName: 'EntryAbility'
    };
    const request: reminderAgentManager.ReminderRequestAlarm = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_ALARM,
      hour: hour,
      minute: minute,
      daysOfWeek: [1, 2, 3, 4, 5, 6, 7],
      actionButton: [{ title: '知道了', type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE }],
      wantAgent: wantAgent,
      maxScreenWantAgent: wantAgent,
      title: '记录今天的 1 秒',
      content: '拍一张、选一段，一年后就是一部电影',
      notificationId: 1001,
      tapDismissed: true
    };
    const id = await reminderAgentManager.publishReminder(request);
    ReminderService.reminderId = id;
    hilog.info(0x0001, TAG, 'reminder published id=%{public}d at %{public}d:%{public}d', id, hour, minute);
  }

  private static pause(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(() => resolve(), ms);
    });
  }

  static async disable(): Promise<void> {
    if (ReminderService.reminderId < 0) {
      return;
    }
    try {
      await reminderAgentManager.cancelReminder(ReminderService.reminderId);
    } catch (e) {
      // 通知被用户在系统里清掉时这里会报错，提醒本身已经不存在了
      hilog.info(0x0001, TAG, 'cancel reminder ended: %{public}s', JSON.stringify(e));
    }
    ReminderService.reminderId = -1;
  }
}
