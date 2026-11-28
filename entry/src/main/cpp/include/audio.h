#pragma once

#include <vector>

#include "session.h"

namespace mm {

/**
 * 解码任意来源的音频，统一输出 48kHz 立体声浮点采样，按需拉取。
 * 打开时定位到 startUs，并精确丢掉定位多出来的前滚采样（按 pts 折算）。
 */
class AudioReader {
public:
    /**
     * 打开并定位。没有音频流时返回 nullptr 且 err 为空——这不算错误。
     * loop 为 true 时读完自动从头继续（配乐比成片短的情况）。
     */
    static std::unique_ptr<AudioReader> Open(const MediaSource &src, int64_t startUs, std::string &err,
        bool loop = false);

    ~AudioReader();

    AudioReader(const AudioReader &) = delete;
    AudioReader &operator=(const AudioReader &) = delete;

    /** 最多读 samples 个到 out0 / out1，返回实际数量；返回 0 表示已读完。 */
    int Read(float *out0, float *out1, int samples);

    bool failed() const { return failed_; }

private:
    AudioReader() = default;

    int Fill();
    void Convert(const AVFrame *frame);
    void FlushResampler();
    void Rewind();
    void ResetResampler(const AVFrame *frame);

    std::unique_ptr<InputFile> file_;
    int streamIndex_ = -1;
    AVRational tb_ = {0, 1};
    CodecCtxPtr dec_;
    SwrPtr swr_;
    std::vector<float> fifo_[2];
    size_t head_ = 0;

    bool loop_ = false;
    bool eof_ = false;
    bool failed_ = false;
    bool drainSent_ = false;
    bool positioned_ = false;
    int64_t startUs_ = 0;
    int64_t dropSamples_ = 0;
    int lastRate_ = 0;
    int lastFormat_ = -1;
    AVChannelLayout lastLayout_ = {};
};

/** 一段成片时间轴上的原声：没有 reader 就是静音。 */
struct AudioSegment {
    std::unique_ptr<AudioReader> reader;
    int64_t samples = 0;
};

/** 原声时间轴：按顺序把多段拼接起来，读出来永远是「等长的」输出（不足补零）。 */
class Timeline {
public:
    void Append(std::unique_ptr<AudioReader> reader, int64_t samples);
    int64_t totalSamples() const { return total_; }
    /** 读取 n 个采样，不足部分补零；返回 n。 */
    int Read(float *out0, float *out1, int samples);

private:
    std::vector<AudioSegment> segments_;
    size_t index_ = 0;
    int64_t offset_ = 0;
    int64_t total_ = 0;
};

/**
 * 音频泵：每个视频帧配额产出等长的混音块交给编码会话，让音视频两条流交替落盘。
 * 混音 = 原声 × originalVolume + 配乐 × bgmVolume（带 0.5 秒淡入、片尾淡出）。
 */
class AudioPump {
public:
    AudioPump(AudioEncoder &audio, MuxSink &sink, Timeline *original, AudioReader *bgm, double originalVolume,
        double bgmVolume, int64_t totalSamples, int64_t bgmFadeOutSamples);

    /** 产出 samples 个混音采样并送进编码器。 */
    int Pump(int samples, std::string &err);

    /** 结束原声与编码器。 */
    int Finish(std::string &err);

private:
    AudioEncoder &audio_;
    MuxSink &sink_;
    Timeline *original_;
    AudioReader *bgm_;
    double originalVolume_;
    double bgmVolume_;
    int64_t totalSamples_ = 0;
    int64_t bgmFadeOutSamples_ = 0;
    int64_t bgmPos_ = 0;
    static constexpr int64_t kFadeInSamples = kAudioRate / 2;
    std::vector<float> mix_[2];
    std::vector<float> tmp_[2];
};

/** 毫秒 → 48k 采样数。 */
inline int64_t SamplesForMs(int ms)
{
    return static_cast<int64_t>(ms) * kAudioRate / 1000;
}

} // namespace mm
