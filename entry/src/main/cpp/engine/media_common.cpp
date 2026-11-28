#include "include/media_common.h"

#include <cerrno>
#include <cmath>
#include <cstring>

#include "include/media_log.h"

namespace mm {

std::string ErrStr(int code)
{
    if (code >= 0) {
        return "ok";
    }
    char buf[AV_ERROR_MAX_STRING_SIZE] = {0};
    if (av_strerror(code, buf, sizeof(buf)) == 0 && buf[0] != '\0') {
        return std::string(buf) + " (" + std::to_string(code) + ")";
    }
    return "error " + std::to_string(code);
}

std::string TsToStr(int64_t us)
{
    const int64_t ms = us / 1000;
    return std::to_string(ms / 1000) + "." + std::to_string(ms % 1000) + "s";
}

// ---- FdInput ----

FdInput *FdInput::Self(void *opaque)
{
    return static_cast<FdInput *>(opaque);
}

std::unique_ptr<FdInput> FdInput::Adopt(int fd)
{
    struct stat st{};
    if (fd < 0 || fstat(fd, &st) != 0) {
        if (fd >= 0) {
            close(fd);
        }
        return nullptr;
    }
    // 目录不是合法输入
    if (S_ISDIR(st.st_mode)) {
        close(fd);
        return nullptr;
    }
    std::unique_ptr<FdInput> in(new FdInput());
    in->fd_ = fd;
    in->size_ = st.st_size;
    MM_LOGI("FdInput adopt fd=%{public}d size=%{public}lld mode=%{public}o", fd, static_cast<long long>(st.st_size),
        static_cast<unsigned>(st.st_mode));

    constexpr int kBufSize = 64 * 1024;
    auto *buffer = static_cast<uint8_t *>(av_mallocz(kBufSize));
    if (!buffer) {
        return nullptr;
    }
    in->ctx_ = avio_alloc_context(buffer, kBufSize, 0, in.get(), &FdInput::Read, nullptr, &FdInput::Seek);
    if (!in->ctx_) {
        av_free(buffer);
        return nullptr;
    }
    return in;
}

FdInput::~FdInput()
{
    // avio_context_free 只释放上下文本身，缓冲区由分配者（这里）释放
    if (ctx_) {
        uint8_t *buffer = ctx_->buffer;
        avio_context_free(&ctx_);
        av_free(buffer);
    }
    if (fd_ >= 0) {
        close(fd_);
    }
}

int FdInput::Read(void *opaque, uint8_t *buf, int size)
{
    auto *self = FdInput::Self(opaque);
    if (size <= 0) {
        return 0;
    }
    ssize_t n = -1;
    if (self->preadSupported_) {
        n = pread(self->fd_, buf, static_cast<size_t>(size), static_cast<off_t>(self->position_));
        if (n < 0 && (errno == ESPIPE || errno == EINVAL || errno == ENOTSUP)) {
            // 管道 / 代理文件描述符不支持定位读：退回共享偏移的方式
            self->preadSupported_ = false;
        }
    }
    if (!self->preadSupported_) {
        if (lseek(self->fd_, static_cast<off_t>(self->position_), SEEK_SET) < 0) {
            return AVERROR(errno);
        }
        n = read(self->fd_, buf, static_cast<size_t>(size));
    }
    if (n < 0) {
        MM_LOGW("FdInput read failed fd=%{public}d pos=%{public}lld errno=%{public}d pread=%{public}d", self->fd_,
            static_cast<long long>(self->position_), errno, self->preadSupported_ ? 1 : 0);
        return AVERROR(errno);
    }
    if (n == 0) {
        MM_LOGI("FdInput EOF fd=%{public}d pos=%{public}lld size=%{public}lld", self->fd_,
            static_cast<long long>(self->position_), static_cast<long long>(self->size_));
        return AVERROR_EOF;
    }
    self->position_ += n;
    return static_cast<int>(n);
}

int64_t FdInput::Seek(void *opaque, int64_t offset, int whence)
{
    auto *self = FdInput::Self(opaque);
    if (whence == AVSEEK_SIZE) {
        if (self->size_ < 0) {
            self->size_ = lseek(self->fd_, 0, SEEK_END);
        }
        return self->size_;
    }
    int64_t base = 0;
    switch (whence & ~AVSEEK_FORCE) {
        case SEEK_SET:
            base = 0;
            break;
        case SEEK_CUR:
            base = self->position_;
            break;
        case SEEK_END: {
            if (self->size_ < 0) {
                self->size_ = lseek(self->fd_, 0, SEEK_END);
            }
            if (self->size_ < 0) {
                return AVERROR(errno);
            }
            base = self->size_;
            break;
        }
        default:
            return AVERROR(EINVAL);
    }
    const int64_t target = base + offset;
    if (target < 0) {
        return AVERROR(EINVAL);
    }
    self->position_ = target;
    return target;
}

// ---- InputFile ----

std::unique_ptr<InputFile> InputFile::Open(const MediaSource &src, std::string &err)
{
    std::unique_ptr<InputFile> file(new InputFile());
    AVFormatContext *fmt = nullptr;
    int ret = 0;

    if (src.IsFd()) {
        // dup 一份自己持有：调用方的 fd 仍归调用方关闭，所有权不打架
        file->io_ = FdInput::Adopt(dup(src.fd));
        if (!file->io_) {
            err = "输入文件描述符不可用";
            return nullptr;
        }
        fmt = avformat_alloc_context();
        if (!fmt) {
            err = "内存不足";
            return nullptr;
        }
        fmt->pb = file->io_->ctx();
        // 自定义 IO：关 demuxer 时不要顺手把我们的 AVIOContext 关掉
        fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
        ret = avformat_open_input(&fmt, "fd:", nullptr, nullptr);
    } else if (!src.path.empty()) {
        ret = avformat_open_input(&fmt, src.path.c_str(), nullptr, nullptr);
    } else {
        err = "未提供输入源";
        return nullptr;
    }

    if (ret < 0) {
        err = "无法打开输入：" + ErrStr(ret);
        return nullptr;
    }
    file->fmt_.reset(fmt);

    ret = avformat_find_stream_info(fmt, nullptr);
    if (ret < 0) {
        err = "无法读取流信息：" + ErrStr(ret);
        return nullptr;
    }
    return file;
}

int InputFile::Seek(int streamIndex, int64_t timeUs, std::string &err) const
{
    AVFormatContext *ctx = fmt_.get();
    if (timeUs < 0) {
        timeUs = 0;
    }
    int64_t ts = timeUs;
    if (streamIndex >= 0 && streamIndex < static_cast<int>(ctx->nb_streams)) {
        ts = av_rescale_q(timeUs, kUsTb, ctx->streams[streamIndex]->time_base);
    }
    const int ret = av_seek_frame(ctx, streamIndex, ts, AVSEEK_FLAG_BACKWARD);
    if (ret < 0) {
        err = "定位失败：" + ErrStr(ret);
    }
    return ret;
}

int64_t InputFile::StreamDurationUs(int streamIndex) const
{
    AVFormatContext *ctx = fmt_.get();
    int64_t duration = AV_NOPTS_VALUE;
    if (streamIndex >= 0 && streamIndex < static_cast<int>(ctx->nb_streams)) {
        AVStream *st = ctx->streams[streamIndex];
        duration = st->duration;
        if (duration == AV_NOPTS_VALUE || duration <= 0) {
            // 没有显式时长时用 帧数 × 帧间隔 估一个
            const AVRational fr = av_guess_frame_rate(ctx, st, nullptr);
            if (st->nb_frames > 0 && fr.num > 0 && fr.den > 0) {
                duration = av_rescale_q(st->nb_frames, av_make_q(fr.den, fr.num), st->time_base);
            }
        }
    }
    if (duration == AV_NOPTS_VALUE || duration <= 0) {
        duration = av_rescale_q(ctx->duration, AV_TIME_BASE_Q, kUsTb);
    }
    return duration;
}

int StreamRotation(const AVStream *stream)
{
    const AVPacketSideData *sd = av_packet_side_data_get(stream->codecpar->coded_side_data,
        stream->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
    if (!sd || sd->size < 9 * sizeof(int32_t)) {
        return 0;
    }
    // av_display_rotation_get 给的是逆时针角度；摆正画面要顺时针转那么多，再归一到 [0, 360)
    double theta = -av_display_rotation_get(reinterpret_cast<const int32_t *>(sd->data));
    theta = std::fmod(theta, 360.0);
    if (theta < 0.0) {
        theta += 360.0;
    }
    if (std::fabs(theta - 90.0) < 1.0) {
        return 90;
    }
    if (std::fabs(theta - 180.0) < 1.0) {
        return 180;
    }
    if (std::fabs(theta - 270.0) < 1.0) {
        return 270;
    }
    return 0;
}

const AVCodec *FindSoftwareDecoder(AVCodecID id)
{
    const char *name = nullptr;
    if (id == AV_CODEC_ID_H264) {
        name = "h264";
    } else if (id == AV_CODEC_ID_HEVC) {
        name = "hevc";
    }
    if (name) {
        const AVCodec *codec = avcodec_find_decoder_by_name(name);
        if (codec) {
            return codec;
        }
    }
    return avcodec_find_decoder(id);
}

} // namespace mm
