#include <algorithm>
#include <cstdio>
#include <cstring>

#include "audio.h"
#include "engine.h"
#include "filters.h"
#include "media_log.h"
#include "session.h"

namespace mm {

namespace {

/** 流拷贝路径走不通时返回它，调用方改走重编码。 */
constexpr int kNeedReencode = -1001;

struct ClipMeta {
    int width = 0;
    int height = 0;
    int rotation = 0;
    AVRational frameRate = {0, 1};
    AVCodecID codec = AV_CODEC_ID_NONE;
    std::vector<uint8_t> extradata;
};

int ReadClipMeta(const std::string &path, ClipMeta &meta, std::string &err)
{
    MediaSource source;
    source.path = path;
    auto file = InputFile::Open(source, err);
    if (!file) {
        return AVERROR(EIO);
    }
    AVFormatContext *fmt = file->fmt();
    const int index = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (index < 0) {
        err = "切片没有视频画面：" + path;
        return AVERROR_INVALIDDATA;
    }
    AVStream *stream = fmt->streams[index];
    meta = ClipMeta();
    meta.width = stream->codecpar->width;
    meta.height = stream->codecpar->height;
    meta.rotation = StreamRotation(stream);
    meta.frameRate = av_guess_frame_rate(fmt, stream, nullptr);
    meta.codec = stream->codecpar->codec_id;
    if (stream->codecpar->extradata_size > 0 && stream->codecpar->extradata) {
        const uint8_t *begin = stream->codecpar->extradata;
        meta.extradata.assign(begin, begin + stream->codecpar->extradata_size);
    }
    return 0;
}

/** 所有切片尺寸、帧率、编码、SPS/PPS 完全一致，才能不经重编码直接拼接。 */
bool CanStreamCopy(const ComposeSpec &spec, const ResolvedFormat &format, std::string &reason)
{
    for (const ComposeClip &clip : spec.clips) {
        if (!clip.overlay.empty()) {
            reason = "有日期角标";
            return false;
        }
    }
    if (!spec.introImage.empty() && spec.introDurationMs > 0) {
        reason = "有片头标题卡";
        return false;
    }
    if (!spec.outroImage.empty()) {
        reason = "有片尾署名";
        return false;
    }
    ClipMeta first;
    std::string err;
    for (size_t i = 0; i < spec.clips.size(); ++i) {
        ClipMeta meta;
        if (ReadClipMeta(spec.clips[i].path, meta, err) < 0) {
            reason = err;
            return false;
        }
        if (meta.rotation != 0 || meta.width != format.width || meta.height != format.height ||
            meta.frameRate.num != format.fps || meta.frameRate.den != 1 || meta.extradata.empty()) {
            reason = "切片规格与导出规格不一致";
            return false;
        }
        if (i == 0) {
            first = meta;
        } else if (first.codec != meta.codec || first.extradata != meta.extradata) {
            reason = "切片的编码参数不一致";
            return false;
        }
    }
    return true;
}

/** 搭好配乐读取与原声时间轴。 */
void BuildAudioTimeline(const ComposeSpec &spec, Timeline &timeline, int64_t &totalSamples)
{
    totalSamples = 0;
    if (!spec.introImage.empty() && spec.introDurationMs > 0) {
        const int64_t introSamples = SamplesForMs(spec.introDurationMs);
        timeline.Append(nullptr, introSamples);
        totalSamples += introSamples;
    }
    for (const ComposeClip &clip : spec.clips) {
        std::unique_ptr<AudioReader> reader;
        if (spec.audioMode == AUDIO_KEEP) {
            std::string audioErr;
            MediaSource source;
            source.path = clip.path;
            reader = AudioReader::Open(source, 0, audioErr);
        }
        const int64_t samples = SamplesForMs(clip.durationMs);
        timeline.Append(std::move(reader), samples);
        totalSamples += samples;
    }
    if (!spec.outroImage.empty() && spec.outroDurationMs > 0) {
        timeline.Append(nullptr, SamplesForMs(spec.outroDurationMs));
        totalSamples += SamplesForMs(spec.outroDurationMs);
    }
}

// ---- 快路径：视频直接拷贝，音频重新编码（配乐 / 混音都在这里做） ----

int ComposeByCopy(const ComposeSpec &spec, const ResolvedFormat &format, const std::string &outPath, JobControl &job,
    std::unique_ptr<AudioReader> &bgm, ComposeStats &stats, std::string &err)
{
    MuxSink sink;
    int ret = sink.Open(outPath, 2, err);
    if (ret < 0) {
        return ret;
    }
    AudioEncoder audio;
    Timeline timeline;
    int64_t totalSamples = 0;
    BuildAudioTimeline(spec, timeline, totalSamples);
    AudioPump pump(audio, sink, &timeline, bgm.get(), spec.originalVolume, spec.bgmVolume, totalSamples,
        SamplesForMs(spec.bgmFadeOutMs));

    const int samplesPerFrame = kAudioRate / format.fps;
    bool videoAttached = false;
    int64_t offsetUs = 0;
    int64_t frames = 0;
    PacketPtr packet(av_packet_alloc());
    if (!packet) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }

