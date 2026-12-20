import { AppEnv } from '../common/AppEnv';
import { httpRequest } from '../common/HttpClient';
import {
  LibraryFacets,
  ListOptions,
  MediaItem,
  MediaPerson,
  MediaProvider,
  MediaSegment,
  MediaVersion,
  PlaybackResource,
  SourceConfig,
  SourceType,
  SubtitleSource,
  TrickplayInfo,
  formatSize
} from '../model/MediaModels';
import {
  subtitleExtForCodec,
  subtitleMimeForCodec
} from '../player/SubtitleUtil';

interface JellyfinUser {
  Id: string;
  Name: string;
}

interface JellyfinFiltersResponse {
  Genres?: string[];
  Years?: number[];
}

interface JellyfinTrickplayInfo {
  Width?: number;
  Height?: number;
  TileWidth?: number;
  TileHeight?: number;
  ThumbnailCount?: number;
  Interval?: number;
}

interface JellyfinTrickplayResponse {
  Trickplay?: Record<string, Record<string, JellyfinTrickplayInfo>>;
}

interface JellyfinAuthResponse {
  AccessToken: string;
  User: JellyfinUser;
}

interface JellyfinUserData {
  PlayedPercentage?: number;
  PlaybackPositionTicks?: number;
  Played?: boolean;
  IsFavorite?: boolean;
}

interface JellyfinArtistRef {
  Id?: string;
  Name: string;
}

interface JellyfinPerson {
  Id?: string;
  Name?: string;
  Role?: string;
  Type?: string;
  PrimaryImageTag?: string;
}

interface JellyfinStudio {
  Id?: string;
  Name?: string;
}

interface JellyfinItem {
  Id: string;
  Name: string;
  Type: string;
  CollectionType?: string;
  Container?: string;
  RunTimeTicks?: number;
  Overview?: string;
  ProductionYear?: number;
  IndexNumber?: number;
  ParentIndexNumber?: number;
  SeriesName?: string;
  SeriesId?: string;
  Genres?: string[];
  CommunityRating?: number;
  ImageTags?: Record<string, string>;
  BackdropImageTags?: string[];
  UserData?: JellyfinUserData;
  Artists?: string[];
  AlbumArtist?: string;
  Album?: string;
  AlbumId?: string;
  AlbumPrimaryImageTag?: string;
  ArtistItems?: JellyfinArtistRef[];
  People?: JellyfinPerson[];
  Studios?: JellyfinStudio[];
  Taglines?: string[];
  OfficialRating?: string;
  MediaSources?: JellyfinMediaSource[];
  Width?: number;
  Height?: number;
}

interface JellyfinItemsResponse {
  Items: JellyfinItem[];
  TotalRecordCount?: number;
}

interface JellyfinAuthPayload {
  Username: string;
  Pw: string;
}

interface JellyfinMediaStream {
  Index: number;
  Type: string;
  Codec?: string;
  Language?: string;
  DisplayTitle?: string;
  Name?: string;
  Title?: string;
  IsExternal?: boolean;
  DeliveryMethod?: string;
  Path?: string;
  IsDefault?: boolean;
  BitRate?: number;
  Width?: number;
  Height?: number;
  Channels?: number;
}

interface JellyfinMediaSource {
  Id: string;
  Container?: string;
  Bitrate?: number;
  Size?: number;
  SupportsDirectPlay?: boolean;
  SupportsDirectStream?: boolean;
  SupportsTranscoding?: boolean;
  TranscodingUrl?: string;
  TranscodingSubProtocol?: string;
  TranscodingContainer?: string;
  MediaStreams?: JellyfinMediaStream[];
}

interface JellyfinPlaybackInfo {
  MediaSources?: JellyfinMediaSource[];
  PlaySessionId?: string;
}

interface JellyfinSegmentItem {
  Type?: string;
  StartTicks?: number;
  EndTicks?: number;
}

interface JellyfinSegmentsResponse {
  Items?: JellyfinSegmentItem[];
}

/**
 * Jellyfin 数据源（适配 Jellyfin 10.9+ / 12.x）：
 * - 登录：POST /Users/AuthenticateByName，Authorization: MediaBrowser Client/Device/DeviceId/Version
 * - 鉴权：所有请求使用 Authorization 头追加 Token（12.x 已不接受 X-Emby-Token）
 * - 浏览：媒体库（/Users/{uid}/Views）→ 文件夹/剧集/单集
 * - 播放：/Videos/{id}/stream?static=true&mediaSourceId=...&api_key=...（支持 Range）
 * - 进度：/Users/{uid}/PlayingItems/{itemId}/Progress 回传观看位置，支持续播
 */
export class JellyfinProvider implements MediaProvider {
  readonly type: SourceType = SourceType.JELLYFIN;

  private baseUrl(source: SourceConfig): string {
    let u = source.url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  private clientInfo(): string {
    return `MediaBrowser Client="LumenPlayer", Device="HarmonyOS", DeviceId="${AppEnv.deviceId}", Version="0.2.0"`;
  }

  private authHeader(source: SourceConfig, withToken: boolean): string {
    if (withToken && source.token.length > 0) {
      return `${this.clientInfo()}, Token="${source.token}"`;
    }
    return this.clientInfo();
  }

  private ensureAuthInProgress: Map<string, Promise<void>> = new Map<string, Promise<void>>();

  private async ensureAuth(source: SourceConfig): Promise<void> {
    if (source.token.length > 0 && source.userId.length > 0) {
      return;
    }
    const running = this.ensureAuthInProgress.get(source.id);
    if (running) {
      return running;
    }
    const p = this.login(source);
    this.ensureAuthInProgress.set(source.id, p);
    try {
      await p;
    } finally {
      this.ensureAuthInProgress.delete(source.id);
    }
  }

  private async login(source: SourceConfig): Promise<void> {
    if (source.username.length === 0) {
      throw new Error('Jellyfin 需要填写用户名和密码');
    }
    const headers: Record<string, string> = {};
    headers['Content-Type'] = 'application/json';
    headers['Accept'] = 'application/json';
    headers['Authorization'] = this.authHeader(source, false);
    const payload: JellyfinAuthPayload = {
      Username: source.username,
      Pw: source.password
    };
    const res = await httpRequest(`${this.baseUrl(source)}/Users/AuthenticateByName`, 'POST', headers,
      JSON.stringify(payload));
    if (res.status === 401) {
      throw new Error('Jellyfin 登录失败：用户名或密码错误');
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`Jellyfin 登录失败: HTTP ${res.status}`);
    }
    let data: JellyfinAuthResponse;
    try {
      data = JSON.parse(res.body) as JellyfinAuthResponse;
    } catch (e) {
      throw new Error('Jellyfin 登录响应解析失败');
    }
    if (!data.AccessToken || !data.User) {
      throw new Error('Jellyfin 登录响应异常');
    }
    source.token = data.AccessToken;
    source.userId = data.User.Id;
  }

  private apiHeaders(source: SourceConfig): Record<string, string> {
    const headers: Record<string, string> = {};
    headers['Authorization'] = this.authHeader(source, true);
    headers['Accept'] = 'application/json';
    return headers;
  }

