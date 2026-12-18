/**
 * 离线下载管理器：
 * - 解析远程直连流（Jellyfin 直连 / WebDAV），流式写文件（requestInStream + dataReceive -> fileIo.writeSync）
 * - 全局最多 2 个并发下载（其余 pending 排队），支持 cancel / retry / remove
 * - 主媒体完成后 best effort 下载海报（复用 ArtworkCache）与外挂字幕（本地化到条目目录）
 */
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../../common/AppEnv';
import { ArtworkCache } from '../../common/ArtworkCache';
import { httpRequest } from '../../common/HttpClient';
import {
  MediaItem,
  PlaybackResource,
  SourceConfig,
  SourceType,
  SubtitleSource
} from '../../model/MediaModels';
import { SourceManager } from '../SourceManager';
import { OfflineEntry, OfflineStore, OfflineSubtitleFile } from './OfflineStore';

const MAX_ACTIVE: number = 2;
const PROGRESS_PERSIST_MS: number = 500;
const PROGRESS_PERSIST_STEP: number = 5;
const MEDIA_EXTS: string[] = [
  'mp4', 'mkv', 'webm', 'mov', 'm4v', 'avi', 'ts', 'm2ts', 'flv', 'wmv', 'mpg', 'mpeg', '3gp',
  'mp3', 'm4a', 'flac', 'aac', 'wav', 'ogg', 'opus'
];

interface ErrLike {
  code?: number;
  message?: string;
}

interface DownloadTask {
  entryId: string;
  sourceId: string;
  itemId: string;
  source: SourceConfig;
  room: string;
  url: string;
  headers: Record<string, string>;
  title: string;
  subtitleSources: SubtitleSource[];
  poster: string;
  item: MediaItem;
  entryDir: string;
  finalPath: string;
  partPath: string;
  expectedSize: number;
  isAudio: boolean;
  cancelled: boolean;
  removed: boolean;
  started: boolean;
  fd: number;
  totalBytes: number;
  writeError: string;
  ended: boolean;
  lastPersistAt: number;
  lastPersistProgress: number;
  request?: http.HttpRequest;
  abortResolve?: (code: number) => void;
  endResolve?: () => void;
}

function extOfPathOrUrl(raw: string): string {
  let clean = raw;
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
  if (dot < 0 || dot >= seg.length - 1) {
    return '';
  }
  return seg.substring(dot + 1).toLowerCase();
}

function containsExt(ext: string): boolean {
  for (const e of MEDIA_EXTS) {
    if (e === ext) {
      return true;
    }
  }
  return false;
}

function sanitizeExt(raw: string, fallback: string): string {
  let out = '';
  const lower = raw.toLowerCase();
  for (let i = 0; i < lower.length && i < 8; i++) {
    const ch = lower.charAt(i);
    const ok = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9');
    if (ok) {
      out += ch;
    }
  }
  return out.length > 0 ? out : fallback;
}

export class OfflineManager {
  private static tasks: Map<string, DownloadTask> = new Map<string, DownloadTask>();
  private static queue: string[] = [];
  private static activeCount: number = 0;

  private static describeError(err: Object | undefined | null): string {
    if (!err) {
      return '下载失败';
    }
    const e = err as ErrLike;
    const code = e.code !== undefined ? e.code : 0;
    if (code === 2300028) {
      return '下载超时';
    }
    if (code === 2300006 || code === 2300007) {
      return '无法连接服务器';
    }
    if (code === 2300009 || code === 2300094) {
      return '无权限访问（鉴权失败）';
    }
    if (code === 2300056 || code === 2300018) {
      return '网络中断，接收数据失败';
    }
    if (code === 2300023) {
      return '写入本地文件失败';
    }
    if (e.message !== undefined && e.message.length > 0) {
      return e.message;
    }
    return code > 0 ? `下载失败（错误码 ${code}）` : '网络错误';
  }

