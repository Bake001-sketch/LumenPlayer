/**
 * WebDAV 媒体库增量扫描器：
 * - 并发上限 4 的 PROPFIND / .nfo GET
 * - 目录快照（etag/lastModified/childSignature）未变化时复用上次索引
 * - 自动识别电影目录、剧集目录（tvshow.nfo / Season 目录 / 剧集编号）、无 nfo 文件名兜底
 * - 解析海报/背景图/单集缩略图相对路径与外挂字幕列表
 */
import { SourceConfig } from '../../model/MediaModels';
import { WebDavEntry, WebDavExternalSubtitle, WebDavIndexedEpisode, WebDavIndexedMovie, WebDavIndexedSeason, WebDavIndexedSeries, WebDavDirSnapshot, WebDavLibraryConfig, WebDavLibraryIndex, WebDavLibraryType } from './LibraryModels';
import { WebDavClient } from './WebDavClient';
import { ParsedEpisodeNfo, ParsedMovieNfo, ParsedTvShowNfo, cleanMediaTitle, findEpisodeThumb, findMovieBackdrop, findMoviePoster, findSeasonPoster, findSeriesBackdrop, findSeriesPoster, parseEpisodeFromFilename, parseEpisodeNfo, parseMovieNfo, parseSeasonNfo, parseSeasonNumberFromFolder, parseTvShowNfo } from './NfoParser';
import { Semaphore, hashText, isImageName, isNfoName, isNoiseName, isSubtitleName, isVideoName, naturalCompare, normalizeRelPath, stemOf, stableWebDavId } from './WebDavUtil';

interface SeasonBucket {
  seasonNumber: number;
  episodes: WebDavIndexedEpisode[];
}

interface SeasonTitleEntry {
  seasonNumber: number;
  title: string;
  posterPath: string;
}

export class MediaScanner {
  private client: WebDavClient;
  private source: SourceConfig;
  private lib: WebDavLibraryConfig;
  private prev: WebDavLibraryIndex | undefined;
  private sem: Semaphore = new Semaphore(4);
  private movies: WebDavIndexedMovie[] = [];
  private seriesList: WebDavIndexedSeries[] = [];
  private snapshots: WebDavDirSnapshot[] = [];
  private rootFailed: boolean = false;
  private maxDepth: number = 4;

  constructor(client: WebDavClient, source: SourceConfig, lib: WebDavLibraryConfig,
    previous: WebDavLibraryIndex | undefined) {
    this.client = client;
    this.source = source;
    this.lib = lib;
    this.prev = previous;
  }

  async scan(): Promise<WebDavLibraryIndex> {
    if (this.lib.type === WebDavLibraryType.FOLDER) {
      return this.buildIndex(this.movies, this.seriesList, this.snapshots);
    }
    await this.walkDir(this.lib.path, this.lib.name, 0, undefined);
    if (this.rootFailed) {
      if (this.prev) {
        return this.prev;
      }
      throw new Error('无法访问媒体库根目录');
    }
    this.movies.sort((a: WebDavIndexedMovie, b: WebDavIndexedMovie) => {
      const at = a.sortTitle.length > 0 ? a.sortTitle : a.title;
      const bt = b.sortTitle.length > 0 ? b.sortTitle : b.title;
      return naturalCompare(at, bt);
    });
    this.seriesList.sort((a: WebDavIndexedSeries, b: WebDavIndexedSeries) => {
      const at = a.sortTitle.length > 0 ? a.sortTitle : a.title;
      const bt = b.sortTitle.length > 0 ? b.sortTitle : b.title;
      return naturalCompare(at, bt);
    });
    return this.buildIndex(this.movies, this.seriesList, this.snapshots);
  }

  private buildIndex(movies: WebDavIndexedMovie[], series: WebDavIndexedSeries[],
    snapshots: WebDavDirSnapshot[]): WebDavLibraryIndex {
    return {
      libraryId: this.lib.id,
      libraryPath: this.lib.path,
      scannedAt: Date.now(),
      movies: movies,
      series: series,
      snapshots: snapshots
    };
  }

  private async safeList(relPath: string): Promise<WebDavEntry[] | undefined> {
    await this.sem.acquire();
    try {
      const raw = await this.client.propfind(this.source, relPath);
      return raw.filter((e: WebDavEntry) => !isNoiseName(e.name));
    } catch (e) {
      return undefined;
    } finally {
      this.sem.release();
    }
  }

