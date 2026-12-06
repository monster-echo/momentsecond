import { hilog } from '@kit.PerformanceAnalysisKit';
import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';

const DOMAIN = 0x0001;
const TAG = 'MomentBackup';

/**
 * 系统备份与手机克隆扩展能力：允许 HarmonyOS 备份服务完整保留沙盒内的项目本媒体切片、SQLite 数据库与本地偏好。
 */
export default class EntryBackupAbility extends BackupExtensionAbility {
  async onBackup(): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onBackup completed');
    await Promise.resolve();
  }

  async onRestore(bundleVersion: BundleVersion): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onRestore from %{public}s (%{public}d)', bundleVersion.name, bundleVersion.code);
    await Promise.resolve();
  }
}
