#include "engine.h"
#include "filters.h"
#include "media_log.h"

#include <cstring>
#include <mutex>

extern "C" {
#include <hilog/log.h>
}

namespace mm {

void InstallFfmpegLogBridge()
{
    static std::once_flag once;
    std::call_once(once, []() {
        av_log_set_level(AV_LOG_WARNING);
        av_log_set_callback([](void *ctx, int level, const char *fmt, va_list args) {
            // 自定义回调会收到全部级别的日志，级别过滤要自己做
            if (level > av_log_get_level()) {
                return;
            }
            char buf[512];
            vsnprintf(buf, sizeof(buf), fmt, args);
            // 去掉行尾换行
            const size_t len = strlen(buf);
            if (len > 0 && buf[len - 1] == '\n') {
                buf[len - 1] = '\0';
            }
            if (level <= AV_LOG_ERROR) {
                MM_LOGE("[ffmpeg] %{public}s", buf);
            } else {
                MM_LOGW("[ffmpeg] %{public}s", buf);
            }
        });
    });
}

std::string ProbeCapabilities()
{
    std::string out;
    out += "version=" + std::string(av_version_info()) + "\n";
    const AVCodec *h264 = avcodec_find_encoder_by_name("h264_ohcodec");
    const AVCodec *hevc = avcodec_find_encoder_by_name("hevc_ohcodec");
    const AVCodec *aac = avcodec_find_encoder(AV_CODEC_ID_AAC);
    out += std::string("h264_ohcodec=") + (h264 ? "1" : "0") + "\n";
    out += std::string("hevc_ohcodec=") + (hevc ? "1" : "0") + "\n";
    out += std::string("aac=") + (aac ? "1" : "0") + "\n";
    out += std::string("avcodec=") + std::to_string(avcodec_version()) + " avformat=" +
        std::to_string(avformat_version()) + " avutil=" + std::to_string(avutil_version()) + "\n";
    return out;
}

int Inspect(const MediaSource &src, MediaInfo &info, std::string &err)
{
    auto file = InputFile::Open(src, err);
    if (!file) {
        return AVERROR(EIO);
    }
    AVFormatContext *fmt = file->fmt();
    info = MediaInfo();

    const int vIndex = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (vIndex >= 0) {
        AVStream *st = fmt->streams[vIndex];
        const int rotation = StreamRotation(st);
        const AVRational fr = av_guess_frame_rate(fmt, st, nullptr);
        info.hasVideo = true;
        info.video.codedWidth = st->codecpar->width;
        info.video.codedHeight = st->codecpar->height;
        info.video.width = (rotation == 90 || rotation == 270) ? st->codecpar->height : st->codecpar->width;
        info.video.height = (rotation == 90 || rotation == 270) ? st->codecpar->width : st->codecpar->height;
        info.video.codec = avcodec_get_name(st->codecpar->codec_id);
        info.video.fps = (fr.num > 0 && fr.den > 0) ? av_q2d(fr) : 0.0;
        info.video.rotation = rotation;
        info.video.durationUs = file->StreamDurationUs(vIndex);
    }

    const int aIndex = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
    if (aIndex >= 0) {
        AVStream *st = fmt->streams[aIndex];
        info.hasAudio = true;
        info.audio.codec = avcodec_get_name(st->codecpar->codec_id);
        info.audio.sampleRate = st->codecpar->sample_rate;
        info.audio.channels = st->codecpar->ch_layout.nb_channels;
        info.audio.durationUs = file->StreamDurationUs(aIndex);
    }

    info.durationUs = info.hasVideo ? info.video.durationUs : (info.hasAudio ? info.audio.durationUs : 0);
    if (info.durationUs <= 0 && fmt->duration > 0) {
        info.durationUs = fmt->duration;
    }
    if (!info.hasVideo) {
        err = "这个文件里没有视频画面";
        return AVERROR_INVALIDDATA;
    }
    return 0;
}

} // namespace mm
