#include "session.h"

#include <algorithm>
#include <cstring>

#include "media_log.h"

namespace mm {

int64_t DefaultVideoBitrate(int width, int height, int fps)
{
    const double pixels = static_cast<double>(width) * static_cast<double>(height);
    const double rate = fps > 0 ? static_cast<double>(fps) / 30.0 : 1.0;
    // 1080P30 → 12Mbps；按像素数线性外推，下限 4Mbps 上限 60Mbps
    int64_t bitrate = static_cast<int64_t>(pixels / 1920.0 / 1080.0 * 12000000.0 * rate);
    return std::clamp<int64_t>(bitrate, 4000000, 60000000);
}

std::string TempPathFor(const std::string &finalPath)
{
    return finalPath + ".tmp";
}

ResolvedFormat ResolveFormat(const OutputFormat &format)
{
    ResolvedFormat r;
    r.width = format.width > 1 ? (format.width & ~1) : 2;
    r.height = format.height > 1 ? (format.height & ~1) : 2;
    r.fps = format.fps > 0 ? format.fps : 30;
    r.videoBitrate = format.videoBitrate > 0 ? format.videoBitrate : DefaultVideoBitrate(r.width, r.height, r.fps);
    r.videoTb.num = 1;
    r.videoTb.den = r.fps;
    r.audioTb.num = 1;
    r.audioTb.den = kAudioRate;
    return r;
}

// ---- PtsFixer ----

void PtsFixer::Push(PacketPtr packet, int64_t pts)
{
    if (pts != AV_NOPTS_VALUE && pts > maxPts_) {
        maxPts_ = pts;
    }
    Item item;
    item.maxPts = maxPts_ == INT64_MIN ? 0 : maxPts_;
    item.packet = std::move(packet);
    queue_.push_back(std::move(item));
}

PacketPtr PtsFixer::Pop(bool flush)
{
    if (queue_.empty()) {
        return nullptr;
    }
    if (!flush && queue_.size() < kLookahead) {
        return nullptr;
    }
    Item item = std::move(queue_.front());
    queue_.pop_front();
    AVPacket *pkt = item.packet.get();
    const int64_t pts = pkt->pts;
    if (pts == AV_NOPTS_VALUE) {
        pkt->pts = pkt->dts = fallbackCounter_++;
        return std::move(item.packet);
    }
    const int64_t rewind = item.maxPts - pts;
    if (rewind > delay_) {
        delay_ = rewind;
    }
    pkt->dts = item.maxPts - delay_;
    return std::move(item.packet);
}

// ---- MuxSink ----

MuxSink::~MuxSink() = default;

int MuxSink::Open(const std::string &outPath, int expectedStreams, std::string &err)
{
    AVFormatContext *fmt = nullptr;
    // 把路径交给 muxer：faststart 在写文件尾时要按这个路径重新打开文件挪 moov
    int ret = avformat_alloc_output_context2(&fmt, nullptr, "mp4", outPath.c_str());
    if (ret < 0 || !fmt) {
        err = "无法创建 MP4 输出：" + ErrStr(ret);
        return ret < 0 ? ret : AVERROR(ENOMEM);
    }
    mux_.reset(fmt);
    ret = avio_open(&fmt->pb, outPath.c_str(), AVIO_FLAG_WRITE);
    if (ret < 0) {
        err = "无法创建输出文件：" + ErrStr(ret);
        return ret;
    }
    expected_ = std::clamp(1, expectedStreams, 2);
    return 0;
}

int MuxSink::AttachEncoder(int slot, const AVCodecContext *enc, std::string &err)
{
    if (!mux_ || slot < 0 || slot > 1) {
        err = "输出未打开";
        return AVERROR(EINVAL);
    }
    if (slots_[slot].ready) {
        return 0;
    }
    slots_[slot].ready = true;
    slots_[slot].isCopy = false;
    slots_[slot].encoder = enc;
    slots_[slot].timeBase = enc->time_base;
    slots_[slot].frameRate = enc->framerate;
    attached_++;
    return attached_ >= expected_ ? Start(err) : 0;
}

int MuxSink::AttachCopy(int slot, const AVStream *source, std::string &err)
{
    if (!mux_ || slot < 0 || slot > 1) {
        err = "输出未打开";
        return AVERROR(EINVAL);
    }
    if (slots_[slot].ready) {
        return 0;
    }
    AVCodecParameters *params = avcodec_parameters_alloc();
    if (!params) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    int ret = avcodec_parameters_copy(params, source->codecpar);
    if (ret < 0) {
        avcodec_parameters_free(&params);
        err = "复制流参数失败：" + ErrStr(ret);
        return ret;
    }
    // 让 muxer 按自己的规则重选 codec_tag，避免继承来的 tag 与封装不匹配
    params->codec_tag = 0;
    slots_[slot].ready = true;
    slots_[slot].isCopy = true;
    slots_[slot].copyParams.reset(params);
    slots_[slot].timeBase = source->time_base;
    slots_[slot].frameRate = (source->avg_frame_rate.num > 0 && source->avg_frame_rate.den > 0)
        ? source->avg_frame_rate : source->r_frame_rate;
    attached_++;
    return attached_ >= expected_ ? Start(err) : 0;
}

int MuxSink::Start(std::string &err)
{
    if (started_) {
        return 0;
    }
    // 按槽位顺序建流：视频第 0 路，音频第 1 路
    for (int slot = 0; slot < 2; ++slot) {
        Slot &s = slots_[slot];
        if (!s.ready) {
            continue;
        }
        AVStream *st = avformat_new_stream(mux_.get(), nullptr);
        if (!st) {
            err = "内存不足";
            return AVERROR(ENOMEM);
        }
        int ret = s.isCopy ? avcodec_parameters_copy(st->codecpar, s.copyParams.get())
                           : avcodec_parameters_from_context(st->codecpar, s.encoder);
        if (ret < 0) {
            err = "复制编码参数失败：" + ErrStr(ret);
            return ret;
        }
        st->time_base = s.timeBase;
        if (s.frameRate.num > 0 && s.frameRate.den > 0) {
            st->avg_frame_rate = s.frameRate;
        }
        s.index = static_cast<int>(mux_->nb_streams) - 1;
    }
    AVDictionary *opts = nullptr;
    av_dict_set(&opts, "movflags", "+faststart", 0);
    const int ret = avformat_write_header(mux_.get(), &opts);
    av_dict_free(&opts);
    if (ret < 0) {
        err = "写 MP4 文件头失败：" + ErrStr(ret);
        return ret;
    }
    for (int slot = 0; slot < 2; ++slot) {
        Slot &s = slots_[slot];
        if (s.ready) {
            s.timeBase = mux_->streams[s.index]->time_base;
        }
    }
    started_ = true;
    while (!pending_.empty()) {
        Pending p = std::move(pending_.front());
        pending_.pop_front();
        const int r = Write(p.packet.get(), p.slot, p.srcTb, err);
        if (r < 0) {
            return r;
        }
    }
    return 0;
}

int MuxSink::Write(AVPacket *packet, int slot, AVRational srcTb, std::string &err)
{
    if (!mux_ || slot < 0 || slot > 1) {
        err = "输出未打开";
        return AVERROR(EINVAL);
    }
    if (!started_) {
        Pending p;
        p.packet.reset(av_packet_clone(packet));
        if (!p.packet) {
            err = "内存不足";
            return AVERROR(ENOMEM);
        }
        p.slot = slot;
        p.srcTb = srcTb;
        pending_.push_back(std::move(p));
        return 0;
    }
    const Slot &s = slots_[slot];
    if (!s.ready || s.index < 0) {
        err = "这一路流还没挂接";
        return AVERROR(EINVAL);
    }
    av_packet_rescale_ts(packet, srcTb, s.timeBase);
    packet->stream_index = s.index;
    packet->pos = -1;
    const int ret = av_interleaved_write_frame(mux_.get(), packet);
    // av_interleaved_write_frame 接管了包的内容，这里它已经是空包
    av_packet_unref(packet);
    if (ret < 0) {
        err = "写音视频数据失败：" + ErrStr(ret);
    }
    return ret;
}

int MuxSink::Finish(std::string &err)
{
    if (!mux_) {
        return 0;
    }
    if (!started_) {
        if (attached_ == 0) {
            err = "没有产生任何可写入的数据";
            return AVERROR(EINVAL);
        }
        // 预期的流没全部到齐（比如原片没有音频）：只把已有的写出去
        expected_ = attached_;
        const int ret = Start(err);
        if (ret < 0) {
            return ret;
        }
    }
    const int ret = av_write_trailer(mux_.get());
    if (ret < 0) {
        err = "写 MP4 文件尾失败：" + ErrStr(ret);
    }
    mux_.reset();
    return ret;
}

// ---- VideoEncoder ----

namespace {

/** 按候选顺序配置并打开编码器；成功时 enc 与 codecName 被填好。 */
int TryOpenVideoEncoder(const char *codecName, bool byId, const ResolvedFormat &format, CodecCtxPtr &enc,
    std::string &usedName)
{
    const AVCodec *codec = byId ? avcodec_find_encoder(AV_CODEC_ID_H264) : avcodec_find_encoder_by_name(codecName);
    if (!codec) {
        return AVERROR_ENCODER_NOT_FOUND;
    }
    enc.reset(avcodec_alloc_context3(codec));
    if (!enc) {
        return AVERROR(ENOMEM);
    }
    AVCodecContext *ctx = enc.get();
    ctx->width = format.width;
    ctx->height = format.height;
    ctx->time_base = format.videoTb;
    ctx->pkt_timebase = format.videoTb;
    ctx->framerate.num = format.fps;
    ctx->framerate.den = 1;
    ctx->bit_rate = format.videoBitrate;
    ctx->gop_size = format.fps; // 每秒一个关键帧，切片与成片都能快速定位
    ctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    ctx->thread_count = 0;

    const bool isOhCodec = codecName != nullptr && strcmp(codecName, "h264_ohcodec") == 0;
    if (isOhCodec) {
        ctx->pix_fmt = AV_PIX_FMT_NV12;
        // 没有硬编的设备上允许退到系统软编
        av_opt_set(ctx->priv_data, "allow_sw", "1", 0);
    } else {
        ctx->pix_fmt = AV_PIX_FMT_YUV420P;
        const AVPixelFormat *formats = nullptr;
        if (avcodec_get_supported_config(nullptr, codec, AV_CODEC_CONFIG_PIX_FORMAT, 0,
                reinterpret_cast<const void **>(&formats), nullptr) >= 0 && formats) {
            ctx->pix_fmt = formats[0];
        }
    }
    const int ret = avcodec_open2(ctx, codec, nullptr);
    if (ret < 0) {
        enc.reset();
        return ret;
    }
    usedName = codec->name;
    return 0;
}

} // namespace

int VideoEncoder::Open(const ResolvedFormat &format, std::string &err)
{
    // 顺序：系统硬编（h264_ohcodec）→ FFmpeg 软编 H.264 → mpeg4。
    // 硬编只在打开那一刻才知道能不能用（能力查询可能为空），所以必须逐个试。
    struct Candidate {
        const char *name;
        bool byId;
        bool software;
    };
    const Candidate candidates[] = {
        { "h264_ohcodec", false, false },
        { "h264", true, true },
        { "mpeg4", false, true },
    };
    std::string lastError;
    for (const Candidate &candidate : candidates) {
        std::string usedName;
        const int ret = TryOpenVideoEncoder(candidate.name, candidate.byId, format, enc_, usedName);
        if (ret == 0) {
            name_ = usedName;
            software_ = candidate.software;
            MM_LOGI("video encoder %{public}s %{public}dx%{public}d %{public}dfps %{public}lldbps", name_.c_str(),
                enc_->width, enc_->height, format.fps, static_cast<long long>(format.videoBitrate));
            return 0;
        }
        lastError = std::string(candidate.name) + ": " + ErrStr(ret);
        MM_LOGW("video encoder %{public}s unavailable: %{public}s", candidate.name, ErrStr(ret).c_str());
    }
    err = "当前设备没有可用的视频编码器（" + lastError + "）";
    return AVERROR_ENCODER_NOT_FOUND;
}

int VideoEncoder::Send(AVFrame *frame, MuxSink &sink, std::string &err)
{
    if (!enc_) {
        err = "视频编码器未打开";
        return AVERROR(EINVAL);
    }
    if (frame) {
        if (frame->pts == AV_NOPTS_VALUE) {
            frame->pts = nextPts_;
        }
        // 解码出来的帧带着「源码流的画面类型」（I/P/B），不重置的话软编会照着当成 B 帧请求
        frame->pict_type = AV_PICTURE_TYPE_NONE;
        frame->flags &= ~static_cast<int>(AV_FRAME_FLAG_KEY);
        if (frame->pts == 0) {
            // 每段切片、每部片子的第一帧必须是关键帧
            frame->flags |= AV_FRAME_FLAG_KEY;
        }
        nextPts_ = frame->pts + 1;
        frames_++;
        const int ret = avcodec_send_frame(enc_.get(), frame);
        if (ret < 0 && ret != AVERROR_EOF) {
            err = "视频编码失败：" + ErrStr(ret);
            return ret;
        }
    } else {
        const int ret = avcodec_send_frame(enc_.get(), nullptr);
        if (ret < 0 && ret != AVERROR_EOF) {
            err = "结束视频编码失败：" + ErrStr(ret);
            return ret;
        }
    }
    const int ret = Drain(sink, frame == nullptr, err);
    if (ret < 0) {
        return ret;
    }
    if (frame == nullptr) {
        // 片尾：编码器已经排空，但队列里还可能攒着没看够前瞻数量的包
        return FlushQueue(sink, err);
    }
    return 0;
}

int VideoEncoder::FlushQueue(MuxSink &sink, std::string &err)
{
    while (true) {
        PacketPtr ready = fixer_.Pop(true);
        if (!ready) {
            return 0;
        }
        const int r = sink.Write(ready.get(), MuxSink::kVideoSlot, enc_->time_base, err);
        if (r < 0) {
            return r;
        }
    }
}

int VideoEncoder::Drain(MuxSink &sink, bool flush, std::string &err)
{
    while (true) {
        PacketPtr pkt(av_packet_alloc());
        if (!pkt) {
            err = "内存不足";
            return AVERROR(ENOMEM);
        }
        const int ret = avcodec_receive_packet(enc_.get(), pkt.get());
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
            break;
        }
        if (ret < 0) {
            err = "取出视频编码数据失败：" + ErrStr(ret);
            return ret;
        }
        // 硬编的 SPS/PPS 随第一个包就绪：此时才能向 muxer 挂接视频流
        if (!streamAdded_) {
            const int ret = sink.AttachEncoder(MuxSink::kVideoSlot, enc_.get(), err);
            if (ret < 0) {
                return ret;
            }
            streamAdded_ = true;
        }
        const int64_t pts = pkt->pts;
        fixer_.Push(std::move(pkt), pts);
        while (true) {
            PacketPtr ready = fixer_.Pop(flush);
            if (!ready) {
                break;
            }
            const int r = sink.Write(ready.get(), MuxSink::kVideoSlot, enc_->time_base, err);
            if (r < 0) {
                return r;
            }
        }
    }
    return 0;
}

