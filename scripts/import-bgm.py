#!/usr/bin/env python3
"""时光一秒内置配乐接入：校验 → 转 m4a(AAC 96k) → 报体积 → 给出 Constants 片段。

用法：
  python3 scripts/import-bgm.py            # 接入 assets/bgm-in/ 里的音乐
  python3 scripts/import-bgm.py --check    # 校验 BUILTIN_BGMS 里的文件都在、体积合规
  python3 scripts/import-bgm.py --sample   # 生成一段测试音频跑通用例

约定：
  - 文件名就是曲目 id（light / warm / memory…），输出 rawfile/bgm_<id>.m4a
  - 30–150 秒、单曲 ≤ 2 MB；太长会明显增加包体
  - 接入后把脚本打印的 BUILTIN_BGMS 片段贴进
    entry/src/main/ets/common/Constants.ets，并在 legal/licenses.md 补授权说明
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IN_DIR = os.path.join(ROOT, "assets", "bgm-in")
OUT_DIR = os.path.join(ROOT, "entry", "src", "main", "resources", "rawfile")
CONSTANTS = os.path.join(ROOT, "entry", "src", "main", "ets", "common", "Constants.ets")
MIN_SECONDS = 20
MAX_SECONDS = 150
MAX_BYTES = 2 * 1024 * 1024


def probe(path: str) -> float:
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
        check=True, capture_output=True, text=True).stdout.strip()
    return float(out or 0)


def convert() -> int:
    if not os.path.isdir(IN_DIR):
        sys.exit(f"{IN_DIR} 不存在")
    sources = sorted(p for p in os.listdir(IN_DIR)
                     if os.path.splitext(p)[1].lower() in (".m4a", ".mp3", ".wav", ".flac", ".ogg"))
    if not sources:
        sys.exit(f"{IN_DIR} 里没有音频")
    problems = 0
    lines = []
    for name in sources:
        bgm_id = os.path.splitext(name)[0]
        src = os.path.join(IN_DIR, name)
        seconds = probe(src)
        if seconds < MIN_SECONDS or seconds > MAX_SECONDS:
            print(f"{bgm_id}: {seconds:.0f}s 不在 {MIN_SECONDS}–{MAX_SECONDS}s，先剪一段")
            problems += 1
        out = os.path.join(OUT_DIR, f"bgm_{bgm_id}.m4a")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-vn", "-ac", "2", "-ar", "44100",
                        "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", out], check=True)
        size = os.path.getsize(out)
        if size > MAX_BYTES:
            print(f"{bgm_id}: {size/1024/1024:.1f} MB 超过 2 MB，降码率或剪短")
            problems += 1
        print(f"{bgm_id}: {seconds:.0f}s → bgm_{bgm_id}.m4a  {size/1024:.0f} KB")
        lines.append(f"    {{ id: '{bgm_id}', title: '{bgm_id}', rawfile: 'bgm_{bgm_id}.m4a' }}")
    print("\n把下面几行贴进 Constants.ets 的 BUILTIN_BGMS（title 换成中文曲名）：")
    print("  static readonly BUILTIN_BGMS: BuiltinBgm[] = [\n" + ",\n".join(lines) + "\n  ];")
    print("\n别忘了在 rawfile/legal/licenses.md 为每首补一条授权说明。")
    return 0 if problems == 0 else 1


def check() -> int:
    text = open(CONSTANTS, encoding="utf-8").read()
    files = re.findall(r"rawfile:\s*'([^']+)'", text)
    if not files:
        print("Constants.ets 里没找到 BUILTIN_BGMS")
        return 1
    bad = 0
    for name in files:
        path = os.path.join(OUT_DIR, name)
        if not os.path.exists(path):
            print(f"缺文件 {name}")
            bad += 1
            continue
        size = os.path.getsize(path)
        print(f"{name}: {size/1024:.0f} KB")
        if size > MAX_BYTES:
            print("  超过 2 MB")
            bad += 1
    print("OK" if bad == 0 else f"{bad} 处问题")
    return 0 if bad == 0 else 1


def sample() -> None:
    os.makedirs(IN_DIR, exist_ok=True)
    dst = os.path.join(IN_DIR, "test_tone.m4a")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i",
                    "sine=frequency=220:duration=45", "-ac", "2", "-c:a", "aac", dst], check=True)
    print(f"已生成 {dst}（测试用，接入后删掉）")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--sample", action="store_true")
    args = ap.parse_args()
    if args.sample:
        sample()
    if args.check:
        sys.exit(check())
    sys.exit(convert())


if __name__ == "__main__":
    main()
