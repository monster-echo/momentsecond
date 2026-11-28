import { zlib } from '@kit.BasicServicesKit';
import { SandboxDirs } from './SandboxDirs';

/** 备份文件里的条目数，恢复流程的预览弹窗用。 */
export interface BackupSummary {
  recordCount: number;
  fileCount: number;
}

/**
 * 目录 ⇄ ZIP。基于系统 zlib：compressFile 支持直接把目录压成归档，
 * 解压时要求目标目录已存在。
 */
export class ZipBackup {
  static async compressDir(srcDir: string, outPath: string): Promise<void> {
    SandboxDirs.removeQuietly(outPath);
    await zlib.compressFile(srcDir, outPath, {
      level: zlib.CompressLevel.COMPRESS_LEVEL_BEST_SPEED,
      strategy: zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY
    });
  }

  static async decompressTo(zipPath: string, outDir: string): Promise<void> {
    SandboxDirs.ensureDir(outDir);
    await zlib.decompressFile(zipPath, outDir);
  }
}
