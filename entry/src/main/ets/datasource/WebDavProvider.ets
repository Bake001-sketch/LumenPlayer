import {
  ListOptions,
  MediaItem,
  MediaProvider,
  PlaybackResource,
  SourceConfig,
  SourceLibraryConfig,
  SourceType,
  SubtitleSource
} from '../model/MediaModels';
import {
  guessSubtitleLanguage,
  subtitleExtOf,
  subtitleMimeForExt,
  subtitleStemOf
} from '../player/SubtitleUtil';
import {
  WebDavEntry,
  WebDavIndexedEpisode,
  WebDavIndexedMovie,
  WebDavIndexedSeason,
  WebDavIndexedSeries,
  WebDavLibraryConfig,
  WebDavLibraryIndex,
  WebDavLibraryType,
  WebDavUserState,
  parseLibraryType
} from './webdav/LibraryModels';
import { WebDavClient } from './webdav/WebDavClient';
import { MetadataStore } from './webdav/MetadataStore';
import { MediaScanner } from './webdav/MediaScanner';
import {
  parseEpisodeFromFilename,
  parseSeasonNumberFromFolder
} from './webdav/NfoParser';
import {
  decodeRelPath,
  encodeRelPath,
  isNfoName,
  isNoiseName,
  isVideoName,
  libraryIdForPath,
  normalizeRelPath,
  pad2,
  safeDecodeUri
} from './webdav/WebDavUtil';

interface TimedItem {
  time: number;
  item: MediaItem;
}

/**
 * WebDAV 数据源（对等媒体库版）：
 * - 根目录 ""：自动探测/读取配置的媒体库入口（虚拟目录 lib:<encodedPath>）；
 *   若未探测到任何媒体库则退回传统原始目录浏览（完全兼容已有用法）。
 * - 虚拟路径协议：
 *   lib:<encPath>                 媒体库首页（分类入口；folder 类型直接列目录）
 *   lib:<encPath>:movies          全部电影
 *   lib:<encPath>:series          全部剧集
 *   lib:<encPath>:recent          最近添加
 *   lib:<encPath>:favorites       本地收藏
 *   lib:<encPath>:resume          继续观看（本地进度）
 *   lib:<encPath>:search:<q>      标题/简介搜索
 *   lib:<encPath>:browse          原始文件夹浏览
 *   show:<encSeriesPath>          剧集 → 季列表
 *   season:<encSeriesPath>:<n>    季 → 单集列表（可直接播放）
 *   dir:<encPath>                 原始目录浏览（媒体库存在时仍可浏览全部文件）
 * 其中 <encPath> = encodeURIComponent('/' + 规范化相对路径)，不含 ':'。
 * - 可播放条目 path 始终为真实 WebDAV 相对路径，resolve 返回直连 URL + Basic 头。
 */
export class WebDavProvider implements MediaProvider {
  readonly type: SourceType = SourceType.WEBDAV;

  private client: WebDavClient = new WebDavClient();

  // ---------------------------------------------------------------------------
  // 媒体库配置 API（供集成/测试代码直接调用，UI 无需改动即可自动探测）
  // ---------------------------------------------------------------------------

  /** 覆盖配置来源的媒体库列表 */
  async configureLibraries(source: SourceConfig, configs: SourceLibraryConfig[]): Promise<void> {
    const cache = MetadataStore.loadCache(source.id);
    const libs: WebDavLibraryConfig[] = [];
    for (const c of configs) {
      const p = normalizeRelPath(c.path);
      let name = c.name.trim();
      if (name.length === 0) {
        name = p.length > 0 ? p.substring(p.lastIndexOf('/') + 1) : this.fallbackLibName(source);
      }
      const type = parseLibraryType(c.type ? c.type : 'auto');
      libs.push({ id: libraryIdForPath(p), name: name, path: p, type: type });
    }
    cache.libraries = libs;
    cache.autoDetected = false;
    cache.detectedAt = Date.now();
    MetadataStore.saveCache(source.id, cache);
  }

  /** 追加或更新一个目录媒体库 */
  async addLibrary(source: SourceConfig, name: string, path: string,
    type: string): Promise<WebDavLibraryConfig> {
    const cache = MetadataStore.loadCache(source.id);
    const p = normalizeRelPath(path);
    const t = parseLibraryType(type);
    let finalName = name.trim();
    if (finalName.length === 0) {
      finalName = p.length > 0 ? p.substring(p.lastIndexOf('/') + 1) : this.fallbackLibName(source);
    }
    const existing = cache.libraries.find((l: WebDavLibraryConfig) => l.path === p);
    if (existing) {
      existing.name = finalName;
      existing.type = t;
      cache.autoDetected = false;
      cache.detectedAt = Date.now();
      MetadataStore.saveCache(source.id, cache);
      return existing;
    }
    const created: WebDavLibraryConfig = {
      id: libraryIdForPath(p),
      name: finalName,
      path: p,
      type: t
    };
    cache.libraries.push(created);
    cache.autoDetected = false;
    cache.detectedAt = Date.now();
    MetadataStore.saveCache(source.id, cache);
    return created;
  }

