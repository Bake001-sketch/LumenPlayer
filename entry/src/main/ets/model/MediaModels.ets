/**
 * 统一媒体模型与数据源抽象。
 * 新增协议只需实现 MediaProvider 并注册到 SourceManager，UI 层无需改动。
 */
export enum SourceType {
  LOCAL = 'local',
  WEBDAV = 'webdav',
  SMB = 'smb',
  JELLYFIN = 'jellyfin'
}

/** WebDAV 目录媒体库配置（可在 SourceConfig.libraries 中静态声明，或通过 WebDavProvider 配置 API 写入） */
export interface SourceLibraryConfig {
  name: string;
  /** 相对 WebDAV 服务器根的目录路径，如 /movies 或 /；留空/根表示整个来源 */
  path: string;
  /** auto / movies / series / folder（兼容 movie/tvshows/folders 写法），缺省 auto */
  type?: string;
}

export interface SourceConfig {
  id: string;
  type: SourceType;
  name: string;
  /** WebDAV / Jellyfin 服务地址，例如 http://192.168.1.10:8096 */
  url: string;
  username: string;
  password: string;
  /** Jellyfin 登录后的 AccessToken */
  token: string;
  /** Jellyfin 用户 Id */
  userId: string;
  /** 可选：WebDAV 目录媒体库配置；未填写时由 provider 自动探测 */
  libraries?: SourceLibraryConfig[];
}

/** 演职人员（详情页演员/主创展示） */
export interface MediaPerson {
  name: string;
  /** 角色名（演员）或职责说明 */
  role?: string;
  /** 类型：Actor / Director / Writer 等 */
  type?: string;
  /** 头像地址（含鉴权参数，仅用于展示） */
  imageUrl?: string;
}

/** 媒体分段（片头/片尾/前情提要等，由数据源提供） */
export interface MediaSegment {
  /** 分段类型：Intro / Outro / Recap / Preview / Commercial 等 */
  type: string;
  /** 开始时间（毫秒） */
  startMs: number;
  /** 结束时间（毫秒） */
  endMs: number;
  /** 展示标签（如 片头 / 片尾） */
  label?: string;
}

/** 同一媒体的可选版本（Jellyfin MediaSource） */
export interface MediaVersion {
  id: string;
  name: string;
  container?: string;
  size?: number;
  bitrate?: number;
  videoCodec?: string;
  audioCodec?: string;
  width?: number;
  height?: number;
}

export interface MediaItem {
  id: string;
  name: string;
  /** 数据源内部路径：本地/WebDAV 为相对路径，Jellyfin 为 ItemId（剧集为 show:<id>） */
  path: string;
  isDir: boolean;
  size: number;
  mimeType: string;
  modified: number;
  /** 封面图地址（含鉴权参数，仅用于展示） */
  poster?: string;
  /** 背景图地址 */
  backdrop?: string;
  /** 简介 */
  overview?: string;
  /** 时长（毫秒） */
  runtimeMs?: number;
  /** 条目类型：dir/file/movie/series/episode/season/folder/video */
  itemType?: string;
  /** 剧集信息，例如 S01E01 · 剧名 */
  subTitle?: string;
  /** 上次观看进度（0~100） */
  playedPercent?: number;
  /** 上次播放位置（毫秒），用于续播 */
  resumeMs?: number;
  /** 是否已收藏（Jellyfin / WebDAV 本地状态） */
  favorite?: boolean;
  /** 类型/题材（逗号或斜杠分隔） */
  genres?: string;
  /** 发行年份 */
  productionYear?: number;
  /** 社区评分（0~10） */
  communityRating?: number;
  /** 可选：Jellyfin 媒体库集合类型（movies / tvshows / music / books / photos 等） */
  collectionType?: string;
  /** 所属剧集（Series）Id，单集/季可用 */
  seriesId?: string;
  /** 所属剧集名称 */
  seriesName?: string;
  /** 季号（季/单集） */
  seasonNumber?: number;
  /** 集号（单集） */
  episodeNumber?: number;
  /** 可选：同目录已发现的外挂字幕相对路径列表（供播放器后续扩展使用） */
  subtitles?: string[];
  /** 可选：演员列表（详情页展示） */
  cast?: MediaPerson[];
  /** 可选：导演列表 */
  directors?: string[];
  /** 可选：编剧列表 */
  writers?: string[];
  /** 可选：制片公司（多个时以 ' / ' 拼接） */
  studios?: string;
  /** 可选：内容分级（如 PG-13 / NR） */
  officialRating?: string;
  /** 可选：宣传语（多个时以 ' / ' 拼接） */
  taglines?: string;
  /** 可选：媒体容器（如 mp4 / mkv） */
  container?: string;
  /** 可选：视频编码（如 h264 / hevc） */
  videoCodec?: string;
  /** 可选：音频编码（如 aac / ac3） */
  audioCodec?: string;
  /** 可选：总码率（bps） */
  bitrate?: number;
  /** 可选：视频宽度（像素） */
  width?: number;
  /** 可选：视频高度（像素） */
  height?: number;
  /** 可选：合集（BoxSet）Id */
  collectionId?: string;
  /** 可选：全部可用播放版本（多版本媒体） */
  versions?: MediaVersion[];
  /** 可选：用户选择的版本 Id（未指定时使用第一个） */
  selectedVersionId?: string;
}

