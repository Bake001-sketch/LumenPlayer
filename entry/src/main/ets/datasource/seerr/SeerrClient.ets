import { httpRequest, HttpResult } from '../../common/HttpClient';

/** GET /api/v1/status 响应 */
export interface SeerrStatus {
  version: string;
  commitTag: string;
  updateAvailable: boolean;
}

interface SeerrStatusRaw {
  version?: string;
  commitTag?: string;
  updateAvailable?: boolean;
}

interface SeerrRequestBriefRaw {
  id?: number;
  status?: number;
}

interface SeerrMediaInfoRaw {
  id?: number;
  tmdbId?: number;
  status?: number;
  requests?: SeerrRequestBriefRaw[];
}

interface SeerrDiscoverItemRaw {
  id?: number;
  mediaType?: string;
  title?: string;
  name?: string;
  overview?: string;
  posterPath?: string;
  backdropPath?: string;
  releaseDate?: string;
  firstAirDate?: string;
  mediaInfo?: SeerrMediaInfoRaw;
}

interface SeerrDiscoverResponseRaw {
  page?: number;
  totalPages?: number;
  totalResults?: number;
  results?: SeerrDiscoverItemRaw[];
}

interface SeerrCreateRequestBody {
  mediaType: string;
  mediaId: number;
}

/** 页面使用的统一媒体条目（已过滤 person 并完成字段映射） */
export interface SeerrMediaItem {
  /** TMDB Id */
  id: number;
  /** movie / tv */
  mediaType: string;
  title: string;
  year: string;
  overview: string;
  posterUrl: string;
  backdropUrl: string;
  /** Seerr mediaInfo.status（1 unknown / 2 pending / 3 processing / 4 partial / 5 available / 6 blacklisted / 7 deleted） */
  mediaStatus: number;
  /** 最近一次请求状态（1 pending / 2 approved / 3 declined / 4 failed / 5 completed） */
  requestStatus: number;
  requested: boolean;
  available: boolean;
  statusLabel: string;
}

/** 创建请求结果（HTTP 错误转为结构化结果，便于页面做友好提示） */
export interface SeerrRequestResult {
  ok: boolean;
  status: number;
  message: string;
  alreadyExists: boolean;
}

function tmdbImage(path?: string, size: string = 'w342'): string {
  if (typeof path !== 'string') {
    return '';
  }
  const p = path.trim();
  if (p.length === 0) {
    return '';
  }
  if (p.startsWith('/')) {
    return `https://image.tmdb.org/t/p/${size}${p}`;
  }
  return p;
}

function extractYear(raw: SeerrDiscoverItemRaw, mediaType: string): string {
  let date = '';
  if (mediaType === 'movie') {
    date = raw.releaseDate ? raw.releaseDate : '';
  } else {
    date = raw.firstAirDate ? raw.firstAirDate : '';
  }
  if (date.length === 0) {
    date = raw.releaseDate ? raw.releaseDate : (raw.firstAirDate ? raw.firstAirDate : '');
  }
  const d = date.trim();
  if (d.length >= 4) {
    const head = d.substring(0, 4);
    if (head >= '1000' && head <= '9999') {
      return head;
    }
  }
  return '';
}

function latestRequestStatus(info?: SeerrMediaInfoRaw): number {
  if (!info || !info.requests || info.requests.length === 0) {
    return 0;
  }
  let latest = 0;
  for (const r of info.requests) {
    if (typeof r.status === 'number' && r.status > 0) {
      latest = r.status;
    }
  }
  return latest;
}

function resolveStatus(mediaStatus: number, requestStatus: number): string {
  if (mediaStatus === 5) {
    return '可用';
  }
  if (mediaStatus === 4) {
    return '部分可用';
  }
  if (mediaStatus === 3) {
    return '处理中';
  }
  if (mediaStatus === 2) {
    return '已请求';
  }
  if (mediaStatus === 6) {
    return '已拉黑';
  }
  if (mediaStatus === 7) {
    return '已删除';
  }
  if (requestStatus === 1) {
    return '已请求';
  }
  if (requestStatus === 2) {
    return '处理中';
  }
  if (requestStatus === 3) {
    return '请求被拒绝';
  }
  if (requestStatus === 4) {
    return '请求失败';
  }
  if (requestStatus === 5) {
    return '可用';
  }
  return '';
}

