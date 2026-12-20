# 流光播放器 LumenPlayer

纯血鸿蒙（HarmonyOS NEXT / ArkTS）原生媒体播放器：本地 + WebDAV + Jellyfin 多来源媒体库（SMB 架构预留）、原生播放器、11 种横屏拇指控制布局，以及音乐、离线下载、书籍、Seerr、控制面板等功能。

> **许可证**：本项目以 **MIT** 许可发布，详见 [LICENSE](LICENSE)。来源与致谢见文末「来源与致谢」。

## 当前支持

| 数据源 | 浏览 | 播放 | 说明 |
| --- | --- | --- | --- |
| 本地文件 | ✅ | ✅ | 系统文件选择器导入到公共 **Download/com.lumen.player 应用专属目录**；通过 `DocumentViewPicker` 的 `DOWNLOAD` 模式自动创建目录并获取持久化访问权限（无需申请公共目录危险权限，兼容手机/平板），不可用时回退应用沙箱；应用启动自动准备专属目录并迁移旧沙箱视频；支持专属目录媒体库（子目录浏览、实时扫描、同目录外挂字幕）、长按删除本地视频/文件夹，AVPlayer 直读 |
| WebDAV | ✅ | ✅ | 基础目录浏览 + **对等媒体库**（多目录库自动探测、`.nfo` 解析、4 并发增量扫描与缓存、电影/剧集/季/集虚拟浏览、搜索/最近添加/收藏/继续观看、外挂字幕路径匹配）；**AVPlayer 直连拉流**，Basic 鉴权头经 `MediaSource` 注入，支持 Range 拖动；海报鉴权下载缓存（200MB/600 文件淘汰、重定向跟随） |
| Jellyfin | ✅ | ✅ | 适配 Jellyfin 12.x（`Authorization: MediaBrowser ..., Token="..."`）；登录/媒体库/剧集/单集浏览、继续观看/下一集/最近添加/我的收藏/最近音乐、搜索、长按收藏、封面海报、`api_key` 直连播放、观看进度回传与续播；**VP9/FLV 等不支持编码自动切换 HLS 转码回退**；音乐库/专辑/艺人浏览与音频播放；列表排序/筛选/分页 |
| SMB | ⏳ 预留 | ⏳ 预留 | Provider 已注册占位，下一阶段实现纯 ArkTS SMB2/3 客户端 |

### 原生播放器（AVPlayer + XComponent）

