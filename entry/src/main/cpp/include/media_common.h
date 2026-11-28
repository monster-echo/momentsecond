#pragma once

#include <sys/stat.h>
#include <unistd.h>

#include <memory>
#include <string>

#include "ffmpeg_headers.h"

namespace mm {

/** 微秒时间基；音频统一归一化到 48kHz 立体声。 */
constexpr AVRational kUsTb = {1, 1000000};
constexpr int kAudioRate = 48000;
constexpr int kAudioChannels = 2;

// ---- RAII 包装：FFmpeg 的释放函数都是「取二级指针置空」的写法 ----
struct FrameDeleter {
    void operator()(AVFrame *p) const { av_frame_free(&p); }
};
struct PacketDeleter {
    void operator()(AVPacket *p) const { av_packet_free(&p); }
};
struct CodecCtxDeleter {
    void operator()(AVCodecContext *p) const { avcodec_free_context(&p); }
};
struct InputFormatDeleter {
    void operator()(AVFormatContext *p) const { avformat_close_input(&p); }
};
struct OutputFormatDeleter {
    void operator()(AVFormatContext *p) const {
        if (p->pb) {
            avio_closep(&p->pb);
        }
        avformat_free_context(p);
    }
};
struct SwrDeleter {
    void operator()(SwrContext *p) const { swr_free(&p); }
};
struct GraphDeleter {
    void operator()(AVFilterGraph *p) const { avfilter_graph_free(&p); }
};
struct DictDeleter {
    void operator()(AVDictionary *p) const { av_dict_free(&p); }
};

using FramePtr = std::unique_ptr<AVFrame, FrameDeleter>;
using PacketPtr = std::unique_ptr<AVPacket, PacketDeleter>;
using CodecCtxPtr = std::unique_ptr<AVCodecContext, CodecCtxDeleter>;
using InputFormatPtr = std::unique_ptr<AVFormatContext, InputFormatDeleter>;
using OutputFormatPtr = std::unique_ptr<AVFormatContext, OutputFormatDeleter>;
using SwrPtr = std::unique_ptr<SwrContext, SwrDeleter>;
using GraphPtr = std::unique_ptr<AVFilterGraph, GraphDeleter>;
struct CodecParametersDeleter {
    void operator()(AVCodecParameters *p) const { avcodec_parameters_free(&p); }
};

using CodecParametersPtr = std::unique_ptr<AVCodecParameters, CodecParametersDeleter>;
using FramePtr = std::unique_ptr<AVFrame, FrameDeleter>;

/** 把错误码变成一句话：先查 FFmpeg 的错误表，查不到再看 errno。 */
std::string ErrStr(int code);

/** 输入源：要么是沙盒路径，要么是调用方打开好的文件描述符（相册 URI 只能走 fd）。 */
struct MediaSource {
    std::string path;
    int fd = -1;

    bool IsFd() const { return fd >= 0; }
};

/**
 * 基于 fd 的可 seek 输入。相册返回的是 file://media URI，FFmpeg 的文件协议打不开，
 * 由 ArkTS 侧 fs.open 拿到 fd 后 dup 进来，这里自己实现 AVIOContext。
 *
 * 读取一律用 pread 按偏移量读、不碰共享的文件偏移：同一段视频的画面管线与原声读取
 * 各持一份 dup 出来的 fd，而 dup 共享偏移量，两路交替 read 会互相踩位置。
 */
class FdInput {
public:
    /** 接管 fd 的所有权。 */
    static std::unique_ptr<FdInput> Adopt(int fd);
    ~FdInput();

    FdInput(const FdInput &) = delete;
    FdInput &operator=(const FdInput &) = delete;

    AVIOContext *ctx() const { return ctx_; }

private:
    FdInput() = default;

    static FdInput *Self(void *opaque);
    static int Read(void *opaque, uint8_t *buf, int size);
    static int64_t Seek(void *opaque, int64_t offset, int whence);

    int fd_ = -1;
    int64_t size_ = -1;
    /** 本路输入自己的逻辑位置（字节） */
    int64_t position_ = 0;
    /** pread 不可用时（非普通文件）退回 lseek + read */
    bool preadSupported_ = true;
    AVIOContext *ctx_ = nullptr;
};

/**
 * 已打开的输入文件：封装格式探测完毕，可按流定位。
 * 成员声明顺序保证先关 demuxer 再释放 AVIO（析构顺序与声明相反）。
 */
class InputFile {
public:
    /** 打开并探测流信息；失败返回 nullptr，err 带原因。fd 来源会被 dup，调用方仍需关闭自己的 fd。 */
    static std::unique_ptr<InputFile> Open(const MediaSource &src, std::string &err);

  AVFormatContext *fmt() const { return fmt_.get(); }

    /** 定位到某条流上不晚于 timeUs 的位置（通常是关键帧）。 */
    int Seek(int streamIndex, int64_t timeUs, std::string &err) const;

    /** 流的时长（微秒），未知时回落整个文件的时长。 */
    int64_t StreamDurationUs(int streamIndex) const;

private:
    InputFile() = default;

    std::unique_ptr<FdInput> io_;
    InputFormatPtr fmt_;
};

/** 取视频流的旋转元数据，归一到 0 / 90 / 180 / 270（逆时针）。 */
int StreamRotation(const AVStream *stream);

/** 指定编码的软解解码器：优先原生实现（h264 / hevc），拿不到再按编码 ID 找。 */
const AVCodec *FindSoftwareDecoder(AVCodecID id);

/** 把时间戳显示成 秒.毫秒，只用于日志。 */
std::string TsToStr(int64_t us);

} // namespace mm
