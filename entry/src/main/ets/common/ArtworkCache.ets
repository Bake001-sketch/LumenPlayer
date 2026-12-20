/**
 * 海报/背景图本地缓存：
 * - WebDAV 图片 URL 中的 userinfo 不可靠（Image 组件无法注入 Authorization 头），
 *   这里剥离 userinfo，用显式 Basic 鉴权头下载二进制图片到应用沙箱，
 *   返回 Image 组件可加载的 file:// 本地路径。
 * - 磁盘缓存路径：${AppEnv.filesDir}/artwork/<safeSourceId>/<hash>.<ext>
 * - 内存去重（同一 cacheKey 仅一个进行中请求）、全局并发上限 4、失败负缓存 30 秒。
 */
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppEnv } from './AppEnv';
import { SourceConfig, SourceType } from '../model/MediaModels';

const MAX_CONCURRENCY: number = 4;
const MAX_IMAGE_BYTES: number = 12 * 1024 * 1024;
const NEG_TTL_MS: number = 30000;
/** 缓存容量上限：总字节数 / 文件数（超出时按 mtime 最旧淘汰） */
const MAX_CACHE_BYTES: number = 200 * 1024 * 1024;
const MAX_CACHE_FILES: number = 600;
/** 重定向手动跟随最大跳数 */
const MAX_REDIRECT_HOPS: number = 3;
/** 刚写入/正在返回的文件保护窗口（秒），淘汰时跳过 */
const PROTECT_RECENT_SEC: number = 10;

interface CacheEntry {
  path: string;
  size: number;
  mtime: number;
}

export class ArtworkCache {
  private static activeCount: number = 0;
  private static waiters: Array<() => void> = [];
  private static inflight: Map<string, Promise<string>> = new Map<string, Promise<string>>();
  private static failedUntil: Map<string, number> = new Map<string, number>();
  private static activePaths: Set<string> = new Set<string>();

  /** 规范化：剥离 scheme://userinfo@host 中的 userinfo（取 authority 中最后一个 @） */
  static stripUserinfo(url: string): string {
    const schemeIdx = url.indexOf('://');
    if (schemeIdx < 0) {
      return url;
    }
    const afterScheme = schemeIdx + 3;
    const slash = url.indexOf('/', afterScheme);
    const authorityEnd = slash >= 0 ? slash : url.length;
    const authority = url.substring(afterScheme, authorityEnd);
    const at = authority.lastIndexOf('@');
    if (at < 0) {
      return url;
    }
    return `${url.substring(0, afterScheme)}${authority.substring(at + 1)}${url.substring(authorityEnd)}`;
  }

  private static authHeaders(source: SourceConfig): Record<string, string> {
    const headers: Record<string, string> = {};
    if (source.type === SourceType.JELLYFIN) {
      // Jellyfin 12 的 Trickplay 雪碧图端点不接受 api_key 查询参数，需要 Authorization 头
      if (source.token.length > 0) {
        headers['Authorization'] =
          `MediaBrowser Client="LumenPlayer", Device="HarmonyOS", DeviceId="${AppEnv.deviceId}", Version="0.2.0", Token="${source.token}"`;
      }
      return headers;
    }
    if (source.username.length === 0) {
      return headers;
    }
    const raw = `${source.username}:${source.password}`;
    const encoded = new util.Base64Helper().encodeToStringSync(new util.TextEncoder().encodeInto(raw));
    headers['Authorization'] = `Basic ${encoded}`;
    return headers;
  }