/** 外挂字幕源（本地文件 / 远端字幕下载地址） */
export interface SubtitleSource {
  /** 展示名称（如文件名去扩展名、Jellyfin DisplayTitle） */
  label: string;
  /** local：本地文件路径；remote：远端 URL */
  kind: string;
  /** 本地绝对路径或远端 URL */
  url: string;
  /** 远端下载所需请求头（WebDAV Basic 等；无鉴权则为空对象） */
  headers: Record<string, string>;
  /** 字幕 MIME 类型 */
  mime: string;
  /** 语言代码（zh/en/ja 等，未知为空串） */
  language: string;
}

/** Jellyfin Trickplay 预览图元数据（雪碧图切片） */
export interface TrickplayInfo {
  /** 单张缩略图宽度（像素） */
  width: number;
  /** 单张缩略图高度（像素） */
  height: number;
  /** 雪碧图每行缩略图数量 */
  tileWidth: number;
  /** 雪碧图每列缩略图数量 */
  tileHeight: number;
  /** 缩略图总数 */
  thumbnailCount: number;
  /** 相邻缩略图时间间隔（毫秒） */
  intervalMs: number;
  /** 雪碧图 URL 前缀（末尾含 /，拼接 tileIndex.jpg） */
  tileUrlPrefix: string;
  /** 雪碧图查询参数（mediaSourceId；Jellyfin 12 需通过 Authorization 头鉴权） */
  tileQuery: string;
}

export interface PlaybackResource {
  /** local：本地文件路径；remote：网络 URL */
  kind: string;
  url: string;
  title: string;
  headers: Record<string, string>;
  /** 续播位置（毫秒） */
  startPositionMs?: number;
  /** 来源 Id（用于进度回传等） */
  sourceId?: string;
  /** 数据源内部条目 Id（用于进度回传等） */
  itemId?: string;
  /** 副标题（剧集信息等） */
  subTitle?: string;
  /** 可选：同目录外挂字幕相对路径 */
  subtitles?: string[];
  /** 可选：解析后的外挂字幕源列表（播放器用于挂载与切换） */
  subtitleSources?: SubtitleSource[];
  /** 可选：条目类型（movie/series/episode/audio/video 等） */
  itemType?: string;
  /** 可选：所属剧集（用于自动下一集） */
  seriesId?: string;
  /** 可选：所属剧集名称 */
  seriesName?: string;
  /** 可选：季号 / 集号 */
  seasonNumber?: number;
  episodeNumber?: number;
  /** 可选：是否为纯音频流 */
  isAudio?: boolean;
  /** 可选：媒体分段（片头/片尾等，用于跳过） */
  segments?: MediaSegment[];
  /** 可选：全部可用播放版本 */
  versions?: MediaVersion[];
  /** 可选：当前播放版本 Id */
  currentVersionId?: string;
  /** 可选：Jellyfin Trickplay 预览缩略图信息 */
  trickplay?: TrickplayInfo;
}

