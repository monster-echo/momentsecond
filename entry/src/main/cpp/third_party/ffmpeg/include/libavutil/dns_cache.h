/*
 * copyright (c) 2017 Raymond Zheng
 *
 * This file is part of FFmpeg.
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

#ifndef AVUTIL_DNS_CACHE_H
#define AVUTIL_DNS_CACHE_H

#include <stdint.h>

struct addrinfo;

typedef struct DnsCacheEntry {
    volatile int ref_count;
    volatile int delete_flag;
    int64_t expired_time;
    struct addrinfo *res;
} DnsCacheEntry;

DnsCacheEntry *av_get_dns_cache_reference(const char *uri);
int av_release_dns_cache_reference(const char *uri, DnsCacheEntry **p_entry);
int av_remove_dns_cache_entry(const char *uri);
int av_add_dns_cache_entry(const char *uri, struct addrinfo *cur_ai, int64_t timeout);

#endif /* AVUTIL_DNS_CACHE_H */