    for (size_t i = 0; i < spec.clips.size(); ++i) {
        const ComposeClip &clip = spec.clips[i];
        MediaSource source;
        source.path = clip.path;
        auto file = InputFile::Open(source, err);
        if (!file) {
            return AVERROR(EIO);
        }
        AVFormatContext *fmt = file->fmt();
        const int videoIndex = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
        if (videoIndex < 0) {
            err = "切片没有视频画面：" + clip.path;
            return AVERROR_INVALIDDATA;
        }
        AVStream *stream = fmt->streams[videoIndex];
        if (!videoAttached) {
            ret = sink.AttachCopy(MuxSink::kVideoSlot, stream, err);
            if (ret < 0) {
                return ret;
            }
            videoAttached = true;
        }
        bool firstPacket = true;
        while (true) {
            const int r = av_read_frame(fmt, packet.get());
            if (r < 0) {
                if (r != AVERROR_EOF) {
                    err = "读取切片失败：" + ErrStr(r);
                    return r;
                }
                break;
            }
            if (packet->stream_index != videoIndex) {
                continue;
            }
            if (firstPacket) {
                firstPacket = false;
                if (!(packet->flags & AV_PKT_FLAG_KEY)) {
                    // 切片开头不是关键帧：拷贝拼出来会花屏，改走重编码
                    err = "切片开头不是关键帧：" + clip.path;
                    return kNeedReencode;
                }
            }
            av_packet_rescale_ts(packet.get(), stream->time_base, kUsTb);
            packet->pts += offsetUs;
            if (packet->dts != AV_NOPTS_VALUE) {
                packet->dts += offsetUs;
            }
            ret = sink.Write(packet.get(), MuxSink::kVideoSlot, kUsTb, err);
            if (ret < 0) {
                return ret;
            }
            frames++;
            ret = pump.Pump(samplesPerFrame, err);
            if (ret < 0) {
                return ret;
            }
            if (job.IsCancelled()) {
                return AVERROR_EXIT;
            }
        }
        if (firstPacket) {
            err = "切片里没有画面：" + clip.path;
            return AVERROR_INVALIDDATA;
        }
        offsetUs += static_cast<int64_t>(clip.durationMs) * 1000;
        job.Report(static_cast<double>(i + 1) / static_cast<double>(spec.clips.size()));
    }

