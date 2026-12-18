import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../../common/AppEnv';
import { httpRequest, HttpResult } from '../../common/HttpClient';
import { SourceConfig, SourceType } from '../../model/MediaModels';
import { SourceManager } from '../SourceManager';
import { JellyfinAuth, JellyfinLoginResult, jellyfinBaseUrl } from './JellyfinAuth';

/** Jellyfin 书籍 / 照片条目（列表展示所需字段） */
export interface JellyfinLibraryItem {
  id: string;
  name: string;
  overview: string;
  year: number;
  genres: string;
  /** Primary 图片 tag；为空表示该条目无封面 */
  imageTag: string;
}

interface RawJellyfinItem {
  Id?: string;
  Name?: string;
  Overview?: string;
  ProductionYear?: number;
  Genres?: string[];
  ImageTags?: Record<string, string>;
}

interface RawJellyfinItemsResponse {
  Items?: RawJellyfinItem[];
}

/** 与 JellyfinProvider 一致的客户端信息（Jellyfin 12.x 使用 Authorization 头鉴权） */
export function jellyfinClientInfo(): string {
  return `MediaBrowser Client="LumenPlayer", Device="HarmonyOS", DeviceId="${AppEnv.deviceId}", Version="0.2.0"`;
}

export function jellyfinAuthHeader(source: SourceConfig, withToken: boolean): string {
  if (withToken && source.token.length > 0) {
    return `${jellyfinClientInfo()}, Token="${source.token}"`;
  }
  return jellyfinClientInfo();
}

/** 获取所有 Jellyfin 类型数据源 */
export async function loadJellyfinSources(): Promise<SourceConfig[]> {
  const all = await SourceManager.load();
  const out: SourceConfig[] = [];
  for (const s of all) {
    if (s.type === SourceType.JELLYFIN) {
      out.push(s);
    }
  }
  return out;
}

/** 补全 Jellyfin 登录态：token / userId 缺失且已有账号密码时自动登录并持久化 */
export async function ensureJellyfinAuth(source: SourceConfig): Promise<void> {
  if (source.token.length > 0 && source.userId.length > 0) {
    return;
  }
  if (source.username.trim().length === 0) {
    throw new Error('Jellyfin 未登录，请在设置中重新登录');
  }
  const base = jellyfinBaseUrl(source.url);
  if (base.length === 0) {
    throw new Error('Jellyfin 服务器地址为空，请在设置中检查');
  }
  const result: JellyfinLoginResult = await JellyfinAuth.login(base, source.username, source.password);
  source.token = result.token;
  source.userId = result.userId;
  await SourceManager.updateSource(source.id, { token: result.token, userId: result.userId });
}