  private async safeReadText(relPath: string): Promise<string | undefined> {
    await this.sem.acquire();
    try {
      return await this.client.getText(this.source, relPath);
    } catch (e) {
      return undefined;
    } finally {
      this.sem.release();
    }
  }

  private computeSignature(entries: WebDavEntry[]): string {
    const parts: string[] = entries.map((e: WebDavEntry) => {
      const dirFlag = e.isDir ? 1 : 0;
      return `${e.name}|${dirFlag}|${e.size}|${e.etag}|${e.modified}`;
    });
    parts.sort();
    return hashText(parts.join('\n'));
  }

  private findPrevSnapshot(dirPath: string): WebDavDirSnapshot | undefined {
    if (!this.prev) {
      return undefined;
    }
    return this.prev.snapshots.find((s: WebDavDirSnapshot) => s.path === dirPath);
  }

  private findSnapshot(dirPath: string): WebDavDirSnapshot | undefined {
    return this.snapshots.find((s: WebDavDirSnapshot) => s.path === dirPath);
  }

  private setSnapshot(dirPath: string, dirEntry: WebDavEntry | undefined, childSignature: string): void {
    const snap: WebDavDirSnapshot = {
      path: dirPath,
      etag: dirEntry ? dirEntry.etag : '',
      lastModified: dirEntry ? dirEntry.modified : 0,
      childSignature: childSignature
    };
    const existing = this.findSnapshot(dirPath);
    if (existing) {
      existing.etag = snap.etag;
      existing.lastModified = snap.lastModified;
      existing.childSignature = snap.childSignature;
    } else {
      this.snapshots.push(snap);
    }
  }

  private withinDir(path: string, dirPath: string): boolean {
    if (dirPath.length === 0) {
      return true;
    }
    return path === dirPath || path.startsWith(`${dirPath}/`);
  }

  private prevHasSubtree(dirPath: string): boolean {
    if (!this.prev) {
      return false;
    }
    if (this.prev.snapshots.some((s: WebDavDirSnapshot) => this.withinDir(s.path, dirPath))) {
      return true;
    }
    if (this.prev.movies.some((m: WebDavIndexedMovie) => this.withinDir(m.directoryPath, dirPath))) {
      return true;
    }
    if (this.prev.series.some((s: WebDavIndexedSeries) => this.withinDir(s.directoryPath, dirPath))) {
      return true;
    }
    return false;
  }

  private canReuseByEntry(dirPath: string, dirEntry: WebDavEntry): boolean {
    if (!this.prev) {
      return false;
    }
    const prevSnap = this.findPrevSnapshot(dirPath);
    if (!prevSnap) {
      return false;
    }
    if (dirEntry.etag.length > 0 && prevSnap.etag.length > 0 && dirEntry.etag === prevSnap.etag) {
      return true;
    }
    if (dirEntry.modified > 0 && prevSnap.lastModified > 0 && dirEntry.modified === prevSnap.lastModified) {
      return true;
    }
    return false;
  }

  private prevSnapMatchesChild(dirPath: string, signature: string): boolean {
    if (signature.length === 0) {
      return false;
    }
    const prevSnap = this.findPrevSnapshot(dirPath);
    if (!prevSnap) {
      return false;
    }
    return prevSnap.childSignature === signature;
  }

  private reuseSubtree(dirPath: string): void {
    if (!this.prev) {
      return;
    }
    for (const m of this.prev.movies) {
      if (this.withinDir(m.directoryPath, dirPath)) {
        this.movies.push(m);
      }
    }
    for (const s of this.prev.series) {
      if (this.withinDir(s.directoryPath, dirPath)) {
        this.seriesList.push(s);
      }
    }
    for (const sn of this.prev.snapshots) {
      if (this.withinDir(sn.path, dirPath) && !this.findSnapshot(sn.path)) {
        this.snapshots.push(sn);
      }
    }
  }

  private findMatchingSubtitles(video: WebDavEntry, entries: WebDavEntry[]): WebDavExternalSubtitle[] {
    const videoStem = stemOf(video.name).toLowerCase();
    const subs: WebDavExternalSubtitle[] = [];
    for (const e of entries) {
      if (e.isDir || !isSubtitleName(e.name)) {
        continue;
      }
      const s = stemOf(e.name).toLowerCase();
      if (s === videoStem || s.startsWith(`${videoStem}.`)) {
        subs.push({ name: e.name, path: e.path });
      }
    }
    subs.sort((a: WebDavExternalSubtitle, b: WebDavExternalSubtitle) => naturalCompare(a.name, b.name));
    return subs;
  }