  private static inferMediaExt(url: string, item: MediaItem, isAudio: boolean): string {
    const fromUrl = extOfPathOrUrl(url);
    if (containsExt(fromUrl)) {
      return `.${fromUrl}`;
    }
    const fromName = extOfPathOrUrl(item.name);
    if (containsExt(fromName)) {
      return `.${fromName}`;
    }
    const fromPath = extOfPathOrUrl(item.path);
    if (containsExt(fromPath)) {
      return `.${fromPath}`;
    }
    const mime = item.mimeType ? item.mimeType.toLowerCase() : '';
    if (mime === 'video/mp4') {
      return '.mp4';
    }
    if (mime === 'video/x-matroska' || mime === 'video/mkv') {
      return '.mkv';
    }
    if (mime === 'video/webm') {
      return '.webm';
    }
    if (mime === 'video/quicktime') {
      return '.mov';
    }
    if (mime === 'audio/mpeg' || mime === 'audio/mp3') {
      return '.mp3';
    }
    if (mime === 'audio/flac' || mime === 'audio/x-flac') {
      return '.flac';
    }
    if (mime === 'audio/mp4' || mime === 'audio/x-m4a') {
      return '.m4a';
    }
    if (mime === 'audio/aac') {
      return '.aac';
    }
    if (mime === 'audio/ogg') {
      return '.ogg';
    }
    return isAudio ? '.m4a' : '.mp4';
  }

  private static inferImageExt(url: string): string {
    const raw = extOfPathOrUrl(url);
    if (raw === 'png') {
      return 'png';
    }
    if (raw === 'webp') {
      return 'webp';
    }
    if (raw === 'gif') {
      return 'gif';
    }
    if (raw === 'jpeg') {
      return 'jpg';
    }
    return 'jpg';
  }

  private static inferSubtitleExt(src: SubtitleSource): string {
    const mime = src.mime ? src.mime.toLowerCase() : '';
    if (mime.indexOf('vtt') >= 0) {
      return 'vtt';
    }
    if (mime.indexOf('ass') >= 0) {
      return 'ass';
    }
    if (mime.indexOf('ssa') >= 0) {
      return 'ssa';
    }
    if (mime.indexOf('subrip') >= 0 || mime.indexOf('srt') >= 0) {
      return 'srt';
    }
    const fromUrl = extOfPathOrUrl(src.url);
    if (fromUrl === 'srt' || fromUrl === 'vtt' || fromUrl === 'ass' || fromUrl === 'ssa' ||
      fromUrl === 'sub' || fromUrl === 'txt') {
      return fromUrl;
    }
    return 'srt';
  }

  private static buildEntry(source: SourceConfig, item: MediaItem, entryDir: string,
    resolved: PlaybackResource, ext: string): OfflineEntry {
    const entryId = `${source.id}|${item.id}`;
    const isAudio = resolved.isAudio === true || item.itemType === 'audio' || item.mimeType === 'Audio';
    const entry: OfflineEntry = {
      id: entryId,
      sourceId: source.id,
      sourceType: String(source.type),
      itemId: item.id,
      title: item.name,
      filePath: ext.length > 0 ? `${entryDir}/media${ext}` : '',
      size: item.size > 0 ? item.size : 0,
      downloadedBytes: 0,
      status: 'pending',
      progress: 0,
      error: '',
      createdAt: Date.now(),
      updatedAt: Date.now()
    };
    if (item.subTitle !== undefined && item.subTitle.length > 0) {
      entry.subTitle = item.subTitle;
    }
    entry.itemSnapshot = item;
    if (item.runtimeMs !== undefined && item.runtimeMs > 0) {
      entry.durationMs = item.runtimeMs;
    }
    if (isAudio) {
      entry.isAudio = true;
    }
    return entry;
  }

