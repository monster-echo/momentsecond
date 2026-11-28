#include "filters.h"

#include "media_log.h"

namespace mm {

FilterGraph::FilterGraph()
{
    graph_.reset(avfilter_graph_alloc());
}

AVFilterContext *FilterGraph::Add(const char *name, const char *args, std::string &err)
{
    const AVFilter *filter = avfilter_get_by_name(name);
    if (!filter) {
        err = std::string("当前 FFmpeg 构建不含滤镜 ") + name;
        return nullptr;
    }
    const std::string instance = std::string(name) + "_" + std::to_string(counter_++);
    AVFilterContext *ctx = nullptr;
    const int ret = avfilter_graph_create_filter(&ctx, filter, instance.c_str(), args ? args : "", nullptr,
        graph_.get());
    if (ret < 0 || !ctx) {
        err = std::string("创建滤镜 ") + name + " 失败：" + ErrStr(ret);
        return nullptr;
    }
    return ctx;
}

void FilterGraph::Link(AVFilterContext *from, int fromPad, AVFilterContext *to, int toPad)
{
    avfilter_link(from, fromPad, to, toPad);
}

int FilterGraph::Config(std::string &err)
{
    const int ret = avfilter_graph_config(graph_.get(), nullptr);
    if (ret < 0) {
        err = "初始化滤镜图失败：" + ErrStr(ret);
    }
    return ret;
}

AVFilterContext *AddVideoSource(FilterGraph &graph, int width, int height, AVPixelFormat format, AVRational sar,
    AVRational frameRate, std::string &err)
{
    if (frameRate.num <= 0 || frameRate.den <= 0) {
        frameRate.num = 0;
        frameRate.den = 1;
    }
    if (sar.num <= 0 || sar.den <= 0) {
        sar.num = 1;
        sar.den = 1;
    }
    const std::string args = "video_size=" + std::to_string(width) + "x" + std::to_string(height) +
        ":pix_fmt=" + std::to_string(static_cast<int>(format)) +
        ":time_base=1/" + std::to_string(AV_TIME_BASE) +
        ":pixel_aspect=" + std::to_string(sar.num) + "/" + std::to_string(sar.den) +
        ":frame_rate=" + std::to_string(frameRate.num) + "/" + std::to_string(frameRate.den);
    return graph.Add("buffer", args.c_str(), err);
}

AVFilterContext *AddVideoSink(FilterGraph &graph, std::string &err)
{
    return graph.Add("buffersink", "", err);
}

int DecodeImageFile(const std::string &path, FramePtr &out, std::string &err)
{
    MediaSource src;
    src.path = path;
    auto file = InputFile::Open(src, err);
    if (!file) {
        return AVERROR(EIO);
    }
    AVFormatContext *fmt = file->fmt();
    const int index = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (index < 0) {
        err = "图片里没有可解码的图像流";
        return AVERROR_INVALIDDATA;
    }
    AVStream *st = fmt->streams[index];
    const AVCodec *codec = FindSoftwareDecoder(st->codecpar->codec_id);
    if (!codec) {
        err = "暂不支持该图片格式：" + std::string(avcodec_get_name(st->codecpar->codec_id));
        return AVERROR_DECODER_NOT_FOUND;
    }
    CodecCtxPtr dec(avcodec_alloc_context3(codec));
    if (!dec) {
        err = "内存不足";
        return AVERROR(ENOMEM);
    }
    int ret = avcodec_parameters_to_context(dec.get(), st->codecpar);
    if (ret >= 0) {
        dec->pkt_timebase = st->time_base;
        ret = avcodec_open2(dec.get(), codec, nullptr);
    }
    if (ret < 0) {
        err = "打开图片解码器失败：" + ErrStr(ret);
        return ret;
    }
    FramePtr frame(av_frame_alloc());
    PacketPtr pkt(av_packet_alloc());
    bool inputDone = false;
    while (true) {
        ret = avcodec_receive_frame(dec.get(), frame.get());
        if (ret == 0) {
            out = std::move(frame);
            return 0;
        }
        if (ret == AVERROR_EOF) {
            break;
        }
        if (ret != AVERROR(EAGAIN)) {
            err = "解码图片失败：" + ErrStr(ret);
            return ret;
        }
        if (!inputDone) {
            const int r = av_read_frame(fmt, pkt.get());
            if (r < 0) {
                avcodec_send_packet(dec.get(), nullptr);
                inputDone = true;
                continue;
            }
            if (pkt->stream_index != index) {
                continue;
            }
            avcodec_send_packet(dec.get(), pkt.get());
            continue;
        }
        break;
    }
    err = "图片解码后没有得到图像";
    return AVERROR_INVALIDDATA;
}

} // namespace mm