  /** 清空配置与自动探测结果，下次列出根目录时重新自动探测 */
  async resetLibraries(source: SourceConfig): Promise<void> {
    const cache = MetadataStore.loadCache(source.id);
    cache.libraries = [];
    cache.autoDetected = false;
    cache.detectedAt = 0;
    MetadataStore.saveCache(source.id, cache);
  }

  private fallbackLibName(source: SourceConfig): string {
    const trimmed = source.name.trim();
    return trimmed.length > 0 ? trimmed : '媒体库';
  }

  // ---------------------------------------------------------------------------
  // 列表入口
  // ---------------------------------------------------------------------------

  async list(source: SourceConfig, path: string, options?: ListOptions): Promise<MediaItem[]> {
    const p = path ? path : '';
    if (p.length === 0) {
      return this.listRoot(source);
    }
    if (p.startsWith('dir:')) {
      return this.listDir(source, decodeRelPath(p.substring(4)));
    }
    if (p.startsWith('lib:')) {
      return this.listLibrary(source, p);
    }
    if (p.startsWith('show:')) {
      return this.listShow(source, decodeRelPath(p.substring(5)));
    }
    if (p.startsWith('season:')) {
      return this.listSeason(source, p);
    }
    return this.listRawLegacy(source, p);
  }

  // ---------------------------------------------------------------------------
  // 根目录：媒体库入口 / 自动探测 / 兼容原始浏览
  // ---------------------------------------------------------------------------

  private async listRoot(source: SourceConfig): Promise<MediaItem[]> {
    const cache = MetadataStore.loadCache(source.id);
    let libs: WebDavLibraryConfig[] = [];
    if (source.libraries && source.libraries.length > 0) {
      libs = this.mapSourceLibraries(source, source.libraries);
      if (!this.sameLibraries(cache.libraries, libs)) {
        cache.libraries = libs;
        cache.autoDetected = false;
        cache.detectedAt = Date.now();
        MetadataStore.saveCache(source.id, cache);
      }
    } else if (cache.libraries && cache.libraries.length > 0) {
      libs = cache.libraries;
    } else {
      const detected = await this.detectLibraries(source);
      if (detected.length > 0) {
        cache.libraries = detected;
        cache.autoDetected = true;
        cache.detectedAt = Date.now();
        MetadataStore.saveCache(source.id, cache);
        libs = detected;
      }
    }

    if (libs.length === 0) {
      // 未探测到媒体库：保持传统直接列目录行为
      return this.listRawLegacy(source, '');
    }

    const items: MediaItem[] = [];
    for (const lib of libs) {
      items.push({
        id: lib.id,
        name: lib.name,
        path: `lib:${encodeRelPath(lib.path)}`,
        isDir: true,
        size: 0,
        mimeType: '',
        modified: cache.detectedAt,
        itemType: 'library'
      });
    }
    items.push({
      id: 'webdav:all-files',
      name: '浏览全部文件',
      path: `dir:${encodeRelPath('')}`,
      isDir: true,
      size: 0,
      mimeType: '',
      modified: cache.detectedAt,
      itemType: 'folder'
    });
    return items;
  }

  private mapSourceLibraries(source: SourceConfig, configs: SourceLibraryConfig[]): WebDavLibraryConfig[] {
    const libs: WebDavLibraryConfig[] = [];
    for (const c of configs) {
      const p = normalizeRelPath(c.path);
      let name = c.name.trim();
      if (name.length === 0) {
        name = p.length > 0 ? p.substring(p.lastIndexOf('/') + 1) : this.fallbackLibName(source);
      }
      const type = parseLibraryType(c.type ? c.type : 'auto');
      libs.push({ id: libraryIdForPath(p), name: name, path: p, type: type });
    }
    return libs;
  }

  private sameLibraries(a: WebDavLibraryConfig[], b: WebDavLibraryConfig[]): boolean {
    if (a.length !== b.length) {
      return false;
    }
    for (let i = 0; i < a.length; i++) {
      if (a[i].path !== b[i].path || a[i].name !== b[i].name || a[i].type !== b[i].type) {
        return false;
      }
    }
    return true;
  }

