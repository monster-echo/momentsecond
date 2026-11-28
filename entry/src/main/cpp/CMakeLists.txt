cmake_minimum_required(VERSION 3.5.0)
project(MomentMedia)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

# FFmpeg 8.0（OpenHarmony ohcodec 分支）预编译共享库：entry/libs/arm64-v8a，
# 由 scripts/sync-ffmpeg.py 同步，来源与许可见该脚本头注释。
set(FFMPEG_LIB_DIR ${NATIVERENDER_ROOT_PATH}/../../../libs/arm64-v8a)

include_directories(
    ${NATIVERENDER_ROOT_PATH}
    ${NATIVERENDER_ROOT_PATH}/include
    ${NATIVERENDER_ROOT_PATH}/third_party/ffmpeg/include
)

add_library(momentmedia SHARED
    napi_init.cpp
    engine/audio.cpp
    engine/clip_renderer.cpp
    engine/composer.cpp
    engine/filters.cpp
    engine/inspect.cpp
    engine/media_common.cpp
    engine/session.cpp
)

target_link_libraries(momentmedia PUBLIC
    ${FFMPEG_LIB_DIR}/libavformat.so
    ${FFMPEG_LIB_DIR}/libavcodec.so
    ${FFMPEG_LIB_DIR}/libavfilter.so
    ${FFMPEG_LIB_DIR}/libswscale.so
    ${FFMPEG_LIB_DIR}/libswresample.so
    ${FFMPEG_LIB_DIR}/libavutil.so
    libace_napi.z.so
    libace_ndk.z.so
    libhilog_ndk.z.so
)