// ---- AudioEncoder ----

static int OpenAacEncoder(CodecCtxPtr &holder, std::string &err)
{
    const AVCodec *codec = avcodec_find_encoder(AV_CODEC_ID_AAC);
    if (!codec) {
        err = "当前设备没有 AAC 编码器";
        return AVERROR_ENCODER_NOT_FOUND;
    }
    holder.reset(avcodec_alloc_context3(codec));
    if (!holder) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    AVCodecContext *enc = holder.get();
    enc->sample_fmt = AV_SAMPLE_FMT_FLTP;
    enc->sample_rate = kAudioRate;
    av_channel_layout_default(&enc->ch_layout, kAudioChannels);
    enc->bit_rate = 192000;
    enc->time_base.num = 1;
    enc->time_base.den = kAudioRate;
    enc->pkt_timebase = enc->time_base;
    enc->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
    const int ret = avcodec_open2(enc, codec, nullptr);
    if (ret < 0) {
        err = "打开音频编码器失败：" + ErrStr(ret);
        return ret;
    }
    return 0;
}

int AudioEncoder::Send(const float *ch0, const float *ch1, int samples, MuxSink &sink, std::string &err)
{
    if (!enc_) {
        const int ret = OpenAacEncoder(enc_, err);
        if (ret < 0) {
            return ret;
        }
        frameSize_ = enc_->frame_size > 0 ? enc_->frame_size : 1024;
        // 编码器自带一帧的启动延迟，用负的起始 pts 让封装层写 edit list 跳过它
        pts_ = -static_cast<int64_t>(enc_->initial_padding);
    }

    if (!ch0 || !ch1) {
        // 结束：不足一帧的尾巴补零后编完，再冲刷
        if (bufCount_ > 0) {
            buf_[0].resize(static_cast<size_t>(frameSize_), 0.0f);
            buf_[1].resize(static_cast<size_t>(frameSize_), 0.0f);
            bufCount_ = frameSize_;
            const int ret = Encode(sink, err);
            if (ret < 0) {
                return ret;
            }
        }
        const int ret = avcodec_send_frame(enc_.get(), nullptr);
        if (ret < 0 && ret != AVERROR_EOF) {
            err = "结束音频编码失败：" + ErrStr(ret);
            return ret;
        }
        return Drain(sink, err);
    }

    if (samples <= 0) {
        return 0;
    }
    buf_[0].insert(buf_[0].end(), ch0, ch0 + samples);
    buf_[1].insert(buf_[1].end(), ch1, ch1 + samples);
    bufCount_ += samples;
    while (bufCount_ >= frameSize_) {
        const int ret = Encode(sink, err);
        if (ret < 0) {
            return ret;
        }
    }
    return 0;
}

