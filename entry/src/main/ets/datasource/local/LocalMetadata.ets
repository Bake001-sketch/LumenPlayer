/**
 * 本地媒体元数据发现：
 * - 仅探测同目录候选文件（海报/背景图/NFO），不做全目录递归扫描；
 * - 复用 WebDAV 的 NfoParser 解析 <stem>.nfo / movie.nfo / tvshow.nfo；
 * - 海报/背景图统一输出为 Image 组件可直接加载的 file:// URI。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { MediaItem, MediaPerson } from '../../model/MediaModels';
import { parseEpisodeNfo, parseMovieNfo, parseTvShowNfo } from '../webdav/NfoParser';

interface LocalNfoData {
  title: string;
  plot: string;
  year: number;
  rating: number;
  runtimeMinutes: number;
  genres: string[];
  actors: string[];
}

const IMAGE_EXTS: string[] = ['.jpg', '.jpeg', '.png', '.webp'];
const MAX_NFO_BYTES: number = 2 * 1024 * 1024;

export class LocalMetadata {
  /** 绝对路径 -> file:// URI（避免出现 file://// 重复斜杠） */
  static toFileUri(absPath: string): string {
    if (absPath.length === 0) {
      return '';
    }
    if (absPath.startsWith('file://')) {
      return absPath;
    }
    if (absPath.startsWith('/')) {
      return `file://${absPath}`;
    }
    return `file:///${absPath}`;
  }

  private static stemOf(name: string): string {
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /** 在目录中查找候选文件：优先使用已获取的目录列表，否则仅 stat 该候选文件 */
  private static findInDir(dir: string, names: string[] | undefined, candidate: string): string {
    if (names !== undefined) {
      if (names.indexOf(candidate) >= 0) {
        return candidate;
      }
      const lower = candidate.toLowerCase();
      for (const n of names) {
        if (n.toLowerCase() === lower) {
          return n;
        }
      }
      return '';
    }
    try {
      if (fs.accessSync(`${dir}/${candidate}`)) {
        return candidate;
      }
    } catch (e) {
      // 候选文件不存在
    }
    return '';
  }

  private static findImage(dir: string, names: string[] | undefined, bases: string[]): string {
    for (const base of bases) {
      for (const ext of IMAGE_EXTS) {
        const found = LocalMetadata.findInDir(dir, names, `${base}${ext}`);
        if (found.length > 0) {
          return found;
        }
      }
    }
    return '';
  }

  private static readTextSafe(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      const st = fs.statSync(path);
      if (st.size <= 0 || st.size > MAX_NFO_BYTES) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (e) {
      return '';
    }
  }

  private static parseNfo(text: string): LocalNfoData | undefined {
    const movie = parseMovieNfo(text);
    if (movie !== undefined) {
      return {
        title: movie.title,
        plot: movie.plot,
        year: movie.year,
        rating: movie.rating,
        runtimeMinutes: movie.runtimeMinutes,
        genres: movie.genres,
        actors: movie.actors
      };
    }
    const tv = parseTvShowNfo(text);
    if (tv !== undefined) {
      return {
        title: tv.title,
        plot: tv.plot,
        year: tv.year,
        rating: tv.rating,
        runtimeMinutes: 0,
        genres: tv.genres,
        actors: tv.actors
      };
    }
    const ep = parseEpisodeNfo(text);
    if (ep !== undefined) {
      return {
        title: ep.title,
        plot: ep.plot,
        year: 0,
        rating: ep.rating,
        runtimeMinutes: ep.runtimeMinutes,
        genres: [],
        actors: []
      };
    }
    return undefined;
  }

  private static applyNfoData(item: MediaItem, nfo: LocalNfoData): void {
    if (nfo.title.length > 0) {
      item.name = nfo.title;
    }
    if (nfo.plot.length > 0) {
      item.overview = nfo.plot;
    }
    if (nfo.year > 0) {
      item.productionYear = nfo.year;
    }
    if (nfo.rating > 0) {
      item.communityRating = nfo.rating;
    }
    if (nfo.runtimeMinutes > 0) {
      item.runtimeMs = nfo.runtimeMinutes * 60000;
    }
    if (nfo.genres.length > 0) {
      item.genres = nfo.genres.join(' / ');
    }
    if (nfo.actors.length > 0) {
      const cast: MediaPerson[] = [];
      for (const actor of nfo.actors) {
        const name = actor.trim();
        if (name.length > 0) {
          const person: MediaPerson = { name: name, type: 'Actor' };
          cast.push(person);
        }
      }
      if (cast.length > 0) {
        item.cast = cast;
      }
    }
  }

  private static applyNfoFromCandidates(item: MediaItem, dir: string, names: string[] | undefined,
    candidates: string[]): void {
    for (const candidate of candidates) {
      const found = LocalMetadata.findInDir(dir, names, candidate);
      if (found.length === 0) {
        continue;
      }
      const text = LocalMetadata.readTextSafe(`${dir}/${found}`);
      if (text.length === 0) {
        continue;
      }
      try {
        const data = LocalMetadata.parseNfo(text);
        if (data !== undefined) {
          LocalMetadata.applyNfoData(item, data);
          return;
        }
      } catch (e) {
        // 单份 NFO 损坏时尝试下一个候选
      }
    }
  }

  private static enrichFile(item: MediaItem, absPath: string, dirNames: string[] | undefined): void {
    const slash = absPath.lastIndexOf('/');
    if (slash <= 0) {
      return;
    }
    const dir = absPath.substring(0, slash);
    const fileName = absPath.substring(slash + 1);
    if (fileName.length === 0) {
      return;
    }
    const stem = LocalMetadata.stemOf(fileName);
    const posterName = LocalMetadata.findImage(dir, dirNames,
      [`${stem}-poster`, stem, 'poster', 'folder', 'cover']);
    if (posterName.length > 0) {
      item.poster = LocalMetadata.toFileUri(`${dir}/${posterName}`);
    }
    const backdropName = LocalMetadata.findImage(dir, dirNames,
      [`${stem}-fanart`, `${stem}-backdrop`, 'fanart', 'backdrop']);
    if (backdropName.length > 0) {
      item.backdrop = LocalMetadata.toFileUri(`${dir}/${backdropName}`);
    }
    LocalMetadata.applyNfoFromCandidates(item, dir, dirNames,
      [`${stem}.nfo`, 'movie.nfo', 'tvshow.nfo']);
  }

  private static enrichDirectory(item: MediaItem, absDir: string): void {
    const posterName = LocalMetadata.findImage(absDir, undefined, ['poster', 'folder', 'cover']);
    if (posterName.length > 0) {
      item.poster = LocalMetadata.toFileUri(`${absDir}/${posterName}`);
    }
    const backdropName = LocalMetadata.findImage(absDir, undefined, ['fanart', 'backdrop']);
    if (backdropName.length > 0) {
      item.backdrop = LocalMetadata.toFileUri(`${absDir}/${backdropName}`);
    }
    LocalMetadata.applyNfoFromCandidates(item, absDir, undefined, ['tvshow.nfo', 'movie.nfo']);
  }

  /**
   * 为本地条目补充海报/背景图与 NFO 元数据。
   * @param item 待补充的条目（原地修改可选字段）
   * @param absPath 条目真实绝对路径（文件或目录）
   * @param dirNames 文件所在目录的文件名列表（已获取时传入可减少 stat；目录项忽略）
   */
  static enrich(item: MediaItem, absPath: string, dirNames?: string[]): void {
    if (absPath.length === 0) {
      return;
    }
    try {
      if (item.isDir) {
        LocalMetadata.enrichDirectory(item, absPath);
      } else {
        LocalMetadata.enrichFile(item, absPath, dirNames);
      }
    } catch (e) {
      // 元数据/海报发现失败不影响列表展示
    }
  }
}
