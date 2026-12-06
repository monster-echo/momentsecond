#pragma once

#include <atomic>
#include <functional>
#include <mutex>
#include <string>
#include <vector>

#include "media_common.h"

namespace mm {

enum FitMode {
    FIT_COVER = 0, // 铺满裁切：等比放大到盖满画幅后居中裁切
    FIT_BLUR = 1,  // 模糊填充：放大模糊的背景 + 完整的清晰前景
};

enum PhotoMotion {
    MOTION_STILL = 0,
    MOTION_ZOOM_IN = 1,   // 缓慢推进
    MOTION_ZOOM_OUT = 2,  // 缓慢拉远
    MOTION_PAN_LEFT = 3,  // 向左平移
    MOTION_PAN_RIGHT = 4, // 向右平移
};

enum AudioMode {
    AUDIO_KEEP = 0,
    AUDIO_MUTE = 1,
};

struct VideoInfo {
    int width = 0;    // 旋转后的显示宽
    int height = 0;   // 旋转后的显示高
    int codedWidth = 0;
    int codedHeight = 0;
    std::string codec;
    double fps = 0;
    int rotation = 0;
    int64_t durationUs = 0;
};

struct AudioInfo {
    std::string codec;
    int sampleRate = 0;
    int channels = 0;
    int64_t durationUs = 0;
};

struct MediaInfo {
    int64_t durationUs = 0;
    bool hasVideo = false;
    VideoInfo video;
    bool hasAudio = false;
    AudioInfo audio;
};

/** 一张照片的 RGBA 像素：ArkTS 侧用系统图像解码器解好（方向已摆正）传进来。 */
struct PhotoInput {
    const void *data = nullptr;
    size_t size = 0;
    int width = 0;
    int height = 0;
    int strideBytes = 0;
    int motion = MOTION_ZOOM_IN;
};

/** 输出规格：全片统一分辨率 / 帧率，编码 H.264 + AAC。 */
struct OutputFormat {
    int width = 0;
    int height = 0;
    int fps = 30;
    int64_t videoBitrate = 0; // 0 = 按分辨率取默认码率
};

/** 归一化一段 1 秒切片的任务：视频区间 或 一张照片，二选一。 */
struct RenderSpec {
    std::string outPath;
    OutputFormat format;
    int durationMs = 1000;

    bool hasVideo = false;
    MediaSource video;
    int64_t startUs = 0;

    bool hasPhoto = false;
    PhotoInput photo;

    int fit = FIT_COVER;
    int audioMode = AUDIO_KEEP;
};

struct RenderStats {
    int64_t frames = 0;
    std::string videoEncoder;
    bool softwareEncoder = false;
};

struct ComposeClip {
    std::string path;
    int durationMs = 1000;
    // 叠加层：带透明通道的 PNG（日期角标 + 当日备注），左上角落在 (overlayX, overlayY)
    std::string overlay;
    int overlayX = 0;
    int overlayY = 0;
};

/** 合成任务：把若干归一化切片按顺序拼成一部片，可叠加角标、片尾署名与配乐。 */
struct ComposeSpec {
    std::string outPath;
    OutputFormat format;
    std::vector<ComposeClip> clips;

    std::string introImage; // 片头标题卡（可选）
    int introDurationMs = 0;

    std::string outroImage; // 片尾署名卡（免费版）
    int outroDurationMs = 0;

    int audioMode = AUDIO_KEEP;
    double originalVolume = 1.0;

    bool hasBgm = false;
    MediaSource bgm;
    double bgmVolume = 0.6;
    int bgmFadeOutMs = 1500;
};

struct ComposeStats {
    int clips = 0;
    int64_t frames = 0;
    int64_t durationUs = 0;
    bool videoCopied = false;
    std::string videoEncoder;
    bool softwareEncoder = false;
};

/**
 * 任务控制：取消标志 + 进度回调。回调在工作线程上触发，由 NAPI 层转到 JS 线程。
 */
class JobControl {
public:
    void Cancel() { cancelled_.store(true); }

    bool IsCancelled() const { return cancelled_.load(); }

    void SetProgressCallback(std::function<void(double)> callback)
    {
        std::lock_guard<std::mutex> lock(mu_);
        cb_ = std::move(callback);
    }

    /** 上报 0..1 的进度；相同进度不重复回调。 */
    void Report(double progress)
    {
        if (progress < 0.0) {
            progress = 0.0;
        }
        if (progress > 1.0) {
            progress = 1.0;
        }
        std::function<void(double)> cb;
        {
            std::lock_guard<std::mutex> lock(mu_);
            if (progress - last_ < 0.0005 && progress < 1.0) {
                return;
            }
            last_ = progress;
            cb = cb_;
        }
        if (cb) {
            cb(progress);
        }
    }

private:
    std::atomic<bool> cancelled_{false};
    std::mutex mu_;
    std::function<void(double)> cb_;
    double last_ = -1.0;
};

/** 运行时能力清单（版本、可用编码器）。 */
std::string ProbeCapabilities();

/** 读取媒体信息。 */
int Inspect(const MediaSource &src, MediaInfo &info, std::string &err);

/** 归一化一段切片到 spec.outPath。 */
int RenderClip(const RenderSpec &spec, JobControl &job, RenderStats &stats, std::string &err);

/** 拼接成片到 spec.outPath。 */
int Compose(const ComposeSpec &spec, JobControl &job, ComposeStats &stats, std::string &err);

/** 默认视频码率（bps）：按分辨率给，1080P 约 12M、4K 约 35M。 */
int64_t DefaultVideoBitrate(int width, int height, int fps);

/** 输出文件的临时名：成功后调用方再改名，避免中断留下半截文件。 */
std::string TempPathFor(const std::string &finalPath);

} // namespace mm