  private classifyTvEntry(entries: WebDavEntry[]): boolean {
    const hasTvNfo = entries.some((e: WebDavEntry) => !e.isDir && e.name.toLowerCase() === 'tvshow.nfo');
    if (hasTvNfo) {
      return true;
    }
    const hasSeasonDir = entries.some((e: WebDavEntry) => e.isDir && parseSeasonNumberFromFolder(e.name) >= 0);
    if (hasSeasonDir) {
      return true;
    }
    return false;
  }

  private looksLikeTvShowDir(entries: WebDavEntry[], depth: number): boolean {
    if (this.lib.type === WebDavLibraryType.MOVIES) {
      return false;
    }
    if (this.classifyTvEntry(entries)) {
      return true;
    }
    if ((this.lib.type === WebDavLibraryType.SERIES || this.lib.type === WebDavLibraryType.AUTO) && depth >= 1) {
      const videos = entries.filter((e: WebDavEntry) => !e.isDir && isVideoName(e.name));
      let epMatches = 0;
      for (const v of videos) {
        if (parseEpisodeFromFilename(v.name).hasEpisode) {
          epMatches++;
        }
      }
      if (this.lib.type === WebDavLibraryType.SERIES && epMatches > 0) {
        return true;
      }
      if (this.lib.type === WebDavLibraryType.AUTO && epMatches >= 2) {
        return true;
      }
    }
    return false;
  }

  private async walkDir(dirPath: string, folderName: string, depth: number,
    dirEntry: WebDavEntry | undefined): Promise<void> {
    if (depth > this.maxDepth) {
      return;
    }
    if (depth > 0 && dirEntry && this.canReuseByEntry(dirPath, dirEntry) && this.prevHasSubtree(dirPath)) {
      this.reuseSubtree(dirPath);
      return;
    }
    const listed = await this.safeList(dirPath);
    if (listed === undefined) {
      if (depth === 0) {
        this.rootFailed = true;
      } else {
        this.reuseSubtree(dirPath);
      }
      return;
    }
    const entries = listed;
    const sig = this.computeSignature(entries);
    if (this.prevSnapMatchesChild(dirPath, sig) && this.prevHasSubtree(dirPath)) {
      this.reuseSubtree(dirPath);
      return;
    }

    const subDirs = entries.filter((e: WebDavEntry) => e.isDir);
    if (depth > 0 && this.looksLikeTvShowDir(entries, depth)) {
      const series = await this.scanSeriesDir(dirPath, folderName, entries, dirEntry);
      if (series) {
        this.seriesList.push(series);
        this.setSnapshot(dirPath, dirEntry, sig);
        return;
      }
    }

    if (depth === 0 && this.lib.type === WebDavLibraryType.SERIES && this.classifyTvEntry(entries)) {
      const rootSeries = await this.scanSeriesDir(dirPath, this.lib.name, entries, dirEntry);
      if (rootSeries) {
        this.seriesList.push(rootSeries);
        this.setSnapshot(dirPath, dirEntry, sig);
        return;
      }
    }

    const directVideos = entries.filter((e: WebDavEntry) => !e.isDir && isVideoName(e.name));
    if (directVideos.length > 0) {
      if (this.lib.type === WebDavLibraryType.SERIES && depth === 0 &&
        directVideos.some((v: WebDavEntry) => parseEpisodeFromFilename(v.name).hasEpisode)) {
        const series = await this.scanSeriesDir(dirPath, this.lib.name, entries, dirEntry);
        if (series) {
          this.seriesList.push(series);
          this.setSnapshot(dirPath, dirEntry, sig);
          return;
        }
      }
      const found = await this.scanMoviesInDir(dirPath, folderName, entries);
      for (const m of found) {
        this.movies.push(m);
      }
    }
    this.setSnapshot(dirPath, dirEntry, sig);

    if (subDirs.length > 0) {
      await Promise.all(subDirs.map(async (sub: WebDavEntry): Promise<void> => {
        await this.walkDir(sub.path, sub.name, depth + 1, sub);
      }));
    }
  }

