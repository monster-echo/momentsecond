import { fileIo as fs } from '@kit.CoreFileKit';

/**
 * 沙盒路径与「系统交回来的 URI」之间搬运文件。
 * 相册创建对话框、文件保存/选择面板给的是 URI（file://media/... 、file://docs/...）：
 * 这种 URI 不能直接当路径交给 copyFileSync（会报 13900002），必须开文件描述符再拷。
 * 目标文件由系统预先创建，写失败时不一定抛错，所以搬完回读一次大小。
 */
export class FileOutput {
  /** 沙盒路径 → 系统 URI（保存成片、导出备份）。 */
  static writeToUri(srcPath: string, destUri: string): void {
    const srcFd = fs.openSync(srcPath, fs.OpenMode.READ_ONLY).fd;
    try {
      const destFd = fs.openSync(destUri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC).fd;
      try {
        fs.copyFileSync(srcFd, destFd);
      } finally {
        fs.closeSync(destFd);
      }
    } finally {
      fs.closeSync(srcFd);
    }
    if (fs.statSync(destUri).size === 0) {
      throw new Error('没能写入目标文件');
    }
  }

  /** 系统 URI → 沙盒路径（读取用户选中的备份文件）。 */
  static readUriToPath(srcUri: string, destPath: string): void {
    const srcFd = fs.openSync(srcUri, fs.OpenMode.READ_ONLY).fd;
    try {
      const destFd = fs.openSync(destPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC).fd;
      try {
        fs.copyFileSync(srcFd, destFd);
      } finally {
        fs.closeSync(destFd);
      }
    } finally {
      fs.closeSync(srcFd);
    }
    if (fs.statSync(destPath).size === 0) {
      throw new Error('选中的文件是空的');
    }
  }
}
