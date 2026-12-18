/**
 * Kodi / TinyMediaManager / Jellyfin / Emby 通用 .nfo 轻量容错解析器，
 * 以及文件名标题清理、剧集/季号识别与本地图片匹配规则。
 * 全部使用正则与显式类型，不依赖 DOM，单份 .nfo 损坏不会抛出异常。
 */
import { WebDavEntry } from './LibraryModels';
import { decodeXmlEntities, isImageName, stemOf } from './WebDavUtil';

export interface ParsedMovieNfo {
  title: string;
  originalTitle: string;
  sortTitle: string;
  year: number;
  rating: number;
  plot: string;
  runtimeMinutes: number;
  genres: string[];
  actors: string[];
}

export interface ParsedTvShowNfo {
  title: string;
  originalTitle: string;
  sortTitle: string;
  year: number;
  rating: number;
  plot: string;
  genres: string[];
  actors: string[];
}

export interface ParsedSeasonNfo {
  seasonNumber: number;
  title: string;
  plot: string;
}

export interface ParsedEpisodeNfo {
  title: string;
  season: number;
  episode: number;
  plot: string;
  runtimeMinutes: number;
  aired: string;
  rating: number;
}

export interface ParsedEpisodeName {
  hasEpisode: boolean;
  /** 无季号时为 -1 */
  season: number;
  /** 无集号时为 -1 */
  episode: number;
  cleanTitle: string;
}

function extractRootBody(rawXml: string, expectedTag: string): string {
  let cleaned = rawXml.trim();
  if (cleaned.startsWith('\ufeff')) {
    cleaned = cleaned.substring(1).trim();
  }
  if (cleaned.length === 0) {
    return '';
  }
  const headLen = cleaned.length > 64 ? 64 : cleaned.length;
  const lowerHead = cleaned.substring(0, headLen).toLowerCase();
  if (lowerHead.indexOf('<!doctype html') >= 0 || lowerHead.startsWith('<html')) {
    return '';
  }
  const re = new RegExp(`<${expectedTag}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${expectedTag}>`, 'i');
  const m = cleaned.match(re);
  return m && m.length > 1 ? m[1] : '';
}

function decodeXmlContent(raw: string): string {
  let text = raw.trim();
  text = text.replace(/<!\[CDATA\[/g, '').replace(/\]\]>/g, '');
  text = decodeXmlEntities(text);
  return text.trim();
}

function firstTagText(xmlBody: string, tagNames: string[]): string {
  for (const tag of tagNames) {
    const re = new RegExp(`<${tag}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${tag}>`, 'i');
    const m = xmlBody.match(re);
    if (m && m.length > 1) {
      const decoded = decodeXmlContent(m[1]);
      if (decoded.length > 0) {
        return decoded;
      }
    }
  }
  return '';
}

function allTagTexts(xmlBody: string, tagName: string): string[] {
  const results: string[] = [];
  const re = new RegExp(`<${tagName}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${tagName}>`, 'gi');
  let m = re.exec(xmlBody);
  while (m !== null) {
    if (m.length > 1) {
      const decoded = decodeXmlContent(m[1]);
      if (decoded.length > 0 && results.indexOf(decoded) < 0) {
        results.push(decoded);
      }
    }
    m = re.exec(xmlBody);
  }
  return results;
}

function allActorNames(xmlBody: string): string[] {
  const results: string[] = [];
  const re = /<actor(?:\s[^>]*)?>([\s\S]*?)<\/actor>/gi;
  let m = re.exec(xmlBody);
  while (m !== null) {
    if (m.length > 1) {
      const name = firstTagText(m[1], ['name']);
      if (name.length > 0 && results.indexOf(name) < 0) {
        results.push(name);
      }
    }
    m = re.exec(xmlBody);
  }
  return results;
}

