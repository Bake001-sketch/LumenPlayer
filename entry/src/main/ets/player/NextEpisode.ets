import { MediaItem, PlaybackResource, SourceConfig, SourceType } from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';

export interface NextEpisodeResult {
  resource: PlaybackResource;
  /** 当前集之后的剩余待播列表 */
  queue: MediaItem[];
}

function fillMissingMeta(res: PlaybackResource, item: MediaItem): void {
  if (res.itemType === undefined && item.itemType !== undefined) {
    res.itemType = item.itemType;
  }
  if (res.seriesId === undefined && item.seriesId !== undefined) {
    res.seriesId = item.seriesId;
  }
  if (res.seriesName === undefined && item.seriesName !== undefined) {
    res.seriesName = item.seriesName;
  }
  if (res.seasonNumber === undefined && item.seasonNumber !== undefined) {
    res.seasonNumber = item.seasonNumber;
  }
  if (res.episodeNumber === undefined && item.episodeNumber !== undefined) {
    res.episodeNumber = item.episodeNumber;
  }
  if (res.isAudio === undefined && (item.itemType === 'audio' || item.mimeType === 'Audio')) {
    res.isAudio = true;
  }
  if (res.startPositionMs === undefined && item.resumeMs !== undefined) {
    res.startPositionMs = item.resumeMs;
  }
  if ((res.subTitle === undefined || res.subTitle.length === 0) && item.subTitle !== undefined) {
    res.subTitle = item.subTitle;
  }
  if (res.itemId === undefined || res.itemId.length === 0) {
    res.itemId = item.id;
  }
}

async function findSource(sourceId: string | undefined): Promise<SourceConfig | undefined> {
  if (!sourceId || sourceId.length === 0) {
    return undefined;
  }
  const list = await SourceManager.load();
  for (const s of list) {
    if (s.id === sourceId) {
      return s;
    }
  }
  return undefined;
}

function sortEpisodes(list: MediaItem[]): MediaItem[] {
  const out: MediaItem[] = [];
  for (const it of list) {
    if (it.isDir) {
      continue;
    }
    if (it.itemType === 'folder' || it.itemType === 'season' || it.itemType === 'series') {
      continue;
    }
    out.push(it);
  }
  out.sort((a: MediaItem, b: MediaItem) => {
    const sa = a.seasonNumber !== undefined ? a.seasonNumber : 0;
    const sb = b.seasonNumber !== undefined ? b.seasonNumber : 0;
    if (sa !== sb) {
      return sa - sb;
    }
    const ea = a.episodeNumber !== undefined ? a.episodeNumber : 0;
    const eb = b.episodeNumber !== undefined ? b.episodeNumber : 0;
    return ea - eb;
  });
  return out;
}

/**
 * 解析下一集：
 * 1) queue 非空：取 queue[0] 交给对应来源 resolve，剩余 queue.slice(1) 继续传递
 * 2) queue 为空但当前源为 JELLYFIN 且 resource.seriesId 非空：查询 show:<seriesId>
 *    按 seasonNumber/episodeNumber 找当前集之后的第一个非目录 episode（匹配不到则取第一个）
 */
export async function resolveNextEpisode(current: PlaybackResource, queue: MediaItem[]): Promise<NextEpisodeResult | undefined> {
  try {
    const src = await findSource(current.sourceId);
    if (!src) {
      return undefined;
    }
    const provider = SourceManager.provider(src.type);
    if (queue.length > 0) {
      const nextItem = queue[0];
      const remaining: MediaItem[] = [];
      for (let i = 1; i < queue.length; i++) {
        remaining.push(queue[i]);
      }
      const resolved = await provider.resolve(src, nextItem);
      fillMissingMeta(resolved, nextItem);
      if (resolved.sourceId === undefined || resolved.sourceId.length === 0) {
        resolved.sourceId = src.id;
      }
      if (resolved.title.length === 0) {
        resolved.title = nextItem.name;
      }
      return { resource: resolved, queue: remaining };
    }
    if (!current.seriesId || current.seriesId.length === 0) {
      return undefined;
    }
    if (src.type !== SourceType.JELLYFIN) {
      return undefined;
    }
    const raw = await provider.list(src, `show:${current.seriesId}`);
    const eps = sortEpisodes(raw);
    if (eps.length === 0) {
      return undefined;
    }
    let curIdx = -1;
    for (let i = 0; i < eps.length; i++) {
      const e = eps[i];
      const sameEp = current.seasonNumber !== undefined && current.episodeNumber !== undefined
        && e.seasonNumber === current.seasonNumber && e.episodeNumber === current.episodeNumber;
      const sameId = current.itemId !== undefined && current.itemId.length > 0 && e.id === current.itemId;
      if (sameEp || sameId) {
        curIdx = i;
        break;
      }
    }
    let next: MediaItem | undefined = undefined;
    if (curIdx >= 0) {
      if (curIdx + 1 < eps.length) {
        next = eps[curIdx + 1];
      }
    } else {
      if (current.itemId !== undefined && eps[0].id === current.itemId) {
        next = eps.length > 1 ? eps[1] : undefined;
      } else {
        next = eps[0];
      }
    }
    if (!next) {
      return undefined;
    }
    const resolved = await provider.resolve(src, next);
    fillMissingMeta(resolved, next);
    if (resolved.sourceId === undefined || resolved.sourceId.length === 0) {
      resolved.sourceId = src.id;
    }
    if (resolved.title.length === 0) {
      resolved.title = next.name;
    }
    return { resource: resolved, queue: [] };
  } catch (e) {
    const err = e as Error;
    console.warn(`[LumenPlayer] resolveNextEpisode failed: ${err.message ? err.message : e}`);
    return undefined;
  }
}
