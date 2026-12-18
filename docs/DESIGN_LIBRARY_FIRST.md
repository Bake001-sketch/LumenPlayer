# LumenPlayer 媒体库优先界面设计规格

日期：2026-12-18
状态：已确认，进入实现

## 1. 设计目标

打开应用直接进入上一次使用的媒体库首页；内容占满屏幕，应用名、协议名和来源管理不出现在沉浸浏览链路中。设置、切换媒体库等操作收进右上角极小的半透明入口。

确认决策：
1. 启动进入**上次使用的媒体库**，无记录时落在第一个可用媒体库。
2. 右上角保留两个极小图标：搜索、媒体库切换。
3. 电影/剧集型库用「全屏 Hero + 横向货架」；本地/WebDAV 混合库用「Hero + 海报墙」。
4. 添加来源中包含 SMB 占位入口。

## 2. 信息架构

- Source（来源）：本地 / WebDAV / Jellyfin / SMB，仅存在于「媒体库切换 → 管理来源」。
- Library（媒体库）：用户实际浏览的内容单元。
  - 本地：`本机媒体`（Download/com.lumen.player）。
  - WebDAV：每个自动探测/配置的目录库一个 Library。
  - Jellyfin：一个 `home` 首页库（继续观看/下一集/最近添加/最近音乐）+ `/Views` 中的电影/剧集/音乐等媒体库。
- 首页只展示 Library 内容，不展示来源 Tab、品牌头部、来源管理按钮。

## 3. 页面与交互

### LibraryHomePage（启动页）
- 加载：优先读取缓存的媒体库列表与上次库 ID，直接进入该库；后台刷新媒体库发现结果。
- Jellyfin 首页库：全屏 Hero（继续观看或最近添加首项）+ 继续观看 / 下一集 / 最近添加 / 最近音乐 横向货架；空货架不渲染。
- 其他库：Hero（首个带图条目或图条目标题）+ 响应式海报墙；子目录浏览保留左上角极小返回按钮。
- 空库：极简居中提示 + 操作（本机导入视频 / 连接媒体来源）。
- 错误：库内联提示 + 重试，不跳回来源管理页。
- 隐蔽入口：右上角两个 32vp 半透明圆形图标（搜索 `⌕`、媒体库 `▦`），本地库另外显示极小的 `＋` 导入入口。

### 媒体库切换抽屉
- 底部抽屉列出全部媒体库，当前库高亮；显示库名与来源名/类型。
- 切换即记住 `lastLibraryId` 并淡入加载目标库。
- 底部小字入口：管理来源、离线、设置。

### 搜索
- 从右上角搜索图标进入全屏轻量搜索层，自动聚焦输入。
- Jellyfin 走 `search:`，WebDAV 库内走 `lib:...:search:`，本地按当前库标题过滤。

### SourceManagePage
- 来源管理 + 新增来源表单。
- 类型选择：WebDAV / Jellyfin / SMB；SMB 显示占位说明且不创建无效来源。
- 新增成功后触发媒体库重新发现，并自动切换到新来源的首个媒体库。

## 4. 数据模型

```text
LibraryRef {
  id, sourceId, sourceType, name, path, kind, poster?
}
kind: home | video | music | mixed | photos | books
```

- 持久化：`libraries.json`（发现的媒体库缓存）、`library_prefs.json`（lastLibraryId）。
- `LibraryStore` 负责发现、缓存、上次库读取/保存、来源变更脏标记。
- `MediaItem.collectionType` 由 JellyfinProvider 映射，用于推断媒体库类型。

## 5. 实现阶段

1. LibraryStore + 模型扩展。
2. LibraryHomePage 沉浸首页、隐藏入口、切换抽屉、搜索。
3. SourceManagePage 与启动路由切换。
4. 模拟器验证后提交、推送、打包上传。