  private async scanMoviesInDir(dirPath: string, folderName: string,
    entries: WebDavEntry[]): Promise<WebDavIndexedMovie[]> {
    const videos = entries.filter((e: WebDavEntry) => !e.isDir && isVideoName(e.name))
      .sort((a: WebDavEntry, b: WebDavEntry) => naturalCompare(a.name, b.name));
    if (videos.length === 0) {
      return [];
    }
    const singleVideo = videos.length === 1;
    const genericMovieNfo: WebDavEntry | undefined = singleVideo
      ? entries.find((e: WebDavEntry) => !e.isDir && e.name.toLowerCase() === 'movie.nfo')
      : undefined;
    const results: WebDavIndexedMovie[] = [];
    for (const video of videos) {
      const videoStem = stemOf(video.name);
      const stemNfo: WebDavEntry | undefined = entries.find((e: WebDavEntry) =>
        !e.isDir && isNfoName(e.name) && stemOf(e.name).toLowerCase() === videoStem.toLowerCase());
      let nfoEntry: WebDavEntry | undefined = stemNfo;
      if (!nfoEntry) {
        nfoEntry = genericMovieNfo;
      }
      let parsed: ParsedMovieNfo | undefined = undefined;
      if (nfoEntry) {
        const xml = await this.safeReadText(nfoEntry.path);
        if (xml !== undefined) {
          parsed = parseMovieNfo(xml);
        }
      }
      let posterEntry: WebDavEntry | undefined = undefined;
      let backdropEntry: WebDavEntry | undefined = undefined;
      if (singleVideo) {
        posterEntry = findMoviePoster(entries, videoStem);
        backdropEntry = findMovieBackdrop(entries, videoStem);
      } else {
        const posterStem = `${videoStem}-poster`.toLowerCase();
        const fanartStem = `${videoStem}-fanart`.toLowerCase();
        const backdropStem = `${videoStem}-backdrop`.toLowerCase();
        posterEntry = entries.find((e: WebDavEntry) => !e.isDir && isImageName(e.name) &&
          stemOf(e.name).toLowerCase() === posterStem);
        backdropEntry = entries.find((e: WebDavEntry) => !e.isDir && isImageName(e.name) &&
          (stemOf(e.name).toLowerCase() === fanartStem || stemOf(e.name).toLowerCase() === backdropStem));
      }
      const fallbackTitle = singleVideo && folderName.length > 0 && dirPath !== this.lib.path
        ? cleanMediaTitle(folderName)
        : cleanMediaTitle(video.name);
      let title = fallbackTitle;
      if (parsed && parsed.title.length > 0) {
        title = parsed.title;
      }
      const subs = this.findMatchingSubtitles(video, entries);
      const movie: WebDavIndexedMovie = {
        id: stableWebDavId('movie', video.path),
        libraryId: this.lib.id,
        title: title,
        originalTitle: parsed ? parsed.originalTitle : '',
        sortTitle: parsed ? parsed.sortTitle : '',
        year: parsed ? parsed.year : 0,
        rating: parsed ? parsed.rating : 0,
        plot: parsed ? parsed.plot : '',
        runtimeMinutes: parsed ? parsed.runtimeMinutes : 0,
        genres: parsed ? parsed.genres : [],
        actors: parsed ? parsed.actors : [],
        relativePath: video.path,
        directoryPath: dirPath,
        posterPath: posterEntry ? posterEntry.path : '',
        backdropPath: backdropEntry ? backdropEntry.path : '',
        sizeBytes: video.size,
        lastModified: video.modified,
        addedAt: video.modified,
        metadataSource: parsed ? 'nfo' : 'filename',
        subtitles: subs
      };
      results.push(movie);
    }
    return results;
  }

  private getOrCreateBucket(buckets: SeasonBucket[], seasonNumber: number): SeasonBucket {
    const found = buckets.find((b: SeasonBucket) => b.seasonNumber === seasonNumber);
    if (found) {
      return found;
    }
    const created: SeasonBucket = { seasonNumber: seasonNumber, episodes: [] };
    buckets.push(created);
    return created;
  }

  private getSeasonTitle(entries: SeasonTitleEntry[], seasonNumber: number): SeasonTitleEntry | undefined {
    return entries.find((e: SeasonTitleEntry) => e.seasonNumber === seasonNumber);
  }

