#include "napi/native_api.h"

#include <unistd.h>

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#include "engine.h"
#include "media_log.h"
#include "session.h"

namespace {

// ---------- 最小 JSON 写出：结果统一序列化成字符串，ArkTS 侧再 JSON.parse ----------

class Json {
public:
    Json &BeginObject()
    {
        Comma();
        buffer_ += '{';
        needComma_ = false;
        return *this;
    }

    Json &EndObject()
    {
        buffer_ += '}';
        needComma_ = true;
        return *this;
    }

    Json &BeginArray()
    {
        Comma();
        buffer_ += '[';
        needComma_ = false;
        return *this;
    }

    Json &EndArray()
    {
        buffer_ += ']';
        needComma_ = true;
        return *this;
    }

    Json &Key(const char *key)
    {
        Comma();
        Quote(key);
        buffer_ += ':';
        needComma_ = false;
        return *this;
    }

    Json &Str(const std::string &value)
    {
        Comma();
        Quote(value);
        return *this;
    }

    Json &Int(int64_t value)
    {
        Comma();
        buffer_ += std::to_string(value);
        return *this;
    }

    Json &Dbl(double value)
    {
        Comma();
        char text[40] = {0};
        snprintf(text, sizeof(text), "%.6g", value);
        buffer_ += text;
        return *this;
    }

    Json &Bool(bool value)
    {
        Comma();
        buffer_ += value ? "true" : "false";
        return *this;
    }

    Json &Null()
    {
        Comma();
        buffer_ += "null";
        return *this;
    }

    const std::string &str() const
    {
        return buffer_;
    }

private:
    void Comma()
    {
        if (needComma_) {
            buffer_ += ',';
        }
        needComma_ = true;
    }

    void Quote(const std::string &value)
    {
        buffer_ += '"';
        for (const char c : value) {
            switch (c) {
                case '"':
                    buffer_ += "\\\"";
                    break;
                case '\\':
                    buffer_ += "\\\\";
                    break;
                case '\n':
                    buffer_ += "\\n";
                    break;
                case '\r':
                    buffer_ += "\\r";
                    break;
                case '\t':
                    buffer_ += "\\t";
                    break;
                default:
                    // 其余控制字符直接丢弃；中文按 UTF-8 原样透传
                    if (static_cast<unsigned char>(c) >= 0x20) {
                        buffer_ += c;
                    }
                    break;
            }
        }
        buffer_ += '"';
    }

    std::string buffer_;
    bool needComma_ = false;
};

// ---------- 参数读取 ----------

bool GetProperty(napi_env env, napi_value object, const char *key, napi_value &out)
{
    bool has = false;
    if (napi_has_named_property(env, object, key, &has) != napi_ok || !has) {
        return false;
    }
    return napi_get_named_property(env, object, key, &out) == napi_ok;
}

std::string ReadString(napi_env env, napi_value object, const char *key, const std::string &defaultValue)
{
    napi_value value = nullptr;
    if (!GetProperty(env, object, key, value)) {
        return defaultValue;
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_string) {
        return defaultValue;
    }
    size_t length = 0;
    if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) {
        return defaultValue;
    }
    std::string out(length, '\0');
    if (length > 0) {
        napi_get_value_string_utf8(env, value, out.data(), length + 1, &length);
    }
    return out;
}

int64_t ReadInt(napi_env env, napi_value object, const char *key, int64_t defaultValue)
{
    napi_value value = nullptr;
    if (!GetProperty(env, object, key, value)) {
        return defaultValue;
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_number) {
        return defaultValue;
    }
    double number = 0.0;
    napi_get_value_double(env, value, &number);
    return static_cast<int64_t>(std::llround(number));
}

double ReadDouble(napi_env env, napi_value object, const char *key, double defaultValue)
{
    napi_value value = nullptr;
    if (!GetProperty(env, object, key, value)) {
        return defaultValue;
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_number) {
        return defaultValue;
    }
    double number = 0.0;
    napi_get_value_double(env, value, &number);
    return number;
}

bool ReadBool(napi_env env, napi_value object, const char *key, bool defaultValue)
{
    napi_value value = nullptr;
    if (!GetProperty(env, object, key, value)) {
        return defaultValue;
    }
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type == napi_boolean) {
        bool out = defaultValue;
        napi_get_value_bool(env, value, &out);
        return out;
    }
    if (type == napi_number) {
        return ReadDouble(env, object, key, 0.0) != 0.0;
    }
    return defaultValue;
}

