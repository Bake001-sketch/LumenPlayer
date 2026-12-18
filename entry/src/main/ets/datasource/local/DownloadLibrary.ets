import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { bundleManager, common } from '@kit.AbilityKit';
import { MediaItem, isVideoFile } from '../../model/MediaModels';

/** 下载媒体库虚拟路径前缀：根为 `download:`，子项为 `download:子路径` */
export const DOWNLOAD_PREFIX = 'download:';

/** 下载媒体库条目 id 前缀（与沙箱条目的相对路径 id 区分） */
export const DOWNLOAD_ID_PREFIX = 'local:download:';

const FALLBACK_BUNDLE_NAME = 'com.lumen.player';
const DOWNLOAD_URI_PREFIX = 'file://docs/storage/Users/currentUser/Download/';

const MIME_MAP: Record<string, string> = {
  '.mp4': 'video/mp4',
  '.m4v': 'video/mp4',
  '.mkv': 'video/x-matroska',
  '.webm': 'video/webm',
  '.mov': 'video/quicktime',
  '.avi': 'video/x-msvideo',
  '.ts': 'video/mp2t',
  '.m2ts': 'video/mp2t',
  '.flv': 'video/x-flv',
  '.wmv': 'video/x-ms-wmv',
  '.3gp': 'video/3gpp',
  '.mpg': 'video/mpeg',
  '.mpeg': 'video/mpeg',
  '.rmvb': 'application/vnd.rn-realmedia-vbr'
};

const TEMP_SUFFIXES: string[] = ['.tmp', '.temp', '.part', '.crdownload', '.download'];

function errMessage(e: Object): string {
  const err = e as Error;
  if (err !== undefined && err !== null && err.message !== undefined && err.message.length > 0) {
    return err.message;
  }
  return JSON.stringify(e);
}

/**
 * Download/com.lumen.player 专属目录媒体库封装。
 * 通过 file://docs/storage/Users/currentUser/Download/<bundleName> 映射到可被 fs 直接访问的路径，
 * 无需额外权限；所有访问失败均容错，不向上抛出。
 */
export class DownloadLibrary {
  private static cachedRoot: string = '';
  private static rootResolved: boolean = false;
  private static prepared: boolean = false;
  private static preparePromise: Promise<string> | null = null;
  private static warnedDirs: Set<string> = new Set<string>();