  private async collectEpisodesFromDir(epDirPath: string, entries: WebDavEntry[], defaultSeason: number,
    seriesId: string, buckets: SeasonBucket[], seasonMeta: SeasonTitleEntry[]): Promise<void> {
    const videos = entries.filter((e: WebDavEntry) => !e.isDir && isVideoName(e.name))
      .sort((a: WebDavEntry, b: WebDavEntry) => naturalCompare(a.name, b.name));

    const seasonNfoEntry: WebDavEntry | undefined = entries.find((e: WebDavEntry) =>
      !e.isDir && e.name.toLowerCase() === 'season.nfo');
    if (seasonNfoEntry && defaultSeason >= 0) {
      const xml = await this.safeReadText(seasonNfoEntry.path);
      if (xml !== undefined) {
        const parsedSeason = parseSeasonNfo(xml);
        if (parsedSeason && parsedSeason.title.length > 0) {
          const targetSeason = parsedSeason.seasonNumber >= 0 ? parsedSeason.seasonNumber : defaultSeason;
          let meta = this.getSeasonTitle(seasonMeta, targetSeason);
          if (!meta) {
            meta = { seasonNumber: targetSeason, title: '', posterPath: '' };
            seasonMeta.push(meta);
          }
          meta.title = parsedSeason.title;
        }
      }
    }

    for (const video of videos) {
      const videoStem = stemOf(video.name);
      const nfoEntry: WebDavEntry | undefined = entries.find((e: WebDavEntry) =>
        !e.isDir && isNfoName(e.name) && stemOf(e.name).toLowerCase() === videoStem.toLowerCase());
      let epNfo: ParsedEpisodeNfo | undefined = undefined;
      if (nfoEntry) {
        const xml = await this.safeReadText(nfoEntry.path);
        if (xml !== undefined) {
          epNfo = parseEpisodeNfo(xml);
        }
      }
      const parsedName = parseEpisodeFromFilename(video.name);
      let seasonNum = 1;
      if (epNfo && epNfo.season >= 0) {
        seasonNum = epNfo.season;
      } else if (parsedName.hasEpisode && parsedName.season >= 0) {
        seasonNum = parsedName.season;
      } else if (defaultSeason >= 0) {
        seasonNum = defaultSeason;
      }
      const bucket = this.getOrCreateBucket(buckets, seasonNum);
      let epNum = bucket.episodes.length + 1;
      if (epNfo && epNfo.episode >= 0) {
        epNum = epNfo.episode;
      } else if (parsedName.hasEpisode && parsedName.episode >= 0) {
        epNum = parsedName.episode;
      }
      let epTitle = cleanMediaTitle(video.name);
      if (parsedName.hasEpisode && parsedName.cleanTitle.length > 0) {
        epTitle = parsedName.cleanTitle;
      }
      if (epNfo && epNfo.title.length > 0) {
        epTitle = epNfo.title;
      }
      const thumbEntry: WebDavEntry | undefined = findEpisodeThumb(entries, videoStem);
      const subs = this.findMatchingSubtitles(video, entries);
      const episode: WebDavIndexedEpisode = {
        id: stableWebDavId('episode', video.path),
        seriesId: seriesId,
        libraryId: this.lib.id,
        seasonNumber: seasonNum,
        episodeNumber: epNum,
        title: epTitle,
        plot: epNfo ? epNfo.plot : '',
        aired: epNfo ? epNfo.aired : '',
        runtimeMinutes: epNfo ? epNfo.runtimeMinutes : 0,
        rating: epNfo ? epNfo.rating : 0,
        relativePath: video.path,
        directoryPath: epDirPath,
        thumbPath: thumbEntry ? thumbEntry.path : '',
        sizeBytes: video.size,
        lastModified: video.modified,
        metadataSource: epNfo ? 'nfo' : 'filename',
        subtitles: subs
      };
      bucket.episodes.push(episode);
    }
  }

