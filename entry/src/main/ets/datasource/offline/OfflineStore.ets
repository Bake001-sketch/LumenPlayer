/**
 * 离线下载存储与索引（filesDir/offline/index.json）。
 * - 目录结构：offline/<safeSourceId>/<safeItemId>/{media.<ext>, poster.<ext>, sub_<i>.<ext>, media.<ext>.part}
 * - 索引读写经模块级 Promise 串行队列，避免并发写坏 index.json。
 * - status: 'pending' | 'downloading' | 'done' | 'failed'
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../../common/AppEnv';
import {
  MediaItem,
  PlaybackResource,
  SubtitleSource
} from '../../model/MediaModels';

export interface OfflineSubtitleFile {
  label: string;
  path: string;
  mime: string;
  language: string;
}

export interface OfflineEntry {
  /** `${sourceId}|${itemId}` */
  id: string;
  sourceId: string;
  /** SourceType 字符串：'webdav' | 'jellyfin' ... */
  sourceType: string;
  itemId: string;
  title: string;
  subTitle?: string;
  /** 条目快照（离线列表展示与播放元数据） */
  itemSnapshot?: MediaItem;
  /** 媒体文件绝对路径 */
  filePath: string;
  /** 海报本地绝对路径 */
  posterPath?: string;
  subtitleFiles?: OfflineSubtitleFile[];
  /** 总字节（已知时） */
  size: number;
  downloadedBytes: number;
  status: string;
  /** 0~100 */
  progress: number;
  error?: string;
  createdAt: number;
  updatedAt: number;
  durationMs?: number;
  isAudio?: boolean;
}

function hashString(input: string): string {
  let h1 = 0x811c9dc5;
  let h2 = 5381;
  for (let i = 0; i < input.length; i++) {
    const c = input.charCodeAt(i);
    h1 ^= c;
    h1 = Math.imul(h1, 0x01000193);
    h2 = (Math.imul(h2, 33) + c) | 0;
  }
  return `${(h1 >>> 0).toString(16)}${(h2 >>> 0).toString(16)}`;
}

export class OfflineStore {
  private static entries: OfflineEntry[] = [];
  private static loaded: boolean = false;
  private static chain: Promise<void> = Promise.resolve();