mm::MediaSource ReadSource(napi_env env, napi_value object)
{
    mm::MediaSource source;
    source.path = ReadString(env, object, "path", "");
    source.fd = static_cast<int>(ReadInt(env, object, "fd", -1));
    if (source.fd < 0) {
        source.fd = -1;
    }
    return source;
}

mm::OutputFormat ReadFormat(napi_env env, napi_value object)
{
    mm::OutputFormat format;
    format.width = static_cast<int>(ReadInt(env, object, "width", 0));
    format.height = static_cast<int>(ReadInt(env, object, "height", 0));
    format.fps = static_cast<int>(ReadInt(env, object, "fps", 30));
    format.videoBitrate = ReadInt(env, object, "videoBitrate", 0);
    return format;
}

napi_value GetNested(napi_env env, napi_value object, const char *key)
{
    napi_value value = nullptr;
    if (GetProperty(env, object, key, value)) {
        napi_valuetype type = napi_undefined;
        napi_typeof(env, value, &type);
        if (type == napi_object) {
            return value;
        }
    }
    return nullptr;
}

// ---------- 异步任务 ----------

struct ProgressEvent {
    double progress = 0.0;
};

struct NativeJob {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    napi_threadsafe_function progress = nullptr;
    std::shared_ptr<mm::JobControl> control = std::make_shared<mm::JobControl>();
    int jobId = 0;

    std::string kind;
    mm::MediaSource inspectSource;
    mm::RenderSpec render;
    mm::ComposeSpec compose;
    std::vector<uint8_t> photoBytes;

    std::string json;
    ~NativeJob() = default;
};

std::mutex g_jobsMutex;
std::unordered_map<int, std::shared_ptr<mm::JobControl>> g_jobs;

void CloseOwned(NativeJob *job);
napi_threadsafe_function CreateProgressChannel(napi_env env, napi_value callback);

void RegisterJob(int jobId, const std::shared_ptr<mm::JobControl> &control)
{
    std::lock_guard<std::mutex> lock(g_jobsMutex);
    g_jobs[jobId] = control;
}

void UnregisterJob(int jobId)
{
    std::lock_guard<std::mutex> lock(g_jobsMutex);
    g_jobs.erase(jobId);
}

void ProgressCallJs(napi_env env, napi_value jsCallback, void *context, void *rawEvent)
{
    (void)context;
    auto *event = static_cast<ProgressEvent *>(rawEvent);
    if (env != nullptr && jsCallback != nullptr) {
        napi_value argument = nullptr;
        napi_create_double(env, event->progress, &argument);
        napi_call_function(env, nullptr, jsCallback, 1, &argument, nullptr);
    }
    delete event;
}

void Execute(napi_env env, void *data)
{
    (void)env;
    auto *job = static_cast<NativeJob *>(data);
    const auto started = std::chrono::steady_clock::now();
    job->control->SetProgressCallback([job](double progress) {
        if (job->progress == nullptr) {
            return;
        }
        auto *event = new ProgressEvent();
        event->progress = progress;
        napi_call_threadsafe_function(job->progress, event, napi_tsfn_blocking);
    });

    Json json;
    if (job->kind == "inspect") {
        mm::MediaInfo info;
        std::string error;
        const int result = mm::Inspect(job->inspectSource, info, error);
        json.BeginObject();
        json.Key("ok").Bool(result >= 0);
        json.Key("error").Str(result < 0 ? error : "");
        json.Key("info").BeginObject();
        json.Key("durationMs").Int(info.durationUs / 1000);
        json.Key("hasVideo").Bool(info.hasVideo);
        if (info.hasVideo) {
            json.Key("video").BeginObject();
            json.Key("width").Int(info.video.width);
            json.Key("height").Int(info.video.height);
            json.Key("fps").Dbl(info.video.fps);
            json.Key("rotation").Int(info.video.rotation);
            json.Key("codec").Str(info.video.codec);
            json.Key("durationMs").Int(info.video.durationUs / 1000);
            json.EndObject();
        } else {
            json.Key("video").Null();
        }
        json.Key("hasAudio").Bool(info.hasAudio);
        if (info.hasAudio) {
            json.Key("audio").BeginObject();
            json.Key("codec").Str(info.audio.codec);
            json.Key("sampleRate").Int(info.audio.sampleRate);
            json.Key("channels").Int(info.audio.channels);
            json.Key("durationMs").Int(info.audio.durationUs / 1000);
            json.EndObject();
        } else {
            json.Key("audio").Null();
        }
        json.EndObject(); // info
        json.EndObject();
        job->json = json.str();
        return;
    }

    if (job->kind == "render") {
        job->render.photo.data = job->photoBytes.data();
        job->render.photo.size = job->photoBytes.size();
        mm::RenderStats stats;
        std::string error;
        const int result = mm::RenderClip(job->render, *job->control, stats, error);
        const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - started);
        json.BeginObject();
        json.Key("ok").Bool(result >= 0);
        json.Key("cancelled").Bool(result == AVERROR_EXIT);
        json.Key("error").Str(result < 0 ? error : "");
        json.Key("frames").Int(stats.frames);
        json.Key("durationMs").Int(job->render.durationMs);
        json.Key("width").Int(job->render.format.width);
        json.Key("height").Int(job->render.format.height);
        json.Key("videoEncoder").Str(stats.videoEncoder);
        json.Key("softwareEncoder").Bool(stats.softwareEncoder);
        json.Key("elapsedMs").Int(elapsed.count());
        json.EndObject();
        job->json = json.str();
        return;
    }

    // compose
    mm::ComposeStats stats;
    std::string error;
    const int result = mm::Compose(job->compose, *job->control, stats, error);
    json.BeginObject();
    json.Key("ok").Bool(result >= 0);
    json.Key("cancelled").Bool(result == AVERROR_EXIT);
    json.Key("error").Str(result < 0 ? error : "");
    json.Key("clips").Int(stats.clips);
    json.Key("frames").Int(stats.frames);
    json.Key("durationMs").Int(stats.durationUs / 1000);
    json.Key("videoCopied").Bool(stats.videoCopied);
    json.Key("videoEncoder").Str(stats.videoEncoder);
    json.Key("softwareEncoder").Bool(stats.softwareEncoder);
    json.Key("elapsedMs").Int(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - started).count());
    json.EndObject();
    job->json = json.str();
}

