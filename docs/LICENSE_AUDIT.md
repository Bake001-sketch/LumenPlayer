# LumenPlayer 来源与许可证审计（脱离原版 Fladder GPL 目标）

- 审计日期：2026-12-18
- 审计对象：LumenPlayer `main`（`f603b0b`）
- 对照基线：
  - `fladder-extra`（`c:\work\1\fladder-extra`，HEAD `77854a0`）
  - `fladder-extra` 导入原版 Fladder 的提交：`1202c2f`（`Import Fladder develop as the customization baseline.`，1243 个文件 / 728 个 Dart 文件，GPL-3.0）
- 目标：判断 LumenPlayer 能否不再沿用原版 Fladder 的 GPL-3.0，并列出实际需要清理或重写的范围。

## 一、结论摘要

1. **LumenPlayer 代码层面是纯 ArkTS 原生实现**：当前 `entry/src/main` 仅有 55 个 `.ets`、4 个 `.json`、1 个 `.json5`、2 个图标 PNG；没有 Dart/Flutter 源码、没有第三方依赖（`oh-package.json5` dependencies 为空）、没有原版 Fladder 资源或字体。
2. **未发现原版 Fladder 代码的逐行移植证据**：与 `1202c2f` 原版 `app_zh.arb` 中 324 条长度 ≥ 8 的中文字符串比对，LumenPlayer 仅命中 4 个通用技术词（`Jellyfin`、`backdrop`、`deleteItem`、`Seerr 服务器`），没有句子级文案复制。
3. **确实存在两类来自 `fladder-extra` 的移植模块，但它们均属于 `1202c2f` 之后新增的内容，不在原版 Fladder 基线中**：
   - 横屏拇指控制：`ThumbControls` / `ThumbMath` / `SettingsStore` 拇指设置 / `PlayerPage`、`SettingsPage` 的布局面板与设置项；对应 `fladder-extra` 的 `landscape_thumb_controls.dart`、`thumb_seek_math.dart`、`thumb_controls_strings.dart`、`thumb_controls_settings_model.dart`（提交 `48435d3` 起新增/修改）。
   - WebDAV 对等媒体库：`datasource/webdav/*`、`WebDavProvider.ets`、`LocalMetadata.ets` 中的 NFO/扫描逻辑；对应 `fladder-extra` 的 `lib/webdav/*`（提交 `900e0d9`、`d8de00d`、`cd9d7d0`、4f12ce1 等新增；`1202c2f` 基线中检索不到任何 `webdav`）。
   - 这些内容按你的说明属于你在 `fladder-extra` 中的原创创意，而非原版 Fladder 继承代码；若确认由你独立创作并拥有版权，可由你自行更换许可，不需要沿用原版 GPL。
4. **目前不能直接删掉 GPL 的原因**：仓库自身仍明确自称 GPL 衍生作品，且存在以下需要清理的声明/注释/元数据不一致：
   - `README.md`：第 3、5、24、31、106、108、109、111、118–122 行仍写明“fladder-extra 衍生移植作品 / GPL-3.0 / 移植阶段 / 对齐上游”。
   - `LICENSE`：仍为 GNU GPL-3.0 全文。
   - `entry/src/main/ets/pages/SettingsPage.ets:1224`：关于页仍写“基于 GPL-3.0 许可发布，界面与交互灵感来自上游项目 fladder-extra。”
   - 源码注释中的上游引用：`SettingsStore.ets:4,107`、`ThumbControls.ets:37`、`ThumbMath.ets:21,83`。
   - `entry/oh-package.json5` 中 `"license": "MIT"` 与根 `LICENSE` 的 GPL-3.0 不一致。
5. **审计判断**：不需要因为原版 Fladder 而大规模重写全部应用。只需完成“版权归属确认 + 声明/许可清理 + 保留原创来源说明”，即可把 LumenPlayer 作为独立原生应用选择自己的许可证；为彻底消除争议，可对两个从 `fladder-extra` 移植的模块（拇指控制、WebDAV）做独立重写或补充来源声明。

## 二、来源时间线

### 原版 Fladder 基线（`fladder-extra@1202c2f`，GPL-3.0）

`1202c2f` 导入了原版 Fladder develop，包含以下功能（被 LumenPlayer 作为功能灵感来源）：

