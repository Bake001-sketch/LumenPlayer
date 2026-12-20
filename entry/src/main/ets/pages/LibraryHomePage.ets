import { router, promptAction } from '@kit.ArkUI';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { AppEnv } from '../common/AppEnv';
import { BrowseTarget, LibraryKind, LibraryScope, LibraryStore } from '../common/LibraryStore';
import {
  JellyfinBrowseConfig,
  JellyfinBrowseTemplate,
  JellyfinViewPrefs
} from '../common/JellyfinViewPrefs';
import { Ui } from '../common/UiTheme';
import { ThemePrefs } from '../common/ThemePrefs';
import {
  LibraryFacets,
  ListOptions,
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

interface JfOption {
  key: string;
  label: string;
  types?: string;
}

const JF_LIB_PAGE_SIZE: number = 120;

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

  // Jellyfin 媒体库全量浏览：显示模式 / 排序 / 组合筛选
  @State jfViewMode: string = 'poster';
  @State jfSort: string = 'SortName';
  @State jfSortDesc: boolean = false;
  @State jfType: string = 'all';
  @State jfGenre: string = '';
  @State jfYear: string = '';
  @State jfWatched: string = 'all';
  @State jfMinRating: string = '0';
  @State jfFacetsGenres: string[] = [];
  @State jfFacetsYears: number[] = [];
  @State jfHasMore: boolean = false;
  @State jfLoadingMore: boolean = false;
  @State jfShowFilter: boolean = false;
  @State jfShowSort: boolean = false;
  @State jfShowTemplates: boolean = false;
  @State jfTemplates: JellyfinBrowseTemplate[] = [];
  @State jfTemplateName: string = '';
  @State jfTempType: string = 'all';
  @State jfTempGenre: string = '';
  @State jfTempYear: string = '';
  @State jfTempWatched: string = 'all';
  @State jfTempMinRating: string = '0';
  @State jfTempSort: string = 'SortName';
  @State jfTempSortDesc: boolean = false;

  private pageScroller: Scroller = new Scroller();
  private lastConfigLibId: string = '';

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
    this.jfShowFilter = false;
    this.jfShowSort = false;
    this.jfShowTemplates = false;
    this.activeLibId = lib.id;
    LibraryStore.saveLastId(lib.id);
    this.scrollHomeTop();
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
    this.jfHasMore = false;
    this.jfLoadingMore = false;
    if (!lib || !src) {
      this.currentPath = '';
      this.currentLabel = '';
      this.libraryLoading = false;
      return;
    }
    LibraryStore.saveLastId(lib.id);
    this.currentPath = lib.path;
    this.currentLabel = lib.name;
    if (this.lastConfigLibId !== lib.id) {
      this.lastConfigLibId = lib.id;
      this.jfShowFilter = false;
      this.jfShowSort = false;
      this.jfShowTemplates = false;
      if (src.type === SourceType.JELLYFIN && lib.scope === LibraryScope.LIBRARY) {
        this.applyJfConfig(JellyfinViewPrefs.loadLibraryConfig(lib.id));
      } else {
        this.resetJellyfinFilters();
      }
    }
    this.libraryLoading = true;
    const seq = ++this.loadSeq;
    try {
      if (lib.scope === LibraryScope.HOME && src.type === SourceType.JELLYFIN) {
        await this.loadJellyfinHome(src, seq);
      } else if (src.type === SourceType.WEBDAV && lib.path.startsWith('lib:')) {
        await this.loadWebDavLibrary(src, lib, seq);
      } else if (src.type === SourceType.JELLYFIN && lib.scope === LibraryScope.LIBRARY) {
        await this.loadJellyfinLibrary(src, lib, seq, false);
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

  // ==================== Jellyfin 媒体库：全量内容 / 筛选 / 排序 / 显示模式 ====================

  private isJellyfinContentLibrary(): boolean {
    const lib = this.activeLibrary();
    return lib !== undefined && lib.sourceType === SourceType.JELLYFIN &&
      lib.scope === LibraryScope.LIBRARY && this.depth === 0;
  }

  private scrollHomeTop(): void {
    try {
      this.pageScroller.scrollEdge(Edge.Top);
    } catch (e) {
      // 忽略滚动复位失败
    }
  }

  private resetJellyfinFilters(): void {
    this.jfType = 'all';
    this.jfGenre = '';
    this.jfYear = '';
    this.jfWatched = 'all';
    this.jfMinRating = '0';
    this.jfFacetsGenres = [];
    this.jfFacetsYears = [];
    this.jfHasMore = false;
    this.jfLoadingMore = false;
  }

  private currentJfConfig(): JellyfinBrowseConfig {
    return {
      viewMode: this.jfViewMode,
      sort: this.jfSort,
      sortDesc: this.jfSortDesc,
      type: this.jfType,
      genre: this.jfGenre,
      year: this.jfYear,
      watched: this.jfWatched,
      minRating: this.jfMinRating
    };
  }

  private applyJfConfig(cfg: JellyfinBrowseConfig): void {
    this.jfViewMode = cfg.viewMode;
    this.jfSort = cfg.sort;
    this.jfSortDesc = cfg.sortDesc;
    this.jfType = cfg.type;
    this.jfGenre = cfg.genre;
    this.jfYear = cfg.year;
    this.jfWatched = cfg.watched;
    this.jfMinRating = cfg.minRating;
    this.jfFacetsGenres = [];
    this.jfFacetsYears = [];
    this.jfHasMore = false;
    this.jfLoadingMore = false;
  }

  private saveCurrentJfConfig(): void {
    const lib = this.activeLibrary();
    if (lib !== undefined && lib.sourceType === SourceType.JELLYFIN && lib.scope === LibraryScope.LIBRARY) {
      JellyfinViewPrefs.saveLibraryConfig(lib.id, this.currentJfConfig());
    }
  }

  private jfSortName(key: string): string {
    for (const opt of this.jellyfinSortOptions()) {
      if (opt.key === key) {
        return opt.label;
      }
    }
    return '名称';
  }

  private jfTypeName(key: string): string {
    if (key === 'all') {
      return '';
    }
    for (const opt of this.jellyfinTypeOptions()) {
      if (opt.key === key) {
        return opt.label;
      }
    }
    return key;
  }

  private jfWatchedName(key: string): string {
    for (const opt of this.jellyfinWatchedOptions()) {
      if (opt.key === key) {
        return opt.label;
      }
    }
    return '';
  }

  private jfConfigSummary(cfg: JellyfinBrowseConfig): string {
    const parts: string[] = [];
    if (cfg.viewMode === 'list') {
      parts.push('列表');
    } else if (cfg.viewMode === 'folder') {
      parts.push('文件夹');
    } else {
      parts.push('海报');
    }
    parts.push(`${this.jfSortName(cfg.sort)} ${cfg.sortDesc ? '↓' : '↑'}`);
    const typeName = this.jfTypeName(cfg.type);
    if (typeName.length > 0) {
      parts.push(typeName);
    }
    if (cfg.watched !== 'all') {
      const w = this.jfWatchedName(cfg.watched);
      if (w.length > 0) {
        parts.push(w);
      }
    }
    if (cfg.minRating !== '0') {
      parts.push(`${cfg.minRating} 分以上`);
    }
    if (cfg.genre.length > 0) {
      parts.push(cfg.genre);
    }
    if (cfg.year.length > 0) {
      parts.push(cfg.year);
    }
    return parts.join(' · ');
  }

  private openJfTemplates(): void {
    this.jfTemplates = JellyfinViewPrefs.allTemplates();
    this.jfTemplateName = '';
    this.jfShowTemplates = true;
  }

  private saveJfTemplate(): void {
    const name = this.jfTemplateName.trim();
    if (name.length === 0) {
      this.toast('请输入模板名称');
      return;
    }
    JellyfinViewPrefs.saveTemplate(name, this.currentJfConfig());
    this.jfTemplates = JellyfinViewPrefs.allTemplates();
    this.jfTemplateName = '';
    this.toast(`模板「${name}」已保存`);
  }

  private applyJfTemplate(tpl: JellyfinBrowseTemplate): void {
    this.applyJfConfig(tpl.config);
    this.saveCurrentJfConfig();
    this.jfShowTemplates = false;
    this.refreshJellyfinLibrary();
  }

  private deleteJfTemplate(id: string): void {
    JellyfinViewPrefs.deleteTemplate(id);
    this.jfTemplates = JellyfinViewPrefs.allTemplates();
    this.toast('模板已删除');
  }

  private resetJfConfig(): void {
    const lib = this.activeLibrary();
    if (lib !== undefined) {
      JellyfinViewPrefs.clearLibraryConfig(lib.id);
    }
    this.applyJfConfig(JellyfinViewPrefs.defaultConfig());
    this.jfShowTemplates = false;
    this.refreshJellyfinLibrary();
  }

  private jellyfinTypeOptions(): JfOption[] {
    const lib = this.activeLibrary();
    const kind = lib !== undefined ? lib.kind : LibraryKind.VIDEO;
    if (kind === LibraryKind.MUSIC) {
      return [
        { key: 'all', label: '全部', types: 'Audio' },
        { key: 'album', label: '专辑', types: 'MusicAlbum' },
        { key: 'artist', label: '艺术家', types: 'MusicArtist' }
      ];
    }
    if (kind === LibraryKind.BOOKS) {
      return [{ key: 'all', label: '全部', types: 'Book' }];
    }
    if (kind === LibraryKind.PHOTOS) {
      return [{ key: 'all', label: '全部', types: 'Photo' }];
    }
    return [
      { key: 'all', label: '全部', types: 'Movie,Series,BoxSet,Video,MusicVideo' },
      { key: 'movie', label: '电影', types: 'Movie' },
      { key: 'series', label: '剧集', types: 'Series' },
      { key: 'episode', label: '单集', types: 'Episode' },
      { key: 'video', label: '视频', types: 'Video,MusicVideo' }
    ];
  }

  private currentJellyfinTypes(): string {
    const options = this.jellyfinTypeOptions();
    for (const opt of options) {
      if (opt.key === this.jfType && opt.types !== undefined) {
        return opt.types;
      }
    }
    return options.length > 0 && options[0].types !== undefined ? options[0].types : 'Movie,Series';
  }

  private jellyfinViewModeOptions(): JfOption[] {
    return [
      { key: 'poster', label: '海报' },
      { key: 'list', label: '列表' },
      { key: 'folder', label: '文件夹' }
    ];
  }

  private jellyfinSortOptions(): JfOption[] {
    return [
      { key: 'SortName', label: '名称' },
      { key: 'DateCreated', label: '添加时间' },
      { key: 'ProductionYear', label: '发行年份' },
      { key: 'CommunityRating', label: '评分' },
      { key: 'Runtime', label: '时长' },
      { key: 'Random', label: '随机' }
    ];
  }

  private jellyfinWatchedOptions(): JfOption[] {
    return [
      { key: 'all', label: '全部' },
      { key: 'unplayed', label: '未观看' },
      { key: 'played', label: '已观看' },
      { key: 'favorite', label: '收藏' }
    ];
  }

  private jellyfinRatingOptions(): JfOption[] {
    return [
      { key: '0', label: '全部' },
      { key: '6', label: '6 分以上' },
      { key: '7', label: '7 分以上' },
      { key: '8', label: '8 分以上' }
    ];
  }

  private jfSortLabel(): string {
    return this.jfSortName(this.jfSort);
  }

  private jfActiveFilterCount(): number {
    let n = 0;
    if (this.jfType !== 'all') {
      n++;
    }
    if (this.jfGenre.length > 0) {
      n++;
    }
    if (this.jfYear.length > 0) {
      n++;
    }
    if (this.jfWatched !== 'all') {
      n++;
    }
    if (this.jfMinRating !== '0') {
      n++;
    }
    return n;
  }

  private async ensureJellyfinFacets(src: SourceConfig, lib: BrowseTarget, page: MediaItem[],
    seq: number): Promise<void> {
    if (this.jfFacetsGenres.length > 0 && this.jfFacetsYears.length > 0) {
      return;
    }
    const provider = SourceManager.provider(src.type);
    let facets: LibraryFacets | undefined = undefined;
    if (provider.getLibraryFacets) {
      try {
        facets = await provider.getLibraryFacets(src, lib.path);
      } catch (e) {
        facets = undefined;
      }
    }
    if (seq !== this.loadSeq) {
      return;
    }
    const genres: string[] = [];
    const years: number[] = [];
    if (facets !== undefined) {
      for (const g of facets.genres) {
        if (g.length > 0 && genres.indexOf(g) < 0) {
          genres.push(g);
        }
      }
      for (const y of facets.years) {
        if (y > 0 && years.indexOf(y) < 0) {
          years.push(y);
        }
      }
    }
    if (genres.length === 0 || years.length === 0) {
      for (const it of page) {
        if (genres.length === 0 && it.genres !== undefined && it.genres.length > 0) {
          const parts = it.genres.indexOf(' / ') >= 0 ? it.genres.split(' / ') : it.genres.split(',');
          for (const p of parts) {
            const g = p.trim();
            if (g.length > 0 && genres.indexOf(g) < 0) {
              genres.push(g);
            }
          }
        }
        if (years.length === 0 && it.productionYear !== undefined && it.productionYear > 0 &&
          years.indexOf(it.productionYear) < 0) {
          years.push(it.productionYear);
        }
      }
    }
    genres.sort((a: string, b: string) => a.localeCompare(b));
    years.sort((a: number, b: number) => b - a);
    this.jfFacetsGenres = genres;
    this.jfFacetsYears = years;
  }

  private async loadJellyfinLibrary(src: SourceConfig, lib: BrowseTarget, seq: number,
    append: boolean): Promise<void> {
    const provider = SourceManager.provider(src.type);
    const folder = this.jfViewMode === 'folder';
    const options: ListOptions = {
      sortBy: this.jfSort,
      sortOrder: this.jfSortDesc ? 'Descending' : 'Ascending',
      startIndex: append ? this.items.length : 0,
      limit: JF_LIB_PAGE_SIZE
    };
    if (folder) {
      options.recursive = false;
    } else {
      options.recursive = true;
      options.itemTypes = this.currentJellyfinTypes();
      if (this.jfGenre.length > 0) {
        options.genres = this.jfGenre;
      }
      if (this.jfYear.length > 0) {
        options.years = this.jfYear;
      }
      if (this.jfWatched === 'unplayed') {
        options.filters = 'IsUnplayed';
      } else if (this.jfWatched === 'played') {
        options.filters = 'IsPlayed';
      } else if (this.jfWatched === 'favorite') {
        options.filters = 'IsFavorite';
      }
      const minRating = parseInt(this.jfMinRating);
      if (!isNaN(minRating) && minRating > 0) {
        options.minCommunityRating = minRating;
      }
    }
    const page = await provider.list(src, lib.path, options);
    if (seq !== this.loadSeq) {
      return;
    }
    this.items = append ? this.items.concat(page) : page;
    this.jfHasMore = page.length >= JF_LIB_PAGE_SIZE;
    await SourceManager.persist();
    if (!folder && !append) {
      await this.ensureJellyfinFacets(src, lib, page, seq);
    }
  }

  private async refreshJellyfinLibrary(): Promise<void> {
    const lib = this.activeLibrary();
    const src = this.activeSource();
    if (!lib || !src || src.type !== SourceType.JELLYFIN || lib.scope !== LibraryScope.LIBRARY) {
      return;
    }
    this.errorText = '';
    this.libraryLoading = true;
    this.jfLoadingMore = false;
    const seq = ++this.loadSeq;
    try {
      await this.loadJellyfinLibrary(src, lib, seq, false);
      if (seq === this.loadSeq) {
        this.scrollHomeTop();
      }
    } catch (err) {
      if (seq !== this.loadSeq) {
        return;
      }
      const e = err as Error;
      this.errorText = e.message ? e.message : '加载失败';
      this.items = [];
      this.jfHasMore = false;
    } finally {
      if (seq === this.loadSeq) {
        this.libraryLoading = false;
      }
    }
  }

  private async loadMoreJellyfinLibrary(): Promise<void> {
    if (this.jfLoadingMore || !this.jfHasMore || this.libraryLoading) {
      return;
    }
    const lib = this.activeLibrary();
    const src = this.activeSource();
    if (!lib || !src || src.type !== SourceType.JELLYFIN || lib.scope !== LibraryScope.LIBRARY) {
      return;
    }
    const seq = this.loadSeq;
    this.jfLoadingMore = true;
    try {
      await this.loadJellyfinLibrary(src, lib, seq, true);
    } catch (err) {
      if (seq === this.loadSeq) {
        const e = err as Error;
        this.toast(e.message ? e.message : '加载更多失败');
      }
    } finally {
      if (seq === this.loadSeq) {
        this.jfLoadingMore = false;
      }
    }
  }

  private setJfViewMode(mode: string): void {
    if (this.jfViewMode === mode) {
      return;
    }
    this.jfViewMode = mode;
    this.saveCurrentJfConfig();
    this.refreshJellyfinLibrary();
  }

  private openJfFilter(): void {
    this.jfTempType = this.jfType;
    this.jfTempGenre = this.jfGenre;
    this.jfTempYear = this.jfYear;
    this.jfTempWatched = this.jfWatched;
    this.jfTempMinRating = this.jfMinRating;
    this.jfShowFilter = true;
  }

  private onJfTempChip(group: string, key: string): void {
    if (group === 'type') {
      this.jfTempType = key;
    } else if (group === 'genre') {
      this.jfTempGenre = key;
    } else if (group === 'year') {
      this.jfTempYear = key;
    } else if (group === 'watched') {
      this.jfTempWatched = key;
    } else if (group === 'rating') {
      this.jfTempMinRating = key;
    }
  }

  private resetJfTempFilters(): void {
    this.jfTempType = 'all';
    this.jfTempGenre = '';
    this.jfTempYear = '';
    this.jfTempWatched = 'all';
    this.jfTempMinRating = '0';
  }

  private applyJfFilter(): void {
    this.jfType = this.jfTempType;
    this.jfGenre = this.jfTempGenre;
    this.jfYear = this.jfTempYear;
    this.jfWatched = this.jfTempWatched;
    this.jfMinRating = this.jfTempMinRating;
    this.jfShowFilter = false;
    this.saveCurrentJfConfig();
    this.refreshJellyfinLibrary();
  }

  private clearJfFilters(): void {
    this.jfType = 'all';
    this.jfGenre = '';
    this.jfYear = '';
    this.jfWatched = 'all';
    this.jfMinRating = '0';
    this.saveCurrentJfConfig();
    this.refreshJellyfinLibrary();
  }

  private openJfSort(): void {
    this.jfTempSort = this.jfSort;
    this.jfTempSortDesc = this.jfSortDesc;
    this.jfShowSort = true;
  }

  private applyJfSort(): void {
    this.jfSort = this.jfTempSort;
    this.jfSortDesc = this.jfTempSortDesc;
    this.jfShowSort = false;
    this.saveCurrentJfConfig();
    this.refreshJellyfinLibrary();
  }

  private jellyfinHeaderMeta(): string {
    const lib = this.activeLibrary();
    const sub = lib !== undefined ? this.librarySubtitle(lib) : 'Jellyfin · 媒体库';
    if (this.items.length === 0) {
      return sub;
    }
    return `${sub} · ${this.items.length}${this.jfHasMore ? '+' : ''} 项`;
  }

  private jellyfinListMeta(item: MediaItem): string {
    const parts: string[] = [];
    if (item.subTitle !== undefined && item.subTitle.length > 0 &&
      item.itemType !== 'movie' && item.itemType !== 'series' &&
      item.subTitle !== '音乐' && item.subTitle !== String(item.productionYear)) {
      parts.push(item.subTitle);
    }
    if (item.productionYear !== undefined && item.productionYear > 0) {
      parts.push(String(item.productionYear));
    }
    if (item.genres !== undefined && item.genres.length > 0) {
      parts.push(item.genres);
    }
    if (item.runtimeMs !== undefined && item.runtimeMs > 0) {
      parts.push(formatDuration(item.runtimeMs));
    }
    if (item.communityRating !== undefined && item.communityRating > 0) {
      parts.push(`★ ${item.communityRating.toFixed(1)}`);
    }
    return parts.join(' · ');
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
      this.items.length === 0 && !this.isSourceHome() && !this.showEmptyLocal() &&
      !this.isJellyfinContentLibrary();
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

  // ==================== UI：Jellyfin 媒体库浏览 ====================

  @Builder
  JellyfinLibraryHeader() {
    Column() {
      Text(this.currentLabel)
        .fontSize(26)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.jellyfinHeaderMeta())
        .fontSize(12)
        .fontColor(Ui.TEXT_MUTED)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 4 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 16, right: 100, top: 50, bottom: 8 })
  }

  @Builder
  JfOptionChip(label: string, active: boolean, group: string, key: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(active ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(active ? this.onAccent : Ui.TEXT_SOFT)
      .backgroundColor(active ? this.accent : Ui.CHIP_BG)
      .border({ width: 1, color: active ? this.accent : Ui.BORDER })
      .borderRadius(15)
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .margin({ right: 8, bottom: 8 })
      .onClick(() => {
        this.onJfTempChip(group, key);
      })
  }

  @Builder
  JellyfinLibraryControls() {
    Column() {
      Row({ space: 8 }) {
        ForEach(this.jellyfinViewModeOptions(), (opt: JfOption) => {
          Text(opt.label)
            .fontSize(12)
            .fontWeight(this.jfViewMode === opt.key ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.jfViewMode === opt.key ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.jfViewMode === opt.key ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.jfViewMode === opt.key ? this.accent : Ui.BORDER })
            .borderRadius(15)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .onClick(() => {
              this.setJfViewMode(opt.key);
            })
        }, (opt: JfOption) => `jf_vm_${opt.key}`)

        Text('模板')
          .fontSize(12)
          .fontColor(Ui.TEXT_SOFT)
          .backgroundColor(Ui.CHIP_BG)
          .border({ width: 1, color: Ui.BORDER })
          .borderRadius(15)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .onClick(() => {
            this.openJfTemplates();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Text(`排序·${this.jfSortLabel()} ${this.jfSortDesc ? '↓' : '↑'}`)
          .fontSize(12)
          .fontColor(Ui.TEXT_SOFT)
          .backgroundColor(Ui.CHIP_BG)
          .border({ width: 1, color: Ui.BORDER })
          .borderRadius(15)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .onClick(() => {
            this.openJfSort();
          })

        if (this.jfViewMode !== 'folder') {
          Text(this.jfActiveFilterCount() > 0 ? `筛选 · ${this.jfActiveFilterCount()}` : '筛选')
            .fontSize(12)
            .fontWeight(this.jfActiveFilterCount() > 0 ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.jfActiveFilterCount() > 0 ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.jfActiveFilterCount() > 0 ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.jfActiveFilterCount() > 0 ? this.accent : Ui.BORDER })
            .borderRadius(15)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .onClick(() => {
              this.openJfFilter();
            })

          if (this.jfActiveFilterCount() > 0) {
            Text('重置')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .padding({ left: 6, right: 6, top: 7, bottom: 7 })
              .onClick(() => {
                this.clearJfFilters();
              })
          }
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .margin({ top: 8 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ bottom: 8 })
  }

  @Builder
  JellyfinListView() {
    Column() {
      ForEach(this.items, (item: MediaItem) => {
        Row() {
          if (item.poster !== undefined && item.poster.length > 0) {
            ArtworkImage({
              source: this.activeSource(),
              sourceId: this.activeSourceId(),
              url: item.poster,
              widthV: 54,
              heightV: 78,
              radius: 8,
              fit: ImageFit.Cover,
              bgColor: Ui.SURFACE_ALT
            })
          } else {
            Column() {
              Text(this.placeholderIcon(item))
                .fontSize(22)
                .fontColor(Ui.TEXT_MUTED)
            }
            .width(54)
            .height(78)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(Ui.SURFACE_ALT)
            .borderRadius(8)
          }
          Column() {
            Row() {
              Text(item.name)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Ui.TEXT)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (item.favorite === true) {
                Text('★')
                  .fontSize(12)
                  .fontColor(Ui.STAR)
                  .margin({ left: 6 })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)

            if (this.jellyfinListMeta(item).length > 0) {
              Text(this.jellyfinListMeta(item))
                .fontSize(11)
                .fontColor(Ui.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 3 })
            }
            if (item.overview !== undefined && item.overview.length > 0) {
              Text(item.overview)
                .fontSize(11)
                .lineHeight(16)
                .fontColor(Ui.TEXT_FAINT)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 4 })
            }
            if (!item.isDir && item.playedPercent !== undefined && item.playedPercent > 0) {
              Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
                .width('100%')
                .height(3)
                .color(this.accent)
                .backgroundColor(Ui.BORDER_SOFT)
                .margin({ top: 6 })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .margin({ left: 12 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        .alignItems(VerticalAlign.Top)
        .onClick(() => {
          this.onItemTap(item);
        })
        .gesture(LongPressGesture().onAction(() => {
          this.onItemLongPress(item);
        }))
      }, (item: MediaItem) => `jfl_${item.id}_${item.favorite === true ? 1 : 0}_${item.playedPercent !== undefined ? item.playedPercent : 0}`)
    }
    .width('100%')
  }

  @Builder
  JellyfinFilterSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#A6000000')
        .onClick(() => {
          this.jfShowFilter = false;
        })
      Column() {
        Row() {
          Text('筛选')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.jfShowFilter = false;
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            Text('类型')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ bottom: 8 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.jellyfinTypeOptions(), (opt: JfOption) => {
                this.JfOptionChip(opt.label, this.jfTempType === opt.key, 'type', opt.key)
              }, (opt: JfOption) => `jf_ft_${opt.key}`)
            }
            .width('100%')

            Text('观看状态')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ top: 6, bottom: 8 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.jellyfinWatchedOptions(), (opt: JfOption) => {
                this.JfOptionChip(opt.label, this.jfTempWatched === opt.key, 'watched', opt.key)
              }, (opt: JfOption) => `jf_fw_${opt.key}`)
            }
            .width('100%')

            Text('评分')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ top: 6, bottom: 8 })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.jellyfinRatingOptions(), (opt: JfOption) => {
                this.JfOptionChip(opt.label, this.jfTempMinRating === opt.key, 'rating', opt.key)
              }, (opt: JfOption) => `jf_fr_${opt.key}`)
            }
            .width('100%')

            Text('题材')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ top: 6, bottom: 8 })
            if (this.jfFacetsGenres.length === 0) {
              Text('暂无题材筛选项')
                .fontSize(12)
                .fontColor(Ui.TEXT_FAINT)
                .width('100%')
                .margin({ bottom: 8 })
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                this.JfOptionChip('全部', this.jfTempGenre.length === 0, 'genre', '')
                ForEach(this.jfFacetsGenres, (g: string) => {
                  this.JfOptionChip(g, this.jfTempGenre === g, 'genre', g)
                }, (g: string) => `jf_fg_${g}`)
              }
              .width('100%')
            }

            Text('年份')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ top: 6, bottom: 8 })
            if (this.jfFacetsYears.length === 0) {
              Text('暂无年份筛选项')
                .fontSize(12)
                .fontColor(Ui.TEXT_FAINT)
                .width('100%')
                .margin({ bottom: 8 })
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                this.JfOptionChip('全部', this.jfTempYear.length === 0, 'year', '')
                ForEach(this.jfFacetsYears, (y: number) => {
                  this.JfOptionChip(String(y), this.jfTempYear === String(y), 'year', String(y))
                }, (y: number) => `jf_fy_${y}`)
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxHeight: 520 })
        .scrollBar(BarState.Off)

        Row() {
          Button('重置')
            .fontSize(13)
            .height(40)
            .padding({ left: 18, right: 18 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(Ui.TEXT_SOFT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(20)
            .onClick(() => {
              this.resetJfTempFilters();
            })
          Blank()
          Button('取消')
            .fontSize(13)
            .height(40)
            .padding({ left: 18, right: 18 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(Ui.TEXT_SOFT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(20)
            .onClick(() => {
              this.jfShowFilter = false;
            })
          Button('应用')
            .fontSize(13)
            .height(40)
            .padding({ left: 22, right: 22 })
            .backgroundColor(this.accent)
            .fontColor(this.onAccent)
            .borderRadius(20)
            .margin({ left: 10 })
            .onClick(() => {
              this.applyJfFilter();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 24 })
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

  @Builder
  JellyfinSortSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#A6000000')
        .onClick(() => {
          this.jfShowSort = false;
        })
      Column() {
        Row() {
          Text('排序')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.jfShowSort = false;
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        Column() {
          Text('排序方式')
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .width('100%')
            .margin({ bottom: 8 })
          ForEach(this.jellyfinSortOptions(), (opt: JfOption) => {
            Row() {
              Text(opt.label)
                .fontSize(14)
                .fontWeight(this.jfTempSort === opt.key ? FontWeight.Bold : FontWeight.Regular)
                .fontColor(this.jfTempSort === opt.key ? Ui.TEXT : Ui.TEXT_SOFT)
              Blank()
              if (this.jfTempSort === opt.key) {
                Text('●')
                  .fontSize(12)
                  .fontColor(this.accent)
              }
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 11, bottom: 11 })
            .backgroundColor(this.jfTempSort === opt.key ? '#1B2937' : Ui.SURFACE_ALT)
            .borderRadius(12)
            .border({ width: 1, color: this.jfTempSort === opt.key ? this.accentDim : Ui.BORDER_SOFT })
            .margin({ bottom: 8 })
            .onClick(() => {
              this.jfTempSort = opt.key;
            })
          }, (opt: JfOption) => `jf_sort_${opt.key}`)

          Text('排序方向')
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .width('100%')
            .margin({ top: 6, bottom: 8 })
          Row({ space: 10 }) {
            Text('↑ 升序')
              .fontSize(12)
              .fontColor(!this.jfTempSortDesc ? this.onAccent : Ui.TEXT_SOFT)
              .backgroundColor(!this.jfTempSortDesc ? this.accent : Ui.CHIP_BG)
              .border({ width: 1, color: !this.jfTempSortDesc ? this.accent : Ui.BORDER })
              .borderRadius(15)
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .onClick(() => {
                this.jfTempSortDesc = false;
              })
            Text('↓ 降序')
              .fontSize(12)
              .fontColor(this.jfTempSortDesc ? this.onAccent : Ui.TEXT_SOFT)
              .backgroundColor(this.jfTempSortDesc ? this.accent : Ui.CHIP_BG)
              .border({ width: 1, color: this.jfTempSortDesc ? this.accent : Ui.BORDER })
              .borderRadius(15)
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .onClick(() => {
                this.jfTempSortDesc = true;
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })
        .alignItems(HorizontalAlign.Start)

        Row() {
          Blank()
          Button('取消')
            .fontSize(13)
            .height(40)
            .padding({ left: 18, right: 18 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(Ui.TEXT_SOFT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(20)
            .onClick(() => {
              this.jfShowSort = false;
            })
          Button('应用')
            .fontSize(13)
            .height(40)
            .padding({ left: 22, right: 22 })
            .backgroundColor(this.accent)
            .fontColor(this.onAccent)
            .borderRadius(20)
            .margin({ left: 10 })
            .onClick(() => {
              this.applyJfSort();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 24 })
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

  @Builder
  JellyfinTemplateSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#A6000000')
        .onClick(() => {
          this.jfShowTemplates = false;
        })
      Column() {
        Row() {
          Text('视图模板')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.jfShowTemplates = false;
            })
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 18, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            Text('保存当前配置')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ bottom: 8 })
            Row() {
              TextInput({ placeholder: '模板名称', text: this.jfTemplateName })
                .fontSize(13)
                .height(40)
                .layoutWeight(1)
                .backgroundColor(Ui.SURFACE_ALT)
                .fontColor(Ui.TEXT)
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(12)
                .padding({ left: 12, right: 12 })
                .onChange((v: string) => {
                  this.jfTemplateName = v;
                })
              Button('保存')
                .fontSize(13)
                .height(40)
                .padding({ left: 18, right: 18 })
                .backgroundColor(this.accent)
                .fontColor(this.onAccent)
                .borderRadius(20)
                .margin({ left: 10 })
                .onClick(() => {
                  this.saveJfTemplate();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(`当前配置：${this.jfConfigSummary(this.currentJfConfig())}`)
              .fontSize(11)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ top: 8 })

            Text('模板列表')
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ top: 16, bottom: 8 })
            ForEach(this.jfTemplates, (tpl: JellyfinBrowseTemplate) => {
              Row() {
                Column() {
                  Row() {
                    Text(tpl.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Ui.TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (tpl.builtin) {
                      Text('内置')
                        .fontSize(10)
                        .fontColor(Ui.TEXT_MUTED)
                        .backgroundColor(Ui.CHIP_BG)
                        .borderRadius(8)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .margin({ left: 6 })
                    }
                  }
                  .alignItems(VerticalAlign.Center)
                  Text(this.jfConfigSummary(tpl.config))
                    .fontSize(11)
                    .fontColor(Ui.TEXT_MUTED)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                    .margin({ top: 3 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text('应用')
                  .fontSize(12)
                  .fontColor(this.accent)
                  .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                  .onClick(() => {
                    this.applyJfTemplate(tpl);
                  })
                if (!tpl.builtin) {
                  Text('删除')
                    .fontSize(12)
                    .fontColor(Ui.TEXT_MUTED)
                    .padding({ left: 4, right: 4, top: 8, bottom: 8 })
                    .onClick(() => {
                      this.deleteJfTemplate(tpl.id);
                    })
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor(Ui.SURFACE_ALT)
              .borderRadius(12)
              .border({ width: 1, color: Ui.BORDER_SOFT })
              .margin({ bottom: 8 })
              .alignItems(VerticalAlign.Center)
            }, (tpl: JellyfinBrowseTemplate) => tpl.id)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .constraintSize({ maxHeight: 520 })
        .scrollBar(BarState.Off)

        Row() {
          Button('重置为默认')
            .fontSize(13)
            .height(40)
            .padding({ left: 16, right: 16 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(Ui.TEXT_SOFT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(20)
            .onClick(() => {
              this.resetJfConfig();
            })
          Blank()
          Button('关闭')
            .fontSize(13)
            .height(40)
            .padding({ left: 18, right: 18 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(Ui.TEXT_SOFT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(20)
            .onClick(() => {
              this.jfShowTemplates = false;
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 24 })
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

  // ==================== UI：主内容 ====================

  @Builder
  HomeContent() {
    Scroll(this.pageScroller) {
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
        } else if (this.isJellyfinContentLibrary()) {
          this.JellyfinLibraryHeader()
          this.JellyfinLibraryControls()
          if (this.items.length === 0) {
            Column() {
              Text(this.jfViewMode === 'folder' ? '这个文件夹是空的' : '没有符合条件的内容')
                .fontSize(19)
                .fontWeight(FontWeight.Medium)
                .fontColor(Ui.TEXT)
              if (this.jfViewMode !== 'folder' && this.jfActiveFilterCount() > 0) {
                Text('调整筛选条件后再试试')
                  .fontSize(13)
                  .fontColor(Ui.TEXT_MUTED)
                  .margin({ top: 8 })
                Button('重置筛选')
                  .fontSize(13)
                  .height(38)
                  .padding({ left: 18, right: 18 })
                  .backgroundColor(Ui.CHIP_BG)
                  .fontColor(Ui.TEXT_SOFT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(19)
                  .margin({ top: 18 })
                  .onClick(() => {
                    this.clearJfFilters();
                  })
              }
            }
            .width('100%')
            .padding({ top: 110, left: 24, right: 24 })
            .alignItems(HorizontalAlign.Center)
          } else if (this.jfViewMode === 'list') {
            this.JellyfinListView()
          } else {
            this.CardsGrid()
          }
          if (this.jfViewMode !== 'folder' && this.items.length > 0 && this.jfHasMore) {
            Row() {
              Button(this.jfLoadingMore ? '加载中…' : '加载更多')
                .fontSize(13)
                .height(38)
                .padding({ left: 22, right: 22 })
                .backgroundColor(Ui.CHIP_BG)
                .fontColor(Ui.TEXT_SOFT)
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(19)
                .enabled(!this.jfLoadingMore)
                .onClick(() => {
                  this.loadMoreJellyfinLibrary();
                })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding({ top: 6, bottom: 28 })
          }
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
    .align(Alignment.TopStart)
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
        if (this.jfShowFilter) {
          this.JellyfinFilterSheet()
        }
        if (this.jfShowSort) {
          this.JellyfinSortSheet()
        }
        if (this.jfShowTemplates) {
          this.JellyfinTemplateSheet()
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