  private async getJson(url: string, source: SourceConfig): Promise<string> {
    const res = await httpRequest(url, 'GET', this.apiHeaders(source), '');
    if (res.status === 401) {
      // token 失效：清空旧 token 并用保存的账号密码自动重新登录后重试一次
      source.token = '';
      source.userId = '';
      await this.ensureAuth(source);
      const retry = await httpRequest(url, 'GET', this.apiHeaders(source), '');
      if (retry.status === 401) {
        source.token = '';
        source.userId = '';
        throw new Error('Jellyfin 登录已过期，请重新登录');
      }
      if (retry.status < 200 || retry.status >= 300) {
        throw new Error(`Jellyfin 请求失败: HTTP ${retry.status}`);
      }
      return retry.body;
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`Jellyfin 请求失败: HTTP ${res.status}`);
    }
    return res.body;
  }

  private async fetchItems(url: string, source: SourceConfig): Promise<JellyfinItem[]> {
    const body = await this.getJson(url, source);
    try {
      const trimmed = body.trim();
      if (trimmed.startsWith('[')) {
        // /Items/Latest 等接口直接返回数组
        return JSON.parse(trimmed) as JellyfinItem[];
      }
      const data = JSON.parse(trimmed) as JellyfinItemsResponse;
      return data.Items ? data.Items : [];
    } catch (e) {
      return [];
    }
  }

  private imageUrl(base: string, itemId: string, imageType: string, tag: string, maxHeight: number,
    token: string): string {
    return `${base}/Items/${encodeURIComponent(itemId)}/Images/${imageType}` +
      `?tag=${encodeURIComponent(tag)}&maxHeight=${maxHeight}&quality=80&api_key=${encodeURIComponent(token)}`;
  }

  private pad2(n: number): string {
    return n < 10 ? `0${n}` : `${n}`;
  }

  private artistName(it: JellyfinItem): string {
    if (it.Artists && it.Artists.length > 0 && it.Artists[0].length > 0) {
      return it.Artists[0];
    }
    if (it.AlbumArtist && it.AlbumArtist.length > 0) {
      return it.AlbumArtist;
    }
    if (it.ArtistItems && it.ArtistItems.length > 0 && it.ArtistItems[0].Name &&
      it.ArtistItems[0].Name.length > 0) {
      return it.ArtistItems[0].Name;
    }
    return '';
  }

  private toMediaItem(it: JellyfinItem, base: string, token: string): MediaItem {
    const isSeries = it.Type === 'Series';
    const isMusicAlbum = it.Type === 'MusicAlbum';
    const isMusicArtist = it.Type === 'MusicArtist';
    const isMusicLibrary = it.Type === 'CollectionFolder' && it.CollectionType === 'music';
    const isDir = isSeries || it.Type === 'Folder' || it.Type === 'Season' ||
      it.Type === 'BoxSet' || it.Type === 'CollectionFolder' || it.Type === 'SeriesFolder' ||
      isMusicAlbum || isMusicArtist;
    let itemPath = it.Id;
    if (isSeries) {
      itemPath = `show:${it.Id}`;
    } else if (isMusicAlbum) {
      itemPath = `album:${it.Id}`;
    } else if (isMusicArtist) {
      itemPath = `artist:${it.Id}`;
    } else if (isMusicLibrary) {
      itemPath = `musiclib:${it.Id}`;
    }

    let poster = '';
    if (it.ImageTags && it.ImageTags['Primary'] && it.ImageTags['Primary'].length > 0) {
      poster = this.imageUrl(base, it.Id, 'Primary', it.ImageTags['Primary'], 360, token);
    } else if (it.Type === 'Audio' && it.AlbumId && it.AlbumId.length > 0 &&
      it.AlbumPrimaryImageTag && it.AlbumPrimaryImageTag.length > 0) {
      // 音频条目无自身封面时复用专辑封面
      poster = this.imageUrl(base, it.AlbumId, 'Primary', it.AlbumPrimaryImageTag, 360, token);
    }
    let backdrop = '';
    if (it.BackdropImageTags && it.BackdropImageTags.length > 0) {
      backdrop = this.imageUrl(base, it.Id, 'Backdrop', it.BackdropImageTags[0], 720, token);
    }

    let itemType = 'file';
    if (it.Type === 'Movie') {
      itemType = 'movie';
    } else if (it.Type === 'Series') {
      itemType = 'series';
    } else if (it.Type === 'Episode') {
      itemType = 'episode';
    } else if (it.Type === 'Season') {
      itemType = 'season';
    } else if (it.Type === 'Folder' || it.Type === 'BoxSet') {
      itemType = 'folder';
    } else if (it.Type === 'CollectionFolder') {
      itemType = 'library';
    } else if (it.Type === 'Video' || it.Type === 'MusicVideo') {
      itemType = 'video';
    } else if (it.Type === 'Audio') {
      itemType = 'audio';
    } else if (it.Type === 'MusicAlbum') {
      itemType = 'album';
    } else if (it.Type === 'MusicArtist') {
      itemType = 'artist';
    }

    let subTitle = '';
    if (it.Type === 'Audio') {
      const parts: string[] = [];
      const artist = this.artistName(it);
      if (artist.length > 0) {
        parts.push(artist);
      }
      if (it.Album && it.Album.length > 0) {
        parts.push(it.Album);
      }
      subTitle = parts.join(' · ');
    } else if (it.Type === 'MusicAlbum') {
      const artist = this.artistName(it);
      if (artist.length > 0) {
        subTitle = artist;
      } else if (it.ProductionYear !== undefined && it.ProductionYear > 0) {
        subTitle = `${it.ProductionYear}`;
      }
    } else if (it.Type === 'MusicArtist') {
      subTitle = '艺术家';
    } else if (it.Type === 'Episode') {
      const season = it.ParentIndexNumber !== undefined ? it.ParentIndexNumber : 0;
      const ep = it.IndexNumber !== undefined ? it.IndexNumber : 0;
      subTitle = `S${this.pad2(season)}E${this.pad2(ep)}`;
      if (it.SeriesName && it.SeriesName.length > 0) {
        subTitle = `${subTitle} · ${it.SeriesName}`;
      }
    } else if (it.ProductionYear !== undefined && it.ProductionYear > 0) {
      subTitle = `${it.ProductionYear}`;
    }
    if (isMusicLibrary) {
      subTitle = '音乐';
    }

    const runtimeMs = it.RunTimeTicks !== undefined && it.RunTimeTicks > 0
      ? Math.floor(it.RunTimeTicks / 10000) : 0;

    let genresText = '';
    if (it.Genres && it.Genres.length > 0) {
      genresText = it.Genres.join(' / ');
    }

    const item: MediaItem = {
      id: it.Id,
      name: it.Name,
      path: itemPath,
      isDir: isDir,
      size: 0,
      mimeType: it.Type,
      modified: 0,
      poster: poster,
      backdrop: backdrop,
      overview: it.Overview ? it.Overview : '',
      runtimeMs: runtimeMs,
      itemType: itemType,
      subTitle: subTitle,
      genres: genresText
    };
    if (it.CollectionType && it.CollectionType.length > 0) {
      item.collectionType = it.CollectionType;
    }
    if (it.ProductionYear !== undefined && it.ProductionYear > 0) {
      item.productionYear = it.ProductionYear;
    }
    if (it.CommunityRating !== undefined && it.CommunityRating > 0) {
      item.communityRating = it.CommunityRating;
    }
    if (it.SeriesId && it.SeriesId.length > 0) {
      item.seriesId = it.SeriesId;
    }
    if (it.SeriesName && it.SeriesName.length > 0) {
      item.seriesName = it.SeriesName;
    }
    if (it.ParentIndexNumber !== undefined) {
      item.seasonNumber = it.ParentIndexNumber;
    }
    if (it.IndexNumber !== undefined) {
      item.episodeNumber = it.IndexNumber;
    }
    if (it.UserData) {
      if (it.UserData.PlayedPercentage !== undefined && it.UserData.PlayedPercentage > 0) {
        item.playedPercent = Math.floor(it.UserData.PlayedPercentage);
      }
      if (it.UserData.PlaybackPositionTicks !== undefined && it.UserData.PlaybackPositionTicks > 0) {
        item.resumeMs = Math.floor(it.UserData.PlaybackPositionTicks / 10000);
      }
      if (it.UserData.IsFavorite === true) {
        item.favorite = true;
      }
    }
    this.applyExtendedMetadata(it, item, base, token);
    return item;
  }

  /** 映射详情扩展字段：演职人员、分级/宣传语/制片公司、媒体流信息（字段缺失时保持未设置） */
  private applyExtendedMetadata(it: JellyfinItem, item: MediaItem, base: string, token: string): void {
    if (it.OfficialRating && it.OfficialRating.length > 0) {
      item.officialRating = it.OfficialRating;
    }
    if (it.Taglines && it.Taglines.length > 0) {
      const lines: string[] = [];
      for (const t of it.Taglines) {
        const trimmed = t.trim();
        if (trimmed.length > 0) {
          lines.push(trimmed);
        }
      }
      if (lines.length > 0) {
        item.taglines = lines.join(' / ');
      }
    }
    if (it.Studios && it.Studios.length > 0) {
      const names: string[] = [];
      for (const s of it.Studios) {
        const n = s.Name ? s.Name.trim() : '';
        if (n.length > 0 && names.indexOf(n) < 0) {
          names.push(n);
        }
      }
      if (names.length > 0) {
        item.studios = names.join(' / ');
      }
    }
    if (it.People && it.People.length > 0) {
      const cast: MediaPerson[] = [];
      const directors: string[] = [];
      const writers: string[] = [];
      for (const p of it.People) {
        const name = p.Name ? p.Name.trim() : '';
        if (name.length === 0) {
          continue;
        }
        const typ = p.Type ? p.Type : '';
        if (typ === 'Director') {
          if (directors.indexOf(name) < 0) {
            directors.push(name);
          }
        } else if (typ === 'Writer') {
          if (writers.indexOf(name) < 0) {
            writers.push(name);
          }
        } else if (typ === 'Actor' || typ === 'GuestStar' || typ.length === 0) {
          let imageUrl = '';
          if (p.Id && p.Id.length > 0 && p.PrimaryImageTag && p.PrimaryImageTag.length > 0) {
            imageUrl = this.imageUrl(base, p.Id, 'Primary', p.PrimaryImageTag, 300, token);
          }
          const entry: MediaPerson = { name: name, type: typ.length > 0 ? typ : 'Actor' };
          if (p.Role && p.Role.trim().length > 0) {
            entry.role = p.Role.trim();
          }
          if (imageUrl.length > 0) {
            entry.imageUrl = imageUrl;
          }
          cast.push(entry);
        }
      }
      if (directors.length > 0) {
        item.directors = directors;
      }
      if (writers.length > 0) {
        item.writers = writers;
      }
      if (cast.length > 0) {
        item.cast = cast;
      }
    }
    const ms: JellyfinMediaSource | undefined = it.MediaSources && it.MediaSources.length > 0
      ? it.MediaSources[0] : undefined;
    if (ms) {
      if (ms.Container && ms.Container.length > 0) {
        item.container = ms.Container;
      }
      if (ms.Bitrate !== undefined && ms.Bitrate > 0) {
        item.bitrate = Math.floor(ms.Bitrate);
      }
      if (ms.Size !== undefined && ms.Size > 0) {
        item.size = Math.floor(ms.Size);
      }
      const streams: JellyfinMediaStream[] = ms.MediaStreams ? ms.MediaStreams : [];
      for (const st of streams) {
        if (st.Type === 'Video') {
          if (item.videoCodec === undefined && st.Codec && st.Codec.length > 0) {
            item.videoCodec = st.Codec.toLowerCase();
          }
          if (item.width === undefined && st.Width !== undefined && st.Width > 0) {
            item.width = Math.floor(st.Width);
          }
          if (item.height === undefined && st.Height !== undefined && st.Height > 0) {
            item.height = Math.floor(st.Height);
          }
          if (item.bitrate === undefined && st.BitRate !== undefined && st.BitRate > 0) {
            item.bitrate = Math.floor(st.BitRate);
          }
        } else if (st.Type === 'Audio') {
          if (item.audioCodec === undefined && st.Codec && st.Codec.length > 0) {
            item.audioCodec = st.Codec.toLowerCase();
          }
        }
      }
    }
    if (it.Type === 'BoxSet' || it.Type === 'Collection') {
      item.itemType = 'boxset';
      item.collectionId = it.Id;
    }
    if (item.width === undefined && it.Width !== undefined && it.Width > 0) {
      item.width = Math.floor(it.Width);
    }
    if (item.height === undefined && it.Height !== undefined && it.Height > 0) {
      item.height = Math.floor(it.Height);
    }
    if (item.container === undefined && it.Container && it.Container.length > 0) {
      item.container = it.Container;
    }
    if (it.MediaSources && it.MediaSources.length > 0) {
      const versions: MediaVersion[] = [];
      for (let i = 0; i < it.MediaSources.length; i++) {
        const source = it.MediaSources[i];
        if (source.Id && source.Id.length > 0) {
          versions.push(this.toMediaVersion(source, i));
        }
      }
      if (versions.length > 0) {
        item.versions = versions;
      }
    }
  }

  /** MediaSource -> 可读版本信息（分辨率 · 视频编码 · 容器 · 大小/码率） */
  private toMediaVersion(ms: JellyfinMediaSource, idx: number): MediaVersion {
    const streams: JellyfinMediaStream[] = ms.MediaStreams ? ms.MediaStreams : [];
    let width = 0;
    let height = 0;
    let vcodec = '';
    let acodec = '';
    let streamBitrate = 0;
    for (const st of streams) {
      if (st.Type === 'Video') {
        if (width === 0 && st.Width !== undefined && st.Width > 0) {
          width = Math.floor(st.Width);
        }
        if (height === 0 && st.Height !== undefined && st.Height > 0) {
          height = Math.floor(st.Height);
        }
        if (vcodec.length === 0 && st.Codec && st.Codec.length > 0) {
          vcodec = st.Codec.toLowerCase();
        }
        if (streamBitrate === 0 && st.BitRate !== undefined && st.BitRate > 0) {
          streamBitrate = Math.floor(st.BitRate);
        }
      } else if (st.Type === 'Audio') {
        if (acodec.length === 0 && st.Codec && st.Codec.length > 0) {
          acodec = st.Codec.toLowerCase();
        }
      }
    }
    const container = ms.Container && ms.Container.length > 0 ? ms.Container : '';
    const bitrate = ms.Bitrate !== undefined && ms.Bitrate > 0 ? Math.floor(ms.Bitrate) : streamBitrate;
    const size = ms.Size !== undefined && ms.Size > 0 ? Math.floor(ms.Size) : 0;
    const parts: string[] = [];
    if (height > 0) {
      parts.push(`${height}p`);
    }
    if (vcodec.length > 0) {
      parts.push(vcodec.toUpperCase());
    }
    if (container.length > 0) {
      parts.push(container.toUpperCase());
    }
    if (size > 0) {
      parts.push(formatSize(size));
    } else if (bitrate > 0) {
      parts.push(this.formatBitrateHint(bitrate));
    }
    const version: MediaVersion = {
      id: ms.Id,
      name: parts.length > 0 ? parts.join(' · ') : `版本 ${idx + 1}`
    };
    if (container.length > 0) {
      version.container = container;
    }
    if (size > 0) {
      version.size = size;
    }
    if (bitrate > 0) {
      version.bitrate = bitrate;
    }
    if (vcodec.length > 0) {
      version.videoCodec = vcodec;
    }
    if (acodec.length > 0) {
      version.audioCodec = acodec;
    }
    if (width > 0) {
      version.width = width;
    }
    if (height > 0) {
      version.height = height;
    }
    return version;
  }

  private formatBitrateHint(bps: number): string {
    if (bps >= 1000000) {
      return `${(bps / 1000000).toFixed(1)} Mbps`;
    }
    return `${Math.round(bps / 1000)} Kbps`;
  }

  /** 媒体分段标签（Intro/Outro/Recap/Preview/Commercial -> 中文） */
  private segmentLabel(type: string): string {
    if (type === 'Intro') {
      return '片头';
    }
    if (type === 'Outro') {
      return '片尾';
    }
    if (type === 'Recap') {
      return '前情提要';
    }
    if (type === 'Preview') {
      return '预告';
    }
    if (type === 'Commercial') {
      return '广告';
    }
    return type;
  }

  /** 获取媒体分段（/MediaSegments/{itemId}；失败或为空静默返回空数组） */
  private async fetchSegments(source: SourceConfig, base: string, itemId: string): Promise<MediaSegment[]> {
    try {
      const url = `${base}/MediaSegments/${encodeURIComponent(itemId)}` +
        '?includeSegmentTypes=Intro,Outro,Recap,Preview,Commercial';
      const body = await this.getJson(url, source);
      const data = JSON.parse(body) as JellyfinSegmentsResponse;
      const items: JellyfinSegmentItem[] = data && data.Items ? data.Items : [];
      const out: MediaSegment[] = [];
      for (const it of items) {
        if (!it.Type || it.Type.length === 0) {
          continue;
        }
        const startTicks = it.StartTicks !== undefined && it.StartTicks > 0 ? it.StartTicks : 0;
        const endTicks = it.EndTicks !== undefined && it.EndTicks > 0 ? it.EndTicks : 0;
        // 1 tick = 0.0001 ms
        const startMs = Math.floor(startTicks / 10000);
        const endMs = Math.floor(endTicks / 10000);
        if (endMs <= startMs) {
          continue;
        }
        out.push({
          type: it.Type,
          startMs: startMs,
          endMs: endMs,
          label: this.segmentLabel(it.Type)
        });
      }
      out.sort((a: MediaSegment, b: MediaSegment): number => a.startMs - b.startMs);
      return out;
    } catch (e) {
      return [];
    }
  }

  /** 获取 Trickplay 预览图元数据（失败/未生成返回 undefined） */
  private async fetchTrickplay(source: SourceConfig, base: string, itemId: string,
    mediaSourceId: string): Promise<TrickplayInfo | undefined> {
    try {
      const url = `${base}/Users/${source.userId}/Items/${encodeURIComponent(itemId)}`;
      const body = await this.getJson(url, source);
      const data = JSON.parse(body) as JellyfinTrickplayResponse;
      const tp = data.Trickplay;
      if (!tp) {
        return undefined;
      }
      // Jellyfin 返回结构：{ "<mediaSourceId>": { "<width>": TrickplayInfo } }
      const msKeys = Object.keys(tp);
      if (msKeys.length === 0) {
        return undefined;
      }
      let chosenMsId = '';
      if (mediaSourceId.length > 0 && tp[mediaSourceId] !== undefined) {
        chosenMsId = mediaSourceId;
      } else {
        chosenMsId = msKeys[0];
      }
      const widthMap = tp[chosenMsId];
      if (!widthMap) {
        return undefined;
      }
      const widthKeys = Object.keys(widthMap);
      let bestWidth = -1;
      let bestMeta: JellyfinTrickplayInfo | undefined = undefined;
      for (const wk of widthKeys) {
        const w = parseInt(wk);
        if (isNaN(w) || w <= 0) {
          continue;
        }
        const meta = widthMap[wk];
        if (!meta) {
          continue;
        }
        const count = meta.ThumbnailCount !== undefined ? meta.ThumbnailCount : 0;
        const interval = meta.Interval !== undefined ? meta.Interval : 0;
        if (count <= 0 || interval <= 0) {
          continue;
        }
        // 优先选择 320 宽度的预览图，接近预览气泡尺寸
        if (bestWidth < 0 || Math.abs(w - 320) < Math.abs(bestWidth - 320)) {
          bestWidth = w;
          bestMeta = meta;
        }
      }
      if (bestWidth < 0 || bestMeta === undefined) {
        return undefined;
      }
      const bestMsId = chosenMsId;
      const rawInterval = bestMeta.Interval !== undefined && bestMeta.Interval > 0 ? bestMeta.Interval : 10000;
      const intervalMs = rawInterval >= 1000 ? rawInterval : rawInterval * 1000;
      const width = bestMeta.Width !== undefined && bestMeta.Width > 0 ? bestMeta.Width : bestWidth;
      const height = bestMeta.Height !== undefined && bestMeta.Height > 0
        ? bestMeta.Height : Math.round(width * 9 / 16);
      const info: TrickplayInfo = {
        width: width,
        height: height,
        tileWidth: bestMeta.TileWidth !== undefined && bestMeta.TileWidth > 0 ? bestMeta.TileWidth : 10,
        tileHeight: bestMeta.TileHeight !== undefined && bestMeta.TileHeight > 0 ? bestMeta.TileHeight : 10,
        thumbnailCount: bestMeta.ThumbnailCount !== undefined ? bestMeta.ThumbnailCount : 0,
        intervalMs: intervalMs,
        tileUrlPrefix: `${base}/Videos/${encodeURIComponent(itemId)}/Trickplay/${bestWidth}/`,
        tileQuery: `?mediaSourceId=${encodeURIComponent(bestMsId)}`
      };
      return info;
    } catch (e) {
      return undefined;
    }
  }

  private readonly itemFields: string = 'Fields=Overview,RuntimeTicks,ImageTags,BackdropImageTags,ProductionYear,' +
    'Genres,CommunityRating,SeriesId,SeriesName,ParentIndexNumber,IndexNumber,' +
    'Artists,AlbumArtist,Album,AlbumId,AlbumPrimaryImageTag,OfficialRating,Taglines,Studios' +
    '&EnableImageTypes=Primary,Backdrop&ImageTypeLimit=1';

  /** 获取单条目详情（含简介、类型、评分、背景图、演职人员、媒体信息等完整字段） */
  async getItem(source: SourceConfig, itemId: string): Promise<MediaItem> {
    await this.ensureAuth(source);
    const base = this.baseUrl(source);
    const url = `${base}/Users/${source.userId}/Items/${encodeURIComponent(itemId)}` +
      '?Fields=Overview,Genres,ProductionYear,CommunityRating,SeriesId,SeriesName,RuntimeTicks,' +
      'ImageTags,BackdropImageTags,ParentIndexNumber,IndexNumber,Artists,AlbumArtist,Album,AlbumId,AlbumPrimaryImageTag,' +
      'People,MediaSources,MediaStreams,Studios,Taglines,OfficialRating,Container,Width,Height' +
      '&EnableImageTypes=Primary,Backdrop';
    const body = await this.getJson(url, source);
    let it: JellyfinItem;
    try {
      it = JSON.parse(body) as JellyfinItem;
    } catch (e) {
      throw new Error('Jellyfin 详情解析失败');
    }
    if (!it || !it.Id) {
      throw new Error('Jellyfin 详情响应异常');
    }
    return this.toMediaItem(it, base, source.token);
  }

  /** 相似推荐：GET /Items/{itemId}/Similar（失败返回空数组） */
  async getSimilar(source: SourceConfig, itemId: string): Promise<MediaItem[]> {
    if (itemId.length === 0) {
      return [];
    }
    try {
      await this.ensureAuth(source);
      const base = this.baseUrl(source);
      const uid = encodeURIComponent(source.userId);
      const url = `${base}/Items/${encodeURIComponent(itemId)}/Similar?UserId=${uid}&Limit=12` +
        '&Fields=Overview,Genres,ProductionYear,CommunityRating,RuntimeTicks,ImageTags,BackdropImageTags,' +
        'SeriesId,SeriesName,ParentIndexNumber,IndexNumber,OfficialRating,Taglines,Studios' +
        '&EnableImageTypes=Primary,Backdrop&ImageTypeLimit=1';
      const raw = await this.fetchItems(url, source);
      const out: MediaItem[] = [];
      for (const it of raw) {
        out.push(this.toMediaItem(it, base, source.token));
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** 合集/BoxSet 子项：GET /Users/{uid}/Items?ParentId=...（失败返回空数组） */
  async getChildren(source: SourceConfig, parentId: string): Promise<MediaItem[]> {
    if (parentId.length === 0) {
      return [];
    }
    try {
      await this.ensureAuth(source);
      const base = this.baseUrl(source);
      const uid = encodeURIComponent(source.userId);
      const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(parentId)}&Recursive=false` +
        '&SortBy=ProductionYear,SortName&SortOrder=Ascending' +
        '&Fields=Overview,Genres,ProductionYear,CommunityRating,RuntimeTicks,ImageTags,BackdropImageTags,' +
        'SeriesId,SeriesName,ParentIndexNumber,IndexNumber,OfficialRating,Taglines,Studios' +
        '&EnableImageTypes=Primary,Backdrop&ImageTypeLimit=1' +
        '&IncludeItemTypes=Movie,Episode,Video,Series,Season,Folder,BoxSet,MusicVideo,Audio,MusicAlbum,MusicArtist';
      const raw = await this.fetchItems(url, source);
      const out: MediaItem[] = [];
      for (const it of raw) {
        out.push(this.toMediaItem(it, base, source.token));
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  /** 生成排序/分页查询参数（options 未传时保持原有默认行为由调用方处理） */
  private pagingParams(options: ListOptions | undefined, defaultSort: string, defaultOrder: string): string {
    let sort = defaultSort;
    let order = defaultOrder;
    if (options) {
      if (options.sortBy && options.sortBy.length > 0) {
        sort = options.sortBy;
      }
      if (options.sortOrder && options.sortOrder.length > 0) {
        order = options.sortOrder;
      }
    }
    let s = `&SortBy=${encodeURIComponent(sort).split('%2C').join(',')}` +
      `&SortOrder=${encodeURIComponent(order)}`;
    if (options) {
      if (options.startIndex !== undefined && options.startIndex > 0) {
        s += `&StartIndex=${Math.floor(options.startIndex)}`;
      }
      if (options.limit !== undefined && options.limit > 0) {
        s += `&Limit=${Math.floor(options.limit)}`;
      }
    }
    return s;
  }

  /** 生成 Jellyfin 组合筛选参数（题材 / 年份 / 观看状态 / 最低评分） */
  private filterParams(options: ListOptions | undefined): string {
    if (!options) {
      return '';
    }
    let s = '';
    if (options.genres && options.genres.length > 0) {
      s += `&Genres=${encodeURIComponent(options.genres).split('%2C').join(',')}`;
    }
    if (options.years && options.years.length > 0) {
      s += `&Years=${encodeURIComponent(options.years).split('%2C').join(',')}`;
    }
    if (options.filters && options.filters.length > 0) {
      s += `&Filters=${encodeURIComponent(options.filters)}`;
    }
    if (options.minCommunityRating !== undefined && options.minCommunityRating > 0) {
      s += `&MinCommunityRating=${options.minCommunityRating}`;
    }
    return s;
  }

  /** 获取媒体库可用筛选项（题材 / 年份） */
  async getLibraryFacets(source: SourceConfig, parentId: string): Promise<LibraryFacets> {
    const out: LibraryFacets = { genres: [], years: [] };
    try {
      await this.ensureAuth(source);
      const base = this.baseUrl(source);
      const uid = encodeURIComponent(source.userId);
      const url = `${base}/Items/Filters?UserId=${uid}&ParentId=${encodeURIComponent(parentId)}`;
      const body = await this.getJson(url, source);
      const parsed = JSON.parse(body) as JellyfinFiltersResponse;
      if (parsed.Genres !== undefined && parsed.Genres.length > 0) {
        for (const g of parsed.Genres) {
          if (g.trim().length > 0) {
            out.genres.push(g.trim());
          }
        }
        out.genres.sort((a: string, b: string) => a.localeCompare(b));
      }
      if (parsed.Years !== undefined && parsed.Years.length > 0) {
        for (const y of parsed.Years) {
          const n = Number(y);
          if (n > 0 && out.years.indexOf(n) < 0) {
            out.years.push(n);
          }
        }
        out.years.sort((a: number, b: number) => b - a);
      }
    } catch (e) {
      // 筛选项获取失败时返回空列表，不影响浏览
    }
    return out;
  }

  /** 季/单集等不支持服务端分页的端点：本地应用筛选/排序/分页 */
  private applyLocalOptions(items: JellyfinItem[], options: ListOptions | undefined): JellyfinItem[] {
    if (!options) {
      return items;
    }
    let out = items.slice();
    if (options.itemTypes && options.itemTypes.length > 0) {
      const types = options.itemTypes.split(',');
      out = out.filter((it: JellyfinItem) => types.indexOf(it.Type) >= 0);
    }
    if (options.sortBy && options.sortBy.length > 0) {
      const key = options.sortBy;
      const desc = options.sortOrder === 'Descending';
      out.sort((a: JellyfinItem, b: JellyfinItem): number => {
        let cmp = 0;
        if (key === 'ProductionYear') {
          cmp = (a.ProductionYear ? a.ProductionYear : 0) - (b.ProductionYear ? b.ProductionYear : 0);
        } else if (key === 'CommunityRating') {
          cmp = (a.CommunityRating ? a.CommunityRating : 0) - (b.CommunityRating ? b.CommunityRating : 0);
        } else if (key === 'Runtime') {
          cmp = (a.RunTimeTicks ? a.RunTimeTicks : 0) - (b.RunTimeTicks ? b.RunTimeTicks : 0);
        } else {
          cmp = a.Name.localeCompare(b.Name);
        }
        return desc ? -cmp : cmp;
      });
    }
    const start = options.startIndex !== undefined && options.startIndex > 0 ? options.startIndex : 0;
    const limit = options.limit !== undefined && options.limit > 0 ? options.limit : 0;
    if (start > 0 || limit > 0) {
      out = limit > 0 ? out.slice(start, start + limit) : out.slice(start);
    }
    return out;
  }

  async list(source: SourceConfig, path: string, options?: ListOptions): Promise<MediaItem[]> {
    await this.ensureAuth(source);
    const base = this.baseUrl(source);
    const uid = encodeURIComponent(source.userId);
    const itemTypes = options && options.itemTypes && options.itemTypes.length > 0 ? options.itemTypes : '';
    let raw: JellyfinItem[] = [];
    if (path.length === 0 || path === 'libraries') {
      // 根路径 / 我的媒体库：列出媒体库
      raw = await this.fetchItems(`${base}/Users/${uid}/Views`, source);
    } else if (path === 'home:nextup') {
      // 下一集：NextUp
      const url = `${base}/Shows/NextUp?UserId=${uid}&Limit=20&${this.itemFields}`;
      raw = await this.fetchItems(url, source);
    } else if (path === 'home:resume') {
      // 继续观看：保留播放进度的条目
      const url = `${base}/Users/${uid}/Items/Resume?Limit=30&MediaTypes=Video&Recursive=true` +
        `&${this.itemFields}`;
      raw = await this.fetchItems(url, source);
    } else if (path === 'home:latest') {
      // 最近添加
      const url = `${base}/Users/${uid}/Items/Latest?Limit=30&${this.itemFields}`;
      raw = await this.fetchItems(url, source);
    } else if (path === 'home:audio') {
      // 最近音乐：按添加时间倒序的音频曲目
      try {
        const url = `${base}/Users/${uid}/Items?Recursive=true&IncludeItemTypes=Audio` +
          `&SortBy=DateCreated,SortName&SortOrder=Descending&Limit=20&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      } catch (e) {
        raw = [];
      }
    } else if (path === 'home:favorites') {
      // 我的收藏
      if (!options) {
        const url = `${base}/Users/${uid}/Items?Recursive=true&Filters=IsFavorite&Limit=60` +
          `&IncludeItemTypes=Movie,Series,Episode,Video&SortBy=SortName&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      } else {
        const include = itemTypes.length > 0 ? itemTypes : 'Movie,Series,Episode,Video';
        const url = `${base}/Users/${uid}/Items?Recursive=true&Filters=IsFavorite` +
          `&IncludeItemTypes=${encodeURIComponent(include)}${this.pagingParams(options, 'SortName', 'Ascending')}` +
          `&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      }
    } else if (path.startsWith('search:')) {
      // 搜索：电影 / 剧集 / 单集 / 音乐
      const term = options && options.searchTerm && options.searchTerm.length > 0
        ? options.searchTerm.trim() : path.substring(7).trim();
      if (term.length === 0) {
        return [];
      }
      if (!options) {
        const url = `${base}/Users/${uid}/Items?Recursive=true&SearchTerm=${encodeURIComponent(term)}` +
          `&Limit=60&IncludeItemTypes=Movie,Series,Episode,Video,BoxSet&SortBy=SortName&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      } else {
        const include = itemTypes.length > 0 ? itemTypes : 'Movie,Series,Episode,Video,BoxSet';
        const url = `${base}/Users/${uid}/Items?Recursive=true&SearchTerm=${encodeURIComponent(term)}` +
          `&IncludeItemTypes=${encodeURIComponent(include)}${this.pagingParams(options, 'SortName', 'Ascending')}` +
          `&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      }
    } else if (path.startsWith('album:')) {
      // 音乐专辑曲目
      const albumId = path.substring(6).trim();
      if (albumId.length === 0) {
        return [];
      }
      if (!options) {
        const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(albumId)}` +
          `&IncludeItemTypes=Audio&SortBy=ParentIndexNumber,IndexNumber&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      } else {
        const include = itemTypes.length > 0 ? itemTypes : 'Audio';
        const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(albumId)}` +
          `&IncludeItemTypes=${encodeURIComponent(include)}` +
          `${this.pagingParams(options, 'ParentIndexNumber,IndexNumber', 'Ascending')}&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      }
    } else if (path.startsWith('artist:')) {
      // 音乐艺术家：专辑（可通过 options.itemTypes 切为曲目）
      const artistId = path.substring(7).trim();
      if (artistId.length === 0) {
        return [];
      }
      if (!options) {
        const url = `${base}/Users/${uid}/Items?Recursive=true&IncludeItemTypes=MusicAlbum` +
          `&ArtistIds=${encodeURIComponent(artistId)}&SortBy=SortName&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      } else {
        const include = itemTypes.length > 0 ? itemTypes : 'MusicAlbum';
        const url = `${base}/Users/${uid}/Items?Recursive=true&IncludeItemTypes=${encodeURIComponent(include)}` +
          `&ArtistIds=${encodeURIComponent(artistId)}${this.pagingParams(options, 'SortName', 'Ascending')}` +
          `&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      }
    } else if (path.startsWith('musiclib:')) {
      // 音乐媒体库：直接子项（艺术家/专辑/曲目）
      const libId = path.substring(9).trim();
      if (libId.length === 0) {
        return [];
      }
      const defaultMusicTypes = 'MusicArtist,MusicAlbum,Audio,MusicVideo';
      if (!options) {
        const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(libId)}&Recursive=false` +
          `&SortBy=SortName&SortOrder=Ascending&IncludeItemTypes=${defaultMusicTypes}&${this.itemFields}`;
        raw = await this.fetchItems(url, source);
      } else {
        const include = itemTypes.length > 0 ? itemTypes : defaultMusicTypes;
        const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(libId)}&Recursive=false` +
          `${this.pagingParams(options, 'SortName', 'Ascending')}&${this.itemFields}` +
          `&IncludeItemTypes=${encodeURIComponent(include)}`;
        raw = await this.fetchItems(url, source);
      }
    } else if (path.startsWith('seasons:')) {
      // 剧集的季列表：/Shows/{seriesId}/Seasons
      const seriesId = path.substring(8);
      const url = `${base}/Shows/${encodeURIComponent(seriesId)}/Seasons?UserId=${uid}` +
        `&${this.itemFields}`;
      raw = this.applyLocalOptions(await this.fetchItems(url, source), options);
    } else if (path.startsWith('episodes:')) {
      // 剧集的单季剧集：episodes:<seriesId>:<seasonId>，seasonId 省略则列出全部
      const rest = path.substring(9);
      const sep = rest.indexOf(':');
      let seriesId = rest;
      let seasonId = '';
      if (sep > 0) {
        seriesId = rest.substring(0, sep);
        seasonId = rest.substring(sep + 1);
      }
      let url = `${base}/Shows/${encodeURIComponent(seriesId)}/Episodes?UserId=${uid}`;
      if (seasonId.length > 0) {
        url += `&SeasonId=${encodeURIComponent(seasonId)}`;
      }
      url += `&${this.itemFields}`;
      raw = this.applyLocalOptions(await this.fetchItems(url, source), options);
    } else if (path.startsWith('show:')) {
      const seriesId = path.substring(5);
      const url = `${base}/Shows/${encodeURIComponent(seriesId)}/Episodes?UserId=${uid}` +
        `&${this.itemFields}`;
      raw = this.applyLocalOptions(await this.fetchItems(url, source), options);
    } else {
      // 媒体库/文件夹内容：包含影视与音乐类型（按 CollectionType 通过 musiclib: 分流音乐库）
      if (!options) {
        const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(path)}` +
          '&Recursive=false&SortBy=SortName&SortOrder=Ascending' +
          `&${this.itemFields}` +
          '&IncludeItemTypes=Movie,Episode,Video,Series,Season,Folder,BoxSet,MusicVideo,Audio,MusicAlbum,MusicArtist';
        raw = await this.fetchItems(url, source);
      } else {
        const include = itemTypes.length > 0 ? itemTypes :
          'Movie,Episode,Video,Series,Season,Folder,BoxSet,MusicVideo,Audio,MusicAlbum,MusicArtist';
        const recursive = options.recursive === true ? 'true' : 'false';
        const url = `${base}/Users/${uid}/Items?ParentId=${encodeURIComponent(path)}&Recursive=${recursive}` +
          `${this.pagingParams(options, 'SortName', 'Ascending')}${this.filterParams(options)}` +
          `&${this.itemFields}&IncludeItemTypes=${encodeURIComponent(include)}`;
        raw = await this.fetchItems(url, source);
      }
    }
    const items: MediaItem[] = [];
    for (const it of raw) {
      if (it.Type === 'CollectionFolder') {
        // 媒体库：用该媒体库的首个条目封面（若有）
        const mapped = this.toMediaItem(it, base, source.token);
        mapped.isDir = true;
        mapped.itemType = 'library';
        items.push(mapped);
      } else {
        items.push(this.toMediaItem(it, base, source.token));
      }
    }
    return items;
  }

  /** 外挂字幕流判断：IsExternal / DeliveryMethod='External' / 非容器内（带文件路径且未显式声明内嵌） */
  private isExternalSubtitleStream(st: JellyfinMediaStream): boolean {
    if (st.IsExternal === true) {
      return true;
    }
    if (st.DeliveryMethod === 'External') {
      return true;
    }
    if (st.IsExternal === undefined && st.DeliveryMethod === undefined &&
      st.Path !== undefined && st.Path.length > 0) {
      return true;
    }
    return false;
  }

  /** 设备支持直连的视频编码（保守列表；其余如 vp8/vp9/av1/flv1/h263/wmv3/rv40 走服务端转码） */
  private readonly directVideoCodecs: string[] = ['h264', 'hevc', 'mpeg4', 'mpeg2video'];
  /** 设备支持直连的容器（webm/flv/avi 等走服务端转码） */
  private readonly directContainers: string[] = ['mp4', 'mkv', 'mov', 'ts', 'm4v'];

  /** 判断当前媒体源是否可直连播放（纯音频始终直连） */
  private canDirectPlay(ms: JellyfinMediaSource, isAudio: boolean): boolean {
    if (isAudio) {
      return true;
    }
    const streams: JellyfinMediaStream[] = ms.MediaStreams ? ms.MediaStreams : [];
    let hasVideo = false;
    let videoCodec = '';
    for (const st of streams) {
      if (st.Type === 'Video') {
        hasVideo = true;
        videoCodec = st.Codec ? st.Codec.toLowerCase() : '';
        break;
      }
    }
    if (hasVideo && this.directVideoCodecs.indexOf(videoCodec) < 0) {
      return false;
    }
    if (ms.Container && ms.Container.length > 0) {
      const parts = ms.Container.toLowerCase().split(',');
      let anySupported = false;
      for (const p of parts) {
        if (this.directContainers.indexOf(p.trim()) >= 0) {
          anySupported = true;
          break;
        }
      }
      if (!anySupported) {
        return false;
      }
    }
    return true;
  }

  private firstVideoCodec(ms: JellyfinMediaSource): string {
    const streams: JellyfinMediaStream[] = ms.MediaStreams ? ms.MediaStreams : [];
    for (const st of streams) {
      if (st.Type === 'Video' && st.Codec && st.Codec.length > 0) {
        return st.Codec.toLowerCase();
      }
    }
    return '';
  }

  /** 构造/补齐转码 HLS master.m3u8 地址：优先 PlaybackInfo 返回的 TranscodingUrl */
  private buildTranscodeUrl(base: string, source: SourceConfig, itemId: string, mediaSourceId: string,
    info: JellyfinPlaybackInfo | undefined, ms: JellyfinMediaSource): string {
    const token = encodeURIComponent(source.token);
    if (ms.TranscodingUrl && ms.TranscodingUrl.length > 0) {
      const tu = ms.TranscodingUrl;
      let full = '';
      if (tu.startsWith('http://') || tu.startsWith('https://')) {
        full = tu;
      } else if (tu.startsWith('/')) {
        full = `${base}${tu}`;
      } else {
        full = `${base}/${tu}`;
      }
      const lower = full.toLowerCase();
      if (lower.indexOf('api_key=') < 0 && lower.indexOf('apikey=') < 0) {
        full += (full.indexOf('?') >= 0 ? '&' : '?') + `api_key=${token}`;
      }
      return full;
    }
    // 兜底：按 Jellyfin 12.x 实测可用参数构造 master.m3u8
    const sessionId = info && info.PlaySessionId && info.PlaySessionId.length > 0
      ? info.PlaySessionId : `${Date.now()}`;
    const deviceId = encodeURIComponent(AppEnv.deviceId);
    const id = encodeURIComponent(itemId);
    const msid = encodeURIComponent(mediaSourceId);
    return `${base}/videos/${id}/master.m3u8?DeviceId=${deviceId}&MediaSourceId=${msid}` +
      '&VideoCodec=h264&AudioCodec=aac&TranscodingProtocol=hls&TranscodingContainer=ts&SegmentContainer=ts' +
      `&PlaySessionId=${encodeURIComponent(sessionId)}&MaxStreamingBitrate=8000000` +
      '&VideoBitrate=7808000&AudioBitrate=192000&RequireAvc=false' +
      `&api_key=${token}`;
  }

  /** POST PlaybackInfo 使用的设备能力描述（仅直连支持列表内的编码/容器，外挂字幕不做压制） */
  private deviceProfileJson(): string {
    return '{"DeviceProfile":{"MaxStreamingBitrate":8000000,' +
      '"DirectPlayProfiles":[' +
      '{"Container":"mp4,mkv,mov,ts,m4v","Type":"Video","VideoCodec":"h264,hevc,mpeg4,mpeg2video",' +
      '"AudioCodec":"aac,mp3,ac3,eac3,flac,opus,vorbis"},' +
      '{"Container":"mp3,aac,m4a,flac,wav,ogg,opus","Type":"Audio","AudioCodec":"mp3,aac,flac,wav,opus,vorbis"}],' +
      '"TranscodingProfiles":[{"Container":"ts","Type":"Video","VideoCodec":"h264","AudioCodec":"aac",' +
      '"Protocol":"hls","Context":"Streaming","BreakOnNonKeyFrames":false}],' +
      '"SubtitleProfiles":[' +
      '{"Format":"srt","Method":"External"},{"Format":"subrip","Method":"External"},' +
      '{"Format":"vtt","Method":"External"},{"Format":"ass","Method":"External"},' +
      '{"Format":"ssa","Method":"External"},{"Format":"smi","Method":"External"}]}}';
  }

  /** 获取 PlaybackInfo（优先 POST 带 DeviceProfile 以拿到 TranscodingUrl；失败回退 GET；失败返回 undefined） */
  private async fetchPlaybackInfo(source: SourceConfig, itemId: string): Promise<JellyfinPlaybackInfo | undefined> {
    const base = this.baseUrl(source);
    const userId = encodeURIComponent(source.userId);
    const id = encodeURIComponent(itemId);
    // 1) POST /Items/{id}/PlaybackInfo?UserId=...（带 DeviceProfile，返回 MediaStreams + TranscodingUrl）
    try {
      const headers = this.apiHeaders(source);
      headers['Content-Type'] = 'application/json';
      const postUrl = `${base}/Items/${id}/PlaybackInfo?UserId=${userId}`;
      const res = await httpRequest(postUrl, 'POST', headers, this.deviceProfileJson(), 6000);
      if (res.status >= 200 && res.status < 300) {
        const data = JSON.parse(res.body) as JellyfinPlaybackInfo;
        if (data && data.MediaSources && data.MediaSources.length > 0) {
          return data;
        }
      }
    } catch (e) {
      // 回退 GET
    }
    // 2) GET /Items/{id}/PlaybackInfo?UserId=...（Jellyfin 12.4.0 实测支持）
    // 3) 旧版本 /Users/{uid}/Items/{id}/PlaybackInfo
    const urls: string[] = [
      `${base}/Items/${id}/PlaybackInfo?UserId=${userId}`,
      `${base}/Users/${userId}/Items/${id}/PlaybackInfo`
    ];
    for (const url of urls) {
      try {
        const res = await httpRequest(url, 'GET', this.apiHeaders(source), '', 6000);
        if (res.status >= 200 && res.status < 300) {
          const data = JSON.parse(res.body) as JellyfinPlaybackInfo;
          if (data && data.MediaSources && data.MediaSources.length > 0) {
            return data;
          }
        }
      } catch (e) {
        // 尝试下一个端点
      }
    }
    return undefined;
  }

  async resolve(source: SourceConfig, item: MediaItem): Promise<PlaybackResource> {
    await this.ensureAuth(source);
    const base = this.baseUrl(source);
    const isAudioItem = item.itemType === 'audio' || item.mimeType === 'Audio';
    let mediaSourceId = item.id;
    const subtitleSources: SubtitleSource[] = [];
    let transcodeUrl = '';
    let playbackInfo: JellyfinPlaybackInfo | undefined = undefined;
    let chosenSource: JellyfinMediaSource | undefined = undefined;
    try {
      const info = await this.fetchPlaybackInfo(source, item.id);
      playbackInfo = info;
      if (info && info.MediaSources && info.MediaSources.length > 0) {
        let ms = info.MediaSources[0];
        // 指定了版本时优先选择匹配的 MediaSource，否则使用第一个
        if (item.selectedVersionId !== undefined && item.selectedVersionId.length > 0) {
          for (const cand of info.MediaSources) {
            if (cand.Id === item.selectedVersionId) {
              ms = cand;
              break;
            }
          }
        }
        chosenSource = ms;
        if (ms.Id && ms.Id.length > 0) {
          mediaSourceId = ms.Id;
        }
        const streams: JellyfinMediaStream[] = ms.MediaStreams ? ms.MediaStreams : [];
        for (const st of streams) {
          if (st.Type !== 'Subtitle') {
            continue;
          }
          // 内嵌字幕交给 AVPlayer 原生轨道（getTrackDescription/selectTrack），仅外挂字幕生成下载源
          if (!this.isExternalSubtitleStream(st)) {
            continue;
          }
          const codec = st.Codec ? st.Codec : '';
          const ext = subtitleExtForCodec(codec);
          const subUrl = `${base}/Videos/${encodeURIComponent(item.id)}/${encodeURIComponent(mediaSourceId)}` +
            `/Subtitles/${st.Index}/Stream.${ext}?api_key=${encodeURIComponent(source.token)}`;
          let label = '';
          if (st.DisplayTitle && st.DisplayTitle.length > 0) {
            label = st.DisplayTitle;
          } else if (st.Name && st.Name.length > 0) {
            label = st.Name;
          } else if (st.Title && st.Title.length > 0) {
            label = st.Title;
          } else if (st.Language && st.Language.length > 0) {
            label = st.Language.toUpperCase();
          } else {
            label = `字幕 ${st.Index + 1}`;
          }
          subtitleSources.push({
            label: label,
            kind: 'remote',
            url: subUrl,
            headers: {},
            mime: subtitleMimeForCodec(codec),
            language: st.Language ? st.Language : ''
          });
        }
        // 不支持的视频编码/容器（VP9/FLV 等）切换 Jellyfin 转码 HLS；纯音频与 H264/HEVC 等维持直连
        if (!isAudioItem && !this.canDirectPlay(ms, isAudioItem)) {
          transcodeUrl = this.buildTranscodeUrl(base, source, item.id, mediaSourceId, info, ms);
          const vCodec = this.firstVideoCodec(ms);
          console.info(`[LumenJellyfin] transcode item=${item.id} codec=${vCodec} url=${transcodeUrl} ` +
            `container=${ms.Container ? ms.Container : ''}`);
        }
      }
    } catch (e) {
      // PlaybackInfo 失败不影响直连流播放，保持原有 URL
    }
    // 多版本列表：来自 PlaybackInfo 的全部 MediaSources；失败时回退 item.versions
    const versions: MediaVersion[] = [];
    if (playbackInfo && playbackInfo.MediaSources && playbackInfo.MediaSources.length > 0) {
      for (let i = 0; i < playbackInfo.MediaSources.length; i++) {
        const msItem = playbackInfo.MediaSources[i];
        if (msItem.Id && msItem.Id.length > 0) {
          versions.push(this.toMediaVersion(msItem, i));
        }
      }
    }
    if (versions.length === 0 && item.versions !== undefined && item.versions.length > 0) {
      for (const v of item.versions) {
        versions.push(v);
      }
    }
    // 媒体分段（片头/片尾等）与 Trickplay 预览图：失败/未生成时静默忽略
    let segments: MediaSegment[] = [];
    let trickplay: TrickplayInfo | undefined = undefined;
    if (!isAudioItem) {
      segments = await this.fetchSegments(source, base, item.id);
      trickplay = await this.fetchTrickplay(source, base, item.id, mediaSourceId);
    }
    // 直连流通过 api_key 查询参数鉴权，无需额外请求头，AVPlayer 走标准 HTTP 渐进式播放路径
    const headers: Record<string, string> = {};
    let url = transcodeUrl;
    if (url.length === 0) {
      url = `${base}/Videos/${encodeURIComponent(item.id)}/stream?static=true` +
        `&mediaSourceId=${encodeURIComponent(mediaSourceId)}&api_key=${encodeURIComponent(source.token)}`;
    }
    const res: PlaybackResource = {
      kind: 'remote',
      url: url,
      title: item.name,
      headers: headers,
      startPositionMs: item.resumeMs !== undefined ? item.resumeMs : 0,
      sourceId: source.id,
      itemId: item.id,
      subTitle: item.subTitle ? item.subTitle : ''
    };
    if (subtitleSources.length > 0) {
      res.subtitleSources = subtitleSources;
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
    if (item.itemType === 'audio' || item.mimeType === 'Audio') {
      res.isAudio = true;
    }
    if (segments.length > 0) {
      res.segments = segments;
    }
    if (trickplay !== undefined) {
      res.trickplay = trickplay;
    }
    if (versions.length > 0) {
      res.versions = versions;
      let currentId = item.selectedVersionId !== undefined ? item.selectedVersionId : '';
      if (chosenSource && chosenSource.Id && chosenSource.Id.length > 0) {
        currentId = chosenSource.Id;
      }
      if (currentId.length === 0) {
        currentId = versions[0].id;
      }
      res.currentVersionId = currentId;
    }
    return res;
  }

  /** 回传播放进度（positionMs 毫秒 -> Jellyfin Ticks） */
  async reportProgress(source: SourceConfig, itemId: string, positionMs: number, durationMs: number,
    paused: boolean): Promise<void> {
    if (source.token.length === 0 || source.userId.length === 0 || itemId.length === 0) {
      return;
    }
    const ticks = Math.max(0, Math.floor(positionMs * 10000));
    const base = this.baseUrl(source);
    const url = `${base}/Users/${source.userId}/PlayingItems/${encodeURIComponent(itemId)}/Progress` +
      `?positionTicks=${ticks}&isPaused=${paused}&canSeek=true` +
      `&playMethod=DirectStream&api_key=${encodeURIComponent(source.token)}`;
    const headers: Record<string, string> = {};
    headers['Authorization'] = this.authHeader(source, true);
    headers['Content-Type'] = 'application/json';
    try {
      await httpRequest(url, 'POST', headers, '{}', 8000);
    } catch (e) {
      // 进度回传失败不影响播放
    }
  }

  /** 切换收藏状态（POST / DELETE /Users/{uid}/FavoriteItems/{itemId}） */
  async toggleFavorite(source: SourceConfig, itemId: string, current: boolean): Promise<boolean> {
    await this.ensureAuth(source);
    const base = this.baseUrl(source);
    const url = `${base}/Users/${source.userId}/FavoriteItems/${encodeURIComponent(itemId)}`;
    const headers: Record<string, string> = {};
    headers['Authorization'] = this.authHeader(source, true);
    headers['Content-Type'] = 'application/json';
    const method = current ? 'DELETE' : 'POST';
    const res = await httpRequest(url, method, headers, '{}', 8000);
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`切换收藏失败: HTTP ${res.status}`);
    }
    return !current;
  }
}