  private async scanSeriesDir(seriesPath: string, folderName: string, showEntries: WebDavEntry[],
    dirEntry: WebDavEntry | undefined): Promise<WebDavIndexedSeries | undefined> {
    const tvShowNfoEntry: WebDavEntry | undefined = showEntries.find((e: WebDavEntry) =>
      !e.isDir && e.name.toLowerCase() === 'tvshow.nfo');
    let tvNfo: ParsedTvShowNfo | undefined = undefined;
    if (tvShowNfoEntry) {
      const xml = await this.safeReadText(tvShowNfoEntry.path);
      if (xml !== undefined) {
        tvNfo = parseTvShowNfo(xml);
      }
    }
    const posterEntry: WebDavEntry | undefined = findSeriesPoster(showEntries);
    const backdropEntry: WebDavEntry | undefined = findSeriesBackdrop(showEntries);
    const seriesId = stableWebDavId('series', seriesPath);
    let seriesTitle = cleanMediaTitle(folderName);
    if (tvNfo && tvNfo.title.length > 0) {
      seriesTitle = tvNfo.title;
    }

    const buckets: SeasonBucket[] = [];
    const seasonMeta: SeasonTitleEntry[] = [];
    await this.collectEpisodesFromDir(seriesPath, showEntries, -1, seriesId, buckets, seasonMeta);

    const seasonDirs = showEntries.filter((e: WebDavEntry) =>
      e.isDir && parseSeasonNumberFromFolder(e.name) >= 0);
    await Promise.all(seasonDirs.map(async (sDir: WebDavEntry): Promise<void> => {
      const sNum = parseSeasonNumberFromFolder(sDir.name);
      const sEntries = await this.safeList(sDir.path);
      if (sEntries === undefined) {
        return;
      }
      this.setSnapshot(sDir.path, sDir, this.computeSignature(sEntries));
      await this.collectEpisodesFromDir(sDir.path, sEntries, sNum, seriesId, buckets, seasonMeta);
      const sPoster: WebDavEntry | undefined = findSeasonPoster(showEntries, sNum, sEntries);
      if (sPoster) {
        let meta = this.getSeasonTitle(seasonMeta, sNum);
        if (!meta) {
          meta = { seasonNumber: sNum, title: '', posterPath: '' };
          seasonMeta.push(meta);
        }
        meta.posterPath = sPoster.path;
      }
    }));

    if (buckets.length === 0) {
      return undefined;
    }

    const seasons: WebDavIndexedSeason[] = [];
    for (const bucket of buckets) {
      bucket.episodes.sort((a: WebDavIndexedEpisode, b: WebDavIndexedEpisode) => {
        if (a.episodeNumber !== b.episodeNumber) {
          return a.episodeNumber - b.episodeNumber;
        }
        return naturalCompare(a.relativePath, b.relativePath);
      });
      const meta = this.getSeasonTitle(seasonMeta, bucket.seasonNumber);
      let sTitle = '';
      if (meta && meta.title.length > 0) {
        sTitle = meta.title;
      } else if (bucket.seasonNumber === 0) {
        sTitle = 'Specials';
      } else {
        sTitle = `Season ${bucket.seasonNumber}`;
      }
      seasons.push({
        seasonNumber: bucket.seasonNumber,
        title: sTitle,
        plot: '',
        posterPath: meta ? meta.posterPath : '',
        episodes: bucket.episodes
      });
    }
    seasons.sort((a: WebDavIndexedSeason, b: WebDavIndexedSeason) => a.seasonNumber - b.seasonNumber);

    let newestMod = dirEntry ? dirEntry.modified : 0;
    for (const season of seasons) {
      for (const ep of season.episodes) {
        if (ep.lastModified > newestMod) {
          newestMod = ep.lastModified;
        }
      }
    }
    this.setSnapshot(seriesPath, dirEntry, this.computeSignature(showEntries));

    return {
      id: seriesId,
      libraryId: this.lib.id,
      title: seriesTitle,
      originalTitle: tvNfo ? tvNfo.originalTitle : '',
      sortTitle: tvNfo ? tvNfo.sortTitle : '',
      year: tvNfo ? tvNfo.year : 0,
      rating: tvNfo ? tvNfo.rating : 0,
      plot: tvNfo ? tvNfo.plot : '',
      genres: tvNfo ? tvNfo.genres : [],
      actors: tvNfo ? tvNfo.actors : [],
      directoryPath: normalizeRelPath(seriesPath),
      posterPath: posterEntry ? posterEntry.path : '',
      backdropPath: backdropEntry ? backdropEntry.path : '',
      lastModified: newestMod,
      addedAt: newestMod,
      metadataSource: tvNfo ? 'nfo' : 'filename',
      seasons: seasons
    };
  }
}