async function fetchItems(
  source: SourceConfig,
  itemType: string,
  fields: string,
  sortBy: string,
  sortOrder: string,
  limit: number
): Promise<JellyfinLibraryItem[]> {
  const base = jellyfinBaseUrl(source.url);
  if (base.length === 0) {
    throw new Error('Jellyfin 服务器地址为空，请在设置中检查');
  }
  await ensureJellyfinAuth(source);
  if (source.userId.length === 0) {
    throw new Error('Jellyfin 用户信息缺失，请在设置中重新登录');
  }
  const url = `${base}/Users/${encodeURIComponent(source.userId)}/Items` +
    `?IncludeItemTypes=${itemType}&Recursive=true&Fields=${fields}` +
    `&SortBy=${sortBy}&SortOrder=${sortOrder}&Limit=${limit}`;
  const headers: Record<string, string> = {};
  headers['Authorization'] = jellyfinAuthHeader(source, true);
  headers['Accept'] = 'application/json';
  let res: HttpResult;
  try {
    res = await httpRequest(url, 'GET', headers, '', 20000);
  } catch (e) {
    const err = e as Error;
    throw new Error(`无法连接 Jellyfin 服务器：${err.message ? err.message : '网络错误'}`);
  }
  if (res.status === 401) {
    source.token = '';
    throw new Error('Jellyfin 登录已过期，请返回后重试或重新登录');
  }
  if (res.status < 200 || res.status >= 300) {
    throw new Error(`加载失败：HTTP ${res.status}`);
  }
  let parsed: RawJellyfinItemsResponse;
  try {
    parsed = JSON.parse(res.body) as RawJellyfinItemsResponse;
  } catch (e) {
    throw new Error('Jellyfin 响应解析失败');
  }
  if (!parsed || typeof parsed !== 'object' || !Array.isArray(parsed.Items)) {
    return [];
  }
  const rawItems: RawJellyfinItem[] = parsed.Items;
  const items: JellyfinLibraryItem[] = [];
  for (const raw of rawItems) {
    if (!raw || typeof raw !== 'object') {
      continue;
    }
    const id = typeof raw.Id === 'string' ? raw.Id : '';
    if (id.length === 0) {
      continue;
    }
    const rawName = typeof raw.Name === 'string' ? raw.Name.trim() : '';
    const overview = typeof raw.Overview === 'string' ? raw.Overview.trim() : '';
    const year = typeof raw.ProductionYear === 'number' && !isNaN(raw.ProductionYear) ? raw.ProductionYear : 0;
    let genres = '';
    if (Array.isArray(raw.Genres)) {
      const parts: string[] = [];
      for (const g of raw.Genres) {
        if (typeof g === 'string' && g.trim().length > 0) {
          parts.push(g.trim());
        }
      }
      genres = parts.join(' / ');
    }
    let imageTag = '';
    if (raw.ImageTags && typeof raw.ImageTags === 'object') {
      const tag = raw.ImageTags['Primary'];
      if (typeof tag === 'string') {
        imageTag = tag;
      }
    }
    items.push({
      id: id,
      name: rawName.length > 0 ? rawName : '未命名',
      overview: overview,
      year: year,
      genres: genres,
      imageTag: imageTag
    });
  }
  return items;
}

/** 获取书籍列表 */
export async function fetchBooks(source: SourceConfig): Promise<JellyfinLibraryItem[]> {
  return fetchItems(source, 'Book', 'Overview,Genres,ProductionYear,ImageTags', 'SortName', 'Ascending', 100);
}

/** 获取照片列表 */
export async function fetchPhotos(source: SourceConfig): Promise<JellyfinLibraryItem[]> {
  return fetchItems(source, 'Photo', 'ImageTags,ProductionYear,Overview,Path', 'DateCreated', 'Descending', 200);
}

export function bookCoverUrl(source: SourceConfig, itemId: string): string {
  const base = jellyfinBaseUrl(source.url);
  return `${base}/Items/${encodeURIComponent(itemId)}/Images/Primary` +
    `?api_key=${encodeURIComponent(source.token)}&maxHeight=320`;
}

export function photoThumbUrl(source: SourceConfig, itemId: string): string {
  const base = jellyfinBaseUrl(source.url);
  return `${base}/Items/${encodeURIComponent(itemId)}/Images/Primary` +
    `?api_key=${encodeURIComponent(source.token)}&maxWidth=420&quality=80`;
}

export function photoFullUrl(source: SourceConfig, itemId: string): string {
  const base = jellyfinBaseUrl(source.url);
  return `${base}/Items/${encodeURIComponent(itemId)}/Images/Primary` +
    `?api_key=${encodeURIComponent(source.token)}&maxWidth=2000&quality=92`;
}

function sanitizeId(id: string): string {
  let out = '';
  for (let i = 0; i < id.length; i++) {
    const ch = id.charAt(i);
    const code = id.charCodeAt(i);
    const isDigit = code >= 48 && code <= 57;
    const isUpper = code >= 65 && code <= 90;
    const isLower = code >= 97 && code <= 122;
    if (isDigit || isUpper || isLower || ch === '-' || ch === '_') {
      out += ch;
    } else {
      out += '_';
    }
  }
  return out.length > 0 ? out : 'book';
}

function cacheRoot(): string {
  return AppEnv.cacheDir.length > 0 ? AppEnv.cacheDir : AppEnv.filesDir;
}

export function bookCacheDir(): string {
  return `${cacheRoot()}/books`;
}

/** EPUB 缓存文件路径（zlib.decompressFile 要求 .zip 后缀） */
export function bookCacheZipPath(itemId: string): string {
  return `${bookCacheDir()}/${sanitizeId(itemId)}.zip`;
}

