import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';

/** Jellyfin 媒体库浏览配置：显示模式 / 排序 / 组合筛选 */
export interface JellyfinBrowseConfig {
  viewMode: string;
  sort: string;
  sortDesc: boolean;
  type: string;
  genre: string;
  year: string;
  watched: string;
  minRating: string;
}

/** 配置模板（内置模板 id 以 builtin: 开头，不写入用户数据） */
export interface JellyfinBrowseTemplate {
  id: string;
  name: string;
  config: JellyfinBrowseConfig;
  builtin: boolean;
  updatedAt: number;
}

interface StoredLibraryConfig {
  libraryId: string;
  config: JellyfinBrowseConfig;
}

interface StoredViewPrefs {
  libraryConfigs: StoredLibraryConfig[];
  templates: JellyfinBrowseTemplate[];
}

const VIEW_MODES: string[] = ['poster', 'list', 'folder'];
const SORT_KEYS: string[] = ['SortName', 'DateCreated', 'ProductionYear', 'CommunityRating', 'Runtime', 'Random'];
const WATCHED_KEYS: string[] = ['all', 'unplayed', 'played', 'favorite'];
const RATING_KEYS: string[] = ['0', '6', '7', '8'];

/** Jellyfin 媒体库浏览配置持久化：每个媒体库记住上次配置，并支持保存/应用模板 */
export class JellyfinViewPrefs {
  private static file(): string {
    return `${AppEnv.filesDir}/jellyfin_views.json`;
  }

  static defaultConfig(): JellyfinBrowseConfig {
    return {
      viewMode: 'poster',
      sort: 'SortName',
      sortDesc: false,
      type: 'all',
      genre: '',
      year: '',
      watched: 'all',
      minRating: '0'
    };
  }

  private static sanitizeConfig(c: JellyfinBrowseConfig): JellyfinBrowseConfig {
    const def = JellyfinViewPrefs.defaultConfig();
    if (!c) {
      return def;
    }
    return {
      viewMode: typeof c.viewMode === 'string' && VIEW_MODES.indexOf(c.viewMode) >= 0 ? c.viewMode : def.viewMode,
      sort: typeof c.sort === 'string' && SORT_KEYS.indexOf(c.sort) >= 0 ? c.sort : def.sort,
      sortDesc: c.sortDesc === true,
      type: typeof c.type === 'string' && c.type.length > 0 ? c.type : def.type,
      genre: typeof c.genre === 'string' ? c.genre : '',
      year: typeof c.year === 'string' ? c.year : '',
      watched: typeof c.watched === 'string' && WATCHED_KEYS.indexOf(c.watched) >= 0 ? c.watched : def.watched,
      minRating: typeof c.minRating === 'string' && RATING_KEYS.indexOf(c.minRating) >= 0 ? c.minRating : def.minRating
    };
  }

  private static loadAll(): StoredViewPrefs {
    const out: StoredViewPrefs = { libraryConfigs: [], templates: [] };
    try {
      const path = JellyfinViewPrefs.file();
      if (!fs.accessSync(path)) {
        return out;
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return out;
      }
      const raw = JSON.parse(text) as StoredViewPrefs;
      if (raw.libraryConfigs !== undefined) {
        for (const item of raw.libraryConfigs) {
          if (typeof item.libraryId === 'string' && item.libraryId.length > 0) {
            out.libraryConfigs.push({
              libraryId: item.libraryId,
              config: JellyfinViewPrefs.sanitizeConfig(item.config)
            });
          }
        }
      }
      if (raw.templates !== undefined) {
        for (const tpl of raw.templates) {
          if (typeof tpl.id === 'string' && tpl.id.length > 0 && typeof tpl.name === 'string' &&
            tpl.name.trim().length > 0) {
            out.templates.push({
              id: tpl.id,
              name: tpl.name.trim(),
              config: JellyfinViewPrefs.sanitizeConfig(tpl.config),
              builtin: false,
              updatedAt: typeof tpl.updatedAt === 'number' ? tpl.updatedAt : Date.now()
            });
          }
        }
      }
    } catch (e) {
      // 配置损坏时回退默认值
    }
    return out;
  }

  private static saveAll(data: StoredViewPrefs): void {
    try {
      AppEnv.writeText(JellyfinViewPrefs.file(), JSON.stringify(data));
    } catch (e) {
      // 持久化失败忽略
    }
  }

  static loadLibraryConfig(libraryId: string): JellyfinBrowseConfig {
    const all = JellyfinViewPrefs.loadAll();
    for (const item of all.libraryConfigs) {
      if (item.libraryId === libraryId) {
        return item.config;
      }
    }
    return JellyfinViewPrefs.defaultConfig();
  }