  /** 当前应用包名（动态获取，失败时回退到已知包名） */
  static bundleName(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      if (info.name !== undefined && info.name.length > 0) {
        return info.name;
      }
    } catch (e) {
      console.warn(`[LumenLocal] get bundleName failed: ${errMessage(e)}`);
    }
    return FALLBACK_BUNDLE_NAME;
  }

  /** Download/<bundleName> 的真实访问路径（带缓存，失败返回空串） */
  static downloadRootPath(): string {
    if (DownloadLibrary.rootResolved) {
      return DownloadLibrary.cachedRoot;
    }
    DownloadLibrary.rootResolved = true;
    try {
      const uri = `${DOWNLOAD_URI_PREFIX}${DownloadLibrary.bundleName()}`;
      const mapped = new fileUri.FileUri(uri).path;
      if (mapped !== undefined && mapped.length > 0) {
        DownloadLibrary.cachedRoot = mapped;
        console.info(`[LumenLocal] downloadRoot=${mapped}`);
      } else {
        DownloadLibrary.cachedRoot = '';
        console.error(`[LumenLocal] downloadRoot resolved empty for uri=${uri}`);
      }
    } catch (e) {
      DownloadLibrary.cachedRoot = '';
      console.error(`[LumenLocal] resolve downloadRoot failed: ${errMessage(e)}`);
    }
    return DownloadLibrary.cachedRoot;
  }

  /**
   * 通过系统 Picker 的 DOWNLOAD 模式自动创建并授权公共目录 Download/<bundleName>。
   * 这是 HarmonyOS 手机/平板上的官方方式：Picker 会跳过文件选择界面，
   * 直接创建 Download/包名 目录并返回带持久化权限的 URI；
   * 之后应用即可通过该路径持续读写自己包名目录下的文件。
   * 同时兼容模拟器/2in1 上的直接路径回退。
   */
  static async prepareRoot(context: common.UIAbilityContext): Promise<string> {
    if (DownloadLibrary.prepared) {
      const existing = DownloadLibrary.downloadRootPath();
      DownloadLibrary.ensureRoot();
      return existing;
    }
    if (DownloadLibrary.preparePromise !== null) {
      return DownloadLibrary.preparePromise;
    }
    DownloadLibrary.preparePromise = DownloadLibrary.doPrepareRoot(context);
    try {
      const result = await DownloadLibrary.preparePromise;
      return result;
    } finally {
      DownloadLibrary.preparePromise = null;
    }
  }

  private static async doPrepareRoot(context: common.UIAbilityContext): Promise<string> {
    try {
      const documentPicker = new picker.DocumentViewPicker(context);
      const options = new picker.DocumentSaveOptions();
      options.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
      const result: string[] = await documentPicker.save(options);
      if (result !== undefined && result !== null && result.length > 0 && result[0].length > 0) {
        let mapped = '';
        try {
          mapped = new fileUri.FileUri(result[0]).path;
        } catch (e) {
          mapped = '';
        }
        while (mapped.length > 1 && mapped.endsWith('/')) {
          mapped = mapped.substring(0, mapped.length - 1);
        }
        const marker = `/${DownloadLibrary.bundleName()}`;
        const idx = mapped.lastIndexOf(marker);
        if (idx >= 0) {
          mapped = mapped.substring(0, idx + marker.length);
        }
        if (mapped.length > 0) {
          try {
            if (!fs.accessSync(mapped)) {
              fs.mkdirSync(mapped, true);
            }
            if (fs.accessSync(mapped)) {
              DownloadLibrary.cachedRoot = mapped;
              DownloadLibrary.rootResolved = true;
              DownloadLibrary.prepared = true;
              console.info(`[LumenLocal] downloadRoot authorized=${mapped}`);
              return mapped;
            }
          } catch (e) {
            console.warn(`[LumenLocal] downloadRoot access failed: ${errMessage(e)}`);
          }
        }
      }
    } catch (e) {
      console.warn(`[LumenLocal] Download-mode picker failed: ${errMessage(e)}`);
    }
    // 回退：直接解析预定义路径并尝试创建（模拟器/部分设备可用）
    const fallback = DownloadLibrary.downloadRootPath();
    DownloadLibrary.ensureRoot();
    try {
      if (fallback.length > 0 && fs.accessSync(fallback)) {
        DownloadLibrary.prepared = true;
      }
    } catch (e) {
      // 保持 prepared=false，调用方将回退到应用沙箱
    }
    return DownloadLibrary.downloadRootPath();
  }

  /** 是否已成功获得 Download/<bundleName> 访问能力 */
  static isPrepared(): boolean {
    return DownloadLibrary.prepared;
  }

  /** 确保下载根目录存在；失败仅记录日志 */
  static ensureRoot(): void {
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0) {
      return;
    }
    try {
      if (!fs.accessSync(root)) {
        fs.mkdirSync(root, true);
        console.info(`[LumenLocal] created downloadRoot=${root}`);
      }
    } catch (e) {
      console.warn(`[LumenLocal] ensureRoot failed: ${errMessage(e)}`);
    }
  }

  /** 整理相对路径：去掉首尾 '/' */
  private static normalizeRel(relPath: string): string {
    let s = relPath;
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /** 相对路径合法性：禁止空段与 '.'/'..' 越界 */
  private static isSafeRel(rel: string): boolean {
    if (rel.length === 0) {
      return true;
    }
    const parts = rel.split('/');
    for (const part of parts) {
      if (part.length === 0 || part === '.' || part === '..') {
        return false;
      }
    }
    return true;
  }

  /** 虚拟条目路径（如 `download:Movies/a.mp4`）→ 真实绝对路径；非法/不可用返回空串 */
  static resolveDownloadPath(itemPath: string): string {
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0) {
      return '';
    }
    let rel = itemPath;
    if (rel.startsWith(DOWNLOAD_PREFIX)) {
      rel = rel.substring(DOWNLOAD_PREFIX.length);
    }
    rel = DownloadLibrary.normalizeRel(rel);
    if (!DownloadLibrary.isSafeRel(rel)) {
      return '';
    }
    return rel.length === 0 ? root : `${root}/${rel}`;
  }

  private static videoMimeOf(name: string): string {
    const lower = name.toLowerCase();
    const dot = lower.lastIndexOf('.');
    if (dot >= 0) {
      const ext = lower.substring(dot);
      const mime = MIME_MAP[ext];
      if (mime !== undefined && mime.length > 0) {
        return mime;
      }
    }
    return 'video/*';
  }

  private static isTempFile(name: string): boolean {
    const lower = name.toLowerCase();
    for (const suffix of TEMP_SUFFIXES) {
      if (lower.endsWith(suffix)) {
        return true;
      }
    }
    return false;
  }

  /** 列出下载媒体库目录（relPath 相对下载根，空串=根）；每次实时扫描，失败返回 [] */
  static listDownloadDir(relPathRaw: string): MediaItem[] {
    DownloadLibrary.ensureRoot();
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0) {
      return [];
    }
    const rel = DownloadLibrary.normalizeRel(relPathRaw);
    if (!DownloadLibrary.isSafeRel(rel)) {
      console.warn(`[LumenLocal] invalid download relPath=${relPathRaw}`);
      return [];
    }
    const dir = rel.length === 0 ? root : `${root}/${rel}`;
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      if (!DownloadLibrary.warnedDirs.has(dir)) {
        DownloadLibrary.warnedDirs.add(dir);
        console.warn(`[LumenLocal] list download dir failed: ${dir} ${errMessage(e)}`);
      }
      return [];
    }
    const items: MediaItem[] = [];
    for (const name of names) {
      if (name.length === 0 || name.startsWith('.') || DownloadLibrary.isTempFile(name)) {
        continue;
      }
      try {
        const full = `${dir}/${name}`;
        const st = fs.statSync(full);
        const isDir = st.isDirectory();
        if (!isDir && !isVideoFile(name)) {
          continue;
        }
        const childRel = rel.length === 0 ? name : `${rel}/${name}`;
        items.push({
          id: `${DOWNLOAD_ID_PREFIX}${childRel}`,
          name: name,
          path: `${DOWNLOAD_PREFIX}${childRel}`,
          isDir: isDir,
          size: isDir ? 0 : st.size,
          mimeType: isDir ? 'inode/directory' : DownloadLibrary.videoMimeOf(name),
          modified: st.mtime * 1000,
          itemType: isDir ? 'folder' : 'video'
        });
      } catch (e) {
        // 跳过无法访问的条目
      }
    }
    items.sort((a: MediaItem, b: MediaItem) => {
      if (a.isDir !== b.isDir) {
        return a.isDir ? -1 : 1;
      }
      const an = a.name.toLowerCase();
      const bn = b.name.toLowerCase();
      if (an < bn) {
        return -1;
      }
      if (an > bn) {
        return 1;
      }
      return 0;
    });
    return items;
  }

  /** 在 Download 根目录中生成不重名的目标路径；不可用返回空串 */
  static uniqueDestination(fileName: string): string {
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0) {
      return '';
    }
    DownloadLibrary.ensureRoot();
    const first = `${root}/${fileName}`;
    try {
      if (!fs.accessSync(first)) {
        return first;
      }
    } catch (e) {
      return first;
    }
    const dot = fileName.lastIndexOf('.');
    const stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    const ext = dot > 0 ? fileName.substring(dot) : '';
    for (let i = 1; i < 1000; i++) {
      const candidate = `${root}/${stem} (${i})${ext}`;
      if (!fs.accessSync(candidate)) {
        return candidate;
      }
    }
    return `${root}/${stem}_${Date.now()}${ext}`;
  }

  /**
   * 导入单个文档 URI 到 Download/<bundleName> 根目录。
   * 成功返回写入后的文件名；Download 根不可用时返回空串，由调用方回退到沙箱目录。
   */
  static importUri(uri: string, fileName: string): string {
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0) {
      return '';
    }
    DownloadLibrary.ensureRoot();
    const dest = DownloadLibrary.uniqueDestination(fileName);
    if (dest.length === 0) {
      return '';
    }
    const srcFile = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      fs.copyFileSync(srcFile.fd, dest);
    } finally {
      fs.closeSync(srcFile);
    }
    const slash = dest.lastIndexOf('/');
    return slash >= 0 ? dest.substring(slash + 1) : dest;
  }

  /**
   * 将旧版本遗留在应用沙箱 videos 目录的视频迁移到 Download/<bundleName>，
   * 复制并校验大小后才删除源文件；迁移失败的文件保留在沙箱。返回迁移数量。
   */
  static migrateSandboxVideos(sandboxDir: string): number {
    if (sandboxDir.length === 0) {
      return 0;
    }
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0 || root === sandboxDir) {
      return 0;
    }
    DownloadLibrary.ensureRoot();
    let names: string[] = [];
    try {
      if (!fs.accessSync(sandboxDir)) {
        return 0;
      }
      names = fs.listFileSync(sandboxDir);
    } catch (e) {
      return 0;
    }
    let moved = 0;
    for (const name of names) {
      if (!isVideoFile(name) || name.startsWith('.')) {
        continue;
      }
      const src = `${sandboxDir}/${name}`;
      try {
        const st = fs.statSync(src);
        if (st.isDirectory()) {
          continue;
        }
        const dest = DownloadLibrary.uniqueDestination(name);
        if (dest.length === 0) {
          continue;
        }
        const srcFile = fs.openSync(src, fs.OpenMode.READ_ONLY);
        try {
          fs.copyFileSync(srcFile.fd, dest);
        } finally {
          fs.closeSync(srcFile);
        }
        const copied = fs.statSync(dest);
        if (copied.size === st.size) {
          fs.unlinkSync(src);
          moved++;
        } else {
          // 大小不一致时回滚目标文件，保留源文件
          try {
            fs.unlinkSync(dest);
          } catch (e) {
            // 忽略清理失败
          }
        }
      } catch (e) {
        console.warn(`[LumenLocal] migrate ${name} failed: ${errMessage(e)}`);
      }
    }
    return moved;
  }

  /** 递归删除目录 */
  private static removeDirRecursive(dir: string): void {
    const names: string[] = fs.listFileSync(dir);
    for (const name of names) {
      const child = `${dir}/${name}`;
      const st = fs.statSync(child);
      if (st.isDirectory()) {
        DownloadLibrary.removeDirRecursive(child);
      } else {
        fs.unlinkSync(child);
      }
    }
    fs.rmdirSync(dir);
  }

  /**
   * 删除 Download 媒体库中的文件或目录。
   * 失败时抛出带中文说明的 Error（路径非法/不存在/无权限）。
   */
  static deletePath(itemPath: string): void {
    const root = DownloadLibrary.downloadRootPath();
    if (root.length === 0) {
      throw new Error('无法访问 Download 目录');
    }
    let rel = itemPath;
    if (rel.startsWith(DOWNLOAD_PREFIX)) {
      rel = rel.substring(DOWNLOAD_PREFIX.length);
    }
    rel = DownloadLibrary.normalizeRel(rel);
    if (rel.length === 0 || !DownloadLibrary.isSafeRel(rel)) {
      throw new Error('无效的删除路径');
    }
    const abs = `${root}/${rel}`;
    if (!fs.accessSync(abs)) {
      throw new Error('文件不存在或已被删除');
    }
    try {
      const st = fs.statSync(abs);
      if (st.isDirectory()) {
        DownloadLibrary.removeDirRecursive(abs);
      } else {
        fs.unlinkSync(abs);
      }
    } catch (e) {
      throw new Error(`删除失败：${errMessage(e)}`);
    }
  }

  /** 本地存储根列表中的固定入口「Download 媒体库」 */
  static rootEntry(): MediaItem {
    return {
      id: DOWNLOAD_ID_PREFIX,
      name: 'Download 媒体库',
      path: DOWNLOAD_PREFIX,
      isDir: true,
      size: 0,
      mimeType: 'inode/directory',
      modified: 0,
      itemType: 'folder',
      subTitle: `Download/${DownloadLibrary.bundleName()}`
    };
  }
}
