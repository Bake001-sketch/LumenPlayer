# LumenPlayer 来源与许可声明

- 项目：LumenPlayer（流光播放器）
- 许可：MIT License（见根目录 `LICENSE`）
- 版权人：Bake001-sketch（2026）
- 声明日期：2026-12-18

## 实现来源

1. LumenPlayer 是面向 HarmonyOS NEXT 的独立原生应用，全部源码以 ArkTS/ArkUI 编写；不包含 Dart/Flutter 源码、构建产物或原版 Fladder 的图片、字体与本地化资源，也不依赖任何第三方开源包。
2. 产品形态与交互设计受到 [Fladder](https://github.com/DonutWare/Fladder) 及 [fladder-extra](https://github.com/Bake001-sketch/fladder-extra) 的启发。
3. 横屏拇指控制（`player/ThumbControls.ets`、`player/ThumbMath.ets`、`common/SettingsStore.ets` 中的拇指设置及相关页面面板）与 WebDAV 对等媒体库（`datasource/webdav/*`、`datasource/WebDavProvider.ets`、NFO/扫描/本地元数据相关实现）的方案，源自作者本人在 `fladder-extra` 中导入原版基线（`1202c2f`）之后新增的原创内容，并非原版 Fladder 基线代码；本项目将其以 ArkTS 独立重写并以 MIT 许可发布。
4. 原版 Fladder 基线中的 Jellyfin 浏览/播放、音乐队列、离线、设置、Seerr、控制面板、书籍与照片等功能仅作为功能概念与交互参考，本项目未移植其 Dart 代码或文案。
5. 早期 Flutter-OH 尝试（`Bake001-sketch/fladder-harmonyos`）仅参考过 AVPlayer 状态机思路，未复用其代码。

## 审计与确认

- 审计记录见 `docs/LICENSE_AUDIT.md`（对照 `fladder-extra@77854a0` 与基线 `1202c2f`）。
- 作者于 2026-12-18 确认：上述 `fladder-extra` 新增内容为本人原创表达，未混入原版 Fladder 代码；同意以 MIT 许可发布本项目，并采用清理后的单提交 Git 历史。
