#include "audio.h"

#include <algorithm>
#include <cstring>

#include "media_log.h"

namespace mm {

std::unique_ptr<AudioReader> AudioReader::Open(const MediaSource &src, int64_t startUs, std::string &err, bool loop)
{
    auto file = InputFile::Open(src, err);
    if (!file) {
        return nullptr;
    }
    AVFormatContext *fmt = file->fmt();
    const int index = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
    if (index < 0) {
        // 没有音频流：不是错误
        err.clear();
        return nullptr;
    }
    AVStream *st = fmt->streams[index];
    const AVCodec *codec = FindSoftwareDecoder(st->codecpar->codec_id);
    if (!codec) {
        // 解不了的音频当作没有
        err.clear();
        return nullptr;
    }
    std::unique_ptr<AudioReader> reader(new AudioReader());
    reader->dec_.reset(avcodec_alloc_context3(codec));
    if (!reader->dec_) {
        err = "内存不足";
        return nullptr;
    }
    AVCodecContext *dec = reader->dec_.get();
    int ret = avcodec_parameters_to_context(dec, st->codecpar);
    if (ret >= 0) {
        dec->pkt_timebase = st->time_base;
        dec->thread_count = 1;
        ret = avcodec_open2(dec, codec, nullptr);
    }
    if (ret < 0) {
        err = "打开音频解码器失败：" + ErrStr(ret);
        return nullptr;
    }
    reader->file_ = std::move(file);
    reader->streamIndex_ = index;
    reader->tb_ = st->time_base;
    reader->startUs_ = startUs;
    reader->loop_ = loop;
    if (startUs > 0) {
        ret = reader->file_->Seek(index, startUs, err);
        if (ret < 0) {
            return nullptr;
        }
    }
    return reader;
}

AudioReader::~AudioReader()
{
    av_channel_layout_uninit(&lastLayout_);
}

int AudioReader::Read(float *out0, float *out1, int samples)
{
    int got = 0;
    while (got < samples) {
        const size_t available = fifo_[0].size() - head_;
        if (available > 0) {
            const size_t take = std::min(available, static_cast<size_t>(samples - got));
            memcpy(out0 + got, fifo_[0].data() + head_, take * sizeof(float));
            memcpy(out1 + got, fifo_[1].data() + head_, take * sizeof(float));
            head_ += take;
            got += static_cast<int>(take);
            if (head_ >= fifo_[0].size()) {
                fifo_[0].clear();
                fifo_[1].clear();
                head_ = 0;
            }
            continue;
        }
        if (eof_ || failed_) {
            break;
        }
        if (Fill() < 0) {
            break;
        }
    }
    return got;
}

int AudioReader::Fill()
{
    while (true) {
        FramePtr frame(av_frame_alloc());
        if (!frame) {
            failed_ = true;
            return -1;
        }
        int ret = avcodec_receive_frame(dec_.get(), frame.get());
        if (ret == 0) {
            // 这一帧可能整帧都在定位点之前被丢掉，所以只要消费了帧就算有进展
            Convert(frame.get());
            return 0;
        }
        if (ret == AVERROR_EOF) {
            FlushResampler();
            if (loop_) {
                Rewind();
                continue;
            }
            eof_ = true;
            return 0;
        }
        if (ret != AVERROR(EAGAIN)) {
            failed_ = true;
            return -1;
        }
        if (drainSent_) {
            // 已经让解码器排空却还拿不到帧：按结束处理
            eof_ = true;
            return 0;
        }
        PacketPtr pkt(av_packet_alloc());
        if (!pkt) {
            failed_ = true;
            return -1;
        }
        ret = av_read_frame(file_->fmt(), pkt.get());
        if (ret < 0) {
            // 文件读完（或读失败）：通知解码器把缓冲里的帧吐出来
            avcodec_send_packet(dec_.get(), nullptr);
            drainSent_ = true;
            continue;
        }
        if (pkt->stream_index != streamIndex_) {
            continue;
        }
        ret = avcodec_send_packet(dec_.get(), pkt.get());
        if (ret < 0 && ret != AVERROR(EAGAIN)) {
            failed_ = true;
            return -1;
        }
    }
}

void AudioReader::ResetResampler(const AVFrame *frame)
{
    SwrContext *swr = nullptr;
    AVChannelLayout stereo = {};
    av_channel_layout_default(&stereo, kAudioChannels);
    const int ret = swr_alloc_set_opts2(&swr, &stereo, AV_SAMPLE_FMT_FLTP, kAudioRate,
        &frame->ch_layout, static_cast<AVSampleFormat>(frame->format), frame->sample_rate, 0, nullptr);
    swr_.reset(ret < 0 ? nullptr : swr);
    if (swr_ && swr_init(swr_.get()) < 0) {
        swr_.reset();
    }
    lastRate_ = frame->sample_rate;
    lastFormat_ = frame->format;
    av_channel_layout_uninit(&lastLayout_);
    av_channel_layout_copy(&lastLayout_, &frame->ch_layout);
}

void AudioReader::Convert(const AVFrame *frame)
{
    const bool layoutChanged = lastRate_ > 0 &&
        av_channel_layout_compare(&lastLayout_, &frame->ch_layout) != 0;
    if (!swr_ || frame->sample_rate != lastRate_ || frame->format != lastFormat_ || layoutChanged) {
        ResetResampler(frame);
    }
    if (!swr_) {
        return;
    }
    const int estimate = swr_get_out_samples(swr_.get(), frame->nb_samples);
    const int capacity = std::max(estimate, frame->nb_samples) + 64;
    std::vector<float> tmp0(static_cast<size_t>(capacity));
    std::vector<float> tmp1(static_cast<size_t>(capacity));
    uint8_t *outputs[2] = { reinterpret_cast<uint8_t *>(tmp0.data()), reinterpret_cast<uint8_t *>(tmp1.data()) };
    const int converted =
        swr_convert(swr_.get(), outputs, capacity, frame->extended_data, frame->nb_samples);
    if (converted <= 0) {
        return;
    }
    const float *p0 = tmp0.data();
    const float *p1 = tmp1.data();
    int count = converted;
    if (!positioned_) {
        // 第一帧可能早于目标位置（定位落在它前面的关键帧）：按时间差丢掉多出来的采样
        positioned_ = true;
        if (frame->pts != AV_NOPTS_VALUE) {
            const int64_t ptsUs = av_rescale_q(frame->pts, tb_, kUsTb);
            if (ptsUs < startUs_) {
                dropSamples_ += av_rescale_q(startUs_ - ptsUs, kUsTb, AVRational {1, kAudioRate});
            }
        }
    }
    if (dropSamples_ > 0) {
        const int64_t drop = std::min<int64_t>(dropSamples_, count);
        dropSamples_ -= drop;
        p0 += drop;
        p1 += drop;
        count -= static_cast<int>(drop);
    }
    if (count <= 0) {
        return;
    }
    fifo_[0].insert(fifo_[0].end(), p0, p0 + count);
    fifo_[1].insert(fifo_[1].end(), p1, p1 + count);
}

void AudioReader::FlushResampler()
{
    if (!swr_) {
        return;
    }
    while (true) {
        std::vector<float> tmp0(4096);
        std::vector<float> tmp1(4096);
        uint8_t *outputs[2] = { reinterpret_cast<uint8_t *>(tmp0.data()), reinterpret_cast<uint8_t *>(tmp1.data()) };
        const int converted = swr_convert(swr_.get(), outputs, 4096, nullptr, 0);
        if (converted <= 0) {
            break;
        }
        fifo_[0].insert(fifo_[0].end(), tmp0.data(), tmp0.data() + converted);
        fifo_[1].insert(fifo_[1].end(), tmp1.data(), tmp1.data() + converted);
    }
}

void AudioReader::Rewind()
{
    std::string err;
    if (!file_ || file_->Seek(streamIndex_, 0, err) < 0) {
        eof_ = true;
        return;
    }
    avcodec_flush_buffers(dec_.get());
    swr_.reset();
    drainSent_ = false;
    eof_ = false;
    lastRate_ = 0;
}

// ---- Timeline ----

void Timeline::Append(std::unique_ptr<AudioReader> reader, int64_t samples)
{
    AudioSegment segment;
    segment.reader = std::move(reader);
    segment.samples = samples;
    total_ += samples;
    segments_.push_back(std::move(segment));
}

int Timeline::Read(float *out0, float *out1, int samples)
{
    std::fill(out0, out0 + samples, 0.0f);
    std::fill(out1, out1 + samples, 0.0f);
    int got = 0;
    while (got < samples && index_ < segments_.size()) {
        AudioSegment &segment = segments_[index_];
        const int64_t remain = segment.samples - offset_;
        const int want = static_cast<int>(std::min<int64_t>(remain, samples - got));
        if (segment.reader) {
            segment.reader->Read(out0 + got, out1 + got, want);
        }
        got += want;
        offset_ += want;
        if (offset_ >= segment.samples) {
            index_++;
            offset_ = 0;
        }
    }
    return samples;
}

// ---- AudioPump ----

AudioPump::AudioPump(AudioEncoder &audio, MuxSink &sink, Timeline *original, AudioReader *bgm,
    double originalVolume, double bgmVolume, int64_t totalSamples, int64_t bgmFadeOutSamples)
    : audio_(audio), sink_(sink), original_(original), bgm_(bgm), originalVolume_(originalVolume),
      bgmVolume_(bgmVolume), totalSamples_(totalSamples), bgmFadeOutSamples_(bgmFadeOutSamples)
{
}

int AudioPump::Pump(int samples, std::string &err)
{
    if (samples <= 0) {
        return 0;
    }
    mix_[0].assign(static_cast<size_t>(samples), 0.0f);
    mix_[1].assign(static_cast<size_t>(samples), 0.0f);
    if (original_) {
        original_->Read(mix_[0].data(), mix_[1].data(), samples);
        if (originalVolume_ != 1.0) {
            const float gain = static_cast<float>(originalVolume_);
            for (int i = 0; i < samples; ++i) {
                mix_[0][static_cast<size_t>(i)] *= gain;
                mix_[1][static_cast<size_t>(i)] *= gain;
            }
        }
    }
    if (bgm_) {
        tmp_[0].assign(static_cast<size_t>(samples), 0.0f);
        tmp_[1].assign(static_cast<size_t>(samples), 0.0f);
        const int got = bgm_->Read(tmp_[0].data(), tmp_[1].data(), samples);
        for (int i = 0; i < got; ++i) {
            const int64_t pos = bgmPos_ + i;
            double gain = bgmVolume_;
            if (pos < kFadeInSamples) {
                // 0.5 秒淡入，避免开头突然出声
                gain *= static_cast<double>(pos) / static_cast<double>(kFadeInSamples);
            }
            if (bgmFadeOutSamples_ > 0 && totalSamples_ > bgmFadeOutSamples_) {
                // 片尾淡出：按距离结尾的采样数线性收敛到 0
                const double remain = static_cast<double>(totalSamples_ - pos);
                if (remain < static_cast<double>(bgmFadeOutSamples_)) {
                    gain *= remain / static_cast<double>(bgmFadeOutSamples_);
                }
            }
            const float g = static_cast<float>(gain);
            mix_[0][static_cast<size_t>(i)] += tmp_[0][static_cast<size_t>(i)] * g;
            mix_[1][static_cast<size_t>(i)] += tmp_[1][static_cast<size_t>(i)] * g;
        }
        bgmPos_ += got;
    }
    for (int i = 0; i < samples; ++i) {
        mix_[0][static_cast<size_t>(i)] = std::clamp(mix_[0][static_cast<size_t>(i)], -1.0f, 1.0f);
        mix_[1][static_cast<size_t>(i)] = std::clamp(mix_[1][static_cast<size_t>(i)], -1.0f, 1.0f);
    }
    return audio_.Send(mix_[0].data(), mix_[1].data(), samples, sink_, err);
}

int AudioPump::Finish(std::string &err)
{
    return audio_.Send(nullptr, nullptr, 0, sink_, err);
}

} // namespace mm