void Complete(napi_env env, napi_status status, void *data)
{
    (void)status;
    auto *job = static_cast<NativeJob *>(data);
    if (job->progress != nullptr) {
        napi_release_threadsafe_function(job->progress, napi_tsfn_release);
    }
    if (job->work) {
        napi_delete_async_work(env, job->work);
    }
    napi_value result = nullptr;
    napi_create_string_utf8(env, job->json.c_str(), job->json.size(), &result);
    napi_resolve_deferred(env, job->deferred, result);
    UnregisterJob(job->jobId);
    CloseOwned(job);
    delete job;
}

// ---------- NAPI 导出 ----------

napi_value Probe(napi_env env, napi_callback_info info)
{
    (void)info;
    const std::string text = mm::ProbeCapabilities();
    napi_value result = nullptr;
    napi_create_string_utf8(env, text.c_str(), text.size(), &result);
    return result;
}

int ToInt(napi_env env, napi_value value, int defaultValue)
{
    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_number) {
        return defaultValue;
    }
    double number = 0.0;
    napi_get_value_double(env, value, &number);
    return static_cast<int>(std::llround(number));
}

/** 在 JS 线程里先复制一份 fd：任务排队后 ArkTS 侧就可以关掉自己那个，不怕被复用。 */
int OwnFd(int fd)
{
    return fd >= 0 ? dup(fd) : -1;
}

void CloseOwned(NativeJob *job)
{
    if (job->inspectSource.fd >= 0) {
        close(job->inspectSource.fd);
        job->inspectSource.fd = -1;
    }
    if (job->render.video.fd >= 0) {
        close(job->render.video.fd);
        job->render.video.fd = -1;
    }
    if (job->compose.bgm.fd >= 0) {
        close(job->compose.bgm.fd);
        job->compose.bgm.fd = -1;
    }
}

void PrepareInspect(napi_env env, napi_value spec, NativeJob *job, std::string &error)
{
    napi_value source = GetNested(env, spec, "source");
    if (!source) {
        error = "缺少 source";
        return;
    }
    job->inspectSource = ReadSource(env, source);
    job->inspectSource.fd = OwnFd(job->inspectSource.fd);
    if (job->inspectSource.path.empty() && job->inspectSource.fd < 0) {
        error = "source 既没有 path 也没有 fd";
    }
}