    ret = pump.Finish(err);
    if (ret < 0) {
        return ret;
    }
    ret = sink.Finish(err);
    if (ret < 0) {
        return ret;
    }
    stats.videoCopied = true;
    stats.frames = frames;
    stats.durationUs = offsetUs;
    return 0;
}

// ---- 重编码路径：解码 → 缩放 / 叠加角标 → 编码 ----

/** 帧数换算：时长 → 某帧率下的帧数。 */
int64_t FramesForMs(int ms, int fps)
{
    return static_cast<int64_t>(ms) * fps / 1000;
}

/**
 * 把滤镜图里已就绪的帧取出送进会话：pts 按「起始帧 + 已产出帧数」顺排，
 * 不依赖源时间戳，保证成片是严格等帧率的。keepLast 用来记住最后一帧以便补齐。
 */
int DrainSink(EncoderSession &session, AVFilterContext *sink, int64_t startFrame, int64_t maxFrames,
    int64_t &produced, AVFrame *keepLast, AudioPump &pump, std::string &err)
{
    const int samplesPerFrame = session.samplesPerFrame();
    FramePtr frame(av_frame_alloc());
    if (!frame) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    while (true) {
        const int r = av_buffersink_get_frame(sink, frame.get());
        if (r < 0) {
            if (r != AVERROR(EAGAIN) && r != AVERROR_EOF) {
                err = "滤镜图输出失败：" + ErrStr(r);
                return r;
            }
            break;
        }
        if (produced >= maxFrames) {
            av_frame_unref(frame.get());
            continue;
        }
        av_frame_unref(keepLast);
        av_frame_move_ref(keepLast, frame.get());
        keepLast->pts = startFrame + produced;
        int ret = session.SendVideo(keepLast, err);
        if (ret < 0) {
            return ret;
        }
        ret = pump.Pump(samplesPerFrame, err);
        if (ret < 0) {
            return ret;
        }
        produced++;
    }
    return 0;
}

/** 源比预期短时重复最后一帧，保证每一段的帧数精确（拼接后音画才对得齐）。 */
int PadWithLastFrame(EncoderSession &session, AVFrame *keepLast, int64_t startFrame, int64_t expected,
    int64_t &produced, AudioPump &pump, std::string &err)
{
    if (produced >= expected) {
        return 0;
    }
    if (!keepLast->data[0]) {
        err = "这一段没有解出任何画面";
        return AVERROR_INVALIDDATA;
    }
    while (produced < expected) {
        keepLast->pts = startFrame + produced;
        int ret = session.SendVideo(keepLast, err);
        if (ret < 0) {
            return ret;
        }
        ret = pump.Pump(session.samplesPerFrame(), err);
        if (ret < 0) {
            return ret;
        }
        produced++;
    }
    return 0;
}

/** 打开切片的视频解码器。 */
int OpenClipDecoder(AVFormatContext *fmt, int streamIndex, CodecCtxPtr &decoder, std::string &err)
{
    AVStream *stream = fmt->streams[streamIndex];
    const AVCodec *codec = FindSoftwareDecoder(stream->codecpar->codec_id);
    if (!codec) {
        err = "暂不支持这种视频编码：" + std::string(avcodec_get_name(stream->codecpar->codec_id));
        return AVERROR_DECODER_NOT_FOUND;
    }
    decoder.reset(avcodec_alloc_context3(codec));
    if (!decoder) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    int ret = avcodec_parameters_to_context(decoder.get(), stream->codecpar);
    if (ret >= 0) {
        decoder->pkt_timebase = stream->time_base;
        decoder->thread_count = 0;
        ret = avcodec_open2(decoder.get(), codec, nullptr);
    }
    if (ret < 0) {
        err = "打开视频解码器失败：" + ErrStr(ret);
    }
    return ret;
}

/**
 * 解码一个切片 → 缩放到输出规格 → 叠加角标 → 送进会话。
 * 返回 <0 失败；成功时 produced 是写入的帧数（等于 clip.durationMs 对应的帧数）。
 */
int PumpClipFrames(EncoderSession &session, const ComposeClip &clip, int64_t startFrame, int64_t &produced,
    AudioPump &pump, std::string &err)
{
    MediaSource source;
    source.path = clip.path;
    auto file = InputFile::Open(source, err);
    if (!file) {
        return AVERROR(EIO);
    }
    AVFormatContext *fmt = file->fmt();
    const int videoIndex = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (videoIndex < 0) {
        err = "切片没有视频画面：" + clip.path;
        return AVERROR_INVALIDDATA;
    }
    AVStream *stream = fmt->streams[videoIndex];
    CodecCtxPtr decoder;
    int ret = OpenClipDecoder(fmt, videoIndex, decoder, err);
    if (ret < 0) {
        return ret;
    }

    const ResolvedFormat &format = session.format();
    const bool needFps = stream->avg_frame_rate.num != format.fps || stream->avg_frame_rate.den != 1;
    FilterGraph graph;
    const AVRational frameRate = av_guess_frame_rate(fmt, stream, nullptr);
    AVFilterContext *sourceFilter = AddVideoSource(graph, decoder->width, decoder->height, decoder->pix_fmt,
        decoder->sample_aspect_ratio, frameRate, err);
    if (!sourceFilter) {
        return AVERROR(EINVAL);
    }
    AVFilterContext *last = sourceFilter;
    if (decoder->width != format.width || decoder->height != format.height) {
        AVFilterContext *scale = graph.Add("scale",
            ("w=" + std::to_string(format.width) + ":h=" + std::to_string(format.height) +
                ":flags=bicubic:out_range=limited").c_str(), err);
        if (!scale) {
            return AVERROR(EINVAL);
        }
        FilterGraph::Link(last, 0, scale, 0);
        last = scale;
    }

    // 叠加层：一张带透明通道的小图（日期角标 + 当日备注），只推一帧然后立刻结束输入
    FramePtr overlayImage;
    AVFilterContext *overlaySource = nullptr;
    if (!clip.overlay.empty()) {
        ret = DecodeImageFile(clip.overlay, overlayImage, err);
        if (ret < 0) {
            return ret;
        }
        overlaySource = AddVideoSource(graph, overlayImage->width, overlayImage->height,
            static_cast<AVPixelFormat>(overlayImage->format), AVRational {1, 1}, AVRational {format.fps, 1}, err);
        AVFilterContext *overlay = overlaySource
            ? graph.Add("overlay",
                ("x=" + std::to_string(clip.overlayX) + ":y=" + std::to_string(clip.overlayY) + ":eof_action=repeat")
                    .c_str(), err)
            : nullptr;
        if (!overlay) {
            return AVERROR(EINVAL);
        }
        FilterGraph::Link(last, 0, overlay, 0);
        FilterGraph::Link(overlaySource, 0, overlay, 1);
        last = overlay;
    }
    if (needFps) {
        AVFilterContext *fps = graph.Add("fps", std::to_string(format.fps).c_str(), err);
        if (!fps) {
            return AVERROR(EINVAL);
        }
        FilterGraph::Link(last, 0, fps, 0);
        last = fps;
    }
    AVFilterContext *formatFilter = graph.Add("format", av_get_pix_fmt_name(session.video().pixFmt()), err);
    AVFilterContext *sink = formatFilter ? AddVideoSink(graph, err) : nullptr;
    if (!sink) {
        return AVERROR(EINVAL);
    }
    FilterGraph::Link(last, 0, formatFilter, 0);
    FilterGraph::Link(formatFilter, 0, sink, 0);
    ret = graph.Config(err);
    if (ret < 0) {
        return ret;
    }
    if (overlaySource) {
        overlayImage->pts = 0;
        (void)av_buffersrc_add_frame_flags(overlaySource, overlayImage.get(), AV_BUFFERSRC_FLAG_KEEP_REF);
        (void)av_buffersrc_add_frame_flags(overlaySource, nullptr, 0);
    }

    const int64_t expected = FramesForMs(clip.durationMs, format.fps);
    const AVRational streamTb = stream->time_base;
    FramePtr frame(av_frame_alloc());
    FramePtr keepLast(av_frame_alloc());
    PacketPtr packet(av_packet_alloc());
    if (!frame || !keepLast || !packet) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    produced = 0;
    bool sourceEof = false;
    while (true) {
        ret = DrainSink(session, sink, startFrame, expected, produced, keepLast.get(), pump, err);
        if (ret < 0) {
            return ret;
        }
        if (sourceEof) {
            break;
        }
        ret = avcodec_receive_frame(decoder.get(), frame.get());
        if (ret == 0) {
            frame->pts = frame->pts == AV_NOPTS_VALUE ? 0 : av_rescale_q(frame->pts, streamTb, kUsTb);
            ret = av_buffersrc_add_frame_flags(sourceFilter, frame.get(), AV_BUFFERSRC_FLAG_KEEP_REF);
            av_frame_unref(frame.get());
            if (ret < 0) {
                err = "送入滤镜图失败：" + ErrStr(ret);
                return ret;
            }
            continue;
        }
        if (ret == AVERROR_EOF) {
            sourceEof = true;
            (void)av_buffersrc_add_frame_flags(sourceFilter, nullptr, 0);
            continue;
        }
        if (ret != AVERROR(EAGAIN)) {
            err = "解码切片失败：" + ErrStr(ret);
            return ret;
        }
        const int r = av_read_frame(fmt, packet.get());
        if (r < 0) {
            avcodec_send_packet(decoder.get(), nullptr);
            continue;
        }
        if (packet->stream_index != videoIndex) {
            continue;
        }
        ret = avcodec_send_packet(decoder.get(), packet.get());
        if (ret < 0 && ret != AVERROR(EAGAIN) && ret != AVERROR_EOF) {
            err = "送入解码器失败：" + ErrStr(ret);
            return ret;
        }
    }
    return PadWithLastFrame(session, keepLast.get(), startFrame, expected, produced, pump, err);
}

/** 片尾署名卡：一张静态图重复 durationMs。 */
int PumpOutro(EncoderSession &session, const std::string &imagePath, int durationMs, int64_t startFrame,
    int64_t &produced, AudioPump &pump, std::string &err)
{
    FramePtr image;
    int ret = DecodeImageFile(imagePath, image, err);
    if (ret < 0) {
        return ret;
    }
    const ResolvedFormat &format = session.format();
    FilterGraph graph;
    AVFilterContext *source = AddVideoSource(graph, image->width, image->height,
        static_cast<AVPixelFormat>(image->format), AVRational {1, 1}, AVRational {format.fps, 1}, err);
    AVFilterContext *scale = source ? graph.Add("scale",
        ("w=" + std::to_string(format.width) + ":h=" + std::to_string(format.height) +
            ":force_original_aspect_ratio=increase:force_divisible_by=2:flags=bicubic:out_range=limited").c_str(),
        err) : nullptr;
    AVFilterContext *crop = scale ? graph.Add("crop",
        ("w=" + std::to_string(format.width) + ":h=" + std::to_string(format.height)).c_str(), err) : nullptr;
    AVFilterContext *formatFilter = crop ? graph.Add("format", av_get_pix_fmt_name(session.video().pixFmt()), err)
                                         : nullptr;
    AVFilterContext *sink = formatFilter ? AddVideoSink(graph, err) : nullptr;
    if (!sink) {
        return AVERROR(EINVAL);
    }
    FilterGraph::Link(source, 0, scale, 0);
    FilterGraph::Link(scale, 0, crop, 0);
    FilterGraph::Link(crop, 0, formatFilter, 0);
    FilterGraph::Link(formatFilter, 0, sink, 0);
    ret = graph.Config(err);
    if (ret < 0) {
        return ret;
    }
    const int64_t total = FramesForMs(durationMs, format.fps);
    for (int64_t i = 0; i < total; ++i) {
        image->pts = i;
        (void)av_buffersrc_add_frame_flags(source, image.get(), AV_BUFFERSRC_FLAG_KEEP_REF);
    }
    (void)av_buffersrc_add_frame_flags(source, nullptr, 0);
    FramePtr keepLast(av_frame_alloc());
    if (!keepLast) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    produced = 0;
    ret = DrainSink(session, sink, startFrame, total, produced, keepLast.get(), pump, err);
    if (ret < 0) {
        return ret;
    }
    return PadWithLastFrame(session, keepLast.get(), startFrame, total, produced, pump, err);
}

// ---- 重编码路径：解码 → 缩放 / 叠加角标 → 编码 ----

int ComposeByReencode(const ComposeSpec &spec, const ResolvedFormat &format, const std::string &outPath,
    JobControl &job, std::unique_ptr<AudioReader> &bgm, ComposeStats &stats, std::string &err)
{
    EncoderSession session;
    int ret = session.Open(spec.format, outPath, err);
    if (ret < 0) {
        return ret;
    }
    Timeline timeline;
    int64_t totalSamples = 0;
    BuildAudioTimeline(spec, timeline, totalSamples);
    AudioPump pump(session.audio(), session.sink(), &timeline, bgm.get(), spec.originalVolume, spec.bgmVolume,
        totalSamples, SamplesForMs(spec.bgmFadeOutMs));

    const bool hasIntro = !spec.introImage.empty() && spec.introDurationMs > 0;
    const bool hasOutro = !spec.outroImage.empty() && spec.outroDurationMs > 0;
    const double units = static_cast<double>(spec.clips.size()) + (hasIntro ? 1.0 : 0.0) + (hasOutro ? 1.0 : 0.0);
    double doneUnits = 0.0;
    int64_t startFrame = 0;
    if (hasIntro) {
        int64_t produced = 0;
        ret = PumpOutro(session, spec.introImage, spec.introDurationMs, startFrame, produced, pump, err);
        if (ret < 0) {
            return ret;
        }
        startFrame += produced;
        doneUnits += 1.0;
        job.Report(doneUnits / units);
        if (job.IsCancelled()) {
            return AVERROR_EXIT;
        }
    }
    for (size_t i = 0; i < spec.clips.size(); ++i) {
        int64_t produced = 0;
        ret = PumpClipFrames(session, spec.clips[i], startFrame, produced, pump, err);
        if (ret < 0) {
            return ret;
        }
        startFrame += produced;
        doneUnits += 1.0;
        job.Report(doneUnits / units);
        if (job.IsCancelled()) {
            return AVERROR_EXIT;
        }
    }
    if (hasOutro) {
        int64_t produced = 0;
        ret = PumpOutro(session, spec.outroImage, spec.outroDurationMs, startFrame, produced, pump, err);
        if (ret < 0) {
            return ret;
        }
        startFrame += produced;
    }
    ret = session.SendVideoEnd(err);
    if (ret < 0) {
        return ret;
    }
    ret = pump.Finish(err);
    if (ret < 0) {
        return ret;
    }
    ret = session.Finish(err);
    if (ret < 0) {
        return ret;
    }
    stats.frames = session.video().frames();
    stats.durationUs = startFrame * 1000000 / format.fps;
    stats.videoEncoder = session.video().name();
    stats.softwareEncoder = session.video().software();
    return 0;
}

} // namespace

