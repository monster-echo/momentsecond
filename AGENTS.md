# 时光一秒 工程记忆

适用 `moment-second`（`tech.zhongbei.momentsecond`）。只记代码里看不出来、下次会再踩的经验。产品需求见 `README.md` 与 `docs/features.md`。

## 一句话架构

- **入库即归一化**：用户确认那一刻就用原生引擎（`entry/src/main/cpp`，FFmpeg 8.0 ohcodec 分支）转成统一参数（按项目本画幅、30fps、H.264/AAC）存进沙盒 `files/moment/projects/<projectId>/`，合成时直接拼，不再二次转码。
- **数据通路**：`MomentDatabase`（关系库）存项目本/切片/备注 → `AppStore`（`@ObservedV2` 单例，`@Trace` 字段）→ 三个 Tab 视图与 TrimPage 直接读 `AppStore.getInstance()`。
- **原生接口**：`services/MediaEngine.ets` 包 `libmomentmedia.so`（`renderClip` 截片/照片 Ken Burns、`compose` 拼接+叠加+片尾+混音、`inspect` 探时长与画幅）。
- **角标/片尾不是 drawtext**：这套 FFmpeg 不带 freetype，日期与备注用离屏 Canvas 画成透明 PNG，再由引擎 overlay；片尾署名同样是 PNG 单独成段。
- **底座**：`core-shell / core-iap / core-storage / core-widget` 是各工程各自一份的快照（与 `cozy-sleep` 等同步演进，改动要回灌）。

## 构建 / 装机 / 走查

```bash
./scripts/build.sh              # debug HAP → entry/build/default/outputs/default/entry-default-unsigned.hap
./scripts/build.sh release      # release
./scripts/build.sh clean        # 清理后重建

export PATH="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains:$PATH"
EMU=127.0.0.1:5563 python3 scripts/emu.py install     # 装当前构建
EMU=... python3 scripts/emu.py start | stop
EMU=... python3 scripts/emu.py shot home               # /tmp/moment-emu/home.jpeg
EMU=... python3 scripts/emu.py dump 提醒               # 打印文字与物理 px bounds
EMU=... python3 scripts/emu.py tap "记录今天"          # 按文字点（会命中所有同名节点，点前先 dump 确认）
hdc -t $EMU shell "hilog -x" | grep Moment             # 标签：MomentAbility / MomentStore / MomentEngine / MomentMedia / MomentExport / MomentBackup / MomentWidget
```

- `hdc ... smode` 在本机模拟器上不可用（`Cannot set root run mode in undebuggable version`），`shell` 固定 uid=2000，**读不到** `/storage/media/100/local/files`。
- 想从沙盒取文件：`hdc -t $EMU file recv -b tech.zhongbei.momentsecond /data/storage/el2/base/haps/entry/files/moment/cache/<name> /tmp/<name>`；反方向用 `file send -b`（同一路径前缀）。
- 模拟器是共享的：多会话各自占一台（5555/5557/5559/5561/5563）。`Moment Phone`（5563，1216×2688、density 3.25）是时光系列的走查机；动别人装过的包只做只读操作。
- 模拟器没有相机、相册为空，`创建媒体资产` 对话框可以把沙盒里的测试素材写进相册（走查时临时用，验证完删掉钩子）：
  `hdc file send -b tech.zhongbei.momentsecond /tmp/x.jpg /data/storage/el2/base/haps/entry/files/x.jpg` → App 里 `photoAccessHelper.showAssetsCreationDialog` + `FileOutput.writeToUri` 落进相册，之后相册选择器就能看到。

## 这次走查发现并修掉的问题（都会复发，改这些地方时复核）

- **URI 不能当路径**：相册创建对话框、文件保存/选择面板回的都是 URI。`fs.copyFileSync(path, uri)` 直接报 `13900002`（有时只留下 0 字节空文件）。统一走 `services/FileOutput.ets`：开 fd 再拷贝，写完 `statSync().size === 0` 视为失败。
- **选择器过滤器要带竖线**：`fileSuffixFilters: ['Zip(.zip)']` 会把整串当后缀 → 一个文件都列不出来。正确写法 `['备份包 (.zip)|.zip']`。
- **离屏画布的单位**：`new OffscreenCanvasRenderingContext2D(w, h, {antialias:true}, LengthMetricsUnit.PX)` 在这套 API 上仍按 vp 落盘（720×1280 → 2340×4160）。`StampRenderer.saveCanvas` 拿到 PixelMap 后按 `width / pixelWidth` 归一，否则角标/片尾尺寸与定位全错。改完用 `sips -g pixelWidth` 验：片尾图必须正好是成片分辨率。
- **`ForEach` 的 key 不带状态就不刷新**：日历格子原来用 `cell.key`（日期）当 key，入库/替换后 key 不变 → 格子停在「今天 ＋」，翻月回来才恢复。`CalendarView.cellKey()` 把 `clip.updatedAt` 拼进 key。
- **`bindSheet` 内容先变空会留半张空白遮罩**：恢复备份时先 `sheet=''` 再落盘，面板卡在空白遮罩上不消失。备份恢复预览已改成 `core-shell` 的 `ModalOverlay`（自定义弹层），并把落盘放到弹层关闭之后、用全局 `BusyOverlay` 显示进度（`store.busyCancellable=false` 时不显示取消）。
- **替换切片会丢当天备注**：备注属于「这一天」，TrimPage 进入时用现有切片的 `caption`/`mute` 预填。

## 环境限制（不是 bug）

- 模拟器没有 H.264 硬编/软编：`h264_ohcodec` / `h264` 都不可用，引擎回退 `mpeg4`（日志 `video encoder mpeg4 …`）。真机才看得到 H.264。
- 模拟器不支持内购：Pro 页按钮显示「当前设备不支持内购」，`IapService.isSupported()` 为 false。
- 系统提醒有总额度：别的 App 占满后 `reminderAgentManager` 报 `1700002`，App 会提示「系统的提醒数量已达上限」。换干净的模拟器再验提醒成功路径。
- 桌面卡片要长按图标 →「服务卡片」手动添加，模拟器脚本化不了；`WidgetPublisher` 在没有卡片时日志是 `published to 0 forms`，属正常。
