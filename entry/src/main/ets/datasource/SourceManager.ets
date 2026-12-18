import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../common/AppEnv';
import { MediaProvider, SourceConfig, SourceType } from '../model/MediaModels';
import { LocalProvider } from './LocalProvider';
import { WebDavProvider } from './WebDavProvider';
import { JellyfinProvider } from './JellyfinProvider';
import { SmbProvider } from './SmbProvider';

/** 数据源可更新字段（用于设置页切换账号 / 修改凭据） */
export interface SourcePatch {
  name?: string;
  url?: string;
  username?: string;
  password?: string;
  token?: string;
  userId?: string;
}

/**
 * 数据源注册中心 + 配置持久化（filesDir/sources.json）。
 * 新增协议：实现 MediaProvider -> ensureProviders 中注册 -> 完成。
 */
export class SourceManager {
  private static providers: Map<SourceType, MediaProvider> = new Map<SourceType, MediaProvider>();
  private static sources: SourceConfig[] = [];
  private static loaded: boolean = false;

  private static storeFile(): string {
    return `${AppEnv.filesDir}/sources.json`;
  }

  private static ensureProviders(): void {
    if (SourceManager.providers.size > 0) {
      return;
    }
    SourceManager.providers.set(SourceType.LOCAL, new LocalProvider());
    SourceManager.providers.set(SourceType.WEBDAV, new WebDavProvider());
    SourceManager.providers.set(SourceType.JELLYFIN, new JellyfinProvider());
    SourceManager.providers.set(SourceType.SMB, new SmbProvider());
  }

  static provider(type: SourceType): MediaProvider {
    SourceManager.ensureProviders();
    const p = SourceManager.providers.get(type);
    if (!p) {
      throw new Error(`未知数据源类型: ${type}`);
    }
    return p;
  }

  static newId(): string {
    return `${Date.now().toString(36)}${Math.floor(Math.random() * 100000).toString(36)}`;
  }

  private static defaultLocal(): SourceConfig {
    return {
      id: 'local-default',
      type: SourceType.LOCAL,
      name: '本机存储',
      url: '',
      username: '',
      password: '',
      token: '',
      userId: ''
    };
  }

  static async load(): Promise<SourceConfig[]> {
    if (SourceManager.loaded) {
      return SourceManager.sources;
    }
    SourceManager.loaded = true;
    let list: SourceConfig[] = [];
    try {
      const file = SourceManager.storeFile();
      if (fs.accessSync(file)) {
        const text = fs.readTextSync(file);
        if (text.trim().length > 0) {
          list = JSON.parse(text) as SourceConfig[];
        }
      }
    } catch (e) {
      list = [];
    }
    let hasLocal = false;
    for (const s of list) {
      if (s.type === SourceType.LOCAL) {
        hasLocal = true;
      }
    }
    if (!hasLocal) {
      list.unshift(SourceManager.defaultLocal());
    }
    SourceManager.sources = list;
    return list;
  }

  static async persist(): Promise<void> {
    try {
      AppEnv.writeText(SourceManager.storeFile(), JSON.stringify(SourceManager.sources));
    } catch (e) {
      // 持久化失败不影响当前会话使用
    }
  }

  static async add(source: SourceConfig): Promise<void> {
    SourceManager.sources.push(source);
    await SourceManager.persist();
  }

  static async remove(id: string): Promise<void> {
    const next: SourceConfig[] = [];
    for (const s of SourceManager.sources) {
      if (s.id !== id || s.type === SourceType.LOCAL) {
        next.push(s);
      }
    }
    SourceManager.sources = next;
    await SourceManager.persist();
  }

  /** 返回当前数据源列表的浅拷贝（不改变 load 的缓存行为） */
  static async all(): Promise<SourceConfig[]> {
    const list = await SourceManager.load();
    return list.slice();
  }

  static async getById(id: string): Promise<SourceConfig | undefined> {
    const list = await SourceManager.load();
    for (const s of list) {
      if (s.id === id) {
        return s;
      }
    }
    return undefined;
  }

  /** 原地更新指定数据源的部分字段并持久化 */
  static async updateSource(id: string, patch: SourcePatch): Promise<SourceConfig | undefined> {
    const list = await SourceManager.load();
    let target: SourceConfig | undefined = undefined;
    for (const s of list) {
      if (s.id === id) {
        target = s;
        break;
      }
    }
    if (!target) {
      return undefined;
    }
    if (patch.name !== undefined) {
      target.name = patch.name;
    }
    if (patch.url !== undefined) {
      target.url = patch.url;
    }
    if (patch.username !== undefined) {
      target.username = patch.username;
    }
    if (patch.password !== undefined) {
      target.password = patch.password;
    }
    if (patch.token !== undefined) {
      target.token = patch.token;
    }
    if (patch.userId !== undefined) {
      target.userId = patch.userId;
    }
    await SourceManager.persist();
    return target;
  }

  /** 切换 Jellyfin 数据源当前登录账号：原地更新凭据并持久化 */
  static async switchJellyfinAccount(
    sourceId: string,
    username: string,
    password: string,
    token: string,
    userId: string,
    name: string = '',
    serverUrl: string = ''
  ): Promise<SourceConfig | undefined> {
    const list = await SourceManager.load();
    let target: SourceConfig | undefined = undefined;
    for (const s of list) {
      if (s.id === sourceId && s.type === SourceType.JELLYFIN) {
        target = s;
        break;
      }
    }
    if (!target) {
      return undefined;
    }
    target.username = username;
    target.password = password;
    target.token = token;
    target.userId = userId;
    if (name.length > 0 && target.name.trim().length === 0) {
      target.name = name;
    }
    if (serverUrl.length > 0) {
      let u = serverUrl.trim();
      while (u.endsWith('/')) {
        u = u.substring(0, u.length - 1);
      }
      if (u.length > 0) {
        target.url = u;
      }
    }
    await SourceManager.persist();
    return target;
  }
}