int AudioEncoder::Encode(MuxSink &sink, std::string &err)
{
    if (!frame_) {
        frame_.reset(av_frame_alloc());
        if (!frame_) {
            err = "内存不足";
            return AVERROR(ENOMEM);
        }
        frame_->format = AV_SAMPLE_FMT_FLTP;
        frame_->sample_rate = kAudioRate;
        av_channel_layout_copy(&frame_->ch_layout, &enc_->ch_layout);
        frame_->nb_samples = frameSize_;
        const int ret = av_frame_get_buffer(frame_.get(), 0);
        if (ret < 0) {
            err = "分配音频帧失败：" + ErrStr(ret);
            return ret;
        }
    }
    av_frame_make_writable(frame_.get());
    memcpy(frame_->data[0], buf_[0].data(), sizeof(float) * static_cast<size_t>(frameSize_));
    memcpy(frame_->data[1], buf_[1].data(), sizeof(float) * static_cast<size_t>(frameSize_));
    frame_->pts = pts_;
    pts_ += frameSize_;
    samples_ += frameSize_;

    // 丢掉已编码的开头，剩下的往前挪
    const size_t rest = static_cast<size_t>(bufCount_ - frameSize_);
    if (rest > 0) {
        std::copy(buf_[0].begin() + frameSize_, buf_[0].end(), buf_[0].begin());
        std::copy(buf_[1].begin() + frameSize_, buf_[1].end(), buf_[1].begin());
    }
    buf_[0].resize(rest);
    buf_[1].resize(rest);
    bufCount_ = static_cast<int>(rest);

    const int ret = avcodec_send_frame(enc_.get(), frame_.get());
    if (ret < 0) {
        err = "音频编码失败：" + ErrStr(ret);
        return ret;
    }
    return Drain(sink, err);
}

