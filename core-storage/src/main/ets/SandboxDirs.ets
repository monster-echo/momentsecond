import { fileIo as fs } from '@kit.CoreFileKit';

/** 应用沙盒目录的常用操作：建目录、算占用、清空。全部同步实现，路径都是沙盒内绝对路径。 */
export class SandboxDirs {
  static exists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (_e) {
      return false;
    }
  }

  static ensureDir(dir: string): void {
    if (!SandboxDirs.exists(dir)) {
      fs.mkdirSync(dir, true);
    }
  }

  static listFiles(dir: string): string[] {
    if (!SandboxDirs.exists(dir)) {
      return [];
    }
    try {
      return fs.listFileSync(dir).sort();
    } catch (_e) {
      return [];
    }
  }

  static fileExists(path: string): boolean {
    if (!SandboxDirs.exists(path)) {
      return false;
    }
    try {
      return !fs.statSync(path).isDirectory();
    } catch (_e) {
      return false;
    }
  }

  static fileSize(path: string): number {
    if (!SandboxDirs.fileExists(path)) {
      return 0;
    }
    try {
      return fs.statSync(path).size;
    } catch (_e) {
      return 0;
    }
  }

  /** 目录下所有普通文件的大小之和（递归）。文件很多时放到任务队列里调用。 */
  static dirSizeBytes(dir: string): number {
    if (!SandboxDirs.exists(dir)) {
      return 0;
    }
    let total = 0;
    for (const name of SandboxDirs.listFiles(dir)) {
      const child = `${dir}/${name}`;
      try {
        if (fs.statSync(child).isDirectory()) {
          total += SandboxDirs.dirSizeBytes(child);
        } else {
          total += fs.statSync(child).size;
        }
      } catch (_e) {
        // 单个条目读不到就跳过，不影响整体统计
      }
    }
    return total;
  }

  static removeQuietly(path: string): void {
    if (!SandboxDirs.exists(path)) {
      return;
    }
    try {
      if (fs.statSync(path).isDirectory()) {
        fs.rmdirSync(path);
      } else {
        fs.unlinkSync(path);
      }
    } catch (_e) {
      // 删除失败不向上抛：多半是文件已不存在
    }
  }

  /** 清空目录内容但保留目录本身。 */
  static clearDir(dir: string): void {
    for (const name of SandboxDirs.listFiles(dir)) {
      SandboxDirs.removeQuietly(`${dir}/${name}`);
    }
  }
}
