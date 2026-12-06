#include <algorithm>
#include <cstdio>
#include <cstring>

#include "audio.h"
#include "engine.h"
#include "filters.h"
#include "media_log.h"

namespace mm {

namespace {

/** 在 last 之后接上「旋转 → 画幅适配 → 帧率 → 编码器像素格式」，返回链尾。 */
AVFilterContext *BuildNormalizeChain(FilterGraph &graph, AVFilterContext *last, int rotation, int fit,
    const ResolvedFormat &format, AVPixelFormat outPixelFormat, std::string &err)
{
    // 每接一个滤镜都把它和前一个连起来；任何一步失败立即返回
    const auto chain = [&graph, &last, &err](const char *name, const char *args) -> bool {
        AVFilterContext *next = graph.Add(name, args, err);
        if (!next) {
            return false;
        }
        FilterGraph::Link(last, 0, next, 0);
        last = next;
        return true;
    };
    if (rotation == 90) {
        if (!chain("transpose", "clock")) {
            return nullptr;
        }
    } else if (rotation == 180) {
        if (!chain("hflip", "") || !chain("vflip", "")) {
            return nullptr;
        }
    } else if (rotation == 270) {
        if (!chain("transpose", "cclock")) {
            return nullptr;
        }
    }

    const std::string widthText = std::to_string(format.width);
    const std::string heightText = std::to_string(format.height);
    if (fit == FIT_BLUR) {
        // 背景先缩到 1/8 再模糊，最后拉回全尺寸：省 CPU，也够糊
        const int bgWidth = std::max(16, (format.width / 8) & ~1);
        const int bgHeight = std::max(16, (format.height / 8) & ~1);
        AVFilterContext *split = graph.Add("split", "2", err);
        AVFilterContext *bgScale = split ? graph.Add("scale",
            ("w=" + std::to_string(bgWidth) + ":h=" + std::to_string(bgHeight) +
                ":force_original_aspect_ratio=increase:force_divisible_by=2:flags=bilinear").c_str(), err) : nullptr;
        AVFilterContext *bgCrop = bgScale ? graph.Add("crop",
            ("w=" + std::to_string(bgWidth) + ":h=" + std::to_string(bgHeight)).c_str(), err) : nullptr;
        AVFilterContext *blur = bgCrop ? graph.Add("gblur", "sigma=14", err) : nullptr;
        AVFilterContext *bgUp = blur ? graph.Add("scale",
            ("w=" + widthText + ":h=" + heightText + ":flags=bilinear:out_range=limited").c_str(), err) : nullptr;
        AVFilterContext *fgScale = split ? graph.Add("scale",
            ("w=" + widthText + ":h=" + heightText +
                ":force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos:out_range=limited").c_str(),
            err) : nullptr;
        AVFilterContext *overlay = bgUp ? graph.Add("overlay",
            "x=(main_w-overlay_w)/2:y=(main_h-overlay_h)/2:eof_action=repeat", err) : nullptr;
        if (!overlay) {
            return nullptr;
        }
        FilterGraph::Link(last, 0, split, 0);
        FilterGraph::Link(split, 0, bgScale, 0);
        FilterGraph::Link(bgScale, 0, bgCrop, 0);
        FilterGraph::Link(bgCrop, 0, blur, 0);
        FilterGraph::Link(blur, 0, bgUp, 0);
        FilterGraph::Link(split, 1, fgScale, 0);
        FilterGraph::Link(bgUp, 0, overlay, 0);
        FilterGraph::Link(fgScale, 0, overlay, 1);
        last = overlay;
    } else {
        AVFilterContext *scale = graph.Add("scale",
            ("w=" + widthText + ":h=" + heightText +
                ":force_original_aspect_ratio=increase:force_divisible_by=2:flags=bicubic:out_range=limited").c_str(),
            err);
        AVFilterContext *crop = scale ? graph.Add("crop",
            ("w=" + widthText + ":h=" + heightText).c_str(), err) : nullptr;
        if (!crop) {
            return nullptr;
        }
        FilterGraph::Link(last, 0, scale, 0);
        FilterGraph::Link(scale, 0, crop, 0);
        last = crop;
    }

    AVFilterContext *fps = last ? graph.Add("fps", std::to_string(format.fps).c_str(), err) : nullptr;
    AVFilterContext *normalize = fps ? graph.Add("format", av_get_pix_fmt_name(outPixelFormat), err) : nullptr;
    if (!normalize) {
        return nullptr;
    }
    FilterGraph::Link(last, 0, fps, 0);
    FilterGraph::Link(fps, 0, normalize, 0);
    return normalize;
}

/** 打开软解视频解码器。 */
int OpenVideoDecoder(AVStream *stream, CodecCtxPtr &decoder, std::string &err)
{
    const AVCodec *codec = FindSoftwareDecoder(stream->codecpar->codec_id);
    if (!codec) {
        err = std::string("暂不支持这种视频编码：") + avcodec_get_name(stream->codecpar->codec_id);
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

/** 用解码器解出 startUs 开始的 durationMs，归一化后交给会话。 */
int RenderVideoRange(EncoderSession &session, const RenderSpec &spec, JobControl &job, AudioPump &pump,
    std::string &err)
{
    auto file = InputFile::Open(spec.video, err);
    if (!file) {
        return AVERROR(EIO);
    }
    AVFormatContext *fmt = file->fmt();
    const int videoIndex = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (videoIndex < 0) {
        err = "这个文件里没有视频画面";
        return AVERROR_INVALIDDATA;
    }
    AVStream *stream = fmt->streams[videoIndex];
    CodecCtxPtr decoder;
    int ret = OpenVideoDecoder(stream, decoder, err);
    if (ret < 0) {
        return ret;
    }
    if (file->Seek(videoIndex, spec.startUs, err) < 0) {
        return AVERROR(EIO);
    }

    const ResolvedFormat &format = session.format();
    const AVPixelFormat outPixelFormat = session.video().pixFmt();
    FilterGraph graph;
    const AVRational frameRate = av_guess_frame_rate(fmt, stream, nullptr);
    AVFilterContext *source = AddVideoSource(graph, decoder->width, decoder->height, decoder->pix_fmt,
        decoder->sample_aspect_ratio, frameRate, err);
    if (!source) {
        return AVERROR(EINVAL);
    }
    AVFilterContext *last = source;
    if (decoder->pix_fmt != AV_PIX_FMT_YUV420P && decoder->pix_fmt != AV_PIX_FMT_NV12) {
        // 10bit / HDR / 封装RGB 等先归到 8bit 4:2:0
        last = graph.Add("format", "yuv420p", err);
        if (!last) {
            return AVERROR(EINVAL);
        }
        FilterGraph::Link(source, 0, last, 0);
    }
    last = BuildNormalizeChain(graph, last, StreamRotation(stream), spec.fit, format, outPixelFormat, err);
    AVFilterContext *sink = last ? AddVideoSink(graph, err) : nullptr;
    if (!sink) {
        return AVERROR(EINVAL);
    }
    FilterGraph::Link(last, 0, sink, 0);
    ret = graph.Config(err);
    if (ret < 0) {
        return ret;
    }

    const int64_t durationUs = static_cast<int64_t>(spec.durationMs) * 1000;
    const int64_t endUs = spec.startUs + durationUs;
    const int64_t totalFrames = durationUs * format.fps / 1000000;
    const AVRational streamTb = stream->time_base;
    const int samplesPerFrame = session.samplesPerFrame();

    FramePtr frame(av_frame_alloc());
    FramePtr lastFrame(av_frame_alloc());
    PacketPtr packet(av_packet_alloc());
    if (!frame || !lastFrame || !packet) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    bool sourceEof = false;
    bool originSet = false;
    int64_t originUs = 0;
    int64_t produced = 0;
    int64_t fallbackPtsUs = AV_NOPTS_VALUE;
    const int64_t frameStepUs = (frameRate.num > 0 && frameRate.den > 0)
        ? av_rescale_q(1, AVRational {frameRate.den, frameRate.num}, kUsTb) : 33333;

    while (true) {
        // 先把滤镜图里已就绪的帧全部取出送编码
        while (true) {
            const int r = av_buffersink_get_frame(sink, frame.get());
            if (r < 0) {
                if (sourceEof && r == AVERROR(EAGAIN)) {
                    // 输入已结束但图里还有没走完的帧：再拉一次
                    continue;
                }
                if (r != AVERROR(EAGAIN) && r != AVERROR_EOF) {
                    err = "滤镜图输出失败：" + ErrStr(r);
                    return r;
                }
                break;
            }
            if (produced >= totalFrames) {
                av_frame_unref(frame.get());
                continue;
            }
            av_frame_unref(lastFrame.get());
            av_frame_move_ref(lastFrame.get(), frame.get());
            lastFrame->pts = produced;
            ret = session.SendVideo(lastFrame.get(), err);
            if (ret < 0) {
                return ret;
            }
            ret = pump.Pump(samplesPerFrame, err);
            if (ret < 0) {
                return ret;
            }
            produced++;
            if (job.IsCancelled()) {
                return AVERROR_EXIT;
            }
        }
        if (sourceEof) {
            break;
        }

        ret = avcodec_receive_frame(decoder.get(), frame.get());
        if (ret == 0) {
            int64_t ptsUs = frame->pts != AV_NOPTS_VALUE ? av_rescale_q(frame->pts, streamTb, kUsTb) : AV_NOPTS_VALUE;
            if (ptsUs == AV_NOPTS_VALUE) {
                // 没有时间戳的流：按帧间隔顺延
                ptsUs = fallbackPtsUs == AV_NOPTS_VALUE ? spec.startUs : fallbackPtsUs + frameStepUs;
            }
            fallbackPtsUs = ptsUs;
            if (ptsUs >= endUs) {
                sourceEof = true;
                (void)av_buffersrc_add_frame_flags(source, nullptr, 0);
                av_frame_unref(frame.get());
                continue;
            }
            if (ptsUs < spec.startUs) {
                // 定位落在前面的关键帧上，多解出来的前滚帧丢掉
                av_frame_unref(frame.get());
                continue;
            }
            if (!originSet) {
                originUs = ptsUs;
                originSet = true;
            }
            frame->pts = ptsUs - originUs;
            ret = av_buffersrc_add_frame_flags(source, frame.get(), AV_BUFFERSRC_FLAG_KEEP_REF);
            av_frame_unref(frame.get());
            if (ret < 0) {
                err = "送入滤镜图失败：" + ErrStr(ret);
                return ret;
            }
            continue;
        }
        if (ret == AVERROR_EOF) {
            sourceEof = true;
            (void)av_buffersrc_add_frame_flags(source, nullptr, 0);
            continue;
        }
        if (ret != AVERROR(EAGAIN)) {
            err = "解码视频失败：" + ErrStr(ret);
            return ret;
        }
        const int r = av_read_frame(fmt, packet.get());
        if (r < 0) {
            // 文件读完（或读失败）：让解码器把缓冲里的帧吐出来
            avcodec_send_packet(decoder.get(), nullptr);
            continue;
        }
        if (packet->stream_index != videoIndex) {
            continue;
        }
        ret = avcodec_send_packet(decoder.get(), packet.get());
        if (ret < 0 && ret != AVERROR(EAGAIN)) {
            err = "送入解码器失败：" + ErrStr(ret);
            return ret;
        }
        job.Report(0.1 * produced / std::max<int64_t>(1, totalFrames));
    }

    // 源比窗口短（或起点太靠后）：用最后一帧补齐，保证切片时长精确
    while (produced < totalFrames) {
        if (!originSet) {
            err = "选中的位置超出了视频长度";
            return AVERROR_INVALIDDATA;
        }
        lastFrame->pts = produced;
        ret = session.SendVideo(lastFrame.get(), err);
        if (ret < 0) {
            return ret;
        }
        ret = pump.Pump(samplesPerFrame, err);
        if (ret < 0) {
            return ret;
        }
        produced++;
    }
    return session.SendVideoEnd(err);
}

/** 一张照片 + Ken Burns 缓慢推拉，做成 durationMs 的片段。 */
int RenderPhoto(EncoderSession &session, const RenderSpec &spec, JobControl &job, AudioPump &pump, std::string &err)
{
    const PhotoInput &photo = spec.photo;
    const ResolvedFormat &format = session.format();
    const int stride = photo.strideBytes > 0 ? photo.strideBytes : photo.width * 4;
    if (photo.width < 2 || photo.height < 2 || !photo.data ||
        photo.size < static_cast<size_t>(stride) * static_cast<size_t>(photo.height - 1) + photo.width * 4) {
        err = "照片数据不完整";
        return AVERROR_INVALIDDATA;
    }

    FramePtr image(av_frame_alloc());
    if (!image) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    image->format = AV_PIX_FMT_RGBA;
    image->width = photo.width;
    image->height = photo.height;
    int ret = av_frame_get_buffer(image.get(), 0);
    if (ret < 0) {
        err = "分配照片帧失败：" + ErrStr(ret);
        return ret;
    }
    const auto *pixels = static_cast<const uint8_t *>(photo.data);
    for (int y = 0; y < photo.height; ++y) {
        memcpy(image->data[0] + static_cast<ptrdiff_t>(y) * image->linesize[0], pixels + static_cast<size_t>(y) * stride,
            static_cast<size_t>(photo.width) * 4);
    }

    const int64_t totalFrames = std::max<int64_t>(1, static_cast<int64_t>(spec.durationMs) * 1000 * format.fps / 1000000);
    const int64_t denom = std::max<int64_t>(1, totalFrames - 1);
    const std::string denomStr = std::to_string(denom);
    std::string zoom = "1";
    std::string panX = "iw/2-(iw/zoom/2)";
    std::string panY = "ih/2-(ih/zoom/2)";
    if (photo.motion == MOTION_ZOOM_IN) {
        zoom = "1+0.08*on/" + denomStr;
    } else if (photo.motion == MOTION_ZOOM_OUT) {
        zoom = "1+0.08-0.08*on/" + denomStr;
    } else if (photo.motion == MOTION_PAN_LEFT) {
        zoom = "1.08";
        panX = "(iw-iw/zoom)*(1-on/" + denomStr + ")";
    } else if (photo.motion == MOTION_PAN_RIGHT) {
        zoom = "1.08";
        panX = "(iw-iw/zoom)*on/" + denomStr;
    }

    const double scaleFit = std::min(
        static_cast<double>(format.width) / static_cast<double>(photo.width),
        static_cast<double>(format.height) / static_cast<double>(photo.height));
    const int fgWidth = std::clamp(static_cast<int>(std::lround(photo.width * scaleFit)) & ~1, 2, format.width);
    const int fgHeight = std::clamp(static_cast<int>(std::lround(photo.height * scaleFit)) & ~1, 2, format.height);
    const bool useBlurBackdrop = (spec.fit == FIT_BLUR) && (fgWidth < format.width || fgHeight < format.height);

    FilterGraph graph;
    AVFilterContext *source = AddVideoSource(graph, photo.width, photo.height, AV_PIX_FMT_RGBA,
        AVRational {1, 1}, AVRational {format.fps, 1}, err);
    if (!source) {
        return AVERROR(EINVAL);
    }
    AVFilterContext *sink = nullptr;
    if (useBlurBackdrop) {
        // FIT_BLUR：底层先缩到 1/8 做高斯模糊再铺满画幅；前景保留完整原图长宽比做 Ken Burns 推拉/摇移
        const int bgWidth = std::max(16, (format.width / 8) & ~1);
        const int bgHeight = std::max(16, (format.height / 8) & ~1);
        const std::string bgZoomArgs = "zoom=1:x=0:y=0:d=" + std::to_string(totalFrames) +
            ":s=" + std::to_string(format.width) + "x" + std::to_string(format.height) +
            ":fps=" + std::to_string(format.fps);
        const std::string fgZoomArgs = "zoom=" + zoom + ":x=" + panX + ":y=" + panY + ":d=" +
            std::to_string(totalFrames) + ":s=" + std::to_string(fgWidth) + "x" + std::to_string(fgHeight) +
            ":fps=" + std::to_string(format.fps);

        AVFilterContext *split = graph.Add("split", "2", err);
        AVFilterContext *bgFmt = split ? graph.Add("format", "yuv420p", err) : nullptr;
        AVFilterContext *bgScale = bgFmt ? graph.Add("scale",
            ("w=" + std::to_string(bgWidth) + ":h=" + std::to_string(bgHeight) +
                ":force_original_aspect_ratio=increase:force_divisible_by=2:flags=bilinear").c_str(), err) : nullptr;
        AVFilterContext *bgCrop = bgScale ? graph.Add("crop",
            ("w=" + std::to_string(bgWidth) + ":h=" + std::to_string(bgHeight)).c_str(), err) : nullptr;
        AVFilterContext *blur = bgCrop ? graph.Add("gblur", "sigma=14", err) : nullptr;
        AVFilterContext *bgZoom = blur ? graph.Add("zoompan", bgZoomArgs.c_str(), err) : nullptr;
        AVFilterContext *fgZoom = split ? graph.Add("zoompan", fgZoomArgs.c_str(), err) : nullptr;
        AVFilterContext *overlay = (bgZoom && fgZoom) ? graph.Add("overlay",
            "x=(main_w-overlay_w)/2:y=(main_h-overlay_h)/2", err) : nullptr;
        AVFilterContext *normalize = overlay
            ? graph.Add("format", av_get_pix_fmt_name(session.video().pixFmt()), err) : nullptr;
        sink = normalize ? AddVideoSink(graph, err) : nullptr;
        if (!sink) {
            return AVERROR(EINVAL);
        }
        FilterGraph::Link(source, 0, split, 0);
        FilterGraph::Link(split, 0, bgFmt, 0);
        FilterGraph::Link(bgFmt, 0, bgScale, 0);
        FilterGraph::Link(bgScale, 0, bgCrop, 0);
        FilterGraph::Link(bgCrop, 0, blur, 0);
        FilterGraph::Link(blur, 0, bgZoom, 0);
        FilterGraph::Link(split, 1, fgZoom, 0);
        FilterGraph::Link(bgZoom, 0, overlay, 0);
        FilterGraph::Link(fgZoom, 0, overlay, 1);
        FilterGraph::Link(overlay, 0, normalize, 0);
        FilterGraph::Link(normalize, 0, sink, 0);
    } else {
        const std::string args = "zoom=" + zoom + ":x=" + panX + ":y=" + panY + ":d=" +
            std::to_string(totalFrames) + ":s=" + std::to_string(format.width) + "x" + std::to_string(format.height) +
            ":fps=" + std::to_string(format.fps);
        // zoompan 是把裁切窗口拉到输出尺寸、不保比例的：先把照片居中裁成画幅比例，再在里面做推拉/摇移
        const std::string cropArgs = "w=min(iw,ih*" + std::to_string(format.width) + "/" +
            std::to_string(format.height) + "):h=ow*" + std::to_string(format.height) + "/" +
            std::to_string(format.width);
        AVFilterContext *crop = graph.Add("crop", cropArgs.c_str(), err);
        AVFilterContext *zoomPan = crop ? graph.Add("zoompan", args.c_str(), err) : nullptr;
        AVFilterContext *normalize = zoomPan
            ? graph.Add("format", av_get_pix_fmt_name(session.video().pixFmt()), err) : nullptr;
        sink = normalize ? AddVideoSink(graph, err) : nullptr;
        if (!sink) {
            return AVERROR(EINVAL);
        }
        FilterGraph::Link(source, 0, crop, 0);
        FilterGraph::Link(crop, 0, zoomPan, 0);
        FilterGraph::Link(zoomPan, 0, normalize, 0);
        FilterGraph::Link(normalize, 0, sink, 0);
    }
    ret = graph.Config(err);
    if (ret < 0) {
        return ret;
    }

    image->pts = 0;
    (void)av_buffersrc_add_frame_flags(source, image.get(), AV_BUFFERSRC_FLAG_KEEP_REF);
    (void)av_buffersrc_add_frame_flags(source, nullptr, 0);

    FramePtr frame(av_frame_alloc());
    if (!frame) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    int64_t produced = 0;
    const int samplesPerFrame = session.samplesPerFrame();
    while (true) {
        const int r = av_buffersink_get_frame(sink, frame.get());
        if (r < 0) {
            if (r != AVERROR(EAGAIN) && r != AVERROR_EOF) {
                err = "滤镜图输出失败：" + ErrStr(r);
                return r;
            }
            break;
        }
        if (produced >= totalFrames) {
            av_frame_unref(frame.get());
            continue;
        }
        frame->pts = produced;
        ret = session.SendVideo(frame.get(), err);
        if (ret < 0) {
            return ret;
        }
        ret = pump.Pump(samplesPerFrame, err);
        if (ret < 0) {
            return ret;
        }
        produced++;
        job.Report(0.2 + 0.7 * produced / std::max<int64_t>(1, totalFrames));
        av_frame_unref(frame.get());
        if (job.IsCancelled()) {
            return AVERROR_EXIT;
        }
    }
    ret = session.SendVideoEnd(err);
    if (ret < 0) {
        return ret;
    }
    if (produced != totalFrames) {
        err = "照片片段的帧数不对";
        return AVERROR_INVALIDDATA;
    }
    return 0;
}

} // namespace

int RenderClip(const RenderSpec &spec, JobControl &job, RenderStats &stats, std::string &err)
{
    InstallFfmpegLogBridge();
    if (spec.outPath.empty()) {
        err = "未指定输出路径";
        return AVERROR(EINVAL);
    }
    if (!spec.hasVideo && !spec.hasPhoto) {
        err = "既没有视频也没有照片";
        return AVERROR(EINVAL);
    }
    const std::string tempPath = TempPathFor(spec.outPath);
    remove(tempPath.c_str());

    EncoderSession session;
    int ret = session.Open(spec.format, tempPath, err);
    if (ret < 0) {
        return ret;
    }

    // 原声：有音频流且没静音时才解码
    Timeline timeline;
    const int64_t totalSamples = SamplesForMs(spec.durationMs);
    if (spec.hasVideo && spec.audioMode == AUDIO_KEEP) {
        std::string audioErr;
        auto reader = AudioReader::Open(spec.video, spec.startUs, audioErr);
        if (!reader && !audioErr.empty()) {
            MM_LOGW("open audio failed, fallback to silence: %{public}s", audioErr.c_str());
        }
        timeline.Append(std::move(reader), totalSamples);
    } else {
        timeline.Append(nullptr, totalSamples);
    }
    AudioPump pump(session.audio(), session.sink(), &timeline, nullptr, 1.0, 0.0, totalSamples, 0);

    ret = spec.hasVideo ? RenderVideoRange(session, spec, job, pump, err)
                        : RenderPhoto(session, spec, job, pump, err);
    if (ret == 0) {
        ret = pump.Finish(err);
    }
    if (ret == 0) {
        ret = session.Finish(err);
    }
    if (ret < 0) {
        remove(tempPath.c_str());
        return ret;
    }
    if (rename(tempPath.c_str(), spec.outPath.c_str()) != 0) {
        err = "保存切片文件失败";
        remove(tempPath.c_str());
        return AVERROR(EIO);
    }
    stats.frames = session.video().frames();
    stats.videoEncoder = session.video().name();
    stats.softwareEncoder = session.video().software();
    job.Report(1.0);
    return 0;
}

} // namespace mm