function parseYear(xmlBody: string): number {
  const rawYear = firstTagText(xmlBody, ['year']);
  if (rawYear.length > 0) {
    const m = rawYear.match(/(19\d{2}|20\d{2}|21\d{2})/);
    if (m) {
      return parseInt(m[1], 10);
    }
  }
  const dateStr = firstTagText(xmlBody, ['premiered', 'releasedate', 'aired']);
  if (dateStr.length > 0) {
    const m = dateStr.match(/(19\d{2}|20\d{2}|21\d{2})/);
    if (m) {
      return parseInt(m[1], 10);
    }
  }
  return 0;
}

function parseRating(xmlBody: string): number {
  const ratingsMatch = xmlBody.match(/<ratings(?:\s[^>]*)?>([\s\S]*?)<\/ratings>/i);
  if (ratingsMatch && ratingsMatch.length > 1) {
    const ratingsInner = ratingsMatch[1];
    const re = /<rating(\s[^>]*)?>([\s\S]*?)<\/rating>/gi;
    let chosenInner = '';
    let firstInner = '';
    let m = re.exec(ratingsInner);
    while (m !== null) {
      const attrs = m[1] ? m[1] : '';
      const inner = m[2] ? m[2] : '';
      if (firstInner.length === 0) {
        firstInner = inner;
      }
      if (/default\s*=\s*["']true["']/i.test(attrs)) {
        chosenInner = inner;
        break;
      }
      m = re.exec(ratingsInner);
    }
    if (chosenInner.length === 0) {
      chosenInner = firstInner;
    }
    if (chosenInner.length > 0) {
      const valStr = firstTagText(chosenInner, ['value']);
      const parsed = valStr.length > 0 ? parseFloat(valStr) : NaN;
      if (!isNaN(parsed) && parsed > 0) {
        return parsed;
      }
    }
  }
  const withoutRatings = xmlBody.replace(/<ratings(?:\s[^>]*)?>[\s\S]*?<\/ratings>/gi, '');
  const direct = firstTagText(withoutRatings, ['rating']);
  if (direct.length > 0) {
    const parsed = parseFloat(direct);
    if (!isNaN(parsed) && parsed > 0) {
      return parsed;
    }
  }
  return 0;
}

function parseRuntimeMinutes(xmlBody: string): number {
  const raw = firstTagText(xmlBody, ['runtime']);
  if (raw.length === 0) {
    return 0;
  }
  const m = raw.match(/(\d+)/);
  if (!m) {
    return 0;
  }
  const val = parseInt(m[1], 10);
  if (isNaN(val) || val <= 0) {
    return 0;
  }
  if (val > 600) {
    return Math.round(val / 60);
  }
  return val;
}

export function parseMovieNfo(xml: string): ParsedMovieNfo | undefined {
  const body = extractRootBody(xml, 'movie');
  if (body.length === 0) {
    return undefined;
  }
  return {
    title: firstTagText(body, ['title']),
    originalTitle: firstTagText(body, ['originaltitle']),
    sortTitle: firstTagText(body, ['sorttitle']),
    year: parseYear(body),
    rating: parseRating(body),
    plot: firstTagText(body, ['plot', 'outline']),
    runtimeMinutes: parseRuntimeMinutes(body),
    genres: allTagTexts(body, 'genre'),
    actors: allActorNames(body)
  };
}

export function parseTvShowNfo(xml: string): ParsedTvShowNfo | undefined {
  const body = extractRootBody(xml, 'tvshow');
  if (body.length === 0) {
    return undefined;
  }
  return {
    title: firstTagText(body, ['title']),
    originalTitle: firstTagText(body, ['originaltitle']),
    sortTitle: firstTagText(body, ['sorttitle']),
    year: parseYear(body),
    rating: parseRating(body),
    plot: firstTagText(body, ['plot', 'outline']),
    genres: allTagTexts(body, 'genre'),
    actors: allActorNames(body)
  };
}

export function parseSeasonNfo(xml: string): ParsedSeasonNfo | undefined {
  const body = extractRootBody(xml, 'season');
  if (body.length === 0) {
    return undefined;
  }
  const rawNum = firstTagText(body, ['seasonnumber', 'season']);
  const seasonNumber = rawNum.length > 0 ? parseInt(rawNum, 10) : NaN;
  return {
    seasonNumber: isNaN(seasonNumber) ? -1 : seasonNumber,
    title: firstTagText(body, ['title']),
    plot: firstTagText(body, ['plot', 'outline'])
  };
}

export function parseEpisodeNfo(xml: string): ParsedEpisodeNfo | undefined {
  const body = extractRootBody(xml, 'episodedetails');
  if (body.length === 0) {
    return undefined;
  }
  const rawSeason = firstTagText(body, ['season']);
  const rawEpisode = firstTagText(body, ['episode']);
  const season = rawSeason.length > 0 ? parseInt(rawSeason, 10) : NaN;
  const episode = rawEpisode.length > 0 ? parseInt(rawEpisode, 10) : NaN;
  return {
    title: firstTagText(body, ['title']),
    season: isNaN(season) ? -1 : season,
    episode: isNaN(episode) ? -1 : episode,
    plot: firstTagText(body, ['plot', 'outline']),
    runtimeMinutes: parseRuntimeMinutes(body),
    aired: firstTagText(body, ['aired']),
    rating: parseRating(body)
  };
}

/** 解析季目录名，返回季号；不是季目录返回 -1（Specials 返回 0） */
export function parseSeasonNumberFromFolder(folderName: string): number {
  const trimmed = folderName.trim();
  if (trimmed.length === 0) {
    return -1;
  }
  const lower = trimmed.toLowerCase();
  if (lower === 'specials' || lower === 'special' || lower === 'ova' || lower === 'sp' ||
    trimmed === '特典' || trimmed === '特别篇') {
    return 0;
  }
  const patterns: RegExp[] = [
    /^season[\s._-]*(\d{1,2})$/i,
    /^s(\d{1,2})$/i,
    /^第\s*(\d{1,2})\s*季$/
  ];
  for (const re of patterns) {
    const m = trimmed.match(re);
    if (m && m.length > 1) {
      const n = parseInt(m[1], 10);
      if (!isNaN(n)) {
        return n;
      }
    }
  }
  return -1;
}

/** 从视频文件名解析季/集号与清理后的标题 */
export function parseEpisodeFromFilename(filename: string): ParsedEpisodeName {
  const dot = filename.lastIndexOf('.');
  const stem = dot > 0 ? filename.substring(0, dot) : filename;

  const sxe = stem.match(/[Ss](\d{1,2})[Ee](\d{1,3})/);
  if (sxe && sxe.length > 2) {
    return {
      hasEpisode: true,
      season: parseInt(sxe[1], 10),
      episode: parseInt(sxe[2], 10),
      cleanTitle: cleanMediaTitle(stem)
    };
  }

  const altX = stem.match(/(?:^|[\s._-])(\d{1,2})[xX](\d{1,3})(?:$|[\s._-])/);
  if (altX && altX.length > 2) {
    return {
      hasEpisode: true,
      season: parseInt(altX[1], 10),
      episode: parseInt(altX[2], 10),
      cleanTitle: cleanMediaTitle(stem)
    };
  }

  const epOnly = stem.match(/(?:^|[\s._\-\[])(?:EP|E)(\d{1,3})(?:$|[\s._\-\]])/i);
  if (epOnly && epOnly.length > 1) {
    return {
      hasEpisode: true,
      season: -1,
      episode: parseInt(epOnly[1], 10),
      cleanTitle: cleanMediaTitle(stem)
    };
  }

  const zhEp = stem.match(/第\s*(\d{1,3})\s*[集话話]/);
  if (zhEp && zhEp.length > 1) {
    return {
      hasEpisode: true,
      season: -1,
      episode: parseInt(zhEp[1], 10),
      cleanTitle: cleanMediaTitle(stem)
    };
  }

  const bracketRe = /\[(\d{1,3})(?:v\d)?\]/g;
  let bm = bracketRe.exec(stem);
  while (bm !== null) {
    if (bm.length > 1) {
      const numVal = parseInt(bm[1], 10);
      if (!isNaN(numVal) && numVal >= 0 && numVal <= 999) {
        return {
          hasEpisode: true,
          season: -1,
          episode: numVal,
          cleanTitle: cleanMediaTitle(stem)
        };
      }
    }
    bm = bracketRe.exec(stem);
  }

  return {
    hasEpisode: false,
    season: -1,
    episode: -1,
    cleanTitle: cleanMediaTitle(filename)
  };
}

/** 清理文件名中的年份/分辨率/编码等后缀作为展示标题 */
export function cleanMediaTitle(filename: string): string {
  const dot = filename.lastIndexOf('.');
  const hasVideoExt = dot > 0 && filename.length - dot <= 6;
  let title = hasVideoExt ? filename.substring(0, dot) : filename;
  const cut = /[\s._\-\(\[]+(?:(19\d{2}|20\d{2})[\)\]]?|2160p|1080p|720p|480p|4K|UHD|WEB-?DL|WEBRip|BluRay|BDRip|Remux|HDR10?P?|DV|Dolby|HEVC|H\.?265|H\.?264|x265|x264|10bit|AAC|DTS|Atmos)[\s\S]*$/i;
  title = title.replace(cut, '');
  title = title.replace(/[._]+/g, ' ');
  title = title.replace(/\s{2,}/g, ' ').trim();
  return title.length > 0 ? title : filename;
}

function matchImageCandidates(entries: WebDavEntry[], baseNames: string[]): WebDavEntry | undefined {
  const images: WebDavEntry[] = entries.filter((e: WebDavEntry) => !e.isDir && isImageName(e.name));
  if (images.length === 0) {
    return undefined;
  }
  for (const base of baseNames) {
    const lowerBase = base.toLowerCase();
    const match = images.find((e: WebDavEntry) => stemOf(e.name).toLowerCase() === lowerBase);
    if (match) {
      return match;
    }
  }
  return undefined;
}

export function findMoviePoster(entries: WebDavEntry[], videoStem: string): WebDavEntry | undefined {
  return matchImageCandidates(entries, [`${videoStem}-poster`, 'poster', 'folder', 'cover']);
}

export function findMovieBackdrop(entries: WebDavEntry[], videoStem: string): WebDavEntry | undefined {
  return matchImageCandidates(entries, [`${videoStem}-fanart`, `${videoStem}-backdrop`, 'fanart', 'backdrop']);
}

export function findSeriesPoster(entries: WebDavEntry[]): WebDavEntry | undefined {
  return matchImageCandidates(entries, ['poster', 'folder', 'cover']);
}

export function findSeriesBackdrop(entries: WebDavEntry[]): WebDavEntry | undefined {
  return matchImageCandidates(entries, ['fanart', 'backdrop']);
}

export function findSeasonPoster(entries: WebDavEntry[], seasonNumber: number,
  seasonEntries: WebDavEntry[] | undefined): WebDavEntry | undefined {
  if (seasonEntries) {
    const inSeason = matchImageCandidates(seasonEntries, ['poster', 'folder', 'cover']);
    if (inSeason) {
      return inSeason;
    }
  }
  let candidates: string[] = [];
  if (seasonNumber === 0) {
    candidates = ['season-specials-poster', 'season00-poster', 'season0-poster'];
  } else {
    const pad = seasonNumber < 10 ? `0${seasonNumber}` : `${seasonNumber}`;
    candidates = [`season${pad}-poster`, `season${seasonNumber}-poster`];
  }
  return matchImageCandidates(entries, candidates);
}

export function findEpisodeThumb(entries: WebDavEntry[], videoStem: string): WebDavEntry | undefined {
  return matchImageCandidates(entries, [`${videoStem}-thumb`, videoStem]);
}
