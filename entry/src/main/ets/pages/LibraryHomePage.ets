import { router, promptAction } from '@kit.ArkUI';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { AppEnv } from '../common/AppEnv';
import { BrowseTarget, LibraryKind, LibraryScope, LibraryStore } from '../common/LibraryStore';
import { Ui } from '../common/UiTheme';
import { ThemePrefs } from '../common/ThemePrefs';
import {
  MediaItem,
  PlaybackResource,
  SourceConfig,
  SourceType,
  formatDuration,
  formatSize
} from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';
import { OfflineManager } from '../datasource/offline/OfflineManager';
import { DOWNLOAD_PREFIX, DownloadLibrary } from '../datasource/local/DownloadLibrary';
import { ArtworkImage } from '../components/ArtworkImage';

interface PlayerParams {
  resource: PlaybackResource;
  playlist?: MediaItem[];
  playlistIndex?: number;
  playlistTitle?: string;
  poster?: string;
  shuffle?: boolean;
  repeatMode?: string;
}

interface DetailParams {
  sourceId: string;
  itemId: string;
  preview?: MediaItem;
}

interface Crumb {
  path: string;
  label: string;
}

@Entry
@Component
struct LibraryHomePage {
  @State sources: SourceConfig[] = [];
  @State libraries: BrowseTarget[] = [];
  @State activeLibId: string = '';
  @State accent: string = Ui.ACCENT;
  @State onAccent: string = Ui.ON_ACCENT;
  @State accentSoft: string = Ui.ACCENT_SOFT;
  @State accentDim: string = '#29465C';

  @State loading: boolean = false;
  @State loadingText: string = '';
  @State libraryLoading: boolean = false;
  @State errorText: string = '';

  @State items: MediaItem[] = [];
  @State homeResume: MediaItem[] = [];
  @State homeNextUp: MediaItem[] = [];
  @State homeLatest: MediaItem[] = [];
  @State homeAudio: MediaItem[] = [];

  @State currentPath: string = '';
  @State currentLabel: string = '';
  @State depth: number = 0;
  private history: Crumb[] = [];

  @State showSwitcher: boolean = false;
  @State showSearch: boolean = false;
  @State searchText: string = '';
  @State searchResults: MediaItem[] = [];
  @State searchLoading: boolean = false;
  @State searchCommitted: boolean = false;

  @State pageWidth: number = 360;
  private pageShown: boolean = false;
  private loadSeq: number = 0;
  private searchSeq: number = 0;

  aboutToAppear(): void {
    this.applyTheme();
    this.prepareDownloadRoot();
    this.init();
  }

  onPageShow(): void {
    this.applyTheme();
    if (!this.pageShown) {
      this.pageShown = true;
      return;
    }
    if (LibraryStore.takeDirty()) {
      this.reloadAll();
      return;
    }
    if (this.activeLibId.length > 0) {
      this.reloadCurrent();
    }
  }

  private applyTheme(): void {
    const preset = ThemePrefs.loadAccent();
    this.accent = preset.accent;
    this.onAccent = preset.onAccent;
    this.accentSoft = preset.soft;
    this.accentDim = preset.dim;
  }