- 基于 `@kit.MediaKit` AVPlayer + `XComponent` Surface 自绘控件，不再使用 `Video` 组件
- 无自定义请求头时走 `avPlayer.url`；需要请求头（WebDAV Basic 等）时通过 `createMediaSourceWithUrl(url, headers)` + `setMediaSource` 注入
- 播放/暂停、±10s 快进快退、进度条拖动、自动隐藏控件、缓冲/错误提示与重试；全屏安全区适配，控件不遮挡状态栏
- **画面比例**：默认「适应屏幕」保持原始比例完整显示（AVPlayer `VIDEO_SCALE_TYPE_SCALED_ASPECT`，不再默认拉伸铺满）；播放页底部「画面」一键切换 适应 / 铺满（等比裁剪）/ 拉伸，更多面板显示源分辨率并提供三选项，选择持久化（`PlayerProPrefs`）
- **网络流 seek 防卡死**：同一时刻仅允许一个 seek 在途，连续拖动/点击合并为最新目标，等待 `seekDone` 后再起播或处理下一次；网络流使用关键帧 seek（`SEEK_PREV_SYNC`）减少 HTTP Range 请求，本地文件使用精确 seek（`SEEK_CLOSEST`）；seek 8 秒超时自动恢复，避免 WebDAV/HTTP 多次拖动后卡住（见 `player/NativePlayer.ets`）
- 倍速（0.5x ~ 3x）、音轨切换、内嵌字幕切换（`getTrackDescription` / `getCurrentTrack` / `selectTrack` / `deselectTrack`）
- 续播（`startPositionMs`）与进度回传（Jellyfin `PlayingItems/.../Progress`，每 5 秒 / 暂停 / 退出 / 播完时上报）
- 能力声明 `orientation: auto_rotation`，支持横竖屏；`network_config.json` 允许局域网明文 HTTP
- **11 种横屏拇指控制布局**：`关闭 / 角落按钮 / 底部居中 / 侧边轨道 / 悬浮条 / 手势拖动 / 半宽进度条 / 拇指弧 / 边弧进度条 / 双击分区 / 抖音式进度条`，播放页「控件」面板可实时切换并持久化；支持持机手镜像、双击半屏跳转、水平拖动调进度（精密模式）、竖直拖动亮度/音量 HUD、长按 2x 倍速、锁定（见 `common/SettingsStore.ets`、`player/ThumbMath.ets`、`player/ThumbControls.ets`）
- **系统能力**：真实窗口亮度、系统媒体音量、触感震动、后台播放（`audioPlayback` 连续任务 + AVSession 媒体会话/控制中心）、音频焦点与耳机拔出暂停、播完卡片与 5 秒倒计时自动下一集、音频流独立播放舞台（见 `player/DeviceControls.ets`、`player/PlaybackSession.ets`、`player/NextEpisode.ets`）
- **音乐播放与队列**：Jellyfin「最近音乐」、音乐库/专辑/艺人目录头部「播放全部 / 随机播放」、音频列表队列；音频舞台显示封面/歌名/艺术家·专辑/队列序号；上一首/下一首、随机播放、循环（关/列表/单曲）、播完 5 秒倒计时自动下一首；AVSession 切歌回调（见 `player/PlayQueue.ets`）
- **离线下载与播放**：详情页「下载到离线」与列表长按下载，流式下载 + 进度/取消/重试/删除、并发 2、离线页管理（占用空间/状态）；海报与外挂字幕一并离线；播放优先命中本地离线文件，失败/中断条目可重试（见 `datasource/offline/OfflineStore.ets`、`OfflineManager.ets`、`pages/OfflinePage.ets`）
- **详情页与媒体库体验**：详情页展示年份/分级/类型/评分/制片公司标签、主创与演员头像卡片、媒体信息（容器/编码/分辨率/码率/大小）、合集（BoxSet）内容、相似推荐；本地沙箱与 Download 媒体库自动发现海报/fanart 与 `.nfo` 元数据；列表/海报墙双视图切换（响应式 3~5 列，持久化）；WebDAV/本地列表支持客户端排序（名称/最近修改/大小）与类型筛选（见 `components/DetailSections.ets`、`components/PosterGrid.ets`、`datasource/local/LocalMetadata.ets`、`common/ViewPrefs.ets`）
- **播放器进阶**：画中画（PiP，基于 `PiPWindow` 能力检测、播放/暂停控制联动与中文错误提示）、Jellyfin 媒体分段跳过（`/MediaSegments/{id}` 识别片头/片尾/前情提要/预告/广告，悬浮跳过按钮 + 自动跳过开关）、多版本选择（Jellyfin `MediaSources` 版本列表，详情页与播放页可切换版本）、独立音量面板（0–100 滑块 + 静音，复用系统媒体音量）（见 `player/PipController.ets`、`player/PlayerProPrefs.ets`）
- **设置 / 多用户 / 主题**：设置页包含 5 套强调色主题（持久化到 `theme.json`）、横屏拇指控制完整设置项、Jellyfin 多用户账号保存/切换/新增/删除（账号信息存 `accounts.json`，不保存明文密码，通过 `AuthenticateByName` 登录切换）、扩展功能入口与关于信息（见 `pages/SettingsPage.ets`、`common/ThemePrefs.ets`、`common/AccountStore.ets`、`datasource/jellyfin/JellyfinAuth.ets`）
- **扩展能力**：
  - Seerr 发现：独立 Seerr/Overseerr 服务地址与 API Key 配置、热门/搜索、电影/剧集请求与状态徽章（见 `pages/SeerrPage.ets`、`datasource/seerr/SeerrClient.ets`、`common/SeerrStore.ets`）
  - 控制面板：Jellyfin 系统概览、活动会话、计划任务（运行/停止）、虚拟媒体库与用户列表（见 `pages/ControlPanelPage.ets`、`datasource/jellyfin/JellyfinAdmin.ets`）
  - 书籍阅读器：Jellyfin 书籍库浏览、EPUB 下载/解压/目录解析/分页排版、字号调节与阅读进度持久化（见 `pages/BooksPage.ets`、`pages/BookReaderPage.ets`、`datasource/books/EpubReader.ets`）
  - 照片查看器：Jellyfin 照片网格、全屏查看、双指缩放/拖动平移/双击缩放与上一张/下一张切换（见 `pages/PhotosPage.ets`）
- **媒体库优先界面**：启动直接进入上次使用的媒体库；全屏沉浸内容，不显示应用名/来源 Tab；Jellyfin 首页库为全屏 Hero + 继续观看/下一集/最近添加/最近音乐横向货架，其他库为 Hero + 响应式海报墙；右上角仅保留搜索与媒体库切换两个极小半透明入口，切换抽屉底部进入管理来源/离线/设置；支持默认库记忆、来源自动发现与缓存、SMB 添加来源占位入口（详见 [docs/DESIGN_LIBRARY_FIRST.md](docs/DESIGN_LIBRARY_FIRST.md)）
- **界面设计系统**：统一深色设计令牌 `common/UiTheme.ets`（背景/表面/输入框/描边/文字层级/强调色），表单与深色主题高对比，离线和设置页统一卡片与统计样式

## 工程结构