  /**
   * 开始离线下载（后台执行，进度经 OfflineStore 持久化，页面轮询）。
   * 立即失败（不支持/已存在等）会 throw Error(message) 供 UI toast。
   */
  static async startDownload(source: SourceConfig, item: MediaItem): Promise<void> {
    await OfflineStore.load();
    if (item.isDir) {
      throw new Error('文件夹暂不支持离线下载');
    }
    if (source.type === SourceType.LOCAL) {
      throw new Error('已是本地文件，无需离线下载');
    }
    const existing = OfflineStore.get(source.id, item.id);
    if (existing) {
      if (existing.status === 'done' && OfflineStore.isDone(source.id, item.id)) {
        throw new Error('已下载到离线');
      }
      if (existing.status === 'downloading' || existing.status === 'pending') {
        throw new Error('正在离线下载中');
      }
    }
    const entryDir = OfflineStore.dirFor(source.id, item.id);
    if (entryDir.length === 0) {
      throw new Error('存储目录未就绪');
    }

    let resolved: PlaybackResource;
    try {
      resolved = await SourceManager.provider(source.type).resolve(source, item);
    } catch (err) {
      const e = err as Error;
      const msg = e.message ? e.message : '解析播放地址失败';
      throw new Error(`无法获取播放地址：${msg}`);
    }
    const url = resolved.url ? resolved.url : '';
    if (resolved.kind === 'local' || url.startsWith('file://')) {
      throw new Error('已是本地文件，无需离线下载');
    }
    if (url.length === 0) {
      throw new Error('无法获取播放地址');
    }
    if (url.toLowerCase().indexOf('.m3u8') >= 0) {
      const blocked = OfflineManager.buildEntry(source, item, entryDir, resolved, '');
      blocked.status = 'failed';
      blocked.error = '转码流暂不支持离线下载';
      blocked.updatedAt = Date.now();
      await OfflineStore.upsert(blocked);
      throw new Error('转码流暂不支持离线下载');
    }

    const isAudio = resolved.isAudio === true || item.itemType === 'audio' || item.mimeType === 'Audio';
    const ext = OfflineManager.inferMediaExt(url, item, isAudio);
    const entry = OfflineManager.buildEntry(source, item, entryDir, resolved, '');
    entry.filePath = `${entryDir}/media${ext}`;
    entry.status = 'pending';
    entry.downloadedBytes = 0;
    entry.progress = 0;
    entry.error = '';
    entry.createdAt = Date.now();
    entry.updatedAt = Date.now();
    await OfflineStore.upsert(entry);

    const headers: Record<string, string> = resolved.headers ? resolved.headers : {};
    const subtitleSources: SubtitleSource[] = resolved.subtitleSources ? resolved.subtitleSources : [];
    const task: DownloadTask = {
      entryId: entry.id,
      sourceId: source.id,
      itemId: item.id,
      source: source,
      room: entryDir,
      url: url,
      headers: headers,
      title: item.name,
      subtitleSources: subtitleSources,
      poster: item.poster !== undefined ? item.poster : '',
      item: item,
      entryDir: entryDir,
      finalPath: entry.filePath,
      partPath: `${entry.filePath}.part`,
      expectedSize: item.size > 0 ? item.size : 0,
      isAudio: isAudio,
      cancelled: false,
      removed: false,
      started: false,
      fd: -1,
      totalBytes: 0,
      writeError: '',
      ended: false,
      lastPersistAt: 0,
      lastPersistProgress: 0
    };
    OfflineManager.tasks.set(entry.id, task);
    if (OfflineManager.activeCount < MAX_ACTIVE) {
      OfflineManager.launch(task);
    } else {
      OfflineManager.queue.push(entry.id);
    }
  }

  private static launch(task: DownloadTask): void {
    if (task.started) {
      return;
    }
    task.started = true;
    OfflineManager.activeCount++;
    void OfflineManager.runTask(task);
  }

  private static pump(): void {
    while (OfflineManager.activeCount < MAX_ACTIVE && OfflineManager.queue.length > 0) {
      const id = OfflineManager.queue.shift();
      if (id === undefined) {
        break;
      }
      const task = OfflineManager.tasks.get(id);
      if (!task || task.started || task.cancelled || task.removed) {
        continue;
      }
      OfflineManager.launch(task);
    }
  }