- Jellyfin 登录/账号/库浏览/搜索/收藏/详情（`lib/screens/home_screen.dart`、`dashboard`、`details_screens`、`library`、`search`、`login` 等）
- 视频/音频播放器（`lib/screens/video_player/*`、`lib/screens/video_player/audio_player_full_screen.dart`）
- PiP（`lib/widgets/pip_lifecycle_controller.dart`）
- 书籍（`lib/screens/book_viewer/*`）、照片（`lib/screens/photo_viewer/*`）、Seerr（`lib/screens/seerr/*`）、控制面板（`lib/screens/control_panel/*`）
- 字幕设置、播放队列、Syncing/Live TV 等
- 基线中 **不存在**：`lib/webdav`、`thumb_controls_settings_model.dart`、`landscape_thumb_controls.dart`、`thumb_controls_strings.dart`、`thumb_seek_math.dart`。

### `fladder-extra` 自身新增（`1202c2f` 之后）

- 2026-12-10（Cursor 提交，起点 `48435d3`）：横屏单手拇指控制，新增 `landscape_thumb_controls.dart`、`thumb_seek_math.dart`、`thumb_controls_strings.dart`、`thumb_controls_settings_model.dart`、设置页入口等；后续 `faf4a1e`、`73dde4e`、`86d6e16`、`62a5270`、`bf82b02`、`84655f0`、`21ffe4d` 等持续迭代。
- 2026-12-12（lovebake 提交）：WebDAV 对等媒体库与工作区隔离，新增 `lib/webdav/*`、`media_source_switcher.dart` 等。
- 上述新增位于仍带 GPL-3.0 的 `fladder-extra` 仓库中，整体仓库仍是 GPL 下游；但其中的新增表达由你（及其工具）产生，可按你的原创贡献处理，前提是确认未混入原版 Fladder 代码。

### LumenPlayer 自身历史

- 首个骨架提交：`861b88a init: LumenPlayer HarmonyOS skeleton (local/WebDAV/Jellyfin providers)`（2026-12-18，Bake001-sketch）。
- 后续所有功能提交均为 ArkTS 原生实现：Jellyfin 认证/库、WebDAV 库、原生 AVPlayer 播放器、离线、音乐队列、详情增强、设置主题多账号、PiP/分段/多版本、Seerr、控制面板、书籍/照片、本地 Download 授权等；SyncPlay/Live TV 已在 `f603b0b` 删除。
- 没有合并或拷贝 `fladder-extra` 源码文件的提交记录；仓库源码全部为 ArkTS。

## 三、模块级来源与风险清单

| 模块/文件 | 主要来源 | 风险 | 建议动作 |
|---|---|---|---|
| `EntryAbility.ets`、`AppEnv.ets`、`HttpClient.ets`、`UiTheme.ets`、`ThemePrefs.ets`、`ViewPrefs.ets` | LumenPlayer 原生原创 | 低 | 保留 |
| `player/NativePlayer.ets`、`PipController.ets`、`DeviceControls.ets`、`PlaybackSession.ets`、`SubtitleUtil.ets`、`NextEpisode.ets`、`PlayerProPrefs.ets` | 原生 AVPlayer/ArkTS 原创实现；PiP、字幕、手势属于通用播放器功能概念 | 低 | 保留；无需移植原版 Dart 代码 |
| `player/PlayQueue.ets`、`pages/PlayerPage.ets`（音乐队列/常规播放部分） | ArkTS 原创；音乐队列概念与原版同类 | 低 | 保留 |
| `common/SettingsStore.ets`（拇指布局、文案、默认值部分，约 L4–L180 及拇指相关项） | 移植自 `fladder-extra` 新增的 `thumb_controls_strings.dart` / `thumb_controls_settings_model.dart`（你的 extra 新增） | 中 | 清理“与上游对齐”注释；在来源文档中注明为你的原创并从 Dart 方案改写；如要求零争议则按规格重写文案/常量 |
| `player/ThumbMath.ets`、`player/ThumbControls.ets` | 移植自 `fladder-extra` 新增的 `thumb_seek_math.dart` / `landscape_thumb_controls.dart`（你的 extra 新增） | 中 | 同上；`ThumbMetrics`/`ThumbIconButton` 等注释需改为中性描述，或 clean-room 重写 |
| `pages/PlayerPage.ets`、`pages/SettingsPage.ets` 中的拇指布局面板/设置区块 | 同上（按 extra 新增方案实现） | 中 | 清理上游注释与关于页 GPL 文案 |
| `datasource/webdav/*`（`WebDavClient`、`WebDavUtil`、`LibraryModels`、`MediaScanner`、`NfoParser`、`MetadataStore`）、`datasource/WebDavProvider.ets` | 对等媒体库设计来自 `fladder-extra` 新增的 `lib/webdav/*`（你的 extra 新增，原版基线无 WebDAV） | 中 | 清理来源表述并在来源文档确认；如要求零争议可重写扫描器/NFO 解析的核心表达 |
| `datasource/local/LocalMetadata.ets` | 原生实现，复用 `NfoParser` 与通用 NFO 概念 | 低–中 | 随 NFO 模块一并处理 |
| `pages/Index.ets`、`ItemDetailPage.ets`、`OfflinePage.ets`、`components/*`、`common/ArtworkCache.ets`、`ViewPrefs/ThemePrefs` | LumenPlayer 原生原创；视觉与导航受通用媒体播放器/上游功能启发 | 低 | 保留 |
| `datasource/JellyfinProvider.ets`、`jellyfin/JellyfinAuth.ets`、`JellyfinAdmin.ets`、`JellyfinMediaLibrary.ets` | 原生 ArkTS + Jellyfin REST API 原创实现 | 低 | 保留 |
| `datasource/offline/*`、`pages/OfflinePage.ets`、`player/*` PiP/分段/多版本 | LumenPlayer 原生原创 | 低 | 保留 |
| `pages/SeerrPage.ets`、`datasource/seerr/SeerrClient.ets`、`common/SeerrStore.ets` | 功能概念与原版 Seerr 同类；ArkTS/Seerr API 独立实现 | 低（概念层面） | 保留；如未来闭源/商用可做一次人工 clean-room 复核 |
| `pages/ControlPanelPage.ets`、`datasource/jellyfin/JellyfinAdmin.ets` | 功能概念与原版控制面板同类；ArkTS/Jellyfin Admin API 独立实现 | 低（概念层面） | 保留；同上 |
| `pages/BooksPage.ets`、`BookReaderPage.ets`、`datasource/books/*`、`pages/PhotosPage.ets`、`datasource/jellyfin/JellyfinMediaLibrary.ets` | 功能概念与原版书籍/照片查看器同类；ArkTS 独立实现 | 低（概念层面） | 保留；同上 |
| `datasource/local/DownloadLibrary.ets`、`LocalProvider.ets` | LumenPlayer 原生原创（DocumentPicker DOWNLOAD 方案） | 低 | 保留 |
| 已删除的 SyncPlay / Live TV 文件 | 已按需求移除（`SyncPlayPage.ets`、`LiveTvPage.ets`、`JellyfinSyncPlay.ets`、`JellyfinLiveTv.ets` 不存在） | 无 | 无需处理；`ControlPanelPage.ets:415` 仅保留 Jellyfin collectionType 标签“直播电视”，非功能入口 |