  private async detectLibraries(source: SourceConfig): Promise<WebDavLibraryConfig[]> {
    let rootEntries: WebDavEntry[] = [];
    try {
      rootEntries = await this.client.propfind(source, '');
    } catch (e) {
      // 探测失败交由后续原始列表抛出真实网络错误
      return [];
    }
    const root = rootEntries.filter((e: WebDavEntry) => !isNoiseName(e.name));
    const rootVideos = root.filter((e: WebDavEntry) => !e.isDir && isVideoName(e.name));
    const rootNfos = root.filter((e: WebDavEntry) => !e.isDir && isNfoName(e.name));
    const rootSeasonDirs = root.filter((e: WebDavEntry) =>
      e.isDir && parseSeasonNumberFromFolder(e.name) >= 0);
    const subDirs = root.filter((e: WebDavEntry) => e.isDir);

    if (rootVideos.length > 0 || rootNfos.length > 0 || rootSeasonDirs.length > 0) {
      return [{
        id: libraryIdForPath(''),
        name: this.fallbackLibName(source),
        path: '',
        type: this.classifyEntries(root, true)
      }];
    }

    const dirs = subDirs.slice(0, 20);
    if (dirs.length === 0) {
      return [];
    }
    const slots: WebDavLibraryConfig[] = [];
    for (let i = 0; i < dirs.length; i++) {
      slots.push({ id: '', name: '', path: '', type: WebDavLibraryType.AUTO });
    }
    let next = 0;
    const worker = async (): Promise<void> => {
      while (next < dirs.length) {
        const idx = next;
        next++;
        const config = await this.probeSubdir(source, dirs[idx]);
        if (config) {
          slots[idx] = config;
        }
      }
    };
    const workers: Promise<void>[] = [];
    const workerCount = dirs.length < 4 ? dirs.length : 4;
    for (let i = 0; i < workerCount; i++) {
      workers.push(worker());
    }
    await Promise.all(workers);
    const candidates: WebDavLibraryConfig[] = [];
    for (const c of slots) {
      if (c.id.length > 0) {
        candidates.push(c);
      }
    }
    return candidates;
  }

  private classifyEntries(entries: WebDavEntry[], isRoot: boolean): WebDavLibraryType {
    const hasTvNfo = entries.some((e: WebDavEntry) => !e.isDir && e.name.toLowerCase() === 'tvshow.nfo');
    const hasSeasonDir = entries.some((e: WebDavEntry) =>
      e.isDir && parseSeasonNumberFromFolder(e.name) >= 0);
    const videos = entries.filter((e: WebDavEntry) => !e.isDir && isVideoName(e.name));
    let epCount = 0;
    for (const v of videos) {
      if (parseEpisodeFromFilename(v.name).hasEpisode) {
        epCount++;
      }
    }
    if (hasTvNfo || hasSeasonDir || (videos.length >= 2 && epCount * 2 >= videos.length)) {
      return WebDavLibraryType.SERIES;
    }
    if (videos.length > 0) {
      if (isRoot && entries.some((e: WebDavEntry) => e.isDir)) {
        return WebDavLibraryType.AUTO;
      }
      return WebDavLibraryType.MOVIES;
    }
    if (entries.some((e: WebDavEntry) => !e.isDir && e.name.toLowerCase() === 'movie.nfo')) {
      return WebDavLibraryType.MOVIES;
    }
    return WebDavLibraryType.AUTO;
  }

  private async probeSubdir(source: SourceConfig, dir: WebDavEntry): Promise<WebDavLibraryConfig | undefined> {
    let entries: WebDavEntry[] = [];
    try {
      const raw = await this.client.propfind(source, dir.path);
      entries = raw.filter((e: WebDavEntry) => !isNoiseName(e.name));
    } catch (e) {
      return undefined;
    }
    const hasDirectMedia = entries.some((e: WebDavEntry) =>
      (!e.isDir && (isVideoName(e.name) || isNfoName(e.name))) ||
      (e.isDir && parseSeasonNumberFromFolder(e.name) >= 0));
    if (hasDirectMedia) {
      return {
        id: libraryIdForPath(dir.path),
        name: dir.name,
        path: normalizeRelPath(dir.path),
        type: this.classifyEntries(entries, false)
      };
    }
    const childDirs = entries.filter((e: WebDavEntry) => e.isDir).slice(0, 3);
    for (const child of childDirs) {
      try {
        const rawChild = await this.client.propfind(source, child.path);
        const childEntries = rawChild.filter((e: WebDavEntry) => !isNoiseName(e.name));
        const childHasMedia = childEntries.some((e: WebDavEntry) =>
          (!e.isDir && (isVideoName(e.name) || isNfoName(e.name))) ||
          (e.isDir && parseSeasonNumberFromFolder(e.name) >= 0));
        if (childHasMedia) {
          return {
            id: libraryIdForPath(dir.path),
            name: dir.name,
            path: normalizeRelPath(dir.path),
            type: WebDavLibraryType.AUTO
          };
        }
      } catch (e) {
        // 单个子目录探测失败不影响其他候选
      }
    }
    return undefined;
  }

