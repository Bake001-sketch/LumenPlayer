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

/**
 * 浏览目标层级：
 * - HOME：Jellyfin 来源首页（跨媒体库聚合页，本身不是媒体库）
 * - LIBRARY：真正的媒体库（Jellyfin Views、本地媒体集合）
 * - FOLDER：WebDAV 目录（WebDAV 没有原生媒体库概念）
 */
export class LibraryScope {
  static readonly HOME: string = 'home';
  static readonly LIBRARY: string = 'library';
  static readonly FOLDER: string = 'folder';
}

/** 用户可进入的浏览目标：来源首页 / 媒体库 / 目录 */
export interface BrowseTarget {
  id: string;
  sourceId: string;
  sourceType: string;
  name: string;
  /** 数据源内部根路径：本地 download:；Jellyfin home / 媒体库路径；WebDAV lib:... / dir: */
  path: string;
  kind: string;
  scope: string;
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

  static async loadCachedTargets(sources: SourceConfig[]): Promise<BrowseTarget[]> {
    try {
      const path = LibraryStore.librariesFile();
      if (!fs.accessSync(path)) {
        return [];
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return [];
      }
      const raw = JSON.parse(text) as BrowseTarget[];
      const out: BrowseTarget[] = [];
      for (const lib of raw) {
        for (const s of sources) {
          if (s.id === lib.sourceId) {
            out.push(LibraryStore.normalizeTarget(lib));
            break;
          }
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  static async saveTargets(list: BrowseTarget[]): Promise<void> {
    try {
      AppEnv.writeText(LibraryStore.librariesFile(), JSON.stringify(list));
    } catch (e) {
      // 缓存失败忽略
    }
  }

  /** 兼容旧缓存：补齐 scope，并规范化 Jellyfin 首页名称 */
  static normalizeTarget(lib: BrowseTarget): BrowseTarget {
    let scope = lib.scope !== undefined ? lib.scope : '';
    if (scope !== LibraryScope.HOME && scope !== LibraryScope.LIBRARY && scope !== LibraryScope.FOLDER) {
      if (lib.path === 'home' || lib.id.startsWith('jhome:') || lib.kind === LibraryKind.HOME) {
        scope = LibraryScope.HOME;
      } else if (lib.sourceType === SourceType.WEBDAV) {
        scope = LibraryScope.FOLDER;
      } else {
        scope = LibraryScope.LIBRARY;
      }
    }
    const out: BrowseTarget = {
      id: lib.id,
      sourceId: lib.sourceId,
      sourceType: lib.sourceType,
      name: scope === LibraryScope.HOME ? '首页' : lib.name,
      path: lib.path,
      kind: scope === LibraryScope.HOME ? LibraryKind.HOME : lib.kind,
      scope: scope
    };
    if (lib.poster !== undefined) {
      out.poster = lib.poster;
    }
    return out;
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

  static findTarget(list: BrowseTarget[], id: string): BrowseTarget | undefined {
    for (const lib of list) {
      if (lib.id === id) {
        return lib;
      }
    }
    return undefined;
  }

  static targetsOfSource(list: BrowseTarget[], sourceId: string): BrowseTarget[] {
    const out: BrowseTarget[] = [];
    for (const lib of list) {
      if (lib.sourceId === sourceId) {
        out.push(lib);
      }
    }
    return out;
  }

  /**
   * 从全部来源发现浏览目标（来源首页 / 媒体库 / 目录）：
   * - 本地：一个本地媒体集合（Download 专属目录）
   * - WebDAV：探测到的媒体目录（scope=folder），无目录时回退根目录
   * - Jellyfin：来源首页（scope=home，聚合页）+ /Views 中的每个媒体库（scope=library）
   * 网络失败时保留该来源的缓存目标。
   */
  static async discoverTargets(sources: SourceConfig[], cached: BrowseTarget[] = []): Promise<BrowseTarget[]> {
    const out: BrowseTarget[] = [];
    for (const s of sources) {
      if (s.type === SourceType.LOCAL) {
        out.push({
          id: `local:${s.id}`,
          sourceId: s.id,
          sourceType: s.type,
          name: '本机媒体',
          path: DOWNLOAD_PREFIX,
          kind: LibraryKind.MIXED,
          scope: LibraryScope.LIBRARY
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
            const target: BrowseTarget = {
              id: `wlib:${s.id}:${it.path}`,
              sourceId: s.id,
              sourceType: s.type,
              name: it.name,
              path: it.path,
              kind: LibraryKind.MIXED,
              scope: LibraryScope.FOLDER
            };
            if (it.poster !== undefined) {
              target.poster = it.poster;
            }
            out.push(target);
            added = true;
          }
          if (!added) {
            out.push({
              id: `wlib:${s.id}:root`,
              sourceId: s.id,
              sourceType: s.type,
              name: '全部文件',
              path: 'dir:',
              kind: LibraryKind.MIXED,
              scope: LibraryScope.FOLDER
            });
          }
        } catch (e) {
          for (const c of cached) {
            if (c.sourceId === s.id) {
              out.push(LibraryStore.normalizeTarget(c));
            }
          }
        }
        continue;
      }
      if (s.type === SourceType.JELLYFIN) {
        out.push({
          id: `jhome:${s.id}`,
          sourceId: s.id,
          sourceType: s.type,
          name: '首页',
          path: 'home',
          kind: LibraryKind.HOME,
          scope: LibraryScope.HOME
        });
        try {
          const views = await SourceManager.provider(s.type).list(s, 'libraries');
          for (const it of views) {
            if (it.itemType !== 'library') {
              continue;
            }
            const kind = LibraryStore.kindFromCollection(it.collectionType);
            const path = it.path.length > 0 ? it.path : it.id;
            const target: BrowseTarget = {
              id: `jlib:${s.id}:${it.id}`,
              sourceId: s.id,
              sourceType: s.type,
              name: it.name,
              path: path,
              kind: kind,
              scope: LibraryScope.LIBRARY
            };
            if (it.poster !== undefined) {
              target.poster = it.poster;
            }
            out.push(target);
          }
        } catch (e) {
          // Jellyfin 暂时不可达时保留首页占位，并回退到缓存的媒体库
          for (const c of cached) {
            if (c.sourceId !== s.id) {
              continue;
            }
            const normalized = LibraryStore.normalizeTarget(c);
            if (normalized.scope !== LibraryScope.HOME) {
              out.push(normalized);
            }
          }
        }
        continue;
      }
    }
    await SourceManager.persist();
    await LibraryStore.saveTargets(out);
    return out;
  }
}