  private static finishTask(task: DownloadTask): void {
    if (OfflineManager.tasks.get(task.entryId) === task) {
      OfflineManager.tasks.delete(task.entryId);
    }
    OfflineManager.activeCount--;
    if (OfflineManager.activeCount < 0) {
      OfflineManager.activeCount = 0;
    }
    OfflineManager.pump();
  }

  private static closeFd(task: DownloadTask): void {
    const fd = task.fd;
    task.fd = -1;
    if (fd >= 0) {
      try {
        fs.closeSync(fd);
      } catch (e) {
        // 忽略关闭失败
      }
    }
  }

  private static cleanupPart(path: string): void {
    try {
      if (path.length > 0 && fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (e) {
      // 忽略删除失败
    }
  }

  private static destroyRequest(task: DownloadTask): void {
    const req = task.request;
    task.request = undefined;
    if (!req) {
      return;
    }
    try {
      req.off('dataReceive');
      req.off('headersReceive');
      req.off('dataEnd');
      req.off('dataReceiveProgress');
    } catch (e) {
      // 忽略
    }
    try {
      req.destroy();
    } catch (e) {
      // 忽略
    }
  }

  private static signalAbort(task: DownloadTask, code: number): void {
    const abort = task.abortResolve;
    task.abortResolve = undefined;
    if (abort) {
      abort(code);
    }
    const end = task.endResolve;
    task.endResolve = undefined;
    if (end) {
      end();
    }
  }

  private static async markFailed(task: DownloadTask, message: string): Promise<void> {
    if (task.removed) {
      return;
    }
    const entry = OfflineStore.get(task.sourceId, task.itemId);
    if (!entry) {
      return;
    }
    entry.status = 'failed';
    entry.error = message;
    entry.progress = 0;
    entry.downloadedBytes = 0;
    entry.updatedAt = Date.now();
    await OfflineStore.upsert(entry);
  }

  private static parseContentLength(header: Object): number {
    try {
      const rec = header as Record<string, string>;
      const keys = Object.keys(rec);
      for (const k of keys) {
        if (k.toLowerCase() === 'content-length') {
          const v = rec[k];
          if (typeof v === 'string') {
            const n = parseInt(v, 10);
            if (!isNaN(n) && n > 0) {
              return n;
            }
          }
        }
      }
    } catch (e) {
      // 忽略解析失败
    }
    return 0;
  }

  private static async runTask(task: DownloadTask): Promise<void> {
    let entry = OfflineStore.get(task.sourceId, task.itemId);
    if (!entry || task.cancelled || task.removed) {
      OfflineManager.finishTask(task);
      return;
    }
    entry.status = 'downloading';
    entry.error = '';
    entry.progress = 0;
    entry.downloadedBytes = 0;
    entry.updatedAt = Date.now();
    await OfflineStore.upsert(entry);

    let fin = false;
    try {
      try {
        if (!fs.accessSync(task.entryDir)) {
          fs.mkdirSync(task.entryDir, true);
        }
      } catch (e) {
        // 目录可能已存在
      }
      OfflineManager.cleanupPart(task.partPath);
      let openedFd = -1;
      try {
        const file = fs.openSync(task.partPath,
          fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        openedFd = file.fd;
      } catch (e) {
        throw new Error('无法创建临时文件');
      }
      task.fd = openedFd;

      const req = http.createHttp();
      task.request = req;
      let resolveEnd: () => void = () => {
      };
      const endPromise = new Promise<void>((resolve: () => void) => {
        resolveEnd = () => {
          resolve();
        };
      });
      task.endResolve = resolveEnd;
      const abortPromise = new Promise<number>((resolve: (code: number) => void) => {
        task.abortResolve = (code: number) => {
          resolve(code);
        };
      });

      const live: OfflineEntry = entry;
      req.on('headersReceive', (header: Object) => {
        if (task.cancelled || task.removed) {
          return;
        }
        const total = OfflineManager.parseContentLength(header);
        if (total > 0) {
          task.totalBytes = total;
          live.size = total;
        }
      });
      req.on('dataReceive', (data: ArrayBuffer) => {
        if (task.cancelled || task.removed || task.fd < 0) {
          return;
        }
        if (data.byteLength <= 0) {
          return;
        }
        try {
          fs.writeSync(task.fd, data);
        } catch (e) {
          task.writeError = '写入本地文件失败';
          return;
        }
        live.downloadedBytes += data.byteLength;
        const total = task.totalBytes > 0 ? task.totalBytes : (live.size > 0 ? live.size : 0);
        if (total > 0) {
          let pct = Math.floor(live.downloadedBytes * 100 / total);
          if (pct > 99) {
            pct = 99;
          }
          if (pct < 0) {
            pct = 0;
          }
          live.progress = pct;
        }
        const now = Date.now();
        if (now - task.lastPersistAt >= PROGRESS_PERSIST_MS ||
          live.progress - task.lastPersistProgress >= PROGRESS_PERSIST_STEP) {
          task.lastPersistAt = now;
          task.lastPersistProgress = live.progress;
          live.updatedAt = now;
          if (!task.removed) {
            void OfflineStore.upsert(live);
          }
        }
      });
      req.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
        if (task.cancelled || task.removed) {
          return;
        }
        if (task.totalBytes <= 0 && info.totalSize > 0) {
          task.totalBytes = info.totalSize;
          live.size = info.totalSize;
        }
      });
      req.on('dataEnd', () => {
        task.ended = true;
        const end = task.endResolve;
        task.endResolve = undefined;
        if (end) {
          end();
        }
      });

      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: task.headers,
        connectTimeout: 20000,
        readTimeout: 60000,
        usingCache: false
      };
      let code = -1;
      let netError = '';
      try {
        const raced: Promise<number> = Promise.race<number>([req.requestInStream(task.url, options),
          abortPromise]);
        code = await raced;
        if (code >= 200 && code < 300 && !task.cancelled && !task.removed && !task.ended) {
          await endPromise;
        }
      } catch (err) {
        if (!task.cancelled && !task.removed) {
          netError = OfflineManager.describeError(err as Object);
        }
      }

      OfflineManager.closeFd(task);
      fin = true;
      if (task.cancelled || task.removed) {
        OfflineManager.cleanupPart(task.partPath);
        if (!task.removed) {
          await OfflineManager.markFailed(task, '已取消下载');
        }
        return;
      }
      if (netError.length > 0) {
        OfflineManager.cleanupPart(task.partPath);
        await OfflineManager.markFailed(task, netError);
        return;
      }
      if (code < 200 || code >= 300) {
        OfflineManager.cleanupPart(task.partPath);
        await OfflineManager.markFailed(task, `HTTP ${code}`);
        return;
      }
      if (task.writeError.length > 0) {
        OfflineManager.cleanupPart(task.partPath);
        await OfflineManager.markFailed(task, task.writeError);
        return;
      }

      let partSize = 0;
      try {
        partSize = fs.statSync(task.partPath).size;
      } catch (e) {
        partSize = 0;
      }
      if (partSize <= 0) {
        OfflineManager.cleanupPart(task.partPath);
        await OfflineManager.markFailed(task, '下载内容为空');
        return;
      }
      try {
        if (fs.accessSync(task.finalPath)) {
          fs.unlinkSync(task.finalPath);
        }
        fs.renameSync(task.partPath, task.finalPath);
      } catch (e) {
        OfflineManager.cleanupPart(task.partPath);
        await OfflineManager.markFailed(task, '保存文件失败');
        return;
      }
      let finalSize = partSize;
      try {
        const st = fs.statSync(task.finalPath);
        finalSize = st.size;
      } catch (e) {
        finalSize = partSize;
      }
      if (finalSize <= 0) {
        await OfflineManager.markFailed(task, '下载文件无效');
        return;
      }

      entry = OfflineStore.get(task.sourceId, task.itemId);
      if (!entry || task.removed) {
        return;
      }
      entry.filePath = task.finalPath;
      entry.size = finalSize;
      entry.downloadedBytes = finalSize;
      entry.progress = 100;
      entry.status = 'done';
      entry.error = '';
      entry.updatedAt = Date.now();
      await OfflineStore.upsert(entry);

      // 附加资源（best effort）
      try {
        await OfflineManager.fetchExtras(task, entry);
      } catch (e) {
        // 附加资源失败不影响主媒体离线完成
      }
      if (!task.removed) {
        const latest = OfflineStore.get(task.sourceId, task.itemId);
        if (latest && latest.status === 'done') {
          latest.posterPath = entry.posterPath;
          latest.subtitleFiles = entry.subtitleFiles;
          latest.updatedAt = Date.now();
          await OfflineStore.upsert(latest);
        }
      }
    } catch (err) {
      OfflineManager.closeFd(task);
      if (!fin) {
        OfflineManager.cleanupPart(task.partPath);
      }
      if (!task.removed && !task.cancelled) {
        await OfflineManager.markFailed(task, OfflineManager.describeError(err as Object));
      } else if (!task.removed && task.cancelled) {
        OfflineManager.cleanupPart(task.partPath);
        await OfflineManager.markFailed(task, '已取消下载');
      }
    } finally {
      OfflineManager.closeFd(task);
      OfflineManager.destroyRequest(task);
      OfflineManager.finishTask(task);
    }
  }

