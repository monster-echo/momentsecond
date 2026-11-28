#pragma once

#include <stdarg.h>

#include <hilog/log.h>

#ifdef LOG_DOMAIN
#undef LOG_DOMAIN
#endif
#define LOG_DOMAIN 0x0002

#ifdef LOG_TAG
#undef LOG_TAG
#endif
#define LOG_TAG "MomentMedia"

#define MM_LOGI(...) OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)
#define MM_LOGW(...) OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)
#define MM_LOGE(...) OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, __VA_ARGS__)

namespace mm {

/** 把 FFmpeg 内部日志接到 hilog：引擎出问题时能在同一条日志里看到解码器 / 编码器的原话。 */
void InstallFfmpegLogBridge();

} // namespace mm