  private static baseDir(): string {
    let base = AppEnv.filesDir;
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  static rootDir(): string {
    const base = OfflineStore.baseDir();
    if (base.length === 0) {
      return '';
    }
    return `${base}/offline`;
  }

  private static indexFile(): string {
    return `${OfflineStore.rootDir()}/index.json`;
  }

  /** 文件名安全化：非 [A-Za-z0-9_.-] 替换为 _，避免路径穿越；变化/截断时追加哈希防碰撞 */
  static safeName(raw: string): string {
    let out = '';
    for (let i = 0; i < raw.length && out.length < 48; i++) {
      const ch = raw.charAt(i);
      const isAlnum = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
        (ch >= '0' && ch <= '9');
      if (isAlnum || ch === '_' || ch === '-' || ch === '.') {
        out += ch;
      } else {
        out += '_';
      }
    }
    if (out.length === 0 || out === '.' || out === '..') {
      return `_${hashString(raw)}`;
    }
    if (out !== raw || raw.length > 48) {
      return `${out}_${hashString(raw)}`;
    }
    return out;
  }

  /** 条目录：offline/<safeSourceId>/<safeItemId> */
  static dirFor(sourceId: string, itemId: string): string {
    const root = OfflineStore.rootDir();
    if (root.length === 0) {
      return '';
    }
    return `${root}/${OfflineStore.safeName(sourceId)}/${OfflineStore.safeName(itemId)}`;
  }

  static cloneEntry(e: OfflineEntry): OfflineEntry {
    return JSON.parse(JSON.stringify(e)) as OfflineEntry;
  }

  private static runSerial(task: () => void): Promise<void> {
    const next: Promise<void> = OfflineStore.chain.then(() => {
      task();
    }).catch(() => {
    });
    OfflineStore.chain = next;
    return next;
  }

  private static ensureLoadedSync(): void {
    if (OfflineStore.loaded) {
      return;
    }
    OfflineStore.loaded = true;
    if (OfflineStore.baseDir().length === 0) {
      OfflineStore.entries = [];
      return;
    }
    let list: OfflineEntry[] = [];
    try {
      const path = OfflineStore.indexFile();
      if (fs.accessSync(path)) {
        const text = fs.readTextSync(path);
        if (text.trim().length > 0) {
          const parsed = JSON.parse(text) as OfflineEntry[];
          if (Array.isArray(parsed)) {
            list = parsed;
          }
        }
      }
    } catch (e) {
      list = [];
    }
    // 上次进程退出时未完成的下载：标记失败，允许重试
    let changed = false;
    for (const e of list) {
      if (e.status === 'pending' || e.status === 'downloading') {
        e.status = 'failed';
        e.error = '下载中断';
        e.progress = 0;
        e.downloadedBytes = 0;
        e.updatedAt = Date.now();
        changed = true;
      }
    }
    OfflineStore.entries = list;
    if (changed) {
      OfflineStore.persistSync();
    }
  }

  private static persistSync(): void {
    const root = OfflineStore.rootDir();
    if (root.length === 0) {
      return;
    }
    try {
      if (!fs.accessSync(root)) {
        fs.mkdirSync(root, true);
      }
      const json = JSON.stringify(OfflineStore.entries);
      const index = OfflineStore.indexFile();
      const tmp = `${index}.tmp`;
      AppEnv.writeText(tmp, json);
      if (fs.accessSync(index)) {
        fs.unlinkSync(index);
      }
      fs.renameSync(tmp, index);
    } catch (e) {
      console.error(`[OfflineStore] persist failed err=${e}`);
    }
  }

  /** 加载索引（幂等） */
  static load(): Promise<void> {
    if (OfflineStore.loaded) {
      return Promise.resolve();
    }
    return OfflineStore.runSerial(() => {
      OfflineStore.ensureLoadedSync();
    });
  }

  /** 当前条目列表（按创建时间倒序） */
  static list(): OfflineEntry[] {
    OfflineStore.ensureLoadedSync();
    const out: OfflineEntry[] = OfflineStore.entries.slice();
    out.sort((a: OfflineEntry, b: OfflineEntry) => b.createdAt - a.createdAt);
    return out;
  }

  static get(sourceId: string, itemId: string): OfflineEntry | undefined {
    OfflineStore.ensureLoadedSync();
    for (const e of OfflineStore.entries) {
      if (e.sourceId === sourceId && e.itemId === itemId) {
        return OfflineStore.cloneEntry(e);
      }
    }
    return undefined;
  }

  static getById(id: string): OfflineEntry | undefined {
    OfflineStore.ensureLoadedSync();
    for (const e of OfflineStore.entries) {
      if (e.id === id) {
        return OfflineStore.cloneEntry(e);
      }
    }
    return undefined;
  }

  private static fileValid(path: string): boolean {
    if (path.length === 0) {
      return false;
    }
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

  /** 是否已完成且本地文件仍有效；文件丢失/为空时标记失败并返回 false */
  static isDone(sourceId: string, itemId: string): boolean {
    OfflineStore.ensureLoadedSync();
    for (const e of OfflineStore.entries) {
      if (e.sourceId === sourceId && e.itemId === itemId) {
        if (e.status !== 'done') {
          return false;
        }
        if (OfflineStore.fileValid(e.filePath)) {
          return true;
        }
        e.status = 'failed';
        e.error = '离线文件缺失或损坏';
        e.progress = 0;
        e.updatedAt = Date.now();
        void OfflineStore.persist();
        return false;
      }
    }
    return false;
  }

  /** 新增或更新条目并持久化（按 id 或 sourceId+itemId 去重） */
  static upsert(entry: OfflineEntry): Promise<void> {
    const copy = OfflineStore.cloneEntry(entry);
    return OfflineStore.runSerial(() => {
      OfflineStore.ensureLoadedSync();
      let replaced = false;
      for (let i = 0; i < OfflineStore.entries.length; i++) {
        const cur = OfflineStore.entries[i];
        if (cur.id === copy.id || (cur.sourceId === copy.sourceId && cur.itemId === copy.itemId)) {
          OfflineStore.entries[i] = copy;
          replaced = true;
          break;
        }
      }
      if (!replaced) {
        OfflineStore.entries.push(copy);
      }
      OfflineStore.persistSync();
    });
  }

  static persist(): Promise<void> {
    return OfflineStore.runSerial(() => {
      OfflineStore.ensureLoadedSync();
      OfflineStore.persistSync();
    });
  }

  private static removeDir(dir: string): void {
    if (dir.length === 0) {
      return;
    }
    try {
      if (fs.accessSync(dir)) {
        fs.rmdirSync(dir);
      }
    } catch (e) {
      console.info(`[OfflineStore] removeDir failed dir=${dir} err=${e}`);
    }
  }

  /** 删除条目（含条目目录）并更新索引 */
  static remove(id: string): Promise<void> {
    return OfflineStore.runSerial(() => {
      OfflineStore.ensureLoadedSync();
      let target: OfflineEntry | undefined = undefined;
      const next: OfflineEntry[] = [];
      for (const e of OfflineStore.entries) {
        if (e.id === id) {
          target = e;
        } else {
          next.push(e);
        }
      }
      OfflineStore.entries = next;
      if (target) {
        OfflineStore.removeDir(OfflineStore.dirFor(target.sourceId, target.itemId));
      }
      OfflineStore.persistSync();
    });
  }

  /** 清空全部离线内容 */
  static clearAll(): Promise<void> {
    return OfflineStore.runSerial(() => {
      OfflineStore.ensureLoadedSync();
      for (const e of OfflineStore.entries) {
        OfflineStore.removeDir(OfflineStore.dirFor(e.sourceId, e.itemId));
      }
      const root = OfflineStore.rootDir();
      if (root.length > 0) {
        try {
          if (fs.accessSync(root)) {
            fs.rmdirSync(root);
          }
        } catch (e) {
          // 清理失败忽略
        }
      }
      OfflineStore.entries = [];
      OfflineStore.persistSync();
    });
  }

  /** 离线条目 -> 本地播放资源；文件缺失返回 null */
  static getPlaybackResource(entry: OfflineEntry): PlaybackResource | null {
    if (!OfflineStore.fileValid(entry.filePath)) {
      return null;
    }
    const emptyHeaders: Record<string, string> = {};
    const res: PlaybackResource = {
      kind: 'local',
      url: entry.filePath,
      title: entry.title,
      headers: emptyHeaders,
      sourceId: entry.sourceId,
      itemId: entry.itemId
    };
    const sub = entry.subTitle !== undefined && entry.subTitle.length > 0
      ? entry.subTitle
      : (entry.itemSnapshot && entry.itemSnapshot.subTitle ? entry.itemSnapshot.subTitle : '');
    if (sub.length > 0) {
      res.subTitle = sub;
    }
    const snap = entry.itemSnapshot;
    if (snap) {
      if (snap.resumeMs !== undefined && snap.resumeMs > 0) {
        res.startPositionMs = snap.resumeMs;
      }
      if (snap.itemType !== undefined && snap.itemType.length > 0) {
        res.itemType = snap.itemType;
      }
      if (snap.seriesId !== undefined && snap.seriesId.length > 0) {
        res.seriesId = snap.seriesId;
      }
      if (snap.seriesName !== undefined && snap.seriesName.length > 0) {
        res.seriesName = snap.seriesName;
      }
      if (snap.seasonNumber !== undefined) {
        res.seasonNumber = snap.seasonNumber;
      }
      if (snap.episodeNumber !== undefined) {
        res.episodeNumber = snap.episodeNumber;
      }
      if (snap.itemType === 'audio' || snap.mimeType === 'Audio') {
        res.isAudio = true;
      }
    }
    if (entry.isAudio === true) {
      res.isAudio = true;
    }
    if (entry.subtitleFiles && entry.subtitleFiles.length > 0) {
      const sources: SubtitleSource[] = [];
      for (const sf of entry.subtitleFiles) {
        if (!OfflineStore.fileValid(sf.path)) {
          continue;
        }
        const subHeaders: Record<string, string> = {};
        sources.push({
          label: sf.label,
          kind: 'local',
          url: sf.path,
          headers: subHeaders,
          mime: sf.mime,
          language: sf.language
        });
      }
      if (sources.length > 0) {
        res.subtitleSources = sources;
      }
    }
    return res;
  }
}