void PrepareRender(napi_env env, napi_value spec, NativeJob *job, std::string &error)
{
    mm::RenderSpec render;
    render.outPath = ReadString(env, spec, "outPath", "");
    napi_value format = GetNested(env, spec, "format");
    if (!format) {
        error = "缺少 format";
        return;
    }
    render.format = ReadFormat(env, format);
    render.durationMs = static_cast<int>(ReadInt(env, spec, "durationMs", 1000));
    if (render.format.width < 16 || render.format.height < 16 || render.durationMs < 100) {
        error = "输出规格不合法";
        return;
    }

    napi_value video = GetNested(env, spec, "video");
    if (video) {
        render.hasVideo = true;
        render.video = ReadSource(env, video);
        render.video.fd = OwnFd(render.video.fd);
        render.startUs = ReadInt(env, spec, "startMs", 0) * 1000;
    }
    napi_value photo = GetNested(env, spec, "photo");
    if (photo) {
        napi_value data = nullptr;
        void *bytes = nullptr;
        size_t length = 0;
        if (!GetProperty(env, photo, "data", data) ||
            napi_get_arraybuffer_info(env, data, &bytes, &length) != napi_ok || !bytes || length == 0) {
            error = "照片数据为空";
            return;
        }
        const auto *begin = static_cast<const uint8_t *>(bytes);
        job->photoBytes.assign(begin, begin + length);
        render.hasPhoto = true;
        render.photo.width = static_cast<int>(ReadInt(env, photo, "width", 0));
        render.photo.height = static_cast<int>(ReadInt(env, photo, "height", 0));
        render.photo.strideBytes =
            static_cast<int>(ReadInt(env, photo, "stride", static_cast<int64_t>(render.photo.width) * 4));
        const std::string motion = ReadString(env, photo, "motion", "zoomIn");
        render.photo.motion = motion == "still" ? mm::MOTION_STILL
            : motion == "zoomOut" ? mm::MOTION_ZOOM_OUT
            : motion == "panLeft" ? mm::MOTION_PAN_LEFT
            : motion == "panRight" ? mm::MOTION_PAN_RIGHT
            : mm::MOTION_ZOOM_IN;
    }
    render.fit = ReadString(env, spec, "fit", "cover") == "blur" ? mm::FIT_BLUR : mm::FIT_COVER;
    render.audioMode = ReadBool(env, spec, "mute", false) ? mm::AUDIO_MUTE : mm::AUDIO_KEEP;

    if (render.outPath.empty()) {
        error = "缺少输出路径";
        return;
    }
    if (!render.hasVideo && !render.hasPhoto) {
        error = "既没有视频也没有照片";
        return;
    }
    job->render = render;
}

void PrepareCompose(napi_env env, napi_value spec, NativeJob *job, std::string &error)
{
    mm::ComposeSpec compose;
    compose.outPath = ReadString(env, spec, "outPath", "");
    napi_value format = GetNested(env, spec, "format");
    if (!format) {
        error = "缺少 format";
        return;
    }
    compose.format = ReadFormat(env, format);

    napi_value clips = nullptr;
    bool isArray = false;
    uint32_t count = 0;
    if (!GetProperty(env, spec, "clips", clips) || napi_is_array(env, clips, &isArray) != napi_ok || !isArray ||
        napi_get_array_length(env, clips, &count) != napi_ok || count == 0) {
        error = "没有可合成的片段";
        return;
    }
    for (uint32_t i = 0; i < count; ++i) {
        napi_value item = nullptr;
        if (napi_get_element(env, clips, i, &item) != napi_ok) {
            error = "读取片段列表失败";
            return;
        }
        mm::ComposeClip clip;
        clip.path = ReadString(env, item, "path", "");
        clip.durationMs = static_cast<int>(ReadInt(env, item, "durationMs", 1000));
        clip.overlay = ReadString(env, item, "overlay", "");
        clip.overlayX = static_cast<int>(ReadInt(env, item, "overlayX", 0));
        clip.overlayY = static_cast<int>(ReadInt(env, item, "overlayY", 0));
        if (clip.path.empty()) {
            error = "片段缺少文件路径";
            return;
        }
        compose.clips.push_back(clip);
    }

    napi_value intro = GetNested(env, spec, "intro");
    if (intro) {
        compose.introImage = ReadString(env, intro, "image", "");
        compose.introDurationMs = static_cast<int>(ReadInt(env, intro, "durationMs", 1500));
        if (compose.introImage.empty()) {
            compose.introDurationMs = 0;
        }
    }
    napi_value outro = GetNested(env, spec, "outro");
    if (outro) {
        compose.outroImage = ReadString(env, outro, "image", "");
        compose.outroDurationMs = static_cast<int>(ReadInt(env, outro, "durationMs", 1000));
        if (compose.outroImage.empty()) {
            compose.outroDurationMs = 0;
        }
    }
    compose.audioMode = ReadString(env, spec, "audio", "keep") == "mute" ? mm::AUDIO_MUTE : mm::AUDIO_KEEP;
    compose.originalVolume = ReadDouble(env, spec, "originalVolume", 1.0);
    compose.bgmVolume = ReadDouble(env, spec, "bgmVolume", 0.6);
    compose.bgmFadeOutMs = static_cast<int>(ReadInt(env, spec, "bgmFadeOutMs", 1500));
    napi_value bgm = GetNested(env, spec, "bgm");
    if (bgm) {
        compose.hasBgm = true;
        compose.bgm = ReadSource(env, bgm);
        compose.bgm.fd = OwnFd(compose.bgm.fd);
    }
    if (compose.outPath.empty()) {
        error = "缺少输出路径";
        return;
    }
    job->compose = compose;
}

