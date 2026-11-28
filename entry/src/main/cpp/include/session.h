#pragma once

#include <deque>
#include <vector>

#include "engine.h"

namespace mm {

/** 按分辨率补全输出规格：码率、时间基。 */
struct ResolvedFormat {
    int width = 0;
    int height = 0;
    int fps = 30;
    int64_t videoBitrate = 0;
    AVRational videoTb = {1, 30};
    AVRational audioTb = {1, kAudioRate};
};

ResolvedFormat ResolveFormat(const OutputFormat &format);

/**
 * 视频时间戳整理：编码器开启 B 帧时会乱序输出，而 muxer 要求 dts 单调且不晚于 pts。
 * 这里给每个包补 dts：dts = 此前最大 pts − 固定延迟 D，D 取前若干个包里 pts 的最大「回退量」。
 * 没有重排时 D = 0，dts 与 pts 相同。为了保证 D 稳定，包会先排队看够一批再放出。
 */
class PtsFixer {
public:
    void Push(PacketPtr packet, int64_t pts);
    /** 取出已能确定 dts 的包；flush 为 true 时全部放出。没有可放的就返回 nullptr。 */
    PacketPtr Pop(bool flush);
    size_t size() const { return queue_.size(); }

private:
    struct Item {
        PacketPtr packet;
        int64_t maxPts = 0;
    };

    static constexpr size_t kLookahead = 64;

    std::deque<Item> queue_;
    int64_t maxPts_ = INT64_MIN;
    int64_t delay_ = 0;
    int64_t fallbackCounter_ = 0;
};

/**
 * MP4 输出，两路固定的槽位：0 = 视频，1 = 音频。
 *
 * 硬编编码器的 SPS/PPS 要等第一个包出来才有，而 muxer 写文件头时不支持迟到的 extradata，
 * 所以每一路都在首个包到达时才「挂接」，全部挂接完再写文件头；之前的包按槽位先排队。
 * 槽位顺序固定，保证成片里视频永远是第 0 路（有些播放器默认把第 0 路当画面）。
 */
class MuxSink {
public:
    static constexpr int kVideoSlot = 0;
    static constexpr int kAudioSlot = 1;

    MuxSink() = default;
    ~MuxSink();

    MuxSink(const MuxSink &) = delete;
    MuxSink &operator=(const MuxSink &) = delete;

    int Open(const std::string &outPath, int expectedStreams, std::string &err);

    /** 把一路编码器挂到槽位上（此时 extradata 必须已就绪）。 */
    int AttachEncoder(int slot, const AVCodecContext *enc, std::string &err);

    /** 把一路流拷贝挂到槽位上（参数来自输入流，会被复制一份）。 */
    int AttachCopy(int slot, const AVStream *source, std::string &err);

    /** 按槽位写一个包；文件头还没写时先排队。 */
    int Write(AVPacket *packet, int slot, AVRational srcTb, std::string &err);

    /** 写文件尾并关闭。 */
    int Finish(std::string &err);

    bool started() const { return started_; }

private:
    struct Pending {
        PacketPtr packet;
        int slot = -1;
        AVRational srcTb = {0, 1};
    };

    struct Slot {
        bool ready = false;
        bool isCopy = false;
        const AVCodecContext *encoder = nullptr;
        CodecParametersPtr copyParams;
        AVRational timeBase = {0, 1};
        AVRational frameRate = {0, 1};
        int index = -1;
    };

    int Start(std::string &err);

    OutputFormatPtr mux_;
    Slot slots_[2];
    std::deque<Pending> pending_;
    int expected_ = 0;
    int attached_ = 0;
    bool started_ = false;
};

/** H.264 视频编码器：优先系统硬编（h264_ohcodec），没有就退到软编。 */
class VideoEncoder {
public:
    VideoEncoder() = default;

    int Open(const ResolvedFormat &format, std::string &err);

    /** 送一帧（NV12，pts 的单位是 1/fps；AV_NOPTS_VALUE 时自动顺延）。nullptr 表示结束。 */
    int Send(AVFrame *frame, MuxSink &sink, std::string &err);

    int64_t frames() const { return frames_; }
    const std::string &name() const { return name_; }
    bool software() const { return software_; }
    AVPixelFormat pixFmt() const { return enc_ ? enc_->pix_fmt : AV_PIX_FMT_NV12; }

private:
    int Drain(MuxSink &sink, bool flush, std::string & err);
    int FlushQueue(MuxSink &sink, std::string & err);

    CodecCtxPtr enc_;
    PtsFixer fixer_;
    std::string name_;
    bool software_ = false;
    bool streamAdded_ = false;
    int64_t frames_ = 0;
    int64_t nextPts_ = 0;
};

/** AAC-LC 48kHz 立体声编码器，自带采样攒帧。 */
class AudioEncoder {
public:
    AudioEncoder() = default;

    /** 递进去一块立体声浮点采样；两个指针都为 nullptr 表示结束。 */
    int Send(const float *ch0, const float *ch1, int samples, MuxSink &sink, std::string &err);

    int frameSize() const { return frameSize_; }
    int64_t samples() const { return samples_; }

private:
    int Encode(MuxSink &sink, std::string & err);
    int Drain(MuxSink &sink, std::string & err);

    CodecCtxPtr enc_;
    FramePtr frame_;
    std::vector<float> buf_[2];
    int bufCount_ = 0;
    int frameSize_ = 1024;
    int64_t samples_ = 0;
    int64_t pts_ = 0;
    bool streamAdded_ = false;
};

/** 一个输出文件的完整会话：MP4 + H.264 + AAC。 */
class EncoderSession {
public:
    int Open(const OutputFormat &format, const std::string &outPath, std::string &err);

    /** 送一帧视频（NV12 等编码器像素格式，pts 单位 1/fps）。 */
    int SendVideo(AVFrame *frame, std::string &err);
    int SendVideoEnd(std::string &err);
    int SendAudio(const float *ch0, const float *ch1, int samples, std::string &err);
    int SendAudioEnd(std::string &err);
    int Finish(std::string &err);

    MuxSink &sink() { return sink_; }
    VideoEncoder &video() { return video_; }
    AudioEncoder &audio() { return audio_; }
    const ResolvedFormat &format() const { return format_; }
    /** 每个视频帧对应的音频采样数。 */
    int samplesPerFrame() const { return samplesPerFrame_; }

private:
    ResolvedFormat format_;
    MuxSink sink_;
    VideoEncoder video_;
    AudioEncoder audio_;
    int samplesPerFrame_ = kAudioRate / 30;
};

} // namespace mm