  private static baseFilesDir(): string {
    let base = AppEnv.filesDir;
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  private static safeSourceId(sourceId: string): string {
    let out = '';
    for (let i = 0; i < sourceId.length && out.length < 48; i++) {
      const ch = sourceId.charAt(i);
      const isAlnum = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9');
      if (isAlnum || ch === '_' || ch === '-' || ch === '.') {
        out += ch;
      } else {
        out += '_';
      }
    }
    return out.length > 0 ? out : 'default';
  }

  private static artworkRoot(): string {
    const base = ArtworkCache.baseFilesDir();
    if (base.length === 0) {
      return '';
    }
    return `${base}/artwork`;
  }

  private static hashString(input: string): string {
    let h1 = 0x811c9dc5;
    let h2 = 5381;
    for (let i = 0; i < input.length; i++) {
      const c = input.charCodeAt(i);
      h1 ^= c;
      h1 = Math.imul(h1, 0x01000193);
      h2 = (Math.imul(h2, 33) + c) | 0;
    }
    const a = (h1 >>> 0).toString(16);
    const b = (h2 >>> 0).toString(16);
    return `${a}${b}`;
  }

  private static inferExt(url: string): string {
    let clean = url;
    const q = clean.indexOf('?');
    if (q >= 0) {
      clean = clean.substring(0, q);
    }
    const h = clean.indexOf('#');
    if (h >= 0) {
      clean = clean.substring(0, h);
    }
    const slash = clean.lastIndexOf('/');
    const seg = slash >= 0 ? clean.substring(slash + 1) : clean;
    const dot = seg.lastIndexOf('.');
    if (dot < 0) {
      return 'jpg';
    }
    const ext = seg.substring(dot + 1).toLowerCase();
    if (ext === 'jpg' || ext === 'jpeg' || ext === 'png' || ext === 'webp' || ext === 'gif') {
      return ext;
    }
    return 'jpg';
  }

  private static toFileUri(path: string): string {
    return `file://${path}`;
  }

  private static isValidFile(path: string): boolean {
    try {
      if (!fs.accessSync(path)) {
        return false;
      }
      const st = fs.statSync(path);
      return st.size > 0;
    } catch (e) {
      return false;
    }
  }

  private static async acquire(): Promise<void> {
    if (ArtworkCache.activeCount < MAX_CONCURRENCY) {
      ArtworkCache.activeCount++;
      return;
    }
    await new Promise<void>((resolve: () => void) => {
      ArtworkCache.waiters.push(resolve);
    });
  }

  private static release(): void {
    if (ArtworkCache.waiters.length > 0) {
      const next = ArtworkCache.waiters.shift();
      if (next !== undefined) {
        next();
      }
      return;
    }
    ArtworkCache.activeCount--;
    if (ArtworkCache.activeCount < 0) {
      ArtworkCache.activeCount = 0;
    }
  }

  /**
   * 解析图片为本地 file:// URI；失败返回 ''。
   * @param source 当前数据源（提供 Basic 凭据）
   * @param url item.poster / item.backdrop（可能含 userinfo，也可能不含）
   * @param cacheHint 可选缓存命名 key（缺省按 source.id + 规范化 URL 派生）
   */
  static resolve(source: SourceConfig, url: string, cacheHint?: string): Promise<string> {
    const trimmed = url.trim();
    if (trimmed.length === 0) {
      return Promise.resolve('');
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return Promise.resolve('');
    }
    const root = ArtworkCache.artworkRoot();
    if (root.length === 0) {
      return Promise.resolve('');
    }
    const normUrl = ArtworkCache.stripUserinfo(trimmed);
    const hint = cacheHint !== undefined && cacheHint.length > 0 ? cacheHint : '';
    const cacheKey = hint.length > 0 ? `${source.id}|${hint}|${normUrl}` : `${source.id}|${normUrl}`;
    return ArtworkCache.resolveKey(source, normUrl, cacheKey, root);
  }

  private static resolveKey(source: SourceConfig, normUrl: string, cacheKey: string, root: string): Promise<string> {
    const running = ArtworkCache.inflight.get(cacheKey);
    if (running !== undefined) {
      return running;
    }
    const dir = `${root}/${ArtworkCache.safeSourceId(source.id)}`;
    const destPath = `${dir}/${ArtworkCache.hashString(cacheKey)}.${ArtworkCache.inferExt(normUrl)}`;
    if (ArtworkCache.isValidFile(destPath)) {
      return Promise.resolve(ArtworkCache.toFileUri(destPath));
    }
    const failUntil = ArtworkCache.failedUntil.get(cacheKey);
    if (failUntil !== undefined && Date.now() < failUntil) {
      return Promise.resolve('');
    }
    const task: Promise<string> = ArtworkCache.runDownload(source, normUrl, destPath)
      .then((path: string) => {
        ArtworkCache.inflight.delete(cacheKey);
        if (path.length > 0) {
          ArtworkCache.failedUntil.delete(cacheKey);
        } else {
          ArtworkCache.failedUntil.set(cacheKey, Date.now() + NEG_TTL_MS);
        }
        return path;
      })
      .catch(() => {
        ArtworkCache.inflight.delete(cacheKey);
        ArtworkCache.failedUntil.set(cacheKey, Date.now() + NEG_TTL_MS);
        return '';
      });
    ArtworkCache.inflight.set(cacheKey, task);
    return task;
  }

  private static async runDownload(source: SourceConfig, normUrl: string, destPath: string): Promise<string> {
    await ArtworkCache.acquire();
    ArtworkCache.activePaths.add(destPath);
    try {
      if (ArtworkCache.isValidFile(destPath)) {
        return ArtworkCache.toFileUri(destPath);
      }
      const headers = ArtworkCache.authHeaders(source);
      const data = await ArtworkCache.fetchBinary(normUrl, headers);
      if (data === undefined) {
        return '';
      }
      const size = data.byteLength;
      if (size <= 0 || size > MAX_IMAGE_BYTES) {
        return '';
      }
      if (!ArtworkCache.writeAtomic(destPath, data)) {
        return '';
      }
      ArtworkCache.evictIfNeeded(destPath);
      return ArtworkCache.toFileUri(destPath);
    } catch (e) {
      return '';
    } finally {
      ArtworkCache.activePaths.delete(destPath);
      ArtworkCache.release();
    }
  }

  /** 解析同源/跨源判断：返回 scheme://authority */
  private static originOf(url: string): string {
    const schemeIdx = url.indexOf('://');
    if (schemeIdx < 0) {
      return '';
    }
    const after = schemeIdx + 3;
    const slash = url.indexOf('/', after);
    return (slash >= 0 ? url.substring(0, slash) : url).toLowerCase();
  }

  private static sameOrigin(a: string, b: string): boolean {
    const oa = ArtworkCache.originOf(a);
    const ob = ArtworkCache.originOf(b);
    return oa.length > 0 && oa === ob;
  }

  /** 将 Location 解析为绝对地址（支持绝对、协议相对、根相对、路径相对） */
  private static resolveRedirect(current: string, location: string): string {
    const loc = location.trim();
    if (loc.length === 0) {
      return '';
    }
    if (loc.startsWith('http://') || loc.startsWith('https://')) {
      return loc;
    }
    if (loc.startsWith('//')) {
      const schemeIdx = current.indexOf('://');
      if (schemeIdx < 0) {
        return '';
      }
      return `${current.substring(0, schemeIdx + 1)}${loc}`;
    }
    const origin = ArtworkCache.originOf(current);
    if (origin.length === 0) {
      return '';
    }
    if (loc.startsWith('/')) {
      // 使用原始大小写 origin 拼接
      const schemeIdx = current.indexOf('://');
      const after = schemeIdx + 3;
      const slash = current.indexOf('/', after);
      const rawOrigin = slash >= 0 ? current.substring(0, slash) : current;
      return `${rawOrigin}${loc}`;
    }
    const q = current.indexOf('?');
    const baseNoQuery = q >= 0 ? current.substring(0, q) : current;
    const lastSlash = baseNoQuery.lastIndexOf('/');
    const originSlash = current.indexOf('/', current.indexOf('://') + 3);
    const rawOrigin = originSlash >= 0 ? current.substring(0, originSlash) : current;
    const dir = lastSlash >= rawOrigin.length && originSlash >= 0
      ? baseNoQuery.substring(0, lastSlash + 1) : `${rawOrigin}/`;
    return `${dir}${loc}`;
  }

  private static headerValue(header: Object, name: string): string {
    try {
      const rec = header as Record<string, string>;
      const lower = name.toLowerCase();
      const keys = Object.keys(rec);
      for (const k of keys) {
        if (k.toLowerCase() === lower) {
          const v = rec[k];
          if (typeof v === 'string') {
            return v;
          }
        }
      }
    } catch (e) {
      // 忽略解析失败
    }
    return '';
  }

  private static withoutAuth(headers: Record<string, string>): Record<string, string> {
    const out: Record<string, string> = {};
    const keys = Object.keys(headers);
    for (const k of keys) {
      if (k.toLowerCase() !== 'authorization') {
        out[k] = headers[k];
      }
    }
    return out;
  }

  private static isRedirectCode(code: number): boolean {
    return code === 301 || code === 302 || code === 303 || code === 307 || code === 308;
  }

  private static async fetchBinary(url: string, headers: Record<string, string>): Promise<ArrayBuffer | undefined> {
    // 关闭底层自动重定向（maxRedirects=0），手动跟随最多 MAX_REDIRECT_HOPS 跳：
    // 同源保留 Authorization，跨源去掉凭据；仅最终 200 才返回数据写缓存。
    let currentUrl = url;
    let currentHeaders = headers;
    for (let hop = 0; hop <= MAX_REDIRECT_HOPS; hop++) {
      const req = http.createHttp();
      try {
        const options: http.HttpRequestOptions = {
          method: http.RequestMethod.GET,
          header: currentHeaders,
          expectDataType: http.HttpDataType.ARRAY_BUFFER,
          connectTimeout: 15000,
          readTimeout: 20000,
          usingCache: false,
          maxRedirects: 0
        };
        const resp = await req.request(currentUrl, options);
        const code = resp.responseCode;
        if (code === 200) {
          const result = resp.result;
          if (!(result instanceof ArrayBuffer)) {
            console.info(`[ArtworkCache] non-binary 200 url=${currentUrl}`);
            return undefined;
          }
          return result;
        }
        if (ArtworkCache.isRedirectCode(code)) {
          const location = ArtworkCache.headerValue(resp.header, 'location');
          if (location.length === 0) {
            console.info(`[ArtworkCache] redirect ${code} without location url=${currentUrl}`);
            return undefined;
          }
          if (hop >= MAX_REDIRECT_HOPS) {
            console.info(`[ArtworkCache] redirect too many hops (${MAX_REDIRECT_HOPS}) url=${currentUrl}`);
            return undefined;
          }
          const nextUrl = ArtworkCache.resolveRedirect(currentUrl, location);
          if (nextUrl.length === 0) {
            console.info(`[ArtworkCache] redirect ${code} bad location=${location}`);
            return undefined;
          }
          const sameOrigin = ArtworkCache.sameOrigin(currentUrl, nextUrl);
          if (!sameOrigin) {
            currentHeaders = ArtworkCache.withoutAuth(currentHeaders);
          }
          console.info(`[ArtworkCache] redirect ${code} hop=${hop + 1} sameOrigin=${sameOrigin} ` +
            `from=${currentUrl} to=${nextUrl}`);
          currentUrl = nextUrl;
          continue;
        }
        console.info(`[ArtworkCache] http ${code} url=${currentUrl}`);
        return undefined;
      } catch (e) {
        console.info(`[ArtworkCache] request failed url=${currentUrl} err=${e}`);
        return undefined;
      } finally {
        req.destroy();
      }
    }
    return undefined;
  }

  /** 目录扫描并按容量上限淘汰：总量（字节/文件数）超限时按 mtime 最旧删除 */
  private static evictIfNeeded(keepPath: string): void {
    try {
      const root = ArtworkCache.artworkRoot();
      if (root.length === 0 || !fs.accessSync(root)) {
        return;
      }
      const entries: CacheEntry[] = [];
      let totalBytes = 0;
      const sourceDirs = fs.listFileSync(root);
      for (const sd of sourceDirs) {
        const dirPath = `${root}/${sd}`;
        try {
          const dirStat = fs.statSync(dirPath);
          if (!dirStat.isDirectory()) {
            continue;
          }
          const files = fs.listFileSync(dirPath);
          for (const f of files) {
            const fp = `${dirPath}/${f}`;
            try {
              const st = fs.statSync(fp);
              if (st.isDirectory()) {
                continue;
              }
              entries.push({ path: fp, size: st.size, mtime: st.mtime });
              totalBytes += st.size;
            } catch (e) {
              // 单文件 stat 失败跳过
            }
          }
        } catch (e) {
          // 子目录读取失败跳过
        }
      }
      if (totalBytes <= MAX_CACHE_BYTES && entries.length <= MAX_CACHE_FILES) {
        return;
      }
      entries.sort((a: CacheEntry, b: CacheEntry): number => a.mtime - b.mtime);
      const nowSec = Math.floor(Date.now() / 1000);
      let removed = 0;
      let freedBytes = 0;
      for (const en of entries) {
        if (totalBytes <= MAX_CACHE_BYTES && entries.length - removed <= MAX_CACHE_FILES) {
          break;
        }
        // 跳过当前正在返回/刚写入的文件及进行中的下载
        if (en.path === keepPath || ArtworkCache.activePaths.has(en.path)) {
          continue;
        }
        if (nowSec - en.mtime < PROTECT_RECENT_SEC) {
          continue;
        }
        try {
          if (fs.accessSync(en.path)) {
            fs.unlinkSync(en.path);
            removed++;
            freedBytes += en.size;
            totalBytes -= en.size;
          }
        } catch (e) {
          // 删除失败跳过
        }
      }
      console.info(`[ArtworkCache] evict files=${entries.length} bytes=${totalBytes + freedBytes} ` +
        `removed=${removed} freed=${freedBytes} remainBytes=${totalBytes}`);
    } catch (e) {
      // 淘汰失败不影响图片返回
    }
  }

  private static writeAtomic(destPath: string, data: ArrayBuffer): boolean {
    const slash = destPath.lastIndexOf('/');
    if (slash <= 0) {
      return false;
    }
    const dir = destPath.substring(0, slash);
    const tmp = `${destPath}.tmp`;
    try {
      try {
        if (!fs.accessSync(dir)) {
          fs.mkdirSync(dir, true);
        }
      } catch (e) {
        fs.mkdirSync(dir, true);
      }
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
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 清理缓存（不传 sourceId 清全部） */
  static clear(sourceId?: string): void {
    try {
      const root = ArtworkCache.artworkRoot();
      if (root.length === 0) {
        return;
      }
      if (sourceId !== undefined && sourceId.length > 0) {
        const dir = `${root}/${ArtworkCache.safeSourceId(sourceId)}`;
        if (fs.accessSync(dir)) {
          fs.rmdirSync(dir);
        }
      } else if (fs.accessSync(root)) {
        fs.rmdirSync(root);
      }
      ArtworkCache.inflight.clear();
      ArtworkCache.failedUntil.clear();
    } catch (e) {
      // 清理失败忽略
    }
  }
}