  private async prepareDownloadRoot(): Promise<void> {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      await DownloadLibrary.prepareRoot(ctx);
    } catch (e) {
      console.warn(`[LumenLocal] prepareDownloadRoot failed: ${e}`);
    }
  }

  private activeLibrary(): BrowseTarget | undefined {
    return LibraryStore.findTarget(this.libraries, this.activeLibId);
  }

  private sourceById(id: string): SourceConfig | undefined {
    for (const s of this.sources) {
      if (s.id === id) {
        return s;
      }
    }
    return undefined;
  }

  private activeSource(): SourceConfig | undefined {
    const lib = this.activeLibrary();
    return lib ? this.sourceById(lib.sourceId) : undefined;
  }

  private activeSourceId(): string {
    const lib = this.activeLibrary();
    return lib ? lib.sourceId : '';
  }

  private isSourceHome(): boolean {
    const lib = this.activeLibrary();
    return lib !== undefined && lib.scope === LibraryScope.HOME;
  }

  private isLocalLibrary(): boolean {
    const lib = this.activeLibrary();
    return lib !== undefined && lib.sourceType === SourceType.LOCAL;
  }

  private isJellyfinLibrary(): boolean {
    const lib = this.activeLibrary();
    return lib !== undefined && lib.sourceType === SourceType.JELLYFIN;
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  // ==================== 初始化与媒体库切换 ====================

  private async init(): Promise<void> {
    this.loading = true;
    this.loadingText = '正在加载内容…';
    try {
      const list = await SourceManager.load();
      this.sources = list.slice();
      let libs = await LibraryStore.loadCachedTargets(this.sources);
      if (libs.length === 0) {
        libs = await LibraryStore.discoverTargets(this.sources);
      } else {
        this.refreshLibrariesSilently(this.sources, libs);
      }
      this.libraries = libs;
      this.chooseStartupLibrary(libs);
      await this.loadActiveLibrary();
    } catch (err) {
      const e = err as Error;
      this.errorText = e.message ? e.message : '加载失败';
    } finally {
      this.loading = false;
      this.loadingText = '';
    }
  }

  private chooseStartupLibrary(libs: BrowseTarget[]): void {
    if (libs.length === 0) {
      this.activeLibId = '';
      return;
    }
    const lastId = LibraryStore.loadLastId();
    let chosen = LibraryStore.findTarget(libs, lastId);
    if (!chosen) {
      chosen = libs[0];
    }
    this.activeLibId = chosen.id;
  }

  private async refreshLibrariesSilently(sources: SourceConfig[], cached: BrowseTarget[]): Promise<void> {
    try {
      const fresh = await LibraryStore.discoverTargets(sources, cached);
      if (fresh.length === 0) {
        return;
      }
      this.libraries = fresh;
      if (LibraryStore.findTarget(fresh, this.activeLibId) === undefined) {
        this.chooseStartupLibrary(fresh);
        await this.loadActiveLibrary();
      }
    } catch (e) {
      // 后台刷新失败保持缓存
    }
  }

  private async reloadAll(): Promise<void> {
    this.libraryLoading = true;
    try {
      const list = await SourceManager.load();
      this.sources = list.slice();
      const libs = await LibraryStore.discoverTargets(this.sources, this.libraries);
      this.libraries = libs;
      this.chooseStartupLibrary(libs);
      await this.loadActiveLibrary();
    } catch (err) {
      const e = err as Error;
      this.errorText = e.message ? e.message : '加载失败';
    } finally {
      this.libraryLoading = false;
    }
  }

  private async reloadCurrent(): Promise<void> {
    if (this.activeLibId.length === 0) {
      return;
    }
    if (this.depth > 0 && this.currentPath.length > 0) {
      await this.loadPathContents(this.currentPath);
      return;
    }
    await this.loadActiveLibrary();
  }

  private async switchLibrary(lib: BrowseTarget): Promise<void> {
    this.showSwitcher = false;
    this.showSearch = false;
    this.activeLibId = lib.id;
    LibraryStore.saveLastId(lib.id);
    await this.loadActiveLibrary();
  }

  // ==================== 内容加载 ====================

  private async loadActiveLibrary(): Promise<void> {
    const lib = this.activeLibrary();
    const src = this.activeSource();
    this.errorText = '';
    this.items = [];
    this.homeResume = [];
    this.homeNextUp = [];
    this.homeLatest = [];
    this.homeAudio = [];
    this.history = [];
    this.depth = 0;
    this.searchText = '';
    this.searchResults = [];
    this.searchCommitted = false;
    this.showSearch = false;
    if (!lib || !src) {
      this.currentPath = '';
      this.currentLabel = '';
      this.libraryLoading = false;
      return;
    }
    LibraryStore.saveLastId(lib.id);
    this.currentPath = lib.path;
    this.currentLabel = lib.name;
    this.libraryLoading = true;
    const seq = ++this.loadSeq;
    try {
      if (lib.scope === LibraryScope.HOME && src.type === SourceType.JELLYFIN) {
        await this.loadJellyfinHome(src, seq);
      } else if (src.type === SourceType.WEBDAV && lib.path.startsWith('lib:')) {
        await this.loadWebDavLibrary(src, lib, seq);
      } else {
        const list = await SourceManager.provider(src.type).list(src, lib.path);
        if (seq !== this.loadSeq) {
          return;
        }
        this.items = list;
        await SourceManager.persist();
      }
    } catch (err) {
      if (seq !== this.loadSeq) {
        return;
      }
      const e = err as Error;
      this.errorText = e.message ? e.message : '加载失败';
      this.items = [];
    } finally {
      if (seq === this.loadSeq) {
        this.libraryLoading = false;
      }
    }
  }

  private async loadJellyfinHome(src: SourceConfig, seq: number): Promise<void> {
    const provider = SourceManager.provider(src.type);
    const resume = await provider.list(src, 'home:resume');
    if (seq !== this.loadSeq) {
      return;
    }
    let nextUp: MediaItem[] = [];
    try {
      nextUp = await provider.list(src, 'home:nextup');
    } catch (e) {
      nextUp = [];
    }
    if (seq !== this.loadSeq) {
      return;
    }
    const latest = await provider.list(src, 'home:latest');
    if (seq !== this.loadSeq) {
      return;
    }
    let audio: MediaItem[] = [];
    try {
      audio = await provider.list(src, 'home:audio');
    } catch (e) {
      audio = [];
    }
    if (seq !== this.loadSeq) {
      return;
    }
    await SourceManager.persist();
    this.homeResume = resume;
    this.homeNextUp = nextUp;
    this.homeLatest = latest;
    this.homeAudio = audio;
  }

  private async loadWebDavLibrary(src: SourceConfig, lib: BrowseTarget, seq: number): Promise<void> {
    const provider = SourceManager.provider(src.type);
    let recent: MediaItem[] = [];
    try {
      recent = await provider.list(src, `${lib.path}:recent`);
    } catch (e) {
      recent = [];
    }
    if (seq !== this.loadSeq) {
      return;
    }
    if (recent.length > 0) {
      this.items = recent;
    } else {
      const baseItems = await provider.list(src, lib.path);
      if (seq !== this.loadSeq) {
        return;
      }
      this.items = baseItems;
    }
    try {
      const resume = await provider.list(src, `${lib.path}:resume`);
      if (seq === this.loadSeq) {
        this.homeResume = resume;
      }
    } catch (e) {
      // 忽略继续观看货架错误
    }
    await SourceManager.persist();
  }

  private async loadPathContents(path: string): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    this.errorText = '';
    this.libraryLoading = true;
    const seq = ++this.loadSeq;
    try {
      const list = await SourceManager.provider(src.type).list(src, path);
      if (seq !== this.loadSeq) {
        return;
      }
      this.items = list;
      await SourceManager.persist();
    } catch (err) {
      if (seq !== this.loadSeq) {
        return;
      }
      const e = err as Error;
      this.errorText = e.message ? e.message : '加载失败';
      this.items = [];
    } finally {
      if (seq === this.loadSeq) {
        this.libraryLoading = false;
      }
    }
  }

  private async goBack(): Promise<void> {
    if (this.history.length === 0) {
      return;
    }
    const prev = this.history[this.history.length - 1];
    this.history.pop();
    this.depth = this.history.length;
    if (this.depth === 0) {
      await this.loadActiveLibrary();
      return;
    }
    this.currentPath = prev.path;
    this.currentLabel = prev.label;
    await this.loadPathContents(prev.path);
  }

  // ==================== 播放 / 详情 / 操作 ====================

  private openDetail(item: MediaItem): void {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    const params: DetailParams = {
      sourceId: src.id,
      itemId: item.id,
      preview: item
    };
    router.pushUrl({ url: 'pages/ItemDetailPage', params: params });
  }

  private audioItemsOf(list: MediaItem[]): MediaItem[] {
    const out: MediaItem[] = [];
    for (const it of list) {
      if (!it.isDir && (it.itemType === 'audio' || it.mimeType === 'Audio')) {
        out.push(it);
      }
    }
    return out;
  }

  private buildAudioParams(item: MediaItem, res: PlaybackResource): PlayerParams {
    let pool: MediaItem[] = [];
    if (this.isSourceHome()) {
      pool = this.homeAudio;
    } else {
      pool = this.audioItemsOf(this.items);
    }
    let idx = -1;
    for (let i = 0; i < pool.length; i++) {
      if (pool[i].id === item.id && pool[i].path === item.path) {
        idx = i;
        break;
      }
    }
    if (idx >= 0) {
      return {
        resource: res,
        playlist: pool,
        playlistIndex: idx,
        playlistTitle: this.currentLabel.length > 0 ? this.currentLabel : '音乐',
        poster: item.poster !== undefined ? item.poster : '',
        shuffle: false,
        repeatMode: 'off'
      };
    }
    return {
      resource: res,
      playlist: [item],
      playlistIndex: 0,
      playlistTitle: this.currentLabel.length > 0 ? this.currentLabel : '音乐',
      poster: item.poster !== undefined ? item.poster : '',
      shuffle: false,
      repeatMode: 'off'
    };
  }

  private async onItemTap(item: MediaItem): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    if (item.isDir) {
      if (src.type === SourceType.JELLYFIN && item.itemType === 'series') {
        this.openDetail(item);
        return;
      }
      this.history.push({ path: this.currentPath, label: this.currentLabel });
      this.currentPath = item.path;
      this.currentLabel = item.name;
      this.depth = this.history.length;
      await this.loadPathContents(item.path);
      return;
    }
    this.loading = true;
    this.loadingText = '正在准备播放…';
    try {
      let res: PlaybackResource | null = await OfflineManager.tryOfflineResource(src, item);
      if (!res) {
        res = await SourceManager.provider(src.type).resolve(src, item);
        await SourceManager.persist();
      }
      const isAudio = item.itemType === 'audio' || item.mimeType === 'Audio';
      const params: PlayerParams = src.type === SourceType.JELLYFIN && isAudio
        ? this.buildAudioParams(item, res)
        : { resource: res };
      this.loading = false;
      this.loadingText = '';
      router.pushUrl({ url: 'pages/PlayerPage', params: params });
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '播放失败');
    } finally {
      this.loading = false;
      this.loadingText = '';
    }
  }

  private async doToggleFavorite(item: MediaItem): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    const provider = SourceManager.provider(src.type);
    if (!provider.toggleFavorite) {
      return;
    }
    try {
      const next = await provider.toggleFavorite(src, item.id, item.favorite === true);
      await SourceManager.persist();
      this.toast(next ? '已加入收藏' : '已取消收藏');
      await this.reloadCurrent();
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '收藏操作失败');
    }
  }

  private async downloadOffline(item: MediaItem): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    try {
      await OfflineManager.startDownload(src, item);
      this.toast('已加入离线下载');
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '离线下载失败');
    }
  }

  private confirmDeleteLocal(item: MediaItem): void {
    const label = item.isDir ? '文件夹' : '视频';
    AlertDialog.show({
      title: `删除本地${label}`,
      message: `确定删除「${item.name}」吗？此操作不可恢复。`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: Ui.DANGER,
        action: () => {
          this.doDeleteLocal(item);
        }
      }
    });
  }

  private async doDeleteLocal(item: MediaItem): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    const provider = SourceManager.provider(src.type);
    if (!provider.deleteItem) {
      this.toast('当前来源不支持删除');
      return;
    }
    try {
      await provider.deleteItem(src, item);
      this.toast(`已删除「${item.name}」`);
      await this.reloadCurrent();
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '删除失败');
    }
  }

  private onItemLongPress(item: MediaItem): void {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    if (src.type === SourceType.LOCAL) {
      if (item.isDir && (item.path.length === 0 || item.path === DOWNLOAD_PREFIX)) {
        return;
      }
      ActionSheet.show({
        title: item.name,
        message: item.isDir ? '本地文件夹' : `本地视频 · ${formatSize(item.size)}`,
        autoCancel: true,
        confirm: {
          value: '取消',
          action: () => {
          }
        },
        sheets: [
          {
            title: item.isDir ? '删除文件夹' : '删除视频',
            action: () => {
              this.confirmDeleteLocal(item);
            }
          }
        ]
      });
      return;
    }
    if (src.type !== SourceType.JELLYFIN && src.type !== SourceType.WEBDAV) {
      return;
    }
    if (item.isDir) {
      return;
    }
    const provider = SourceManager.provider(src.type);
    const isFav = item.favorite === true;
    const sheets: SheetInfo[] = [];
    if (src.type === SourceType.JELLYFIN) {
      sheets.push({
        title: '查看详情',
        action: () => {
          this.openDetail(item);
        }
      });
    }
    if (provider.toggleFavorite) {
      sheets.push({
        title: isFav ? '取消收藏' : '加入收藏',
        action: () => {
          this.doToggleFavorite(item);
        }
      });
    }
    sheets.push({
      title: '下载到离线',
      action: () => {
        this.downloadOffline(item);
      }
    });
    ActionSheet.show({
      title: item.name,
      message: isFav ? '已收藏' : '未收藏',
      autoCancel: true,
      confirm: {
        value: '取消',
        action: () => {
        }
      },
      sheets: sheets
    });
  }

  private uniqueSandboxName(dir: string, fileName: string): string {
    if (!fs.accessSync(`${dir}/${fileName}`)) {
      return fileName;
    }
    const dot = fileName.lastIndexOf('.');
    const stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    const ext = dot > 0 ? fileName.substring(dot) : '';
    for (let i = 1; i < 1000; i++) {
      const candidate = `${stem} (${i})${ext}`;
      if (!fs.accessSync(`${dir}/${candidate}`)) {
        return candidate;
      }
    }
    return `${stem}_${Date.now()}${ext}`;
  }

  private async importLocal(): Promise<void> {
    try {
      const ctx = getContext(this);
      const docPicker = new picker.DocumentViewPicker(ctx);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 5;
      options.fileSuffixFilters = ['视频|.mp4,.mkv,.mov,.avi,.ts,.m2ts,.webm,.flv,.wmv,.m4v,.3gp'];
      const uris: string[] = await docPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      await this.prepareDownloadRoot();
      let toDownload = 0;
      let toSandbox = 0;
      let failed = 0;
      let sandboxDir = '';
      for (const uri of uris) {
        let name = '';
        try {
          name = decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
          const q = name.indexOf('?');
          if (q >= 0) {
            name = name.substring(0, q);
          }
          if (name.length === 0) {
            name = `video_${Date.now()}.mp4`;
          }
        } catch (e) {
          name = `video_${Date.now()}.mp4`;
        }
        let savedToDownload = false;
        try {
          const imported = DownloadLibrary.importUri(uri, name);
          if (imported.length > 0) {
            toDownload++;
            savedToDownload = true;
          }
        } catch (e) {
          // 回退沙箱
        }
        if (savedToDownload) {
          continue;
        }
        try {
          if (sandboxDir.length === 0) {
            sandboxDir = AppEnv.videoDir();
            if (!fs.accessSync(sandboxDir)) {
              fs.mkdirSync(sandboxDir, true);
            }
          }
          const destName = this.uniqueSandboxName(sandboxDir, name);
          const srcFile = fs.openSync(uri, fs.OpenMode.READ_ONLY);
          try {
            fs.copyFileSync(srcFile.fd, `${sandboxDir}/${destName}`);
          } finally {
            fs.closeSync(srcFile);
          }
          toSandbox++;
        } catch (e) {
          failed++;
        }
      }
      const total = toDownload + toSandbox;
      if (total === 0) {
        this.toast(failed > 0 ? '导入失败，请检查文件权限或存储空间' : '没有导入任何视频');
        return;
      }
      let msg = '';
      if (toDownload > 0) {
        msg = `已导入 ${toDownload} 个视频`;
      }
      if (toSandbox > 0) {
        msg += `${msg.length > 0 ? '；' : ''}${toSandbox} 个保存到应用沙箱`;
      }
      if (failed > 0) {
        msg += `；${failed} 个失败`;
      }
      this.toast(msg);
      await this.reloadCurrent();
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '导入失败');
    }
  }

  // ==================== 搜索 ====================

  private openSearch(): void {
    this.searchText = '';
    this.searchResults = [];
    this.searchCommitted = false;
    this.searchLoading = false;
    this.showSearch = true;
  }

  private closeSearch(): void {
    this.showSearch = false;
    this.searchSeq++;
    this.searchLoading = false;
  }

  private async doSearch(): Promise<void> {
    const term = this.searchText.trim();
    if (term.length === 0) {
      this.toast('请输入搜索关键词');
      return;
    }
    const src = this.activeSource();
    const lib = this.activeLibrary();
    if (!src || !lib) {
      return;
    }
    const seq = ++this.searchSeq;
    this.searchCommitted = true;
    this.searchLoading = true;
    this.searchResults = [];
    try {
      let results: MediaItem[] = [];
      if (src.type === SourceType.JELLYFIN) {
        results = await SourceManager.provider(src.type).list(src, `search:${term}`);
      } else if (src.type === SourceType.WEBDAV && lib.path.startsWith('lib:')) {
        results = await SourceManager.provider(src.type).list(src, `${lib.path}:search:${term}`);
      } else {
        const root = await SourceManager.provider(src.type).list(src, lib.path);
        const lower = term.toLowerCase();
        for (const it of root) {
          if (it.name.toLowerCase().indexOf(lower) >= 0) {
            results.push(it);
          }
        }
      }
      if (seq !== this.searchSeq) {
        return;
      }
      this.searchResults = results;
      await SourceManager.persist();
    } catch (err) {
      if (seq !== this.searchSeq) {
        return;
      }
      const e = err as Error;
      this.toast(e.message ? e.message : '搜索失败');
      this.searchResults = [];
    } finally {
      if (seq === this.searchSeq) {
        this.searchLoading = false;
      }
    }
  }

  // ==================== 展示计算 ====================

  private sameItem(a: MediaItem, b: MediaItem): boolean {
    return a.id === b.id && a.path === b.path;
  }

  private heroItem(): MediaItem | undefined {
    const lib = this.activeLibrary();
    if (!lib) {
      return undefined;
    }
    if (lib.scope === LibraryScope.HOME) {
      if (this.homeResume.length > 0) {
        return this.homeResume[0];
      }
      if (this.homeLatest.length > 0) {
        return this.homeLatest[0];
      }
      return undefined;
    }
    for (const it of this.items) {
      if ((it.backdrop !== undefined && it.backdrop.length > 0) ||
        (it.poster !== undefined && it.poster.length > 0)) {
        return it;
      }
    }
    if (lib.kind === LibraryKind.MIXED && this.items.length > 0) {
      const first = this.items[0];
      if (first.poster !== undefined && first.poster.length > 0) {
        return first;
      }
    }
    return undefined;
  }

  private heroHasImage(item: MediaItem): boolean {
    return (item.backdrop !== undefined && item.backdrop.length > 0) ||
      (item.poster !== undefined && item.poster.length > 0);
  }

  private shelfItems(key: string): MediaItem[] {
    if (key === 'resume') {
      return this.homeResume;
    }
    if (key === 'nextup') {
      return this.homeNextUp;
    }
    if (key === 'latest') {
      return this.homeLatest;
    }
    if (key === 'audio') {
      return this.homeAudio;
    }
    return this.items;
  }

  private showGridHero(): boolean {
    if (this.depth > 0 || this.libraryLoading) {
      return false;
    }
    const hero = this.heroItem();
    return hero !== undefined && this.heroHasImage(hero);
  }

  private heroEyebrow(item: MediaItem): string {
    const lib = this.activeLibrary();
    if (!lib) {
      return '';
    }
    if (lib.scope === LibraryScope.HOME) {
      for (const r of this.homeResume) {
        if (this.sameItem(r, item)) {
          return '继续观看';
        }
      }
      return '精选';
    }
    return lib.name;
  }

  private heroMeta(item: MediaItem): string {
    const parts: string[] = [];
    if (item.subTitle !== undefined && item.subTitle.length > 0) {
      parts.push(item.subTitle);
    }
    if (item.productionYear !== undefined && item.productionYear > 0) {
      parts.push(`${item.productionYear}`);
    }
    if (item.communityRating !== undefined && item.communityRating > 0) {
      parts.push(`${item.communityRating.toFixed(1)} 分`);
    }
    if (item.genres !== undefined && item.genres.length > 0) {
      parts.push(item.genres);
    }
    return parts.join(' · ');
  }

  private heroActionLabel(item: MediaItem): string {
    if ((item.resumeMs !== undefined && item.resumeMs > 0) ||
      (item.playedPercent !== undefined && item.playedPercent > 0)) {
      return '继续播放';
    }
    if (item.itemType === 'series') {
      return '查看详情';
    }
    return '播放';
  }

  private cardSubText(item: MediaItem): string {
    if (item.subTitle !== undefined && item.subTitle.length > 0) {
      if (item.runtimeMs !== undefined && item.runtimeMs > 0) {
        return `${item.subTitle} · ${formatDuration(item.runtimeMs)}`;
      }
      return item.subTitle;
    }
    if (item.runtimeMs !== undefined && item.runtimeMs > 0) {
      return formatDuration(item.runtimeMs);
    }
    if (item.playedPercent !== undefined && item.playedPercent > 0) {
      return `已观看 ${item.playedPercent}%`;
    }
    if (item.isDir) {
      return '文件夹';
    }
    if (item.size > 0) {
      return formatSize(item.size);
    }
    return item.itemType === 'series' ? '剧集' : '视频';
  }

  private placeholderIcon(item: MediaItem): string {
    if (item.itemType === 'audio' || item.itemType === 'artist') {
      return '♪';
    }
    if (item.itemType === 'album') {
      return '◉';
    }
    if (item.itemType === 'series') {
      return '▣';
    }
    if (item.isDir) {
      return '▸';
    }
    return '▹';
  }

  private isAudioItem(item: MediaItem): boolean {
    return item.itemType === 'audio' || item.mimeType === 'Audio';
  }

  private showEmptyLocal(): boolean {
    return this.isLocalLibrary() && this.depth === 0 && !this.libraryLoading &&
      this.errorText.length === 0 && this.items.length === 0;
  }

  private showEmptyGeneric(): boolean {
    return this.depth === 0 && !this.libraryLoading && this.errorText.length === 0 &&
      this.items.length === 0 && !this.isSourceHome() && !this.showEmptyLocal();
  }

  private columnCount(): number {
    if (this.pageWidth >= 1080) {
      return 5;
    }
    if (this.pageWidth >= 700) {
      return 4;
    }
    return 3;
  }

  private cardWidth(): number {
    const n = this.columnCount();
    const available = this.pageWidth - 32 - 12 * (n - 1);
    const w = available / n;
    return w > 64 ? Math.floor(w) : 64;
  }

  private posterHeight(): number {
    return Math.round(this.cardWidth() * 1.5);
  }

  private sourceTypeText(src: SourceConfig): string {
    if (src.type === SourceType.LOCAL) {
      return '本机';
    }
    if (src.type === SourceType.WEBDAV) {
      return 'WebDAV';
    }
    if (src.type === SourceType.JELLYFIN) {
      return 'Jellyfin';
    }
    if (src.type === SourceType.SMB) {
      return 'SMB';
    }
    return src.type;
  }

  private sourceDisplayName(src: SourceConfig): string {
    const name = src.name.trim();
    if (name.length > 0) {
      return name;
    }
    if (src.type === SourceType.LOCAL) {
      return '本机存储';
    }
    return this.sourceTypeText(src);
  }

  private sourceLabel(sourceId: string): string {
    const s = this.sourceById(sourceId);
    if (!s) {
      return '';
    }
    return this.sourceTypeText(s);
  }

  private targetTitle(lib: BrowseTarget): string {
    if (lib.scope === LibraryScope.HOME) {
      return '首页（推荐）';
    }
    return lib.name;
  }

  private switcherSources(): SourceConfig[] {
    const out: SourceConfig[] = [];
    for (const s of this.sources) {
      for (const lib of this.libraries) {
        if (lib.sourceId === s.id) {
          out.push(s);
          break;
        }
      }
    }
    return out;
  }

  private targetsForSource(sourceId: string): BrowseTarget[] {
    const out: BrowseTarget[] = [];
    for (const lib of this.libraries) {
      if (lib.sourceId === sourceId) {
        out.push(lib);
      }
    }
    return out;
  }

  private librarySubtitle(lib: BrowseTarget): string {
    const src = this.sourceById(lib.sourceId);
    const sourceName = src ? this.sourceDisplayName(src) : this.sourceLabel(lib.sourceId);
    if (lib.scope === LibraryScope.HOME) {
      return `${sourceName} · 首页（聚合）`;
    }
    if (lib.scope === LibraryScope.FOLDER) {
      return `${sourceName} · 目录`;
    }
    if (src && src.type === SourceType.LOCAL) {
      return `${sourceName} · 本地媒体`;
    }
    return `${sourceName} · 媒体库`;
  }

  // ==================== UI：Hero 与货架 ====================

  @Builder
  HeroSection(item: MediaItem) {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (item.backdrop !== undefined && item.backdrop.length > 0) {
        ArtworkImage({
          source: this.activeSource(),
          sourceId: this.activeSourceId(),
          url: item.backdrop,
          widthV: this.pageWidth,
          heightV: 390,
          radius: 0,
          fit: ImageFit.Cover,
          bgColor: Ui.SURFACE
        })
      } else {
        ArtworkImage({
          source: this.activeSource(),
          sourceId: this.activeSourceId(),
          url: item.poster !== undefined ? item.poster : '',
          widthV: this.pageWidth,
          heightV: 390,
          radius: 0,
          fit: ImageFit.Cover,
          bgColor: Ui.SURFACE
        })
      }
      Column()
        .width('100%')
        .height(390)
        .linearGradient({
          angle: 180,
          colors: [['#33000000', 0], ['#990A0E14', 0.45], ['#0A0E14', 1]]
        })
      Column() {
        Text(this.heroEyebrow(item))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.accent)
          .letterSpacing(1)
          .margin({ bottom: 8 })
        Text(item.name)
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.heroMeta(item).length > 0) {
          Text(this.heroMeta(item))
            .fontSize(12)
            .fontColor(Ui.TEXT_SOFT)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 8 })
        }
        if (item.overview !== undefined && item.overview.length > 0) {
          Text(item.overview)
            .fontSize(13)
            .lineHeight(19)
            .fontColor(Ui.TEXT_MUTED)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 8 })
        }
        Row() {
          Button(this.heroActionLabel(item))
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .height(42)
            .padding({ left: 22, right: 22 })
            .backgroundColor(this.accent)
            .fontColor(this.onAccent)
            .borderRadius(21)
            .onClick(() => {
              this.onItemTap(item);
            })
          if (this.isJellyfinLibrary() && item.itemType !== 'series' && item.itemType !== 'audio') {
            Button('详情')
              .fontSize(13)
              .height(42)
              .padding({ left: 16, right: 16 })
              .backgroundColor('#40FFFFFF')
              .fontColor('#FFFFFF')
              .borderRadius(21)
              .margin({ left: 10 })
              .onClick(() => {
                this.openDetail(item);
              })
          }
        }
        .margin({ top: 16 })
      }
      .width('100%')
      .padding({ left: 20, right: 20, bottom: 20 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height(390)
  }

  @Builder
  ContinueShelf(title: string, key: string) {
    if (this.shelfItems(key).length > 0) {
      Column() {
        Text(title)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Ui.TEXT)
          .padding({ left: 18, bottom: 10 })
        Scroll() {
          Row() {
            ForEach(this.shelfItems(key), (item: MediaItem) => {
              Column() {
                Stack({ alignContent: Alignment.BottomStart }) {
                  ArtworkImage({
                    source: this.activeSource(),
                    sourceId: this.activeSourceId(),
                    url: item.backdrop !== undefined && item.backdrop.length > 0
                      ? item.backdrop : (item.poster !== undefined ? item.poster : ''),
                    widthV: 230,
                    heightV: 130,
                    radius: 12,
                    fit: ImageFit.Cover,
                    bgColor: Ui.SURFACE_ALT
                  })
                  if (item.playedPercent !== undefined && item.playedPercent > 0) {
                    Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
                      .width(214)
                      .height(3)
                      .color(this.accent)
                      .backgroundColor('#66FFFFFF')
                      .margin({ left: 8, bottom: 8 })
                  }
                }
                Text(item.name)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Ui.TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(230)
                  .margin({ top: 7 })
                Text(this.cardSubText(item))
                  .fontSize(11)
                  .fontColor(Ui.TEXT_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(230)
                  .margin({ top: 2 })
              }
              .width(230)
              .margin({ right: 12 })
              .alignItems(HorizontalAlign.Start)
              .onClick(() => {
                this.onItemTap(item);
              })
              .gesture(LongPressGesture().onAction(() => {
                this.onItemLongPress(item);
              }))
            }, (item: MediaItem) => `${item.id}_${item.path}_${item.playedPercent !== undefined ? item.playedPercent : 0}`)
          }
          .padding({ left: 18, right: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 18 })
    }
  }

  @Builder
  PosterShelf(title: string, key: string) {
    if (this.shelfItems(key).length > 0) {
      Column() {
        Text(title)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(Ui.TEXT)
          .padding({ left: 18, bottom: 10 })
        Scroll() {
          Row() {
            ForEach(this.shelfItems(key), (item: MediaItem) => {
              Column() {
                Stack({ alignContent: Alignment.BottomStart }) {
                  if (item.poster !== undefined && item.poster.length > 0) {
                    ArtworkImage({
                      source: this.activeSource(),
                      sourceId: this.activeSourceId(),
                      url: item.poster,
                      widthV: 124,
                      heightV: 186,
                      radius: 10,
                      fit: ImageFit.Cover,
                      bgColor: Ui.SURFACE_ALT
                    })
                  } else {
                    Column() {
                      Text(this.placeholderIcon(item))
                        .fontSize(28)
                        .fontColor(Ui.TEXT_MUTED)
                    }
                    .width(124)
                    .height(186)
                    .justifyContent(FlexAlign.Center)
                    .backgroundColor(Ui.SURFACE_ALT)
                    .borderRadius(10)
                  }
                  if (item.favorite === true) {
                    Text('★')
                      .fontSize(12)
                      .fontColor(Ui.STAR)
                      .backgroundColor('#99000000')
                      .borderRadius(9)
                      .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                      .position({ right: 6, top: 6 })
                  }
                  if (item.playedPercent !== undefined && item.playedPercent > 0) {
                    Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
                      .width(110)
                      .height(3)
                      .color(this.accent)
                      .backgroundColor('#66FFFFFF')
                      .margin({ left: 7, bottom: 7 })
                  }
                }
                .width(124)
                .height(186)
                Text(item.name)
                  .fontSize(12)
                  .lineHeight(16)
                  .fontColor(Ui.TEXT)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(124)
                  .margin({ top: 6 })
                Text(this.cardSubText(item))
                  .fontSize(11)
                  .fontColor(Ui.TEXT_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(124)
                  .margin({ top: 2 })
              }
              .width(124)
              .margin({ right: 12 })
              .alignItems(HorizontalAlign.Start)
              .onClick(() => {
                this.onItemTap(item);
              })
              .gesture(LongPressGesture().onAction(() => {
                this.onItemLongPress(item);
              }))
            }, (item: MediaItem) => `${item.id}_${item.path}_${item.favorite === true ? 1 : 0}_${item.playedPercent !== undefined ? item.playedPercent : 0}`)
          }
          .padding({ left: 18, right: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 18 })
    }
  }

  private chunkItems(list: MediaItem[]): MediaItem[][] {
    const rows: MediaItem[][] = [];
    const cols = this.columnCount();
    for (let i = 0; i < list.length; i += cols) {
      const row: MediaItem[] = [];
      const end = Math.min(i + cols, list.length);
      for (let j = i; j < end; j++) {
        row.push(list[j]);
      }
      rows.push(row);
    }
    return rows;
  }

  @Builder
  GridCard(item: MediaItem) {
    Column() {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (item.poster !== undefined && item.poster.length > 0) {
          ArtworkImage({
            source: this.activeSource(),
            sourceId: this.activeSourceId(),
            url: item.poster,
            widthV: this.cardWidth(),
            heightV: this.posterHeight(),
            radius: 11,
            fit: ImageFit.Cover,
            bgColor: Ui.SURFACE_ALT
          })
        } else {
          Column() {
            Text(this.placeholderIcon(item))
              .fontSize(26)
              .fontColor(Ui.TEXT_MUTED)
          }
          .width(this.cardWidth())
          .height(this.posterHeight())
          .justifyContent(FlexAlign.Center)
          .backgroundColor(Ui.SURFACE_ALT)
          .borderRadius(11)
        }
        if (item.favorite === true) {
          Text('★')
            .fontSize(12)
            .fontColor(Ui.STAR)
            .backgroundColor('#99000000')
            .borderRadius(9)
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .position({ right: 6, top: 6 })
        }
        if (!item.isDir && item.playedPercent !== undefined && item.playedPercent > 0) {
          Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
            .width(this.cardWidth() - 12)
            .height(3)
            .color(this.accent)
            .backgroundColor('#66FFFFFF')
            .margin({ left: 6, bottom: 6 })
        }
      }
      .width(this.cardWidth())
      .height(this.posterHeight())
      Text(item.name)
        .fontSize(12)
        .lineHeight(16)
        .fontColor(Ui.TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 6 })
      Text(this.cardSubText(item))
        .fontSize(11)
        .lineHeight(14)
        .fontColor(Ui.TEXT_MUTED)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 2 })
    }
    .width(this.cardWidth())
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      this.onItemTap(item);
    })
    .gesture(LongPressGesture().onAction(() => {
      this.onItemLongPress(item);
    }))
  }

  @Builder
  CardsGrid() {
    Column() {
      ForEach(this.chunkItems(this.items), (row: MediaItem[], rowIdx: number) => {
        Row({ space: 12 }) {
          ForEach(row, (item: MediaItem) => {
            this.GridCard(item)
          }, (item: MediaItem) => `${item.id}_${item.path}_${item.isDir ? 1 : 0}_${item.favorite === true ? 1 : 0}_${item.playedPercent !== undefined ? item.playedPercent : 0}`)
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .alignItems(VerticalAlign.Top)
        .margin({ bottom: 16 })
      }, (row: MediaItem[], rowIdx: number) => `${rowIdx}_${row.length}_${row.length > 0 ? row[0].id : ''}_${row.length > 0 ? row[0].path : ''}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  SearchCardsGrid() {
    Column() {
      ForEach(this.chunkItems(this.searchResults), (row: MediaItem[], rowIdx: number) => {
        Row({ space: 12 }) {
          ForEach(row, (item: MediaItem) => {
            this.GridCard(item)
          }, (item: MediaItem) => `s_${item.id}_${item.path}`)
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .alignItems(VerticalAlign.Top)
        .margin({ bottom: 16 })
      }, (row: MediaItem[], rowIdx: number) => `s_${rowIdx}_${row.length}_${row.length > 0 ? row[0].id : ''}_${row.length > 0 ? row[0].path : ''}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  // ==================== UI：主内容 ====================

  @Builder
  HomeContent() {
    Scroll() {
      Column() {
        if (this.isSourceHome()) {
          if (this.homeResume.length === 0 && this.homeNextUp.length === 0 &&
            this.homeLatest.length === 0 && this.homeAudio.length === 0) {
            Column() {
              Text('暂无内容')
                .fontSize(20)
                .fontWeight(FontWeight.Medium)
                .fontColor(Ui.TEXT)
              Text('这里还没有可展示的影片或音乐')
                .fontSize(13)
                .fontColor(Ui.TEXT_MUTED)
                .margin({ top: 8 })
            }
            .width('100%')
            .padding({ top: 180, left: 24, right: 24 })
            .alignItems(HorizontalAlign.Center)
          } else {
            if (this.heroItem() !== undefined) {
              this.HeroSection(this.heroItem() as MediaItem)
            }
            this.ContinueShelf('继续观看', 'resume')
            this.PosterShelf('下一集', 'nextup')
            this.PosterShelf('最近添加', 'latest')
            this.PosterShelf('最近音乐', 'audio')
          }
        } else if (this.showEmptyLocal()) {
          Column() {
            Stack() {
              Text('▹')
                .fontSize(34)
                .fontColor(Ui.TEXT_SOFT)
                .margin({ left: 3 })
            }
            .width(76)
            .height(76)
            .borderRadius(38)
            .backgroundColor(Ui.SURFACE_ALT)
            .border({ width: 1, color: Ui.BORDER })
            Text('这里还空着')
              .fontSize(21)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .margin({ top: 18 })
            Text('导入本地视频，或连接你的媒体服务器')
              .fontSize(13)
              .fontColor(Ui.TEXT_MUTED)
              .margin({ top: 8 })
            Row() {
              Button('导入视频')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .height(42)
                .padding({ left: 20, right: 20 })
                .backgroundColor(this.accent)
                .fontColor(this.onAccent)
                .borderRadius(21)
                .onClick(() => {
                  this.importLocal();
                })
              Button('连接来源')
                .fontSize(14)
                .height(42)
                .padding({ left: 18, right: 18 })
                .backgroundColor(Ui.CHIP_BG)
                .fontColor(Ui.TEXT_SOFT)
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(21)
                .margin({ left: 10 })
                .onClick(() => {
                  router.pushUrl({ url: 'pages/SourceManagePage' });
                })
            }
            .margin({ top: 22 })
          }
          .width('100%')
          .padding({ top: 180, left: 24, right: 24 })
          .alignItems(HorizontalAlign.Center)
        } else if (this.showEmptyGeneric()) {
          Column() {
            Text('暂无内容')
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor(Ui.TEXT)
            Text('这里还没有可展示的内容')
              .fontSize(13)
              .fontColor(Ui.TEXT_MUTED)
              .margin({ top: 8 })
            Row() {
              Button('刷新')
                .fontSize(13)
                .height(38)
                .padding({ left: 16, right: 16 })
                .backgroundColor(Ui.CHIP_BG)
                .fontColor(Ui.TEXT_SOFT)
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(19)
                .onClick(() => {
                  this.reloadCurrent();
                })
              Button('管理来源')
                .fontSize(13)
                .height(38)
                .padding({ left: 16, right: 16 })
                .backgroundColor(Ui.CHIP_BG)
                .fontColor(Ui.TEXT_SOFT)
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(19)
                .margin({ left: 10 })
                .onClick(() => {
                  router.pushUrl({ url: 'pages/SourceManagePage' });
                })
            }
            .margin({ top: 20 })
          }
          .width('100%')
          .padding({ top: 180, left: 24, right: 24 })
          .alignItems(HorizontalAlign.Center)
        } else {
          if (this.depth === 0 && this.showGridHero()) {
            this.HeroSection(this.heroItem() as MediaItem)
          } else if (this.depth === 0) {
            Text(this.currentLabel)
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .width('100%')
              .padding({ left: 16, right: 16, top: 64, bottom: 16 })
          } else {
            Row() {
              Text(this.currentLabel)
                .fontSize(13)
                .fontColor(Ui.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding({ left: 54, right: 16, top: 54, bottom: 10 })
          }
          if (this.depth === 0 && this.homeResume.length > 0) {
            this.ContinueShelf('继续观看', 'resume')
          }
          Column() {
            if (this.depth === 0 && this.showGridHero()) {
              Text('全部内容')
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor(Ui.TEXT)
                .width('100%')
                .padding({ left: 16, bottom: 12 })
                .margin({ top: this.homeResume.length > 0 ? 18 : 4 })
            }
            this.CardsGrid()
          }
          .width('100%')
          .padding({ top: this.showGridHero() ? 0 : 0 })
        }
      }
      .width('100%')
      .padding({ bottom: 48 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  // ==================== UI：悬浮控件 / 搜索 / 切换抽屉 ====================

  @Builder
  FloatingControls() {
    Row() {
      if (this.isLocalLibrary() && this.depth === 0) {
        Stack() {
          Text('＋')
            .fontSize(20)
            .fontColor('#E6FFFFFF')
        }
        .width(34)
        .height(34)
        .borderRadius(17)
        .backgroundColor('#4D000000')
        .margin({ right: 8 })
        .onClick(() => {
          this.importLocal();
        })
      }
      Stack() {
        Text('⌕')
          .fontSize(21)
          .fontColor('#E6FFFFFF')
      }
      .width(34)
      .height(34)
      .borderRadius(17)
      .backgroundColor('#4D000000')
      .margin({ right: 8 })
      .onClick(() => {
        this.openSearch();
      })

      Stack() {
        Text('▦')
          .fontSize(17)
          .fontColor('#E6FFFFFF')
      }
      .width(34)
      .height(34)
      .borderRadius(17)
      .backgroundColor('#4D000000')
      .onClick(() => {
        this.showSwitcher = true;
      })
    }
    .position({ right: 12, top: 42 })
  }

  @Builder
  BackButton() {
    Stack() {
      Text('‹')
        .fontSize(28)
        .fontColor('#E6FFFFFF')
        .margin({ bottom: 2 })
    }
    .width(36)
    .height(36)
    .borderRadius(18)
    .backgroundColor('#4D000000')
    .position({ left: 12, top: 42 })
    .onClick(() => {
      this.goBack();
    })
  }

  @Builder
  SearchOverlay() {
    Column() {
      Row() {
        Stack() {
          Text('‹')
            .fontSize(28)
            .fontColor(Ui.TEXT)
            .margin({ bottom: 2 })
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(Ui.CHIP_BG)
        .onClick(() => {
          this.closeSearch();
        })

        TextInput({ placeholder: '搜索当前内容', text: this.searchText })
          .fontSize(15)
          .fontColor(Ui.TEXT)
          .placeholderColor(Ui.TEXT_FAINT)
          .caretColor(this.accent)
          .backgroundColor(Ui.SURFACE_INPUT)
          .border({ width: 1, color: Ui.BORDER })
          .borderRadius(19)
          .height(40)
          .padding({ left: 16, right: 16 })
          .layoutWeight(1)
          .margin({ left: 10 })
          .onChange((v: string) => {
            this.searchText = v;
          })
          .onSubmit(() => {
            this.doSearch();
          })
        Button('搜索')
          .fontSize(13)
          .height(40)
          .padding({ left: 14, right: 14 })
          .margin({ left: 8 })
          .backgroundColor(this.accent)
          .fontColor(this.onAccent)
          .borderRadius(20)
          .onClick(() => {
            this.doSearch();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 50, bottom: 12 })
      .alignItems(VerticalAlign.Center)

      if (this.searchLoading) {
        Column() {
          LoadingProgress()
            .width(32)
            .height(32)
            .color(this.accent)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.searchCommitted && this.searchResults.length === 0) {
        Column() {
          Text('没有找到匹配的内容')
            .fontSize(14)
            .fontColor(Ui.TEXT_MUTED)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.searchResults.length > 0) {
        Scroll() {
          Column() {
            this.SearchCardsGrid()
          }
          .width('100%')
          .padding({ top: 6, bottom: 40 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      } else {
        Column() {
          Text('输入片名、剧名或文件名')
            .fontSize(13)
            .fontColor(Ui.TEXT_FAINT)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
  }

  @Builder
  SwitcherSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#A6000000')
        .onClick(() => {
          this.showSwitcher = false;
        })
      Column() {
        Row() {
          Text('来源与媒体库')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.showSwitcher = false;
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 12 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            if (this.libraries.length === 0) {
              Column() {
                Text('还没有可用的来源或媒体库')
                  .fontSize(14)
                  .fontColor(Ui.TEXT_MUTED)
              }
              .width('100%')
              .padding({ top: 30, bottom: 30 })
              .alignItems(HorizontalAlign.Center)
            } else {
              ForEach(this.switcherSources(), (src: SourceConfig) => {
                Column() {
                  Row() {
                    Text(this.sourceDisplayName(src))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Ui.TEXT_MUTED)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.sourceTypeText(src) !== this.sourceDisplayName(src)) {
                      Text(this.sourceTypeText(src))
                        .fontSize(10)
                        .fontColor(Ui.TEXT_MUTED)
                        .margin({ left: 6 })
                    }
                  }
                  .width('100%')
                  .padding({ left: 4, right: 4, top: 8, bottom: 6 })
                  .alignItems(VerticalAlign.Center)

                  ForEach(this.targetsForSource(src.id), (lib: BrowseTarget) => {
                    Row() {
                      Column() {
                        Text(this.targetTitle(lib))
                          .fontSize(15)
                          .fontWeight(lib.id === this.activeLibId ? FontWeight.Bold : FontWeight.Medium)
                          .fontColor(lib.id === this.activeLibId ? Ui.TEXT : Ui.TEXT_SOFT)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.librarySubtitle(lib))
                          .fontSize(11)
                          .fontColor(Ui.TEXT_MUTED)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .margin({ top: 3 })
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)

                      if (lib.id === this.activeLibId) {
                        Text('●')
                          .fontSize(12)
                          .fontColor(this.accent)
                      }
                    }
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
                    .backgroundColor(lib.id === this.activeLibId ? '#1B2937' : Ui.SURFACE_ALT)
                    .borderRadius(12)
                    .border({ width: 1, color: lib.id === this.activeLibId ? this.accentDim : Ui.BORDER_SOFT })
                    .margin({ bottom: 8 })
                    .onClick(() => {
                      this.switchLibrary(lib);
                    })
                  }, (lib: BrowseTarget) => lib.id)
                }
                .width('100%')
                .margin({ bottom: 4 })
              }, (src: SourceConfig) => src.id)
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }
        .width('100%')
        .constraintSize({ maxHeight: 420 })
        .scrollBar(BarState.Off)

        Row() {
          Text('管理来源')
            .fontSize(12)
            .fontColor(Ui.TEXT_SOFT)
            .backgroundColor(Ui.CHIP_BG)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(15)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .onClick(() => {
              this.showSwitcher = false;
              router.pushUrl({ url: 'pages/SourceManagePage' });
            })
          Text('离线')
            .fontSize(12)
            .fontColor(Ui.TEXT_SOFT)
            .backgroundColor(Ui.CHIP_BG)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(15)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .margin({ left: 8 })
            .onClick(() => {
              this.showSwitcher = false;
              router.pushUrl({ url: 'pages/OfflinePage' });
            })
          Blank()
          Text('设置')
            .fontSize(12)
            .fontColor(Ui.TEXT_SOFT)
            .backgroundColor(Ui.CHIP_BG)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(15)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .onClick(() => {
              this.showSwitcher = false;
              router.pushUrl({ url: 'pages/SettingsPage' });
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 24 })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .backgroundColor(Ui.SURFACE)
      .borderRadius({ topLeft: 24, topRight: 24 })
      .border({ width: 1, color: Ui.BORDER_SOFT })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      if (this.showSearch) {
        this.SearchOverlay()
      } else {
        Column() {
          if (this.libraries.length === 0) {
            Column() {
              Text('连接你的媒体来源')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor(Ui.TEXT)
              Text('支持本机、WebDAV、Jellyfin，SMB 即将开放')
                .fontSize(13)
                .fontColor(Ui.TEXT_MUTED)
                .margin({ top: 8 })
              Button('添加媒体来源')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .height(44)
                .padding({ left: 24, right: 24 })
                .backgroundColor(this.accent)
                .fontColor(this.onAccent)
                .borderRadius(22)
                .margin({ top: 22 })
                .onClick(() => {
                  router.pushUrl({ url: 'pages/SourceManagePage' });
                })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          } else if (this.errorText.length > 0 && !this.libraryLoading) {
            Column() {
              Text('无法加载内容')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor(Ui.TEXT)
              Text(this.errorText)
                .fontSize(13)
                .fontColor(Ui.TEXT_MUTED)
                .textAlign(TextAlign.Center)
                .maxLines(4)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 10, left: 28, right: 28 })
              Row() {
                Button('重试')
                  .fontSize(14)
                  .height(40)
                  .padding({ left: 20, right: 20 })
                  .backgroundColor(this.accent)
                  .fontColor(this.onAccent)
                  .borderRadius(20)
                  .onClick(() => {
                    this.reloadCurrent();
                  })
                Button('管理来源')
                  .fontSize(13)
                  .height(40)
                  .padding({ left: 16, right: 16 })
                  .backgroundColor(Ui.CHIP_BG)
                  .fontColor(Ui.TEXT_SOFT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(20)
                  .margin({ left: 10 })
                  .onClick(() => {
                    router.pushUrl({ url: 'pages/SourceManagePage' });
                  })
              }
              .margin({ top: 20 })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          } else {
            this.HomeContent()
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(Ui.BG)

        this.FloatingControls()
        if (this.depth > 0) {
          this.BackButton()
        }

        if (this.showSwitcher) {
          this.SwitcherSheet()
        }

        if (this.loading || this.libraryLoading) {
          Column() {
            LoadingProgress()
              .width(44)
              .height(44)
              .color(this.accent)
            if (this.loadingText.length > 0) {
              Text(this.loadingText)
                .fontSize(13)
                .fontColor(Ui.TEXT_SOFT)
                .margin({ top: 12 })
            }
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor(Ui.OVERLAY)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const w = Number(newValue.width);
      if (!isNaN(w) && w > 0 && Math.abs(w - this.pageWidth) > 0.5) {
        this.pageWidth = w;
      }
    })
  }
}
