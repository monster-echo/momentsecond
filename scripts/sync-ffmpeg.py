#!/usr/bin/env python3
"""同步媒体引擎依赖：FFmpeg 8.0（OpenHarmony ohcodec 分支）预编译库 + 公开头文件。

来源说明（2026-11-28 核实）：
- 预编译 .so：ohpm 包 @ohos/ijkplayer 的 libs/arm64-v8a，是 OpenHarmony ohos_ffmpeg
  分支（gitcode CPF-ApplicationTPC/ohos_ffmpeg，分支 ohos-n8.0）的产物，
  带 ohcodec 硬件编解码封装，LGPL-2.1+，本工程只做动态链接。
- 头文件：与上面同一个源码树，公开头文件和上游 FFmpeg 8.0 逐字节一致。

用法：
  scripts/sync-ffmpeg.py --ohpm-root <harmony-webdav-player/oh_modules/.ohpm> \
                         --src <ohos_ffmpeg 源码目录>
"""
import argparse
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIB_OUT = ROOT / 'entry' / 'libs' / 'arm64-v8a'
INC_OUT = ROOT / 'entry' / 'src' / 'main' / 'cpp' / 'third_party' / 'ffmpeg' / 'include'
LIBS = ['libavutil.so', 'libswresample.so', 'libavcodec.so', 'libavformat.so',
        'libswscale.so', 'libavfilter.so', 'libssl.so.3', 'libcrypto.so.3']
PUBLIC_LIBS = ['libavutil', 'libavcodec', 'libavformat', 'libavfilter', 'libswscale', 'libswresample']


def public_headers(makefile: Path) -> list[str]:
    """从 Makefile 的 HEADERS = a.h b.h \\ 续行块里取出公开头文件清单。"""
    names: list[str] = []
    in_block = False
    for line in makefile.read_text(encoding='utf-8').splitlines():
        if not in_block:
            if line.startswith('HEADERS'):
                in_block = True
            else:
                continue
        body = line.split('=', 1)[1] if '=' in line and not line.startswith((' ', '\t')) else line
        more = body.rstrip().endswith('\\')
        names.extend(t for t in body.replace('\\', ' ').split() if t.endswith('.h'))
        if not more:
            break
    return names


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--ohpm-root', required=True, help='含 @ohos+ijkplayer@x.y.z 的 .ohpm 目录')
    ap.add_argument('--src', required=True, help='ohos_ffmpeg 源码目录（ohos-n8.0 分支）')
    args = ap.parse_args()

    ohpm = Path(args.ohpm_root)
    pkgs = sorted(ohpm.glob('@ohos+ijkplayer@*/oh_modules/@ohos/ijkplayer/libs/arm64-v8a'),
                  key=lambda p: [int(x) if x.isdigit() else x for x in re.split(r'[.@]', p.parts[-5])])
    if not pkgs:
        print(f'未找到 ijkplayer 预编译库：{ohpm}', file=sys.stderr)
        return 1
    src_libs = pkgs[-1]
    print(f'预编译库来源：{src_libs}')
    LIB_OUT.mkdir(parents=True, exist_ok=True)
    for name in LIBS:
        shutil.copy2(src_libs / name, LIB_OUT / name)
        print(f'  libs  {name}')

    src = Path(args.src)
    release = (src / 'RELEASE').read_text().strip()
    if not release.startswith('8.'):
        print(f'只支持 FFmpeg 8.0 头文件，当前源码 RELEASE={release}', file=sys.stderr)
        return 1
    if INC_OUT.exists():
        shutil.rmtree(INC_OUT)
    for lib in PUBLIC_LIBS:
        headers = public_headers(src / lib / 'Makefile')
        out_dir = INC_OUT / lib
        out_dir.mkdir(parents=True)
        for h in headers:
            shutil.copy2(src / lib / h, out_dir / h)
        print(f'  include {lib}: {len(headers)} 个头文件')

    # configure 阶段生成的两个头文件，内容对 aarch64 小端是固定的
    (INC_OUT / 'libavutil' / 'avconfig.h').write_text(
        '#ifndef AVUTIL_AVCONFIG_H\n#define AVUTIL_AVCONFIG_H\n'
        '#define AV_HAVE_BIGENDIAN 0\n#define AV_HAVE_FAST_UNALIGNED 1\n#endif\n')
    (INC_OUT / 'libavutil' / 'ffversion.h').write_text(
        f'#ifndef AVUTIL_FFVERSION_H\n#define AVUTIL_FFVERSION_H\n'
        f'#define FFMPEG_VERSION "{release}"\n#endif\n')
    print('完成。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
