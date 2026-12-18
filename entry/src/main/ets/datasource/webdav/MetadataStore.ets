/**
 * WebDAV 媒体库本地持久化：
 * - 元数据缓存：${AppEnv.filesDir}/webdav_cache/<sourceId>.json
 * - 用户状态（收藏/进度）：${AppEnv.filesDir}/webdav_cache/<sourceId>.state.json
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../../common/AppEnv';
import {
  WebDavCacheFile,
  WebDavStateFile,
  WebDavUserState,
  defaultCacheFile
} from './LibraryModels';

export class MetadataStore {
  static cacheRoot(): string {
    return `${AppEnv.filesDir}/webdav_cache`;
  }

  static ensureCacheDir(): void {
    const dir = MetadataStore.cacheRoot();
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      // 目录已存在或创建失败：交由后续写入捕获
    }
  }

  static safeSourceId(sourceId: string): string {
    let out = '';
    for (let i = 0; i < sourceId.length; i++) {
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

  static cacheFile(sourceId: string): string {
    return `${MetadataStore.cacheRoot()}/${MetadataStore.safeSourceId(sourceId)}.json`;
  }

  static stateFile(sourceId: string): string {
    return `${MetadataStore.cacheRoot()}/${MetadataStore.safeSourceId(sourceId)}.state.json`;
  }

  static loadCache(sourceId: string): WebDavCacheFile {
    try {
      const path = MetadataStore.cacheFile(sourceId);
      if (!fs.accessSync(path)) {
        return defaultCacheFile(sourceId);
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return defaultCacheFile(sourceId);
      }
      const parsed = JSON.parse(text) as WebDavCacheFile;
      if (!parsed.libraries) {
        parsed.libraries = [];
      }
      if (!parsed.indexes) {
        parsed.indexes = [];
      }
      if (!parsed.sourceId) {
        parsed.sourceId = sourceId;
      }
      return parsed;
    } catch (e) {
      return defaultCacheFile(sourceId);
    }
  }

  static saveCache(sourceId: string, cache: WebDavCacheFile): void {
    MetadataStore.ensureCacheDir();
    AppEnv.writeText(MetadataStore.cacheFile(sourceId), JSON.stringify(cache));
  }

  static loadState(sourceId: string): WebDavUserState[] {
    try {
      const path = MetadataStore.stateFile(sourceId);
      if (!fs.accessSync(path)) {
        return [];
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return [];
      }
      const parsed = JSON.parse(text) as WebDavStateFile;
      return parsed.states ? parsed.states : [];
    } catch (e) {
      return [];
    }
  }

  static saveState(sourceId: string, states: WebDavUserState[]): void {
    MetadataStore.ensureCacheDir();
    const file: WebDavStateFile = {
      version: 1,
      sourceId: sourceId,
      states: states
    };
    AppEnv.writeText(MetadataStore.stateFile(sourceId), JSON.stringify(file));
  }
}
