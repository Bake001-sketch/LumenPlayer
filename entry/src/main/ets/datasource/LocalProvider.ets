import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../common/AppEnv';
import {
  ListOptions,
  MediaItem,
  MediaProvider,
  PlaybackResource,
  SourceConfig,
  SourceType,
  SubtitleSource,
  isVideoFile
} from '../model/MediaModels';
import {
  guessSubtitleLanguage,
  subtitleExtOf,
  subtitleMimeForExt,
  subtitleStemOf
} from '../player/SubtitleUtil';
import { DOWNLOAD_PREFIX, DownloadLibrary } from './local/DownloadLibrary';
import { LocalMetadata } from './local/LocalMetadata';

/** 应用沙箱内视频目录（用户通过"导入视频"拷入，后续可扩展为系统媒体库） */
export class LocalProvider implements MediaProvider {
  readonly type: SourceType = SourceType.LOCAL;

  private rootDir(): string {
    const dir = AppEnv.videoDir();
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    return dir;
  }

  private join(root: string, rel: string): string {
    return rel.length === 0 ? root : `${root}/${rel}`;
  }

  async list(source: SourceConfig, path: string, options?: ListOptions): Promise<MediaItem[]> {
    // Download/<bundleName> 专属目录媒体库：与沙箱视频分开浏览
    if (path.startsWith(DOWNLOAD_PREFIX)) {
      const downloadItems = DownloadLibrary.listDownloadDir(path.substring(DOWNLOAD_PREFIX.length));
      let dirNames: string[] | undefined = undefined;
      let dirNamesLoaded = false;
      for (const item of downloadItems) {
        try {
          const abs = DownloadLibrary.resolveDownloadPath(item.path);
          if (abs.length === 0) {
            continue;
          }
          if (!item.isDir && !dirNamesLoaded) {
            dirNamesLoaded = true;
            const slash = abs.lastIndexOf('/');
            if (slash > 0) {
              try {
                dirNames = fs.listFileSync(abs.substring(0, slash));
              } catch (e) {
                dirNames = undefined;
              }
            }
          }
          LocalMetadata.enrich(item, abs, item.isDir ? undefined : dirNames);
        } catch (e) {
          // 单个条目补充失败忽略
        }
      }
      // Download 根不可用时的导入会回退到沙箱 videos 目录，这里合并展示，避免文件导入后不可见
      if (path === DOWNLOAD_PREFIX) {
        const sandboxRoot = this.rootDir();
        const downloadRoot = DownloadLibrary.downloadRootPath();
        if (downloadRoot.length === 0 || downloadRoot !== sandboxRoot) {
          try {
            const names = fs.listFileSync(sandboxRoot);
            for (const name of names) {
              if (name.length === 0 || name.startsWith('.') || !isVideoFile(name)) {
                continue;
              }
              try {
                const full = `${sandboxRoot}/${name}`;
                const st = fs.statSync(full);
                if (st.isDirectory()) {
                  continue;
                }
                const item: MediaItem = {
                  id: name,
                  name: name,
                  path: name,
                  isDir: false,
                  size: st.size,
                  mimeType: '',
                  modified: st.mtime * 1000
                };
                LocalMetadata.enrich(item, full, names);
                downloadItems.push(item);
              } catch (e) {
                // 跳过无法访问的沙箱条目
              }
            }
          } catch (e) {
            // 沙箱目录不可读时忽略
          }
        }
      }
      return downloadItems;
    }
    const root = this.rootDir();
    const dir = this.join(root, path);
    const names: string[] = fs.listFileSync(dir);
    const items: MediaItem[] = [];
    if (path.length === 0) {
      // 根目录固定展示 Download 媒体库入口（即使为空或暂不可访问）
      items.push(DownloadLibrary.rootEntry());
    }
    for (const name of names) {
      try {
        const full = `${dir}/${name}`;
        const st = fs.statSync(full);
        const isDir = st.isDirectory();
        if (!isDir && !isVideoFile(name)) {
          continue;
        }
        const rel = path.length === 0 ? name : `${path}/${name}`;
        const item: MediaItem = {
          id: rel,
          name: name,
          path: rel,
          isDir: isDir,
          size: isDir ? 0 : st.size,
          mimeType: '',
          modified: st.mtime * 1000
        };
        LocalMetadata.enrich(item, full, isDir ? undefined : names);
        items.push(item);
      } catch (e) {
        // 跳过无法访问的条目
      }
    }
    return items;
  }