  // ---------------------------------------------------------------------------
  // 媒体库浏览
  // ---------------------------------------------------------------------------

  private async listLibrary(source: SourceConfig, virtualPath: string): Promise<MediaItem[]> {
    const rest = virtualPath.substring(4);
    const sep = rest.indexOf(':');
    let token = rest;
    let view = '';
    if (sep >= 0) {
      token = rest.substring(0, sep);
      view = rest.substring(sep + 1);
    }
    const libPath = decodeRelPath(token);
    const cache = MetadataStore.loadCache(source.id);
    let config: WebDavLibraryConfig | undefined =
      cache.libraries.find((l: WebDavLibraryConfig) => l.path === libPath);
    if (!config) {
      // 支持直接通过 lib:<encPath> 访问未配置目录（代码级配置入口）
      const segs = libPath.split('/');
      const lastSeg = segs.length > 0 ? segs[segs.length - 1] : '';
      const created: WebDavLibraryConfig = {
        id: libraryIdForPath(libPath),
        name: lastSeg.length > 0 ? lastSeg : this.fallbackLibName(source),
        path: libPath,
        type: WebDavLibraryType.AUTO
      };
      cache.libraries.push(created);
      MetadataStore.saveCache(source.id, cache);
      config = created;
    }
    const cfg: WebDavLibraryConfig = config;

    if (cfg.type === WebDavLibraryType.FOLDER) {
      return this.listDir(source, cfg.path);
    }

    let idx: WebDavLibraryIndex | undefined =
      cache.indexes.find((i: WebDavLibraryIndex) => i.libraryPath === cfg.path);
    if (view.length === 0 || !idx) {
      idx = await this.scanAndSave(source, cfg, idx);
    }
    const index: WebDavLibraryIndex = idx;
    const states = MetadataStore.loadState(source.id);

    if (view.length === 0) {
      return this.buildLibraryHome(source, cfg, index, states);
    }
    if (view === 'movies') {
      return index.movies.map((m: WebDavIndexedMovie) =>
        this.movieToItem(source, m, this.findState(states, m.id)));
    }
    if (view === 'series') {
      return index.series.map((s: WebDavIndexedSeries) =>
        this.seriesToItem(source, s, this.findState(states, s.id)));
    }
    if (view === 'recent') {
      return this.buildRecent(source, index, states);
    }
    if (view === 'favorites') {
      return this.buildFavorites(source, index, states);
    }
    if (view === 'resume') {
      return this.buildResume(source, index, states);
    }
    if (view === 'browse') {
      return this.listDir(source, cfg.path);
    }
    if (view.startsWith('search:')) {
      const q = safeDecodeUri(view.substring(7)).trim();
      return this.buildSearch(source, index, states, q);
    }
    return this.buildLibraryHome(source, cfg, index, states);
  }