/** 列表查询选项（排序 / 筛选 / 分页，由数据源按需支持） */
export interface ListOptions {
  /** 排序字段：SortName / DateCreated / ProductionYear / CommunityRating / Runtime / Random 等 */
  sortBy?: string;
  /** Ascending / Descending */
  sortOrder?: string;
  /** 条目类型过滤（逗号分隔，如 Movie,Series,Episode,Audio） */
  itemTypes?: string;
  /** 是否递归查询整个媒体库（Jellyfin 媒体库全量浏览） */
  recursive?: boolean;
  /** 题材过滤（逗号分隔） */
  genres?: string;
  /** 年份过滤（逗号分隔） */
  years?: string;
  /** Jellyfin Filters 参数：IsUnplayed / IsPlayed / IsFavorite 等 */
  filters?: string;
  /** 最低社区评分 */
  minCommunityRating?: number;
  /** 分页起始下标 */
  startIndex?: number;
  /** 分页数量 */
  limit?: number;
  /** 搜索关键词 */
  searchTerm?: string;
}

/** 媒体库可用的筛选项 */
export interface LibraryFacets {
  genres: string[];
  years: number[];
}

export interface MediaProvider {
  readonly type: SourceType;
  list(source: SourceConfig, path: string, options?: ListOptions): Promise<MediaItem[]>;
  resolve(source: SourceConfig, item: MediaItem): Promise<PlaybackResource>;
  /** 可选：回传播放进度（Jellyfin 用于续播/继续观看） */
  reportProgress?(source: SourceConfig, itemId: string, positionMs: number, durationMs: number,
    paused: boolean): Promise<void>;
  /** 可选：切换收藏状态，返回切换后的状态 */
  toggleFavorite?(source: SourceConfig, itemId: string, current: boolean): Promise<boolean>;
  /** 可选：获取单条目详情（含简介、类型、评分等完整字段） */
  getItem?(source: SourceConfig, itemId: string): Promise<MediaItem>;
  /** 可选：获取相似推荐列表（失败/不支持返回空数组） */
  getSimilar?(source: SourceConfig, itemId: string): Promise<MediaItem[]>;
  /** 可选：获取指定父项的子项（合集/BoxSet 内容等；失败/不支持返回空数组） */
  getChildren?(source: SourceConfig, parentId: string): Promise<MediaItem[]>;
  /** 可选：获取媒体库可用筛选项（题材 / 年份等） */
  getLibraryFacets?(source: SourceConfig, parentId: string): Promise<LibraryFacets>;
  /** 可选：删除本地/可管理的数据项（文件或目录） */
  deleteItem?(source: SourceConfig, item: MediaItem): Promise<void>;
}

const VIDEO_EXT: string[] = [
  '.mp4', '.mkv', '.mov', '.avi', '.ts', '.m2ts', '.webm',
  '.flv', '.wmv', '.m4v', '.3gp', '.rmvb', '.mpg', '.mpeg'
];

export function isVideoFile(name: string): boolean {
  const lower = name.toLowerCase();
  for (const ext of VIDEO_EXT) {
    if (lower.endsWith(ext)) {
      return true;
    }
  }
  return false;
}

export function formatSize(bytes: number): string {
  if (bytes <= 0) {
    return '未知大小';
  }
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }
  return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`;
}

/** 毫秒 -> 00:00 / 1:02:03 */
export function formatDuration(ms: number): string {
  if (ms <= 0 || isNaN(ms)) {
    return '00:00';
  }
  const total = Math.floor(ms / 1000);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  const mm = h > 0 ? (m < 10 ? `0${m}` : `${m}`) : `${m}`;
  const ss = s < 10 ? `0${s}` : `${s}`;
  if (h > 0) {
    return `${h}:${mm}:${ss}`;
  }
  return `${mm}:${ss}`;
}