function mapRawItem(raw: SeerrDiscoverItemRaw): SeerrMediaItem | undefined {
  let mt = typeof raw.mediaType === 'string' ? raw.mediaType.toLowerCase() : '';
  if (mt === 'person') {
    return undefined;
  }
  if (mt === 'tvshow') {
    mt = 'tv';
  }
  if (mt !== 'movie' && mt !== 'tv') {
    if (raw.title && raw.title.length > 0) {
      mt = 'movie';
    } else if (raw.name && raw.name.length > 0) {
      mt = 'tv';
    } else {
      return undefined;
    }
  }
  const id = typeof raw.id === 'number' ? raw.id : 0;
  if (id <= 0) {
    return undefined;
  }
  const title = mt === 'movie'
    ? (raw.title ? raw.title : (raw.name ? raw.name : ''))
    : (raw.name ? raw.name : (raw.title ? raw.title : ''));
  const mediaStatus = raw.mediaInfo && typeof raw.mediaInfo.status === 'number' ? raw.mediaInfo.status : 0;
  const requestStatus = latestRequestStatus(raw.mediaInfo);
  const available = mediaStatus === 5 || mediaStatus === 4;
  let requested = available || mediaStatus === 2 || mediaStatus === 3 || mediaStatus === 6 || mediaStatus === 7;
  if (requestStatus === 1 || requestStatus === 2 || requestStatus === 5) {
    requested = true;
  }
  return {
    id: id,
    mediaType: mt,
    title: title,
    year: extractYear(raw, mt),
    overview: raw.overview ? raw.overview.trim() : '',
    posterUrl: tmdbImage(raw.posterPath, 'w342'),
    backdropUrl: tmdbImage(raw.backdropPath, 'w780'),
    mediaStatus: mediaStatus,
    requestStatus: requestStatus,
    requested: requested,
    available: available,
    statusLabel: resolveStatus(mediaStatus, requestStatus)
  };
}

/** Seerr / Overseerr API 客户端（/api/v1，X-Api-Key 鉴权） */
export class SeerrClient {
  private baseUrl: string;
  private apiKey: string;

  constructor(url: string, apiKey: string) {
    let u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    this.baseUrl = u;
    this.apiKey = apiKey.trim();
  }

  private headers(hasBody: boolean): Record<string, string> {
    const h: Record<string, string> = {};
    h['X-Api-Key'] = this.apiKey;
    h['Accept'] = 'application/json';
    if (hasBody) {
      h['Content-Type'] = 'application/json';
    }
    return h;
  }

  private async send(path: string, method: string, body: string): Promise<HttpResult> {
    try {
      return await httpRequest(`${this.baseUrl}${path}`, method, this.headers(body.length > 0), body, 15000);
    } catch (err) {
      const e = err as Error;
      const detail = e && e.message ? e.message : '网络错误';
      throw new Error(`无法连接 Seerr 服务器：${detail}`);
    }
  }

  private errorText(status: number): string {
    if (status === 401 || status === 403) {
      return 'Seerr API Key 无效或无权限';
    }
    if (status === 404) {
      return 'Seerr 接口不存在，请确认服务器地址';
    }
    return `Seerr 请求失败：HTTP ${status}`;
  }

  private parseList(body: string): SeerrMediaItem[] {
    let resp: SeerrDiscoverResponseRaw;
    try {
      resp = JSON.parse(body) as SeerrDiscoverResponseRaw;
    } catch (e) {
      throw new Error('Seerr 响应解析失败');
    }
    const out: SeerrMediaItem[] = [];
    const list = resp && resp.results ? resp.results : [];
    for (const raw of list) {
      const item = mapRawItem(raw);
      if (item) {
        out.push(item);
      }
    }
    return out;
  }

  /** 测试连接与鉴权：GET /api/v1/status */
  async testConnection(): Promise<SeerrStatus> {
    const res = await this.send('/api/v1/status', 'GET', '');
    if (res.status < 200 || res.status >= 300) {
      throw new Error(this.errorText(res.status));
    }
    let raw: SeerrStatusRaw;
    try {
      raw = JSON.parse(res.body) as SeerrStatusRaw;
    } catch (e) {
      throw new Error('Seerr 状态响应解析失败');
    }
    return {
      version: raw && typeof raw.version === 'string' ? raw.version : '',
      commitTag: raw && typeof raw.commitTag === 'string' ? raw.commitTag : '',
      updateAvailable: raw && raw.updateAvailable === true
    };
  }

