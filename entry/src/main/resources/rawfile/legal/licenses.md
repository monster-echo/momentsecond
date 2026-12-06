# 许可声明

时光一秒使用的开源组件与自研内置配乐如下，在此一并说明与致谢。各开源组件的完整许可文本随其源码分发。

## FFmpeg（libavcodec / libavformat / libavutil / libavfilter / libswscale / libswresample）

- 许可：GNU Lesser General Public License v2.1 或更高版本（LGPL-2.1+）
- 来源：https://ffmpeg.org ，本应用使用 OpenHarmony ohos_ffmpeg 分支的预编译共享库（含 ohcodec 硬件编解码封装）
- 使用方式：以动态链接方式调用，未修改库本身

## OpenSSL 3（libssl / libcrypto）

- 许可：Apache License 2.0
- 来源：https://www.openssl.org ，随上述预编译库一并分发，用于 FFmpeg 的协议支持

## Ma Shan Zheng（马善政毛笔楷书）

- 许可：SIL Open Font License 1.1
- 来源：https://github.com/googlefonts/mashanzheng
- 用途：Pro「手写体」日期时间戳

## 自研原创内置配乐（100% 开发者原创合成，享有完整著作权）

随应用 `resources/rawfile/` 分发的 4 首内置配乐均为运营者（苏州终北科技有限公司）通过仓库内确定性数字音频合成脚本 `scripts/gen-bgm.py` 独立编曲并程序化生成的 100% 原创纯音乐作品，不采样任何第三方录音或曲谱，开发者享有完整著作权，用户可在应用合成导出的个人及商业视频中免费使用：

- `bgm_morning.m4a`（清晨微光）：C 大调拇指琴分解和弦与温暖铺底（免费开放）
- `bgm_warm.m4a`（暖阳木吉）：G 大调指弹原声吉他泛音与柔和低音（免费开放）
- `bgm_musicbox.m4a`（八音盒记忆）：F 大调三拍子钢片八音盒旋律（Pro 权益曲目）
- `bgm_dusk.m4a`（晚风钢琴）：Eb 大调毛毡钢琴七和弦与柔和铺底（Pro 权益曲目）

## HarmonyOS 系统能力

华为 IAP Kit、系统相册选择器、系统相机选择器、文件保存面板、代理提醒、桌面服务卡片、桌面快捷方式与系统备份恢复扩展等由 HarmonyOS 系统提供，适用华为相应的服务条款。