  /** 下载海报与外挂字幕到条目录（失败忽略） */
  private static async fetchExtras(task: DownloadTask, entry: OfflineEntry): Promise<void> {
    if (task.removed) {
      return;
    }
    // 海报：复用 ArtworkCache 处理 WebDAV Basic 鉴权与 URL userinfo 剥离
    if (task.poster.startsWith('http://') || task.poster.startsWith('https://')) {
      try {
        const uri = await ArtworkCache.resolve(task.source, task.poster);
        if (uri.length > 0 && !task.removed) {
          const srcPath = uri.startsWith('file://') ? uri.substring(7) : uri;
          if (fs.accessSync(srcPath) && fs.statSync(srcPath).size > 0) {
            const ext = OfflineManager.inferImageExt(task.poster);
            const dest = `${task.entryDir}/poster.${ext}`;
            if (fs.accessSync(dest)) {
              fs.unlinkSync(dest);
            }
            fs.copyFileSync(srcPath, dest);
            if (fs.accessSync(dest) && fs.statSync(dest).size > 0) {
              entry.posterPath = dest;
            }
          }
        }
      } catch (e) {
        console.info(`[OfflineManager] poster failed id=${task.entryId} err=${e}`);
      }
    }
    // 外挂字幕：remote 下载文本落盘；local 复制到条目录
    const files: OfflineSubtitleFile[] = [];
    const subs = task.subtitleSources;
    for (let i = 0; i < subs.length; i++) {
      if (task.removed) {
        return;
      }
      const src = subs[i];
      const ext = OfflineManager.inferSubtitleExt(src);
      const dest = `${task.entryDir}/sub_${i}.${ext}`;
      try {
        if (src.kind === 'local') {
          const localPath = src.url;
          if (localPath.length === 0 || !fs.accessSync(localPath) || fs.statSync(localPath).size <= 0) {
            continue;
          }
          if (localPath !== dest) {
            if (fs.accessSync(dest)) {
              fs.unlinkSync(dest);
            }
            fs.copyFileSync(localPath, dest);
          }
          if (fs.accessSync(dest) && fs.statSync(dest).size > 0) {
            files.push({ label: src.label, path: dest, mime: src.mime, language: src.language });
          }
          continue;
        }
        const headers: Record<string, string> = src.headers ? src.headers : {};
        const resp = await httpRequest(src.url, 'GET', headers, '', 30000);
        if (task.removed) {
          return;
        }
        if (resp.status < 200 || resp.status >= 300) {
          console.info(`[OfflineManager] subtitle http ${resp.status} id=${task.entryId} idx=${i}`);
          continue;
        }
        let text = resp.body;
        if (text.charCodeAt(0) === 0xFEFF) {
          text = text.substring(1);
        }
        if (text.length === 0) {
          continue;
        }
        AppEnv.writeText(dest, text);
        if (fs.accessSync(dest) && fs.statSync(dest).size > 0) {
          files.push({ label: src.label, path: dest, mime: src.mime, language: src.language });
        }
      } catch (e) {
        console.info(`[OfflineManager] subtitle failed id=${task.entryId} idx=${i} err=${e}`);
      }
    }
    entry.subtitleFiles = files;
  }