  /** 热门：GET /api/v1/discover/trending?page=1 */
  async getTrending(page: number = 1): Promise<SeerrMediaItem[]> {
    const res = await this.send(`/api/v1/discover/trending?page=${page}`, 'GET', '');
    if (res.status < 200 || res.status >= 300) {
      throw new Error(this.errorText(res.status));
    }
    return this.parseList(res.body);
  }

  /** 热门电影：GET /api/v1/discover/movies?page=1 */
  async getDiscoverMovies(page: number = 1): Promise<SeerrMediaItem[]> {
    const res = await this.send(`/api/v1/discover/movies?page=${page}`, 'GET', '');
    if (res.status < 200 || res.status >= 300) {
      throw new Error(this.errorText(res.status));
    }
    return this.parseList(res.body);
  }

  /** 热门剧集：GET /api/v1/discover/tv?page=1 */
  async getDiscoverTv(page: number = 1): Promise<SeerrMediaItem[]> {
    const res = await this.send(`/api/v1/discover/tv?page=${page}`, 'GET', '');
    if (res.status < 200 || res.status >= 300) {
      throw new Error(this.errorText(res.status));
    }
    return this.parseList(res.body);
  }

  /** 热门内容；trending 不可用时回退到 discover/movies + discover/tv */
  async getTrendingWithFallback(): Promise<SeerrMediaItem[]> {
    try {
      return await this.getTrending(1);
    } catch (e) {
      // 回退到电影 + 剧集
    }
    const movies = await this.getDiscoverMovies(1);
    const tv = await this.getDiscoverTv(1);
    const merged: SeerrMediaItem[] = [];
    const seen: string[] = [];
    const maxLen = movies.length >= tv.length ? movies.length : tv.length;
    for (let i = 0; i < maxLen; i++) {
      if (i < movies.length) {
        const m = movies[i];
        const k = `${m.mediaType}_${m.id}`;
        if (seen.indexOf(k) < 0) {
          seen.push(k);
          merged.push(m);
        }
      }
      if (i < tv.length) {
        const t = tv[i];
        const k = `${t.mediaType}_${t.id}`;
        if (seen.indexOf(k) < 0) {
          seen.push(k);
          merged.push(t);
        }
      }
    }
    return merged;
  }

  /** 搜索：GET /api/v1/search?query=...&page=1 */
  async search(query: string, page: number = 1): Promise<SeerrMediaItem[]> {
    const q = query.trim();
    if (q.length === 0) {
      return [];
    }
    const res = await this.send(`/api/v1/search?query=${encodeURIComponent(q)}&page=${page}`, 'GET', '');
    if (res.status < 200 || res.status >= 300) {
      throw new Error(this.errorText(res.status));
    }
    return this.parseList(res.body);
  }

  /** 提交请求：POST /api/v1/request { mediaType, mediaId } */
  async createRequest(mediaType: string, mediaId: number): Promise<SeerrRequestResult> {
    const payload: SeerrCreateRequestBody = { mediaType: mediaType, mediaId: mediaId };
    let res: HttpResult;
    try {
      res = await this.send('/api/v1/request', 'POST', JSON.stringify(payload));
    } catch (err) {
      const e = err as Error;
      return {
        ok: false,
        status: 0,
        message: e && e.message ? e.message : '请求失败',
        alreadyExists: false
      };
    }
    if (res.status >= 200 && res.status < 300) {
      return { ok: true, status: res.status, message: '已提交请求', alreadyExists: false };
    }
    if (res.status === 409) {
      return { ok: false, status: 409, message: '已存在请求', alreadyExists: true };
    }
    if (res.status === 400) {
      return { ok: false, status: 400, message: '请求失败：需要配置媒体库或参数无效', alreadyExists: false };
    }
    if (res.status === 401 || res.status === 403) {
      return { ok: false, status: res.status, message: 'Seerr API Key 无效或无权限', alreadyExists: false };
    }
    if (res.status === 429) {
      return { ok: false, status: 429, message: '请求过于频繁，请稍后再试', alreadyExists: false };
    }
    return { ok: false, status: res.status, message: `请求失败：HTTP ${res.status}`, alreadyExists: false };
  }
}
