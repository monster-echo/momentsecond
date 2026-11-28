#!/bin/bash
# 命令行构建时光一秒（DevEco Studio 自带工具链，不依赖 IDE 打开工程）。
#
# 用法:
#   scripts/build.sh            构建 debug HAP（保留 hilog，装机走查用）
#   scripts/build.sh release    构建 release HAP（签名由流水线 / .local 脚本负责）
#   scripts/build.sh clean      清理后重新构建 debug
#
# 产物: entry/build/default/outputs/default/entry-default-unsigned.hap
# 仓库 build-profile 不含 signingConfigs，未签名属正常（模拟器可用 hdc install 直装）。
set -euo pipefail

MODE="${1:-debug}"
PROJ="$(cd "$(dirname "$0")/.." && pwd)"

export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"
export DEVECO_HOME="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export NODE_HOME="$DEVECO_HOME/tools/node"
export PATH="$DEVECO_HOME/tools/node/bin:$DEVECO_HOME/tools/hvigor/bin:$DEVECO_HOME/tools/ohpm/bin:$PATH"

cd "$PROJ"

case "$MODE" in
  release) BUILD_MODE="release" ;;
  clean) BUILD_MODE="debug" ;;
  debug) BUILD_MODE="debug" ;;
  *) echo "用法: $0 [debug|release|clean]" >&2; exit 2 ;;
esac

# FFmpeg 预编译库随仓库进 entry/libs，缺了就不可能链接成功，先给出可读的报错
LIBS="$PROJ/entry/libs/arm64-v8a"
if [ ! -f "$LIBS/libavcodec.so" ]; then
  echo "❌ 缺少 FFmpeg 预编译库：先执行 scripts/sync-ffmpeg.py（详见脚本头注释）" >&2
  exit 1
fi

"$DEVECO_HOME/tools/ohpm/bin/ohpm" install --all >/dev/null

if [ "$MODE" = "clean" ]; then
  hvigorw clean --no-daemon
fi

hvigorw --mode module -p module=entry@default -p product=default -p buildMode="$BUILD_MODE" assembleHap --no-daemon

OUT="$PROJ/entry/build/default/outputs/default/entry-default-unsigned.hap"
[ -f "$OUT" ] || OUT=$(find "$PROJ/entry/build" -name '*-unsigned.hap' -type f | head -1)
[ -n "$OUT" ] || { echo "❌ 未找到产物 HAP" >&2; exit 1; }
echo "✅ HAP: $OUT ($(stat -f%z "$OUT") bytes, buildMode=$BUILD_MODE)"