int AudioEncoder::Drain(MuxSink &sink, std::string &err)
{
    while (true) {
        PacketPtr pkt(av_packet_alloc());
        if (!pkt) {
            err = "内存不足";
            return AVERROR(ENOMEM);
        }
        const int ret = avcodec_receive_packet(enc_.get(), pkt.get());
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
            break;
        }
        if (ret < 0) {
            err = "取出音频编码数据失败：" + ErrStr(ret);
            return ret;
        }
        pkt->dts = pkt->pts;
        if (!streamAdded_) {
            const int ret = sink.AttachEncoder(MuxSink::kAudioSlot, enc_.get(), err);
            if (ret < 0) {
                return ret;
            }
            streamAdded_ = true;
        }
        const int r = sink.Write(pkt.get(), MuxSink::kAudioSlot, enc_->time_base, err);
        if (r < 0) {
            return r;
        }
    }
    return 0;
}

// ---- EncoderSession ----

int EncoderSession::Open(const OutputFormat &format, const std::string &outPath, std::string &err)
{
    format_ = ResolveFormat(format);
    samplesPerFrame_ = kAudioRate / format_.fps;
    int ret = sink_.Open(outPath, 2, err);
    if (ret < 0) {
        return ret;
    }
    return video_.Open(format_, err);
}

int EncoderSession::SendVideo(AVFrame *frame, std::string &err)
{
    return video_.Send(frame, sink_, err);
}

int EncoderSession::SendVideoEnd(std::string &err)
{
    return video_.Send(nullptr, sink_, err);
}

int EncoderSession::SendAudio(const float *ch0, const float *ch1, int samples, std::string &err)
{
    return audio_.Send(ch0, ch1, samples, sink_, err);
}

int EncoderSession::SendAudioEnd(std::string &err)
{
    return audio_.Send(nullptr, nullptr, 0, sink_, err);
}

int EncoderSession::Finish(std::string &err)
{
    return sink_.Finish(err);
}

} // namespace mm