  static saveLibraryConfig(libraryId: string, config: JellyfinBrowseConfig): void {
    if (libraryId.length === 0) {
      return;
    }
    const all = JellyfinViewPrefs.loadAll();
    const next = JellyfinViewPrefs.sanitizeConfig(config);
    let replaced = false;
    for (const item of all.libraryConfigs) {
      if (item.libraryId === libraryId) {
        item.config = next;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      all.libraryConfigs.push({ libraryId: libraryId, config: next });
    }
    JellyfinViewPrefs.saveAll(all);
  }

  static clearLibraryConfig(libraryId: string): void {
    const all = JellyfinViewPrefs.loadAll();
    const kept: StoredLibraryConfig[] = [];
    for (const item of all.libraryConfigs) {
      if (item.libraryId !== libraryId) {
        kept.push(item);
      }
    }
    all.libraryConfigs = kept;
    JellyfinViewPrefs.saveAll(all);
  }

  static builtinTemplates(): JellyfinBrowseTemplate[] {
    const base = JellyfinViewPrefs.defaultConfig();
    const make = (id: string, name: string, patch: JellyfinBrowseConfig): JellyfinBrowseTemplate => {
      return { id: `builtin:${id}`, name: name, config: patch, builtin: true, updatedAt: 0 };
    };
    const recent: JellyfinBrowseConfig = {
      viewMode: base.viewMode, sort: 'DateCreated', sortDesc: true, type: 'all',
      genre: '', year: '', watched: 'all', minRating: '0'
    };
    const topRated: JellyfinBrowseConfig = {
      viewMode: base.viewMode, sort: 'CommunityRating', sortDesc: true, type: 'all',
      genre: '', year: '', watched: 'all', minRating: '7'
    };
    const unplayed: JellyfinBrowseConfig = {
      viewMode: base.viewMode, sort: 'SortName', sortDesc: false, type: 'all',
      genre: '', year: '', watched: 'unplayed', minRating: '0'
    };
    const favorite: JellyfinBrowseConfig = {
      viewMode: base.viewMode, sort: 'SortName', sortDesc: false, type: 'all',
      genre: '', year: '', watched: 'favorite', minRating: '0'
    };
    const folder: JellyfinBrowseConfig = {
      viewMode: 'folder', sort: 'SortName', sortDesc: false, type: 'all',
      genre: '', year: '', watched: 'all', minRating: '0'
    };
    const list: JellyfinBrowseConfig = {
      viewMode: 'list', sort: 'SortName', sortDesc: false, type: 'all',
      genre: '', year: '', watched: 'all', minRating: '0'
    };
    return [
      make('default', '默认视图', base),
      make('recent', '最近添加', recent),
      make('top', '高分优先', topRated),
      make('unplayed', '未观看', unplayed),
      make('favorite', '收藏', favorite),
      make('folder', '文件夹浏览', folder),
      make('list', '列表浏览', list)
    ];
  }

  static customTemplates(): JellyfinBrowseTemplate[] {
    return JellyfinViewPrefs.loadAll().templates;
  }

  static allTemplates(): JellyfinBrowseTemplate[] {
    const out: JellyfinBrowseTemplate[] = JellyfinViewPrefs.builtinTemplates();
    for (const tpl of JellyfinViewPrefs.customTemplates()) {
      out.push(tpl);
    }
    return out;
  }

  static saveTemplate(name: string, config: JellyfinBrowseConfig): boolean {
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return false;
    }
    const all = JellyfinViewPrefs.loadAll();
    const next = JellyfinViewPrefs.sanitizeConfig(config);
    let updated = false;
    for (const tpl of all.templates) {
      if (tpl.name === trimmed) {
        tpl.config = next;
        tpl.updatedAt = Date.now();
        updated = true;
        break;
      }
    }
    if (!updated) {
      all.templates.push({
        id: `tpl:${Date.now()}:${Math.floor(Math.random() * 100000)}`,
        name: trimmed,
        config: next,
        builtin: false,
        updatedAt: Date.now()
      });
    }
    JellyfinViewPrefs.saveAll(all);
    return true;
  }

  static deleteTemplate(id: string): void {
    const all = JellyfinViewPrefs.loadAll();
    const kept: JellyfinBrowseTemplate[] = [];
    for (const tpl of all.templates) {
      if (tpl.id !== id) {
        kept.push(tpl);
      }
    }
    all.templates = kept;
    JellyfinViewPrefs.saveAll(all);
  }
}