```
LumenPlayer/
├── AppScope/app.json5                          应用级配置（bundleName: com.lumen.player）
└── entry/src/main/
    ├── module.json5                            权限、屏幕方向、网络安全配置引用
    ├── resources/base/profile/network_config.json  允许明文 HTTP（局域网 Jellyfin/WebDAV）
    └── ets/
        ├── entryability/EntryAbility.ets       入口，初始化 AppEnv（filesDir/cacheDir/deviceId）
        ├── common/
        │   ├── AppEnv.ets                      运行期目录、设备 ID
        │   ├── LibraryStore.ets                媒体库发现/缓存、上次使用库记录
        │   └── HttpClient.ets                  通用 HTTP 封装（支持 PROPFIND 等自定义方法）
        ├── model/MediaModels.ets               统一模型：SourceConfig / MediaItem / PlaybackResource / MediaProvider
        ├── player/NativePlayer.ets             AVPlayer 封装：状态机、请求头注入、轨道、倍速、seek、进度事件
        ├── datasource/
        │   ├── SourceManager.ets               数据源注册中心 + sources.json 持久化
        │   ├── LocalProvider.ets               本地沙箱视频
        │   ├── WebDavProvider.ets              WebDAV
        │   ├── JellyfinProvider.ets            Jellyfin 12.x
        │   └── SmbProvider.ets                 SMB 占位
        └── pages/
            ├── LibraryHomePage.ets             沉浸式媒体库首页：Hero/货架/海报墙、隐藏入口、切换抽屉、搜索
            ├── SourceManagePage.ets            媒体来源管理与新增来源（WebDAV/Jellyfin/SMB 占位）
            └── PlayerPage.ets                  播放页：XComponent + NativePlayer + 自绘控件/倍速/音轨/字幕
```

### 如何新增一个数据源

1. 在 `model/MediaModels.ets` 的 `SourceType` 中加枚举；
2. 新建 `datasource/XxxProvider.ets` 实现 `MediaProvider`（`list` / `resolve`，可选 `reportProgress`）；
3. 在 `SourceManager.ensureProviders()` 中注册。

UI 只依赖 `MediaProvider` 接口，无需改动。

## 在 DevEco Studio 中运行

1. 安装 DevEco Studio（HarmonyOS NEXT，建议 5.0 及以上，API 12+）。
2. 打开 `LumenPlayer` 目录，等待 hvigor / ohpm 同步完成。
3. 登录华为开发者账号后，在 `File > Project Structure > Signing Configs` 勾选 **Automatically generate signature**（真机运行必须签名，需华为开发者账号；模拟器可免签名运行）。
4. 连接真机或启动模拟器，点击 Run。

> 已验证环境：DevEco Studio 26.0.1 Release（API 26，HarmonyOS 7.0.0），`devecocli build` / `devecocli run` 编译、安装、启动均通过。

### 模拟器实测记录（HarmonyOS 7.0.0 手机模拟器）

- 本地测试服务器：本机 Jellyfin 12.4.0（`127.0.0.1:8096`）与 WebDAV（`127.0.0.1:8899`，Basic 鉴权），经 `hdc rport` 映射到模拟器。
- **Jellyfin**：UI 添加来源并登录成功 → 列出媒体库 `Movies` 与 7 个条目（封面海报正常加载、时长显示正确）→ 点击条目进入原生播放器，状态机 `initialized → prepared → playing → completed`，画面正常渲染，播放结束回传进度后 Jellyfin 标记为已看。
- **WebDAV**：添加带账号密码的来源 → 列出 13 个文件 → 点击 `bbb_360p.mp4`，`setMediaSource` 注入 Basic 头后 `prepared → playing` 正常播放；拖动进度条到 0:05 后继续播放正常。
- **播放器控件**：播放/暂停、重播、±10s、进度条拖动、自动隐藏/点击唤出均验证通过。
- **Jellyfin 进阶**：首页货架（继续观看 / 下一集 / 最近添加横排卡片）、搜索、详情页（背景图/简介/收藏/播放/剧集季与集）、长按 ActionSheet（查看详情/收藏）均已验证通过。
- **WebDAV 媒体库**：根目录自动出现「媒体库」+「浏览全部文件」；库内「全部电影 / 最近添加」、搜索、长按收藏星标、点击电影直连播放均已验证通过。
- **横屏拇指布局**：`devecocli emulator rotate left` 后验证「布局」面板可打开、切换 `角落按钮` / `边弧进度条` / `抖音式进度条` 渲染正确且重启后持久化、按钮播放/暂停与单击显隐控件正常。修复了两处运行时问题：顶栏需渲染在拇指控件之上才能点击；ArkUI `Path` 的 `commands` 使用 px 单位，弧形坐标需经 `vp2px` 换算。
- **关键踩坑**：
  - `avPlayer.surfaceId` 必须在 `stateChange === 'initialized'` 时设置后再 `prepare()`，在 `idle` 阶段提前设置会导致 video/audio 轨道被禁用，报 `5400106 DEM_FMT_ERR unsupport container format type`。
  - `setMediaSource(media.createMediaSourceWithUrl(...))` 在部分系统版本同步返回 `void`（不是 Promise），不要对其返回值 `.catch()`；失败会走 `error` 事件。
  - Jellyfin 12.x 不再接受 `X-Emby-Token`，必须使用 `Authorization: MediaBrowser Client=..., Device=..., DeviceId=..., Version=..., Token="..."`。

