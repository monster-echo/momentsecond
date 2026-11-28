#pragma once

#include "media_common.h"

namespace mm {

/** libavfilter 滤镜图的小封装：按名字创建实例、连线、统一报错。 */
class FilterGraph {
public:
    FilterGraph();

    /** 创建一个滤镜实例；args 是该滤镜自己的参数串。失败返回 nullptr，err 带原因。 */
    AVFilterContext *Add(const char *name, const char *args, std::string &err);

    static void Link(AVFilterContext *from, int fromPad, AVFilterContext *to, int toPad);

    /** 协商格式并完成初始化。 */
    int Config(std::string &err);

    AVFilterGraph *raw() { return graph_.get(); }

private:
    GraphPtr graph_;
    int counter_ = 0;
};

/** 视频输入端：time_base 固定用微秒，调用方推送前把 pts 换算成微秒。 */
AVFilterContext *AddVideoSource(FilterGraph &graph, int width, int height, AVPixelFormat format, AVRational sar,
    AVRational frameRate, std::string &err);

/** 视频输出端。 */
AVFilterContext *AddVideoSink(FilterGraph &graph, std::string &err);

/** 把一张图片（PNG / JPEG 等）解码成一帧。 */
int DecodeImageFile(const std::string &path, FramePtr &out, std::string &err);

} // namespace mm
