/**
 * WebDAV 对等媒体库数据模型与本地缓存结构。
 * 注意：所有相对路径均为「相对于 WebDAV 服务器 baseUrl」的规范化路径（无首尾 '/'），
 * 索引/状态文件中不保存任何用户名密码。
 */

export enum WebDavLibraryType {
  AUTO = 'auto',
  MOVIES = 'movies',
  SERIES = 'series',
  FOLDER = 'folder'
}

export function parseLibraryType(raw: string): WebDavLibraryType {
  const v = raw.trim().toLowerCase();
  if (v === 'movies' || v === 'movie') {
    return WebDavLibraryType.MOVIES;
  }
  if (v === 'series' || v === 'tvshows' || v === 'tvshow' || v === 'tv') {
    return WebDavLibraryType.SERIES;
  }
  if (v === 'folder' || v === 'folders') {
    return WebDavLibraryType.FOLDER;
  }
  return WebDavLibraryType.AUTO;
}

export function libraryTypeLabel(t: WebDavLibraryType): string {
  if (t === WebDavLibraryType.MOVIES) {
    return '电影库';
  }
  if (t === WebDavLibraryType.SERIES) {
    return '剧集库';
  }
  if (t === WebDavLibraryType.FOLDER) {
    return '文件夹';
  }
  return '自动识别';
}

/** 单个目录媒体库配置 */
export interface WebDavLibraryConfig {
  id: string;
  name: string;
  /** 相对服务器根的目录路径，根目录为空串 */
  path: string;
  type: WebDavLibraryType;
}

/** PROPFIND 返回的目录子项 */
export interface WebDavEntry {
  name: string;
  /** 服务端相对路径（相对于 baseUrl，无首 '/'） */
  path: string;
  isDir: boolean;
  size: number;
  modified: number;
  etag: string;
}

export interface WebDavExternalSubtitle {
  name: string;
  path: string;
}

export interface WebDavIndexedMovie {
  id: string;
  libraryId: string;
  title: string;
  originalTitle: string;
  sortTitle: string;
  year: number;
  rating: number;
  plot: string;
  runtimeMinutes: number;
  genres: string[];
  actors: string[];
  relativePath: string;
  directoryPath: string;
  posterPath: string;
  backdropPath: string;
  sizeBytes: number;
  lastModified: number;
  addedAt: number;
  metadataSource: string;
  subtitles: WebDavExternalSubtitle[];
}

export interface WebDavIndexedEpisode {
  id: string;
  seriesId: string;
  libraryId: string;
  seasonNumber: number;
  episodeNumber: number;
  title: string;
  plot: string;
  aired: string;
  runtimeMinutes: number;
  rating: number;
  relativePath: string;
  directoryPath: string;
  thumbPath: string;
  sizeBytes: number;
  lastModified: number;
  metadataSource: string;
  subtitles: WebDavExternalSubtitle[];
}

export interface WebDavIndexedSeason {
  seasonNumber: number;
  title: string;
  plot: string;
  posterPath: string;
  episodes: WebDavIndexedEpisode[];
}

export interface WebDavIndexedSeries {
  id: string;
  libraryId: string;
  title: string;
  originalTitle: string;
  sortTitle: string;
  year: number;
  rating: number;
  plot: string;
  genres: string[];
  actors: string[];
  directoryPath: string;
  posterPath: string;
  backdropPath: string;
  lastModified: number;
  addedAt: number;
  metadataSource: string;
  seasons: WebDavIndexedSeason[];
}

/** 目录快照：用于增量扫描判断目录是否变化 */
export interface WebDavDirSnapshot {
  path: string;
  etag: string;
  lastModified: number;
  childSignature: string;
}

export interface WebDavLibraryIndex {
  libraryId: string;
  libraryPath: string;
  scannedAt: number;
  movies: WebDavIndexedMovie[];
  series: WebDavIndexedSeries[];
  snapshots: WebDavDirSnapshot[];
}

/** 持久化缓存：${filesDir}/webdav_cache/<sourceId>.json */
export interface WebDavCacheFile {
  version: number;
  sourceId: string;
  autoDetected: boolean;
  detectedAt: number;
  libraries: WebDavLibraryConfig[];
  indexes: WebDavLibraryIndex[];
}

/** 本地收藏/播放进度状态（与索引分文件存储） */
export interface WebDavUserState {
  itemId: string;
  relativePath: string;
  title: string;
  positionMs: number;
  durationMs: number;
  played: boolean;
  favorite: boolean;
  lastPlayedAt: number;
  itemType: string;
}

/** 持久化状态：${filesDir}/webdav_cache/<sourceId>.state.json */
export interface WebDavStateFile {
  version: number;
  sourceId: string;
  states: WebDavUserState[];
}

export function defaultCacheFile(sourceId: string): WebDavCacheFile {
  return {
    version: 1,
    sourceId: sourceId,
    autoDetected: false,
    detectedAt: 0,
    libraries: [],
    indexes: []
  };
}

export function defaultStateFile(sourceId: string): WebDavStateFile {
  return {
    version: 1,
    sourceId: sourceId,
    states: []
  };
}