## 四、检查证据

- 源码与资源类型：`entry/src/main` 下 `.ets` 55 个、`.json` 4 个、`.json5` 1 个、`.png` 2 个；无 `.dart`、无 `libflutter`、无 `third_party` 目录、无依赖包。
- 依赖：根 `oh-package.json5` 与 `entry/oh-package.json5` 的 `dependencies` / `devDependencies` 均为空。
- 资源：`entry/src/main/resources/base/media/app_icon.png`、`startIcon.png`、`AppScope/resources/base/media/app_icon.png` SHA-256 前缀均为 `B2CFB80BF93DA1BC`（同一默认项目图标），未包含原版 Fladder 的 `assets/marketing`、`icons/`、字体、l10n 文件。
- 原版基线无 WebDAV/拇指模块：
  - `git ls-tree -r --name-only 1202c2f -- lib/webdav` 无结果；`git grep -i webdav 1202c2f -- lib` 无结果。
  - 基线 `lib/screens/video_player` 与 `lib/models/settings` 中无 `landscape_thumb_controls.dart` / `thumb_controls_strings.dart` / `thumb_controls_settings_model.dart`。
  - `fladder-extra` 中 `landscape_thumb_controls.dart` 首次出现于 `48435d3`，`thumb_seek_math.dart` 出现于 `73dde4e`；`lib/webdav/*` 首次出现于 `1202c2f` 之后的 WebDAV 系列提交。
- 中文字符串比对：
  - `1202c2f:lib/l10n/app_zh.arb` 中长度 ≥ 8 的非占位字符串 324 条。
  - 与 LumenPlayer 全部 `.ets` 精确匹配仅 4 个通用词：`Jellyfin`、`backdrop`、`deleteItem`、`Seerr 服务器`。
  - 没有原版 UI 长句、提示语、设置说明的直接复制。
- 上游/许可残留引用扫描（当前需要清理）：
  - `README.md:3,5,24,31,106,108,109,111,118-122`
  - `entry/src/main/ets/pages/SettingsPage.ets:1224`
  - `entry/src/main/ets/common/SettingsStore.ets:4,107`
  - `entry/src/main/ets/player/ThumbControls.ets:37`
  - `entry/src/main/ets/player/ThumbMath.ets:21,83`
  - `LICENSE`（GPL-3.0 全文）
  - `entry/oh-package.json5`（`"license": "MIT"`，与根 LICENSE 不一致）

