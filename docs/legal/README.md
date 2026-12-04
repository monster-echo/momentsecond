# 法务文本（时光一秒）

两份 Markdown 是唯一源文件：App 内随包渲染（`entry/src/main/resources/rawfile/legal/`，文件名 `privacy.md` / `terms.md`），公开页也由它们生成。

公开地址（2026-12-01 起自托管，与 App 内同一份正文）：

- 隐私政策：<https://auth.zhongbei.tech/legal/momentsecond/privacy>
- 用户协议：<https://auth.zhongbei.tech/legal/momentsecond/terms>

改文案流程：改本目录 → 按文件名映射复制到 `rawfile/legal/`（`privacy-policy.md` → `privacy.md`，`terms-of-service.md` → `terms.md`）→ 重新构建；再跑仓库根目录 `scripts/legal-site/deploy.sh` 更新公开页（URL 不变）。`licenses.md` 只随包，不发布到公开页。