/** 打开进度回调通道；没有回调时返回 nullptr。 */
napi_threadsafe_function CreateProgressChannel(napi_env env, napi_value callback)
{
    napi_valuetype type = napi_undefined;
    napi_typeof(env, callback, &type);
    if (type != napi_function) {
        return nullptr;
    }
    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "momentProgress", NAPI_AUTO_LENGTH, &resourceName);
    napi_threadsafe_function channel = nullptr;
    const napi_status status = napi_create_threadsafe_function(env, callback, nullptr, resourceName, 0, 1, nullptr,
        nullptr, nullptr, ProgressCallJs, &channel);
    return status == napi_ok ? channel : nullptr;
}

napi_value ResolvedJson(napi_env env, const std::string &json)
{
    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_value text = nullptr;
    napi_create_promise(env, &deferred, &promise);
    napi_create_string_utf8(env, json.c_str(), json.size(), &text);
    napi_resolve_deferred(env, deferred, text);
    return promise;
}

using Prepare = void (*)(napi_env, napi_value, NativeJob *, std::string &);

/** 参数解析（JS 线程）→ 排队异步任务 → 返回 Promise<string>，结果是 JSON。 */
napi_value StartJob(napi_env env, napi_callback_info info, const char *kind, Prepare prepare)
{
    size_t argc = 2;
    napi_value argv[2] = {nullptr, nullptr};
    if (napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr) != napi_ok || argc < 1) {
        return ResolvedJson(env, R"({"ok":false,"error":"缺少参数"})");
    }
    auto *job = new NativeJob();
    job->kind = kind;
    job->jobId = ReadInt(env, argv[0], "jobId", 0);
    std::string prepareError;
    prepare(env, argv[0], job, prepareError);
    if (!prepareError.empty()) {
        delete job;
        Json json;
        json.BeginObject().Key("ok").Bool(false).Key("error").Str(prepareError).EndObject();
        return ResolvedJson(env, json.str());
    }
    if (argc >= 2) {
        job->progress = CreateProgressChannel(env, argv[1]);
    }
    napi_value promise = nullptr;
    napi_create_promise(env, &job->deferred, &promise);
    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "momentMediaJob", NAPI_AUTO_LENGTH, &resourceName);
    if (napi_create_async_work(env, nullptr, resourceName, Execute, Complete, job, &job->work) != napi_ok) {
        delete job;
        return ResolvedJson(env, R"({"ok":false,"error":"无法创建后台任务"})");
    }
    RegisterJob(job->jobId, job->control);
    napi_queue_async_work(env, job->work);
    return promise;
}

napi_value Inspect(napi_env env, napi_callback_info info)
{
    return StartJob(env, info, "inspect", PrepareInspect);
}

napi_value RenderClip(napi_env env, napi_callback_info info)
{
    return StartJob(env, info, "render", PrepareRender);
}

napi_value Compose(napi_env env, napi_callback_info info)
{
    return StartJob(env, info, "compose", PrepareCompose);
}

napi_value Cancel(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value argv[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
    if (argc >= 1) {
        const int jobId = ToInt(env, argv[0], -1);
        std::shared_ptr<mm::JobControl> control;
        {
            std::lock_guard<std::mutex> lock(g_jobsMutex);
            const auto it = g_jobs.find(jobId);
            if (it != g_jobs.end()) {
                control = it->second;
            }
        }
        if (control) {
            control->Cancel();
        }
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    return undefined;
}

napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor descriptors[] = {
        {"probe", nullptr, Probe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspect", nullptr, Inspect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"renderClip", nullptr, RenderClip, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"compose", nullptr, Compose, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancel", nullptr, Cancel, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(descriptors) / sizeof(descriptors[0]), descriptors);
    return exports;
}

} // namespace

static napi_module momentModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "momentmedia",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterMomentMediaModule(void)
{
    napi_module_register(&momentModule);
}