  private async scanAndSave(source: SourceConfig, config: WebDavLibraryConfig,
    prev: WebDavLibraryIndex | undefined): Promise<WebDavLibraryIndex> {
    const scanner = new MediaScanner(this.client, source, config, prev);
    const index = await scanner.scan();
    const cache = MetadataStore.loadCache(source.id);
    let replaced = false;
    for (let i = 0; i < cache.indexes.length; i++) {
      if (cache.indexes[i].libraryPath === config.path) {
        cache.indexes[i] = index;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      cache.indexes.push(index);
    }
    MetadataStore.saveCache(source.id, cache);
    return index;
  }

  private buildLibraryHome(source: SourceConfig, config: WebDavLibraryConfig,
    index: WebDavLibraryIndex, states: WebDavUserState[]): MediaItem[] {
    const token = encodeRelPath(config.path);
    const base = `lib:${token}`;
    const items: MediaItem[] = [];
    if (index.movies.length > 0) {
      items.push(this.virtualFolder(`${base}:movies`, '全部电影'));
    }
    if (index.series.length > 0) {
      items.push(this.virtualFolder(`${base}:series`, '全部剧集'));
    }
    if (index.movies.length + index.series.length > 0) {
      items.push(this.virtualFolder(`${base}:recent`, '最近添加'));
    }
    if (this.hasResumeStates(states)) {
      items.push(this.virtualFolder(`${base}:resume`, '继续观看'));
    }
    if (this.hasFavoriteStates(states)) {
      items.push(this.virtualFolder(`${base}:favorites`, '我的收藏'));
    }
    items.push(this.virtualFolder(`dir:${encodeRelPath(config.path)}`, '浏览文件夹'));
    return items;
  }

  private virtualFolder(path: string, name: string): MediaItem {
    return {
      id: path,
      name: name,
      path: path,
      isDir: true,
      size: 0,
      mimeType: '',
      modified: 0,
      itemType: 'folder'
    };
  }

  private hasResumeStates(states: WebDavUserState[]): boolean {
    return states.some((s: WebDavUserState) => !s.played && s.positionMs > 0);
  }

  private hasFavoriteStates(states: WebDavUserState[]): boolean {
    return states.some((s: WebDavUserState) => s.favorite);
  }

  private buildRecent(source: SourceConfig, index: WebDavLibraryIndex,
    states: WebDavUserState[]): MediaItem[] {
    const entries: TimedItem[] = [];
    for (const m of index.movies) {
      entries.push({
        time: m.addedAt,
        item: this.movieToItem(source, m, this.findState(states, m.id))
      });
    }
    for (const s of index.series) {
      entries.push({
        time: s.addedAt,
        item: this.seriesToItem(source, s, this.findState(states, s.id))
      });
    }
    entries.sort((a: TimedItem, b: TimedItem) => b.time - a.time);
    const items: MediaItem[] = [];
    for (let i = 0; i < entries.length && i < 50; i++) {
      items.push(entries[i].item);
    }
    return items;
  }

  private buildFavorites(source: SourceConfig, index: WebDavLibraryIndex,
    states: WebDavUserState[]): MediaItem[] {
    const items: MediaItem[] = [];
    for (const m of index.movies) {
      const st = this.findState(states, m.id);
      if (st && st.favorite) {
        items.push(this.movieToItem(source, m, st));
      }
    }
    for (const s of index.series) {
      const st = this.findState(states, s.id);
      if (st && st.favorite) {
        items.push(this.seriesToItem(source, s, st));
      }
      for (const season of s.seasons) {
        for (const ep of season.episodes) {
          const epSt = this.findState(states, ep.id);
          if (epSt && epSt.favorite) {
            items.push(this.episodeToItem(source, ep, s, epSt));
          }
        }
      }
    }
    return items;
  }

  private buildResume(source: SourceConfig, index: WebDavLibraryIndex,
    states: WebDavUserState[]): MediaItem[] {
    const entries: TimedItem[] = [];
    for (const m of index.movies) {
      const st = this.findState(states, m.id);
      if (st && !st.played && st.positionMs > 0) {
        entries.push({ time: st.lastPlayedAt, item: this.movieToItem(source, m, st) });
      }
    }
    for (const s of index.series) {
      for (const season of s.seasons) {
        for (const ep of season.episodes) {
          const st = this.findState(states, ep.id);
          if (st && !st.played && st.positionMs > 0) {
            entries.push({ time: st.lastPlayedAt, item: this.episodeToItem(source, ep, s, st) });
          }
        }
      }
    }
    entries.sort((a: TimedItem, b: TimedItem) => b.time - a.time);
    const items: MediaItem[] = [];
    for (let i = 0; i < entries.length && i < 50; i++) {
      items.push(entries[i].item);
    }
    return items;
  }

  private buildSearch(source: SourceConfig, index: WebDavLibraryIndex, states: WebDavUserState[],
    q: string): MediaItem[] {
    if (q.length === 0) {
      return [];
    }
    const lower = q.toLowerCase();
    const items: MediaItem[] = [];
    for (const m of index.movies) {
      const hay = `${m.title}\n${m.originalTitle}\n${m.plot}`.toLowerCase();
      if (hay.indexOf(lower) >= 0) {
        items.push(this.movieToItem(source, m, this.findState(states, m.id)));
      }
    }
    for (const s of index.series) {
      const hay = `${s.title}\n${s.originalTitle}\n${s.plot}`.toLowerCase();
      if (hay.indexOf(lower) >= 0) {
        items.push(this.seriesToItem(source, s, this.findState(states, s.id)));
      }
    }
    return items.slice(0, 100);
  }

  private async findSeries(source: SourceConfig, seriesDir: string): Promise<WebDavIndexedSeries | undefined> {
    const dir = normalizeRelPath(seriesDir);
    const cache = MetadataStore.loadCache(source.id);
    for (const idx of cache.indexes) {
      const found = idx.series.find((s: WebDavIndexedSeries) => s.directoryPath === dir);
      if (found) {
        return found;
      }
    }
    for (const lib of cache.libraries) {
      if (lib.type === WebDavLibraryType.FOLDER) {
        continue;
      }
      let idx: WebDavLibraryIndex | undefined =
        cache.indexes.find((i: WebDavLibraryIndex) => i.libraryPath === lib.path);
      if (!idx) {
        try {
          idx = await this.scanAndSave(source, lib, undefined);
        } catch (e) {
          idx = undefined;
        }
      }
      if (idx) {
        const found = idx.series.find((s: WebDavIndexedSeries) => s.directoryPath === dir);
        if (found) {
          return found;
        }
      }
    }
    return undefined;
  }

  private async listShow(source: SourceConfig, seriesDir: string): Promise<MediaItem[]> {
    const series = await this.findSeries(source, seriesDir);
    if (!series) {
      return [];
    }
    const token = encodeRelPath(series.directoryPath);
    const items: MediaItem[] = [];
    for (const season of series.seasons) {
      const seasonPath = `season:${token}:${season.seasonNumber}`;
      let seasonName = season.title;
      if (seasonName.length === 0 || /^Season\s+\d+$/i.test(seasonName)) {
        seasonName = season.seasonNumber === 0 ? '特典' : `第 ${season.seasonNumber} 季`;
      }
      const item: MediaItem = {
        id: `webdav:season:${token}:${season.seasonNumber}`,
        name: seasonName,
        path: seasonPath,
        isDir: true,
        size: 0,
        mimeType: '',
        modified: series.lastModified,
        itemType: 'season'
      };
      const posterPath = season.posterPath.length > 0 ? season.posterPath : series.posterPath;
      if (posterPath.length > 0) {
        item.poster = this.client.imageUrl(source, posterPath);
      }
      if (series.backdropPath.length > 0) {
        item.backdrop = this.client.imageUrl(source, series.backdropPath);
      }
      if (season.plot.length > 0) {
        item.overview = season.plot;
      }
      items.push(item);
    }
    return items;
  }

  private async listSeason(source: SourceConfig, virtualPath: string): Promise<MediaItem[]> {
    const rest = virtualPath.substring(7);
    const sep = rest.lastIndexOf(':');
    if (sep < 0) {
      return [];
    }
    const seriesDir = decodeRelPath(rest.substring(0, sep));
    const seasonNum = parseInt(rest.substring(sep + 1), 10);
    const series = await this.findSeries(source, seriesDir);
    if (!series || isNaN(seasonNum)) {
      return [];
    }
    const season: WebDavIndexedSeason | undefined =
      series.seasons.find((s: WebDavIndexedSeason) => s.seasonNumber === seasonNum);
    if (!season) {
      return [];
    }
    const states = MetadataStore.loadState(source.id);
    const items: MediaItem[] = [];
    for (const ep of season.episodes) {
      items.push(this.episodeToItem(source, ep, series, this.findState(states, ep.id)));
    }
    return items;
  }

  // ---------------------------------------------------------------------------
  // 目录直览
  // ---------------------------------------------------------------------------

  /** 虚拟原始目录浏览：dir:<encPath> */
  private async listDir(source: SourceConfig, relPath: string): Promise<MediaItem[]> {
    const dir = normalizeRelPath(relPath);
    const entries = await this.client.propfind(source, dir);
    const states = MetadataStore.loadState(source.id);
    const items: MediaItem[] = [];
    for (const e of entries) {
      if (isNoiseName(e.name)) {
        continue;
      }
      if (e.isDir) {
        const p = `dir:${encodeRelPath(e.path)}`;
        items.push({
          id: p,
          name: e.name,
          path: p,
          isDir: true,
          size: 0,
          mimeType: '',
          modified: e.modified,
          itemType: 'folder'
        });
      } else if (isVideoName(e.name)) {
        const item: MediaItem = {
          id: e.path,
          name: e.name,
          path: e.path,
          isDir: false,
          size: e.size,
          mimeType: '',
          modified: e.modified,
          itemType: 'video'
        };
        this.applyState(item, this.findState(states, e.path), 0);
        items.push(item);
      }
    }
    return items;
  }

  /** 传统原始目录浏览（未探测到媒体库时的默认行为，兼容已有浏览路径） */
  private async listRawLegacy(source: SourceConfig, path: string): Promise<MediaItem[]> {
    const dir = normalizeRelPath(path);
    const entries = await this.client.propfind(source, dir);
    const states = MetadataStore.loadState(source.id);
    const items: MediaItem[] = [];
    for (const e of entries) {
      if (isNoiseName(e.name)) {
        continue;
      }
      if (e.isDir) {
        items.push({
          id: e.path,
          name: e.name,
          path: e.path,
          isDir: true,
          size: 0,
          mimeType: '',
          modified: e.modified,
          itemType: 'folder'
        });
      } else if (isVideoName(e.name)) {
        const item: MediaItem = {
          id: e.path,
          name: e.name,
          path: e.path,
          isDir: false,
          size: e.size,
          mimeType: '',
          modified: e.modified,
          itemType: 'video'
        };
        this.applyState(item, this.findState(states, e.path), 0);
        items.push(item);
      }
    }
    return items;
  }

  // ---------------------------------------------------------------------------
  // 条目转换与本地状态
  // ---------------------------------------------------------------------------

  private buildSubTitle(year: number, rating: number): string {
    if (year > 0 && rating > 0) {
      return `${year} · ★${rating.toFixed(1)}`;
    }
    if (year > 0) {
      return `${year}`;
    }
    if (rating > 0) {
      return `★${rating.toFixed(1)}`;
    }
    return '';
  }

  private movieToItem(source: SourceConfig, m: WebDavIndexedMovie, state: WebDavUserState | undefined): MediaItem {
    const runtimeMs = m.runtimeMinutes > 0 ? m.runtimeMinutes * 60000 : 0;
    const item: MediaItem = {
      id: m.id,
      name: m.title,
      path: m.relativePath,
      isDir: false,
      size: m.sizeBytes,
      mimeType: '',
      modified: m.lastModified,
      itemType: 'movie'
    };
    if (m.posterPath.length > 0) {
      item.poster = this.client.imageUrl(source, m.posterPath);
    }
    if (m.backdropPath.length > 0) {
      item.backdrop = this.client.imageUrl(source, m.backdropPath);
    }
    if (m.plot.length > 0) {
      item.overview = m.plot;
    }
    if (runtimeMs > 0) {
      item.runtimeMs = runtimeMs;
    }
    const sub = this.buildSubTitle(m.year, m.rating);
    if (sub.length > 0) {
      item.subTitle = sub;
    }
    if (m.subtitles.length > 0) {
      item.subtitles = m.subtitles.map((s) => s.path);
    }
    this.applyState(item, state, runtimeMs);
    return item;
  }

  private seriesToItem(source: SourceConfig, s: WebDavIndexedSeries, state: WebDavUserState | undefined): MediaItem {
    const item: MediaItem = {
      id: s.id,
      name: s.title,
      path: `show:${encodeRelPath(s.directoryPath)}`,
      isDir: true,
      size: 0,
      mimeType: '',
      modified: s.lastModified,
      itemType: 'series'
    };
    if (s.posterPath.length > 0) {
      item.poster = this.client.imageUrl(source, s.posterPath);
    }
    if (s.backdropPath.length > 0) {
      item.backdrop = this.client.imageUrl(source, s.backdropPath);
    }
    if (s.plot.length > 0) {
      item.overview = s.plot;
    }
    const sub = this.buildSubTitle(s.year, s.rating);
    if (sub.length > 0) {
      item.subTitle = sub;
    }
    if (state && state.favorite) {
      item.favorite = true;
    }
    return item;
  }

  private episodeToItem(source: SourceConfig, ep: WebDavIndexedEpisode, series: WebDavIndexedSeries,
    state: WebDavUserState | undefined): MediaItem {
    const runtimeMs = ep.runtimeMinutes > 0 ? ep.runtimeMinutes * 60000 : 0;
    const code = `S${pad2(ep.seasonNumber)}E${pad2(ep.episodeNumber)}`;
    const item: MediaItem = {
      id: ep.id,
      name: ep.title.length > 0 ? ep.title : code,
      path: ep.relativePath,
      isDir: false,
      size: ep.sizeBytes,
      mimeType: '',
      modified: ep.lastModified,
      itemType: 'episode'
    };
    const posterPath = ep.thumbPath.length > 0 ? ep.thumbPath : series.posterPath;
    if (posterPath.length > 0) {
      item.poster = this.client.imageUrl(source, posterPath);
    }
    if (series.backdropPath.length > 0) {
      item.backdrop = this.client.imageUrl(source, series.backdropPath);
    }
    if (ep.plot.length > 0) {
      item.overview = ep.plot;
    }
    if (runtimeMs > 0) {
      item.runtimeMs = runtimeMs;
    }
    item.subTitle = series.title.length > 0 ? `${code} · ${series.title}` : code;
    if (ep.subtitles.length > 0) {
      item.subtitles = ep.subtitles.map((s) => s.path);
    }
    this.applyState(item, state, runtimeMs);
    return item;
  }

  private findState(states: WebDavUserState[], itemId: string): WebDavUserState | undefined {
    return states.find((s: WebDavUserState) => s.itemId === itemId);
  }

  private applyState(item: MediaItem, state: WebDavUserState | undefined, runtimeHintMs: number): void {
    if (!state) {
      return;
    }
    if (state.favorite) {
      item.favorite = true;
    }
    if (state.played) {
      item.playedPercent = 100;
      return;
    }
    if (state.positionMs > 0) {
      const dur = state.durationMs > 0 ? state.durationMs : runtimeHintMs;
      if (dur > 0) {
        let pct = Math.floor(state.positionMs / dur * 100);
        if (pct < 0) {
          pct = 0;
        }
        if (pct > 99) {
          pct = 99;
        }
        if (pct > 0) {
          item.playedPercent = pct;
        }
      }
      item.resumeMs = state.positionMs;
    }
  }

  private createState(itemId: string): WebDavUserState {
    let relativePath = '';
    if (!itemId.startsWith('webdav:')) {
      relativePath = itemId;
    }
    let title = '';
    if (relativePath.length > 0) {
      const slash = relativePath.lastIndexOf('/');
      title = slash >= 0 ? relativePath.substring(slash + 1) : relativePath;
    }
    return {
      itemId: itemId,
      relativePath: relativePath,
      title: title,
      positionMs: 0,
      durationMs: 0,
      played: false,
      favorite: false,
      lastPlayedAt: 0,
      itemType: ''
    };
  }

  // ---------------------------------------------------------------------------
  // 播放与进度回传
  // ---------------------------------------------------------------------------

  async resolve(source: SourceConfig, item: MediaItem): Promise<PlaybackResource> {
    const relPath = normalizeRelPath(item.path);
    const url = this.client.fullUrl(source, relPath);
    const headers = this.client.authHeaders(source);
    const itemId = item.id.startsWith('webdav:') ? item.id : item.path;

    let resumeMs = item.resumeMs !== undefined ? item.resumeMs : 0;
    if (resumeMs <= 0) {
      const states = MetadataStore.loadState(source.id);
      const st = this.findState(states, itemId);
      if (st && !st.played && st.positionMs > 0) {
        resumeMs = st.positionMs;
      }
    }

    const res: PlaybackResource = {
      kind: 'remote',
      url: url,
      title: item.name,
      headers: headers,
      sourceId: source.id,
      itemId: itemId
    };
    if (resumeMs > 0) {
      res.startPositionMs = resumeMs;
    }
    if (item.subTitle !== undefined && item.subTitle.length > 0) {
      res.subTitle = item.subTitle;
    }
    if (item.subtitles && item.subtitles.length > 0) {
      res.subtitles = item.subtitles;
      const sources: SubtitleSource[] = [];
      for (const rawSub of item.subtitles) {
        const subRel = normalizeRelPath(rawSub);
        if (subRel.length === 0) {
          continue;
        }
        const slash = subRel.lastIndexOf('/');
        const fileName = slash >= 0 ? subRel.substring(slash + 1) : subRel;
        const ext = subtitleExtOf(fileName);
        const subHeaders: Record<string, string> = this.client.authHeaders(source);
        sources.push({
          label: subtitleStemOf(fileName),
          kind: 'remote',
          url: this.client.fullUrl(source, subRel),
          headers: subHeaders,
          mime: subtitleMimeForExt(ext),
          language: guessSubtitleLanguage(fileName)
        });
      }
      if (sources.length > 0) {
        res.subtitleSources = sources;
      }
    }
    if (item.itemType) {
      res.itemType = item.itemType;
    }
    if (item.seriesId) {
      res.seriesId = item.seriesId;
    }
    if (item.seriesName) {
      res.seriesName = item.seriesName;
    }
    if (item.seasonNumber !== undefined) {
      res.seasonNumber = item.seasonNumber;
    }
    if (item.episodeNumber !== undefined) {
      res.episodeNumber = item.episodeNumber;
    }
    return res;
  }

  async reportProgress(source: SourceConfig, itemId: string, positionMs: number, durationMs: number,
    paused: boolean): Promise<void> {
    if (itemId.length === 0) {
      return;
    }
    const states = MetadataStore.loadState(source.id);
    let st = this.findState(states, itemId);
    if (!st) {
      st = this.createState(itemId);
      states.push(st);
    }
    const pos = Math.max(0, Math.floor(positionMs));
    const dur = durationMs > 0 ? Math.floor(durationMs) : st.durationMs;
    st.durationMs = dur;
    if (dur > 0 && pos > 0 && (pos >= dur * 0.9 || dur - pos <= 15000)) {
      st.played = true;
      st.positionMs = 0;
    } else {
      st.played = false;
      st.positionMs = pos;
    }
    st.lastPlayedAt = Date.now();
    MetadataStore.saveState(source.id, states);
  }

  async toggleFavorite(source: SourceConfig, itemId: string, current: boolean): Promise<boolean> {
    if (itemId.length === 0) {
      return !current;
    }
    const states = MetadataStore.loadState(source.id);
    let st = this.findState(states, itemId);
    if (!st) {
      st = this.createState(itemId);
      states.push(st);
    }
    st.favorite = !current;
    MetadataStore.saveState(source.id, states);
    return !current;
  }
}