export function bookExtractDir(itemId: string): string {
  return `${bookCacheDir()}/${sanitizeId(itemId)}_extract`;
}

export function ensureDirSync(dir: string): void {
  try {
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
  } catch (e) {
    try {
      fs.mkdirSync(dir, true);
    } catch (e2) {
      throw new Error('无法创建缓存目录');
    }
  }
}

/** 清除某本书的下载缓存与解压标记（重试时强制重新下载 / 解压） */
export function clearBookCache(itemId: string): void {
  const zip = bookCacheZipPath(itemId);
  try {
    if (fs.accessSync(zip)) {
      fs.unlinkSync(zip);
    }
  } catch (e) {
    // 忽略清理失败
  }
  const marker = `${bookExtractDir(itemId)}/META-INF/container.xml`;
  try {
    if (fs.accessSync(marker)) {
      fs.unlinkSync(marker);
    }
  } catch (e) {
    // 忽略清理失败
  }
}

function writeBinaryAtomic(destPath: string, data: ArrayBuffer): void {
  const tmp = `${destPath}.part`;
  try {
    if (fs.accessSync(tmp)) {
      fs.unlinkSync(tmp);
    }
    const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, data);
    } finally {
      fs.closeSync(file);
    }
    if (fs.accessSync(destPath)) {
      fs.unlinkSync(destPath);
    }
    fs.renameSync(tmp, destPath);
  } catch (e) {
    try {
      if (fs.accessSync(tmp)) {
        fs.unlinkSync(tmp);
      }
    } catch (e2) {
      // 忽略清理失败
    }
    throw new Error('写入本地缓存失败');
  }
}

/**
 * 下载书籍文件到 `${cacheDir}/books/{id}.zip`。
 * 已存在且大小 > 0 时跳过下载（force=true 除外）。
 */
export async function downloadBookFile(source: SourceConfig, itemId: string, force: boolean = false): Promise<string> {
  if (itemId.length === 0) {
    throw new Error('缺少书籍 Id');
  }
  const base = jellyfinBaseUrl(source.url);
  if (base.length === 0) {
    throw new Error('Jellyfin 服务器地址为空，请在设置中检查');
  }
  await ensureJellyfinAuth(source);
  ensureDirSync(bookCacheDir());
  const zipPath = bookCacheZipPath(itemId);
  if (!force) {
    try {
      if (fs.accessSync(zipPath) && fs.statSync(zipPath).size > 0) {
        return zipPath;
      }
    } catch (e) {
      // 缓存不可用时重新下载
    }
  }
  const url = `${base}/Items/${encodeURIComponent(itemId)}/Download` +
    `?api_key=${encodeURIComponent(source.token)}`;
  const headers: Record<string, string> = {};
  headers['Authorization'] = jellyfinAuthHeader(source, true);
  headers['Accept'] = '*/*';
  const req = http.createHttp();
  let resp: http.HttpResponse | undefined = undefined;
  try {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 20000,
      readTimeout: 60000,
      usingCache: false,
      maxLimit: 100 * 1024 * 1024
    };
    resp = await req.request(url, options);
  } catch (e) {
    const err = e as Error;
    throw new Error(`无法连接 Jellyfin 服务器：${err.message ? err.message : '网络错误'}`);
  } finally {
    req.destroy();
  }
  if (resp === undefined) {
    throw new Error('下载失败：无响应');
  }
  const code = resp.responseCode;
  if (code === 401) {
    source.token = '';
    throw new Error('Jellyfin 登录已过期，请重试或重新登录');
  }
  if (code === 404) {
    throw new Error('未找到书籍文件（HTTP 404）');
  }
  if (code < 200 || code >= 300) {
    throw new Error(`下载失败：HTTP ${code}`);
  }
  const data = resp.result;
  if (!(data instanceof ArrayBuffer)) {
    throw new Error('下载响应不是二进制数据');
  }
  if (data.byteLength <= 0) {
    throw new Error('下载的书籍文件为空');
  }
  writeBinaryAtomic(zipPath, data);
  return zipPath;
}
