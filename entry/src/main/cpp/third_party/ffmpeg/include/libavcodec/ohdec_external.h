/*
 * This file is part of FFmpeg.
 *
 * Copyright (C) 2026 Huawei Device Co.,Ltd.
 *
 * FFmpeg is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * FFmpeg is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with FFmpeg; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
 */

#ifndef AVCODEC_OHDEC_EXTERNAL_H
#define AVCODEC_OHDEC_EXTERNAL_H

#include "libavcodec/avcodec.h"

/**
 * Opaque structure representing an OpenHarmony hardware decoder output buffer.
 */
typedef struct OHCodecBuffer AVOHCodecBuffer;

/**
 * Release an OH codec output buffer.
 *
 * @param buffer the buffer obtained from AV_PIX_FMT_OHCODEC frame->data[3]
 *               or av_buffer_get_opaque(frame->buf[0])
 * @param render 1 to render the buffer to the surface associated with the
 *               decoder, 0 to discard without rendering
 * @return 0 on success, a negative AVERROR code on failure
 */
int av_ohcodec_release_buffer(AVOHCodecBuffer *buffer, int render);

#endif /* AVCODEC_OHDEC_EXTERNAL_H */
