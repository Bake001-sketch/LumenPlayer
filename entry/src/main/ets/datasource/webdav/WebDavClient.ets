/**
 * 增强版 WebDAV 客户端：
 * - PROPFIND Depth:1（displayname/resourcetype/getcontentlength/getlastmodified/getetag）
 * - GET 文本（.nfo）
 * - 生成带 Basic 鉴权的播放 URL / 图片 URL
 */
import { util } from '@kit.ArkTS';
import { httpRequest } from '../../common/HttpClient';
import { SourceConfig } from '../../model/MediaModels';
import { WebDavEntry } from './LibraryModels';
import { decodeXmlEntities, normalizeRelPath, parseHttpDate, safeDecodeUri } from './WebDavUtil';

const PROPFIND_BODY = '<?xml version="1.0" encoding="utf-8" ?>' +
  '<d:propfind xmlns:d="DAV:"><d:prop>' +
  '<d:displayname/><d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getetag/>' +
  '</d:prop></d:propfind>';

export class WebDavClient {
  baseUrl(source: SourceConfig): string {
    let u = source.url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  authHeaders(source: SourceConfig): Record<string, string> {
    const headers: Record<string, string> = {};
    if (source.username.length === 0 && source.password.length === 0) {
      return headers;
    }
    const raw = `${source.username}:${source.password}`;
    const encoded = new util.Base64Helper().encodeToStringSync(new util.TextEncoder().encodeInto(raw));
    headers['Authorization'] = `Basic ${encoded}`;
    return headers;
  }

  fullUrl(source: SourceConfig, relPath: string): string {
    const base = this.baseUrl(source);
    const normalized = normalizeRelPath(relPath);
    if (normalized.length === 0) {
      return base;
    }
    const encoded = normalized.split('/').map((seg: string) => encodeURIComponent(seg)).join('/');
    return `${base}/${encoded}`;
  }

  /**
   * 生成可被 Image 组件加载的图片 URL：
   * 由于 ArkUI Image 组件无法注入自定义请求头，把 Basic 凭据以 userinfo 形式嵌入 URL。
   * 限制：部分系统网络栈/图片组件可能不识别 userinfo，若失效需后续增加本地海报下载缓存。
   */
  imageUrl(source: SourceConfig, relPath: string): string {
    const url = this.fullUrl(source, relPath);
    if (source.username.length === 0 && source.password.length === 0) {
      return url;
    }
    const schemeIdx = url.indexOf('://');
    if (schemeIdx < 0) {
      return url;
    }
    const creds = `${encodeURIComponent(source.username)}:${encodeURIComponent(source.password)}`;
    return `${url.substring(0, schemeIdx + 3)}${creds}@${url.substring(schemeIdx + 3)}`;
  }

  private extractTag(block: string, tag: string): string {
    const re = new RegExp(`<(?:[a-zA-Z0-9_-]+:)?${tag}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/(?:[a-zA-Z0-9_-]+:)?${tag}>`, 'i');
    const m = block.match(re);
    return m && m.length > 1 ? decodeXmlEntities(m[1].trim()) : '';
  }

  async propfind(source: SourceConfig, relPath: string): Promise<WebDavEntry[]> {
    const base = this.baseUrl(source);
    const normalized = normalizeRelPath(relPath);
    const dirUrl = normalized.length === 0 ? `${base}/` : `${this.fullUrl(source, normalized)}/`;
    const headers = this.authHeaders(source);
    headers['Depth'] = '1';
    headers['Content-Type'] = 'application/xml; charset=utf-8';
    headers['Accept'] = 'application/xml, text/xml;q=0.9, */*;q=0.8';
    const res = await httpRequest(dirUrl, 'PROPFIND', headers, PROPFIND_BODY, 20000);
    if (res.status === 401) {
      throw new Error('WebDAV 认证失败：请检查用户名和密码');
    }
    if (res.status === 403) {
      throw new Error('WebDAV 拒绝访问');
    }
    if (res.status !== 207 && res.status !== 200) {
      throw new Error(`WebDAV 列表失败: HTTP ${res.status}`);
    }

    // 计算 base URL 的路径部分（解码后与 href 比较）
    const schemeIdx = base.indexOf('://');
    const pathStart = base.indexOf('/', schemeIdx + 3);
    let basePath = pathStart >= 0 ? base.substring(pathStart) : '';
    while (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }
    basePath = safeDecodeUri(basePath);

    const items: WebDavEntry[] = [];
    const blocks = res.body.match(/<(?:[a-zA-Z0-9_-]+:)?response[\s>][\s\S]*?<\/(?:[a-zA-Z0-9_-]+:)?response>/gi);
    if (!blocks) {
      return items;
    }
    for (const block of blocks) {
      const rawHref = this.extractTag(block, 'href');
      if (rawHref.length === 0) {
        continue;
      }
      const href = safeDecodeUri(rawHref);
      let hrefPath = href;
      const hScheme = href.indexOf('://');
      if (hScheme >= 0) {
        const slash = href.indexOf('/', hScheme + 3);
        hrefPath = slash >= 0 ? href.substring(slash) : '/';
      }
      const hrefEndsSlash = hrefPath.endsWith('/');
      let norm = hrefPath;
      while (norm.endsWith('/')) {
        norm = norm.substring(0, norm.length - 1);
      }
      if (norm.length === 0) {
        continue;
      }
      // 计算相对于服务器 base 的路径
      let relFromBase = '';
      const isAbsolutePath = hrefPath.startsWith('/') || hScheme >= 0;
      if (!isAbsolutePath) {
        // 非标准服务器可能返回相对 href
        relFromBase = normalized.length === 0 ? norm : `${normalized}/${norm}`;
      } else if (basePath.length === 0) {
        relFromBase = norm.startsWith('/') ? norm.substring(1) : norm;
      } else if (norm === basePath) {
        relFromBase = '';
      } else if (norm.startsWith(`${basePath}/`)) {
        relFromBase = norm.substring(basePath.length + 1);
      } else {
        continue;
      }
      // 跳过请求目录自身
      if (relFromBase === normalized) {
        continue;
      }
      let name = '';
      if (normalized.length === 0) {
        name = relFromBase;
      } else if (relFromBase.startsWith(`${normalized}/`)) {
        name = relFromBase.substring(normalized.length + 1);
      } else {
        continue;
      }
      // 只接受当前目录的直接子项
      if (name.length === 0 || name.indexOf('/') >= 0) {
        continue;
      }
      const rt = this.extractTag(block, 'resourcetype');
      let hasCollection = rt.toLowerCase().indexOf('collection') >= 0;
      if (!hasCollection) {
        hasCollection = /<(?:[a-zA-Z0-9_-]+:)?collection[\s/>]/i.test(block);
      }
      const isDir = hasCollection || hrefEndsSlash;
      const sizeText = this.extractTag(block, 'getcontentlength');
      const sizeNum = sizeText.length > 0 ? Number(sizeText) : 0;
      const modText = this.extractTag(block, 'getlastmodified');
      const modNum = modText.length > 0 ? parseHttpDate(modText) : 0;
      const etag = this.extractTag(block, 'getetag');
      const entryPath = normalized.length === 0 ? name : `${normalized}/${name}`;
      items.push({
        name: name,
        path: entryPath,
        isDir: isDir,
        size: isNaN(sizeNum) ? 0 : sizeNum,
        modified: isNaN(modNum) ? 0 : modNum,
        etag: etag
      });
    }
    return items;
  }

  async getText(source: SourceConfig, relPath: string): Promise<string> {
    const url = this.fullUrl(source, relPath);
    const headers = this.authHeaders(source);
    const res = await httpRequest(url, 'GET', headers, '', 20000);
    if (res.status !== 200) {
      throw new Error(`WebDAV 读取失败: HTTP ${res.status}`);
    }
    let text = res.body;
    if (text.startsWith('\ufeff')) {
      text = text.substring(1);
    }
    return text;
  }
}