  /** 若已完成离线则返回本地播放资源，否则 null（供 Index/详情页 resolve 前调用） */
  static async tryOfflineResource(source: SourceConfig, item: MediaItem): Promise<PlaybackResource | null> {
    await OfflineStore.load();
    if (!OfflineStore.isDone(source.id, item.id)) {
      return null;
    }
    const entry = OfflineStore.get(source.id, item.id);
    if (!entry) {
      return null;
    }
    return OfflineStore.getPlaybackResource(entry);
  }

  /** 取消下载：排队中直接标失败；下载中终止请求并保留 failed 记录（可重试） */
  static async cancel(id: string): Promise<void> {
    await OfflineStore.load();
    const task = OfflineManager.tasks.get(id);
    if (task) {
      if (!task.started) {
        OfflineManager.queue = OfflineManager.queue.filter((x: string) => x !== id);
        OfflineManager.tasks.delete(id);
        await OfflineManager.markFailed(task, '已取消下载');
        return;
      }
      task.cancelled = true;
      OfflineManager.closeFd(task);
      OfflineManager.cleanupPart(task.partPath);
      OfflineManager.signalAbort(task, -1);
      OfflineManager.destroyRequest(task);
      return;
    }
    const entry = OfflineStore.getById(id);
    if (entry && (entry.status === 'pending' || entry.status === 'downloading')) {
      entry.status = 'failed';
      entry.error = '已取消下载';
      entry.progress = 0;
      entry.downloadedBytes = 0;
      entry.updatedAt = Date.now();
      await OfflineStore.upsert(entry);
    }
  }