int Compose(const ComposeSpec &spec, JobControl &job, ComposeStats &stats, std::string &err)
{
    InstallFfmpegLogBridge();
    if (spec.outPath.empty()) {
        err = "未指定输出路径";
        return AVERROR(EINVAL);
    }
    if (spec.clips.empty()) {
        err = "没有可合成的片段";
        return AVERROR(EINVAL);
    }
    const ResolvedFormat format = ResolveFormat(spec.format);
    const std::string tempPath = TempPathFor(spec.outPath);
    remove(tempPath.c_str());

    // 配乐：文件比成片短时循环播放
    std::unique_ptr<AudioReader> bgm;
    if (spec.hasBgm) {
        std::string bgmErr;
        bgm = AudioReader::Open(spec.bgm, 0, bgmErr, true);
        if (!bgm) {
            err = bgmErr.empty() ? "配乐文件里没有可用的音频" : "无法读取配乐：" + bgmErr;
            return AVERROR_INVALIDDATA;
        }
    }

    stats = ComposeStats();
    stats.clips = static_cast<int>(spec.clips.size());
    stats.videoEncoder = "stream-copy";
    int ret = AVERROR(EIO);
    std::string reason;
    bool copied = CanStreamCopy(spec, format, reason);
    if (copied) {
        MM_LOGI("compose: stream copy, %{public}d clips", stats.clips);
        ret = ComposeByCopy(spec, format, tempPath, job, bgm, stats, err);
        if (ret == kNeedReencode) {
            MM_LOGW("stream copy not usable (%{public}s), fallback to re-encode", err.c_str());
            err.clear();
            remove(tempPath.c_str());
            copied = false;
        }
    }
    if (!copied) {
        MM_LOGI("compose: re-encode, reason=%{public}s", reason.c_str());
        job.Report(0.0);
        ret = ComposeByReencode(spec, format, tempPath, job, bgm, stats, err);
    }
    if (ret < 0) {
        remove(tempPath.c_str());
        return ret;
    }
    if (rename(tempPath.c_str(), spec.outPath.c_str()) != 0) {
        err = "保存成片文件失败";
        remove(tempPath.c_str());
        return AVERROR(EIO);
    }
    job.Report(1.0);
    return 0;
}

} // namespace mm