## 五、需要你确认的两个事实

1. **拇指控制与 WebDAV 两个模块在 `fladder-extra` 中的新增部分，是否均为你本人的原创表达**（包括 Cursor 协助生成但版权归你），且没有照搬原版 Fladder 的 Dart 代码/文案/结构？
   - 若确认“是”：这两块可按你的原创代码处理，只需清理注释/声明，不必重写。
   - 若不能确认：建议对 `SettingsStore.ets` 拇指设置与文案、`ThumbMath.ets`、`ThumbControls.ets`、`datasource/webdav/*` 按功能规格做一次独立重写。
2. **希望换成的目标许可**：例如 MIT、Apache-2.0、自定义许可或保留所有权利（闭源）。当前 `entry/oh-package.json5` 已写 MIT，若选 MIT 可顺带统一。

## 六、最短脱 GPL 执行清单

### 必做（声明与配置清理）

1. 替换根 `LICENSE` 为目标许可证（如 MIT，版权人写你自己/项目名）。
2. 统一 `entry/oh-package.json5` 的 `license` 字段。
3. 修改 `README.md`：
   - 删除“fladder-extra 衍生移植作品 / GPL-3.0 / 移植阶段 / 对齐上游”等表述；
   - 改为“纯血鸿蒙原生媒体播放器，ArkTS 独立实现”的定位；
   - 增加简短的“来源与致谢”：说明功能与交互曾受原版 Fladder 启发，拇指控制与 WebDAV 对等媒体库源于你在 `fladder-extra` 的原创探索，本仓库以 ArkTS 独立实现，不包含原版 Dart/Flutter 代码。
4. 修改 `SettingsPage.ets:1224` 关于页文案，去掉“基于 GPL-3.0 许可发布”，改成独立项目/致谢文案。
5. 清理源码注释中的“上游 / 对齐上游 / ThumbMetrics / formatClock”等措辞，改为中性中文/英文实现说明。
6. 全仓复扫：`GPL|Fladder|fladder|上游|移植|衍生|对齐`，确认无强制 GPL 声明（可选保留“致谢/启发”说明）。

### 推荐补充（来源留档）

7. 新建 `docs/PROVENANCE.md` 或 `NOTICE`，记录：
   - LumenPlayer 为独立 ArkTS 实现，无原版 Fladder 代码/资源；
   - 拇指控制、WebDAV 对等媒体库源自作者本人在 `fladder-extra`（`1202c2f` 之后新增）的原创设计，并已在本仓库以 ArkTS 重写；
   - 致谢 Fladder / fladder-extra 对交互与产品形态的启发；
   - 如需，附上本审计报告的结论路径。

### 历史提交处理（二选一）

- **方案 A（简单）**：保留现有 Git 历史，在最新提交更换 LICENSE/README/代码注释。旧版本仍按当时的 GPL-3.0 分发，新版本按新许可发布；GitHub 历史中仍可看到旧的 GPL 声明。
- **方案 B（彻底）**：在新分支/新仓库做一次 squash 或 orphan 历史，只保留清理后的快照并重新初始化提交；原仓库历史归档。适合希望新仓库从第一个提交起就没有 GPL 声明/旧衍生表述的情况。

## 七、后续动作

等待确认：
1. 你对 `fladder-extra` 拇指控制/WebDAV 新增原创性的确认；
2. 目标许可证选择（默认建议 MIT，与现有 `entry/oh-package.json5` 一致）；
3. 历史处理选方案 A 还是方案 B。

确认后即可执行清理 → 重新构建验证 → 按约打包并上传夸克。

## 八、确认与执行记录（2026-12-18）

- 作者确认：`fladder-extra` 中拇指控制与 WebDAV 新增内容为本人原创，未混入原版 Fladder 代码。
- 目标许可证：**MIT**。
- Git 历史：**方案 B**（清理后的快照重建单提交历史，替换原 `main` 历史）。
- 已执行清理：
  - 根 `LICENSE` 替换为 MIT；
  - `README.md` 移除 GPL/衍生/移植/对齐上游表述，补充「来源与致谢」；
  - `SettingsPage.ets` 关于页文案改为 MIT 独立实现说明；
  - 清理 `SettingsStore.ets`、`ThumbControls.ets`、`ThumbMath.ets` 中的上游对齐注释；
  - 根 `oh-package.json5` 补充 `license: MIT`，与 `entry/oh-package.json5` 一致；
  - 新增 `docs/PROVENANCE.md` 记录来源声明。
