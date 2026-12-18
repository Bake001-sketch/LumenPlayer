import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';
import { MediaItem, SourceConfig, SourceType } from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';
import { DOWNLOAD_PREFIX } from '../datasource/local/DownloadLibrary';

/** 媒体库内容类型：决定首页展示方式 */
export class LibraryKind {
  static readonly HOME: string = 'home';
  static readonly VIDEO: string = 'video';
  static readonly MUSIC: string = 'music';
  static readonly MIXED: string = 'mixed';
  static readonly PHOTOS: string = 'photos';
  static readonly BOOKS: string = 'books';
}

/** 用户实际进入的媒体库（与协议来源解耦） */
export interface LibraryRef {
  id: string;
  sourceId: string;
  sourceType: string;
  name: string;
  /** 数据源内部根路径：本地 download:；Jellyfin home / 媒体库路径；WebDAV lib:... / dir: */
  path: string;
  kind: string;
  poster?: string;
}

interface LibraryPrefsData {
  lastLibraryId?: string;
}

/**
 * 媒体库发现、缓存与上次使用记录。
 * - libraries.json：缓存的媒体库列表（变更由来源管理页 markDirty 触发刷新）
 * - library_prefs.json：lastLibraryId
 */
export class LibraryStore {
  private static dirty: boolean = false;

  private static librariesFile(): string {
    return `${AppEnv.filesDir}/libraries.json`;
  }

  private static prefsFile(): string {
    return `${AppEnv.filesDir}/library_prefs.json`;
  }

  static markDirty(): void {
    LibraryStore.dirty = true;
  }

  static takeDirty(): boolean {
    const value = LibraryStore.dirty;
    LibraryStore.dirty = false;
    return value;
  }

  static loadLastId(): string {
    try {
      const path = LibraryStore.prefsFile();
      if (!fs.accessSync(path)) {
        return '';
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return '';
      }
      const data = JSON.parse(text) as LibraryPrefsData;
      return data && data.lastLibraryId ? data.lastLibraryId : '';
    } catch (e) {
      return '';
    }
  }

  static saveLastId(id: string): void {
    try {
      AppEnv.writeText(LibraryStore.prefsFile(), JSON.stringify({ lastLibraryId: id }));
    } catch (e) {
      // 记忆上次库失败不影响使用
    }
  }

  static async loadCachedLibraries(sources: SourceConfig[]): Promise<LibraryRef[]> {
    try {
      const path = LibraryStore.librariesFile();
      if (!fs.accessSync(path)) {
        return [];
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return [];
      }
      const raw = JSON.parse(text) as LibraryRef[];
      const out: LibraryRef[] = [];
      for (const lib of raw) {
        for (const s of sources) {
          if (s.id === lib.sourceId) {
            out.push(lib);
            break;
          }
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  static async saveLibraries(list: LibraryRef[]): Promise<void> {
    try {
      AppEnv.writeText(LibraryStore.librariesFile(), JSON.stringify(list));
    } catch (e) {
      // 缓存失败忽略
    }
  }

  static kindFromCollection(collectionType?: string): string {
    const t = collectionType ? collectionType.toLowerCase() : '';
    if (t === 'music' || t === 'musicvideos') {
      return t === 'music' ? LibraryKind.MUSIC : LibraryKind.VIDEO;
    }
    if (t === 'books') {
      return LibraryKind.BOOKS;
    }
    if (t === 'photos') {
      return LibraryKind.PHOTOS;
    }
    if (t === 'movies' || t === 'tvshows') {
      return LibraryKind.VIDEO;
    }
    return LibraryKind.MIXED;
  }

  static findLibrary(list: LibraryRef[], id: string): LibraryRef | undefined {
    for (const lib of list) {
      if (lib.id === id) {
        return lib;
      }
    }
    return undefined;
  }

  static librariesOfSource(list: LibraryRef[], sourceId: string): LibraryRef[] {
    const out: LibraryRef[] = [];
    for (const lib of list) {
      if (lib.sourceId === sourceId) {
        out.push(lib);
      }
    }
    return out;
  }

  /**
   * 从全部来源发现媒体库：
   * - 本地：固定一个「本机媒体」库（Download 专属目录）
   * - WebDAV：每个探测/配置的媒体库目录一个 Library；无库时回退整个来源目录
   * - Jellyfin：一个「首页」货架库 + /Views 中的每个媒体库
   * 网络失败时保留该来源的缓存库。
   */
  static async discoverLibraries(sources: SourceConfig[], cached: LibraryRef[] = []): Promise<LibraryRef[]> {
    const out: LibraryRef[] = [];
    for (const s of sources) {
      if (s.type === SourceType.LOCAL) {
        out.push({
          id: `local:${s.id}`,
          sourceId: s.id,
          sourceType: s.type,
          name: '本机媒体',
          path: DOWNLOAD_PREFIX,
          kind: LibraryKind.MIXED
        });
        continue;
      }
      if (s.type === SourceType.WEBDAV) {
        let added = false;
        try {
          const items = await SourceManager.provider(s.type).list(s, '');
          const libItems: MediaItem[] = [];
          for (const it of items) {
            if (it.itemType === 'library' && it.isDir) {
              libItems.push(it);
            }
          }
          for (const it of libItems) {
            out.push({
              id: `wlib:${s.id}:${it.path}`,
              sourceId: s.id,
              sourceType: s.type,
              name: it.name,
              path: it.path,
              kind: LibraryKind.MIXED,
              poster: it.poster
            });
            added = true;
          }
          if (!added) {
            out.push({
              id: `wlib:${s.id}:root`,
              sourceId: s.id,
              sourceType: s.type,
              name: s.name.trim().length > 0 ? s.name.trim() : 'WebDAV',
              path: 'dir:',
              kind: LibraryKind.MIXED
            });
          }
        } catch (e) {
          for (const c of cached) {
            if (c.sourceId === s.id) {
              out.push(c);
            }
          }
        }
        continue;
      }
      if (s.type === SourceType.JELLYFIN) {
        const baseName = s.name.trim().length > 0 ? s.name.trim() : 'Jellyfin';
        out.push({
          id: `jhome:${s.id}`,
          sourceId: s.id,
          sourceType: s.type,
          name: baseName,
          path: 'home',
          kind: LibraryKind.HOME
        });
        try {
          const views = await SourceManager.provider(s.type).list(s, 'libraries');
          for (const it of views) {
            if (it.itemType !== 'library') {
              continue;
            }
            const kind = LibraryStore.kindFromCollection(it.collectionType);
            const path = it.path.length > 0 ? it.path : it.id;
            out.push({
              id: `jlib:${s.id}:${it.id}`,
              sourceId: s.id,
              sourceType: s.type,
              name: it.name,
              path: path,
              kind: kind,
              poster: it.poster
            });
          }
        } catch (e) {
          // Jellyfin 暂时不可达时仍保留首页库，首页内展示错误与重试
        }
        continue;
      }
    }
    await SourceManager.persist();
    await LibraryStore.saveLibraries(out);
    return out;
  }
}