  private removeDirRecursive(dir: string): void {
    const names: string[] = fs.listFileSync(dir);
    for (const name of names) {
      const child = `${dir}/${name}`;
      const st = fs.statSync(child);
      if (st.isDirectory()) {
        this.removeDirRecursive(child);
      } else {
        fs.unlinkSync(child);
      }
    }
    fs.rmdirSync(dir);
  }

  async deleteItem(source: SourceConfig, item: MediaItem): Promise<void> {
    if (item.path.startsWith(DOWNLOAD_PREFIX)) {
      DownloadLibrary.deletePath(item.path);
      return;
    }
    const rel = item.path;
    if (rel.length === 0 || rel.startsWith('/') || rel.indexOf('..') >= 0) {
      throw new Error('无效的删除路径');
    }
    const full = this.join(this.rootDir(), rel);
    if (!fs.accessSync(full)) {
      throw new Error('文件不存在或已被删除');
    }
    try {
      const st = fs.statSync(full);
      if (st.isDirectory()) {
        this.removeDirRecursive(full);
      } else {
        fs.unlinkSync(full);
      }
    } catch (e) {
      const err = e as Error;
      const msg = err !== undefined && err !== null && err.message !== undefined
        ? err.message : '请检查文件权限';
      throw new Error(`删除失败：${msg}`);
    }
  }

  async resolve(source: SourceConfig, item: MediaItem): Promise<PlaybackResource> {
    const root = this.rootDir();
    const full = item.path.startsWith(DOWNLOAD_PREFIX)
      ? DownloadLibrary.resolveDownloadPath(item.path)
      : this.join(root, item.path);
    const res: PlaybackResource = {
      kind: 'local',
      url: full,
      title: item.name,
      headers: {}
    };
    try {
      const slash = full.lastIndexOf('/');
      const dir = slash >= 0 ? full.substring(0, slash) : root;
      const baseName = slash >= 0 ? full.substring(slash + 1) : full;
      const dot = baseName.lastIndexOf('.');
      const videoStem = (dot > 0 ? baseName.substring(0, dot) : baseName).toLowerCase();
      const names: string[] = fs.listFileSync(dir);
      const sources: SubtitleSource[] = [];
      const relPaths: string[] = [];
      for (const name of names) {
        const ext = subtitleExtOf(name);
        if (ext.length === 0) {
          continue;
        }
        const lower = name.toLowerCase();
        const subStem = lower.substring(0, lower.length - ext.length);
        if (subStem !== videoStem && !subStem.startsWith(`${videoStem}.`)) {
          continue;
        }
        const absPath = `${dir}/${name}`;
        relPaths.push(absPath);
        sources.push({
          label: subtitleStemOf(name),
          kind: 'local',
          url: absPath,
          headers: {},
          mime: subtitleMimeForExt(ext),
          language: guessSubtitleLanguage(name)
        });
      }
      if (sources.length > 0) {
        sources.sort((a: SubtitleSource, b: SubtitleSource) => {
          const an = a.label.toLowerCase();
          const bn = b.label.toLowerCase();
          if (an < bn) {
            return -1;
          }
          if (an > bn) {
            return 1;
          }
          return 0;
        });
        res.subtitleSources = sources;
        res.subtitles = relPaths;
      }
    } catch (e) {
      // 同目录扫描失败不影响播放
    }
    return res;
  }
}