### 格式解码能力（沿用上一轮 `Video` 组件实测结论）

| 格式 | 结果 | 说明 |
| --- | --- | --- |
| mp4（H.264） | ✅ 正常播放 | 本地 / Jellyfin / WebDAV 均已验证 |
| mkv | ✅ 正常播放 | |
| mov / avi / ts | ✅ 正常播放 | |
| webm（VP9） | ✅ 可播放（Jellyfin） | 本地直连仍受模拟器 AVCodec 无 `video/vp9` 限制（5400106）；Jellyfin 来源已自动切换 HLS 转码（h264/aac）播放成功 |
| flv（Sorenson H.263 / flv1） | ✅ 可播放（Jellyfin） | 本地直连受系统解复用/解码限制；Jellyfin 来源自动切换 HLS 容器转码播放 |
| flv（H.264） | ✅ 正常播放 | 系统 FFmpeg 解复用 FLV 后 `mime=video/avc`，硬解正常，说明常见 H.264 FLV 无需额外处理 |

## 已知限制与下一步

- **浏览体验**：继续观看/下一集/最近添加首页、搜索、收藏、剧集详情页、外部字幕匹配（同目录同名 `.srt/.ass/.vtt`）、WebDAV 多目录媒体库 + `.nfo` 刮削 + 海报/背景缓存 + 增量扫描已完成。
- **横屏拇指控制**：11 种横屏拇指控制布局、预览页与设置页、手势（双击快进/亮度/音量/锁屏）已完成。
- **软解/转码兜底**：WebM VP9、FLV H.263 等系统缺解码器的格式；Jellyfin 转码流接入。
- **扩展功能**：音乐播放器（浏览/队列/随机循环/后台切歌已完成；歌词与歌单待做）、下载/离线、详情增强、海报墙、播放器进阶（PiP/媒体分段/多版本/音量面板）、设置与主题/多用户账号、Seerr 发现与请求、控制面板、EPUB 阅读器、照片查看器均已完成基础版。SyncPlay 与直播电视已按要求移除，不再提供入口。待补充：歌词与歌单、PDF/漫画型书籍、Seerr 剧集分季请求等。
- **SMB**：鸿蒙 NEXT 无原生 SMB API。计划基于 `@ohos.net.socket` TCPSocket 实现 SMB2/3 客户端（Negotiate / NTLMv2 SessionSetup / TreeConnect / Create / Read / QueryDirectory）。
- **密码安全**：当前配置明文存于应用沙箱 `sources.json`，后续可迁移到鸿蒙加密存储（Asset Store Kit / HUKS）。
- **后台播放 / 投屏 / AVSession**：后台播放、AVSession 与画中画（PiP）已完成（PiP 依赖设备能力，不支持时给出中文提示）；DLNA 投屏后续补充。
- **Seerr / 书籍照片**：Seerr 需要独立部署并填写 API Key；书籍阅读器当前支持 EPUB 文本（PDF/MOBI/固定版式漫画暂不支持）；测试 Jellyfin 媒体库暂无书籍/照片，相关页面已完成编译与空状态/管理接口验证。
- **技术债台账**：折叠屏适配、SMB2/3 数据源、安全与发布准备三项的现状、问题清单与后续验收建议见 [docs/TECHNICAL_DEBT.md](docs/TECHNICAL_DEBT.md)。

## 来源与致谢

- 本项目为独立原生鸿蒙应用，全部源码以 ArkTS 实现，不包含原版 Fladder 的 Dart/Flutter 代码或资源。
- 产品形态与交互受到 [Fladder](https://github.com/DonutWare/Fladder) 及 [fladder-extra](https://github.com/Bake001-sketch/fladder-extra) 的启发；其中横屏拇指控制与 WebDAV 对等媒体库源自作者本人在 fladder-extra 中的原创设计，并在本仓库以 ArkTS 重写。
- 早期失败的 Flutter-OH 尝试（`Bake001-sketch/fladder-harmonyos`）仅参考了其 AVPlayer 状态机思路，未复用其代码。
- 详细的来源审计见 [docs/LICENSE_AUDIT.md](docs/LICENSE_AUDIT.md) 与 [docs/PROVENANCE.md](docs/PROVENANCE.md)。