  /** 重试失败条目 */
  static async retry(id: string): Promise<void> {
    await OfflineStore.load();
    const entry = OfflineStore.getById(id);
    if (!entry) {
      throw new Error('离线记录不存在');
    }
    if (entry.status === 'downloading' || entry.status === 'pending') {
      throw new Error('正在离线下载中');
    }
    if (OfflineManager.tasks.has(id)) {
      throw new Error('正在离线下载中');
    }
    const list = await SourceManager.load();
    let src: SourceConfig | undefined = undefined;
    for (const s of list) {
      if (s.id === entry.sourceId) {
        src = s;
        break;
      }
    }
    if (!src) {
      throw new Error('原数据源已不存在');
    }
    let item: MediaItem;
    if (entry.itemSnapshot) {
      item = entry.itemSnapshot;
    } else {
      item = {
        id: entry.itemId,
        name: entry.title,
        path: entry.itemId,
        isDir: false,
        size: 0,
        mimeType: '',
        modified: 0
      };
      if (entry.subTitle !== undefined) {
        item.subTitle = entry.subTitle;
      }
      item.itemType = entry.isAudio === true ? 'audio' : 'video';
    }
    await OfflineManager.startDownload(src, item);
  }

  /** 删除离线条目（若下载中先终止任务） */
  static async remove(id: string): Promise<void> {
    await OfflineStore.load();
    const task = OfflineManager.tasks.get(id);
    if (task) {
      task.removed = true;
      task.cancelled = true;
      OfflineManager.queue = OfflineManager.queue.filter((x: string) => x !== id);
      OfflineManager.closeFd(task);
      OfflineManager.cleanupPart(task.partPath);
      OfflineManager.signalAbort(task, -1);
      OfflineManager.destroyRequest(task);
      if (OfflineManager.tasks.get(id) === task) {
        OfflineManager.tasks.delete(id);
      }
    }
    await OfflineStore.remove(id);
  }
}
