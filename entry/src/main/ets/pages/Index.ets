import { router, promptAction } from '@kit.ArkUI';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { AppEnv } from '../common/AppEnv';
import {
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
import { PosterGrid } from '../components/PosterGrid';
import { ViewPrefs } from '../common/ViewPrefs';
import { Ui } from '../common/UiTheme';
import { ThemePrefs } from '../common/ThemePrefs';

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

const TYPE_LABELS: string[] = ['WebDAV', 'Jellyfin', 'SMB'];
const TYPE_VALUES: SourceType[] = [SourceType.WEBDAV, SourceType.JELLYFIN, SourceType.SMB];

interface JfSortOption {
  key: string;
  label: string;
}

interface JfTypeOption {
  key: string;
  label: string;
}

const JF_SORT_OPTIONS: JfSortOption[] = [
  { key: 'SortName', label: '名称' },
  { key: 'DateCreated', label: '最近添加' },
  { key: 'ProductionYear', label: '年份' },
  { key: 'CommunityRating', label: '评分' },
  { key: 'Runtime', label: '时长' }
];

const JF_VIDEO_TYPES: JfTypeOption[] = [
  { key: '', label: '全部' },
  { key: 'Movie', label: '电影' },
  { key: 'Series', label: '剧集' },
  { key: 'Episode', label: '单集' },
  { key: 'Audio,MusicAlbum,MusicArtist', label: '音乐' }
];

interface ClientSortOption {
  key: string;
  label: string;
}

interface ClientTypeOption {
  key: string;
  label: string;
}

const CLIENT_SORT_OPTIONS: ClientSortOption[] = [
  { key: 'name', label: '名称' },
  { key: 'modified', label: '最近修改' },
  { key: 'size', label: '大小' }
];

const CLIENT_TYPE_OPTIONS: ClientTypeOption[] = [
  { key: '', label: '全部' },
  { key: 'folder', label: '文件夹' },
  { key: 'video', label: '视频' },
  { key: 'movie', label: '电影' },
  { key: 'series', label: '剧集' }
];

function shelfCardSubText(item: MediaItem): string {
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
  return item.itemType === 'series' ? '剧集' : '';
}

@Entry
@Component
struct Index {
  @State sources: SourceConfig[] = [];
  @State activeId: string = '';
  @State accent: string = Ui.ACCENT;
  @State onAccent: string = Ui.ON_ACCENT;
  @State accentSoft: string = Ui.ACCENT_SOFT;
  @State accentDim: string = '#29465C';
  @State currentPath: string = '';
  @State currentLabel: string = '/';
  @State items: MediaItem[] = [];
  @State loading: boolean = false;
  @State loadingText: string = '';
  @State showAdd: boolean = false;
  @State formTypeIndex: number = 0;
  @State formName: string = '';
  @State formUrl: string = '';
  @State formUser: string = '';
  @State formPass: string = '';
  @State searchText: string = '';
  @State homeResume: MediaItem[] = [];
  @State homeNextUp: MediaItem[] = [];
  @State homeLatest: MediaItem[] = [];
  @State homeAudio: MediaItem[] = [];
  @State homeError: string = '';
  // 音乐目录（album/artist/musiclib）头部与播放列表
  @State musicTracks: MediaItem[] = [];
  private musicFetchSeq: number = 0;
  @State jfSortBy: string = 'SortName';
  @State jfSortOrder: string = 'Ascending';
  @State jfType: string = '';
  @State jfHasMore: boolean = false;
  @State jfLoadingMore: boolean = false;
  // 列表/海报墙视图与客户端排序筛选（LOCAL / WEBDAV）
  @State rawItems: MediaItem[] = [];
  @State viewMode: string = 'list';
  @State clientSortKey: string = 'name';
  @State clientSortOrder: string = 'asc';
  @State clientType: string = '';
  private jfPageSize: number = 30;
  private jfReqSeq: number = 0;
  private history: Crumb[] = [{ path: '', label: '/' }];
  private pageShown: boolean = false;

  aboutToAppear(): void {
    this.viewMode = ViewPrefs.loadViewMode();
    this.applyTheme();
    this.prepareDownloadRoot();
    this.init();
  }

  private async prepareDownloadRoot(): Promise<void> {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      await DownloadLibrary.prepareRoot(ctx);
    } catch (e) {
      console.warn(`[LumenLocal] prepareDownloadRoot failed: ${e}`);
    }
  }

  onPageShow(): void {
    this.applyTheme();
    if (!this.pageShown) {
      this.pageShown = true;
      return;
    }
    // 从详情/播放页返回后刷新当前列表或首页货架
    if (this.activeId.length > 0) {
      this.loadItems();
    }
  }

  private applyTheme(): void {
    const preset = ThemePrefs.loadAccent();
    this.accent = preset.accent;
    this.onAccent = preset.onAccent;
    this.accentSoft = preset.soft;
    this.accentDim = preset.dim;
  }

  private resetClientFilter(): void {
    this.clientType = '';
  }

  private resetHistory(): void {
    this.history = [{ path: '', label: '/' }];
    this.currentPath = '';
    this.currentLabel = '/';
    this.resetJfToolbar();
    this.resetClientFilter();
  }

  private showViewToggle(): boolean {
    if (this.activeSource() === undefined) {
      return false;
    }
    return !this.isJellyfinHome();
  }

  private showClientToolbar(): boolean {
    if (this.currentPath.length === 0) {
      return false;
    }
    return this.isLocalActive() || this.isWebDavActive();
  }

  private setViewMode(mode: string): void {
    const next = mode === ViewPrefs.GRID ? ViewPrefs.GRID : ViewPrefs.LIST;
    if (this.viewMode === next) {
      return;
    }
    this.viewMode = next;
    ViewPrefs.saveViewMode(next);
  }

  private resetJfToolbar(): void {
    this.jfSortBy = 'SortName';
    this.jfSortOrder = 'Ascending';
    this.jfType = '';
    this.jfHasMore = false;
    this.jfLoadingMore = false;
  }

  private showJellyfinToolbar(): boolean {
    if (!this.isJellyfinActive() || this.currentPath.length === 0) {
      return false;
    }
    if (this.currentPath === 'libraries') {
      return false;
    }
    if (this.currentPath.startsWith('home:') && this.currentPath !== 'home:favorites') {
      return false;
    }
    return true;
  }

  private jfTypeOptions(): JfTypeOption[] {
    if (this.currentPath.startsWith('album:')) {
      return [];
    }
    if (this.currentPath.startsWith('artist:')) {
      return [
        { key: '', label: '全部' },
        { key: 'Audio', label: '曲目' }
      ];
    }
    if (this.currentPath.startsWith('musiclib:')) {
      return [
        { key: '', label: '全部' },
        { key: 'MusicArtist', label: '艺术家' }
      ];
    }
    return JF_VIDEO_TYPES;
  }

  private async init(): Promise<void> {
    const list = await SourceManager.load();
    this.sources = list.slice();
    if (this.sources.length > 0) {
      this.activeId = this.sources[0].id;
      this.resetHistory();
      await this.loadItems();
    }
  }

  private activeSource(): SourceConfig | undefined {
    for (const s of this.sources) {
      if (s.id === this.activeId) {
        return s;
      }
    }
    return undefined;
  }

  private posterUrl(item: MediaItem): string {
    return item.poster !== undefined && item.poster.length > 0 ? item.poster : '';
  }

  private isLocalActive(): boolean {
    const s = this.activeSource();
    return s !== undefined && s.type === SourceType.LOCAL;
  }

  private isJellyfinActive(): boolean {
    const s = this.activeSource();
    return s !== undefined && s.type === SourceType.JELLYFIN;
  }

  private isJellyfinHome(): boolean {
    return this.isJellyfinActive() && this.currentPath.length === 0;
  }

  private isWebDavActive(): boolean {
    const s = this.activeSource();
    return s !== undefined && s.type === SourceType.WEBDAV;
  }

  private showSearchBar(): boolean {
    if (this.isJellyfinActive()) {
      return true;
    }
    return this.isWebDavActive() && this.currentPath.startsWith('lib:');
  }

  private webdavLibraryBase(): string {
    // lib:<encPath>[:view] -> lib:<encPath>
    const rest = this.currentPath.substring(4);
    const idx = rest.indexOf(':');
    return idx >= 0 ? `lib:${rest.substring(0, idx)}` : `lib:${rest}`;
  }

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

  private async openVirtual(path: string, label: string): Promise<void> {
    this.history.push({ path: path, label: label });
    this.currentPath = path;
    this.currentLabel = label;
    this.resetJfToolbar();
    this.resetClientFilter();
    await this.loadItems();
  }

  private async doSearch(): Promise<void> {
    const term = this.searchText.trim();
    if (term.length === 0) {
      this.toast('请输入搜索关键词');
      return;
    }
    if (this.isWebDavActive() && this.currentPath.startsWith('lib:')) {
      await this.openVirtual(`${this.webdavLibraryBase()}:search:${term}`, `搜索：${term}`);
      return;
    }
    await this.openVirtual(`search:${term}`, `搜索：${term}`);
  }

  private onItemLongPress(item: MediaItem): void {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    if (src.type === SourceType.LOCAL) {
      // 虚拟根入口（本机存储根 / Download 媒体库根）不可删除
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
      await this.loadItems();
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
        fontColor: '#FF6B6B',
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
      await this.loadItems();
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '删除失败');
    }
  }

  private emptyText(): string {
    if (this.isLocalActive()) {
      if (this.currentPath.startsWith('download:')) {
        return '把视频拷到 Download/com.lumen.player，或点「导入视频」；长按视频可删除';
      }
      return '还没有本地视频，点击「导入视频」添加';
    }
    if (this.currentPath === 'home:resume') {
      return '暂无继续观看记录';
    }
    if (this.currentPath === 'home:latest') {
      return '暂无最近添加内容';
    }
    if (this.currentPath === 'home:favorites') {
      return '还没有收藏，长按条目可收藏';
    }
    if (this.currentPath === 'home:audio') {
      return '暂无音乐内容';
    }
    if (this.currentPath.startsWith('album:')) {
      return '专辑暂无曲目';
    }
    if (this.currentPath.startsWith('artist:')) {
      return '该艺术家暂无专辑';
    }
    if (this.currentPath.startsWith('musiclib:')) {
      return '音乐库暂无内容';
    }
    if (this.currentPath.startsWith('search:')) {
      return '没有找到匹配的内容';
    }
    return '这里还没有内容';
  }

  private itemSubText(item: MediaItem): string {
    if (item.isDir) {
      if (item.itemType === 'series') {
        return '剧集';
      }
      if (item.itemType === 'library') {
        return item.subTitle !== undefined && item.subTitle.length > 0 ? item.subTitle : '媒体库';
      }
      if (item.itemType === 'season') {
        return '季';
      }
      if (item.itemType === 'album') {
        return '专辑';
      }
      if (item.itemType === 'artist') {
        return '艺术家';
      }
      return '文件夹';
    }
    if (item.subTitle !== undefined && item.subTitle.length > 0) {
      if (item.size > 0) {
        return `${item.subTitle} · ${formatSize(item.size)}`;
      }
      if (item.runtimeMs !== undefined && item.runtimeMs > 0) {
        return `${item.subTitle} · ${formatDuration(item.runtimeMs)}`;
      }
      return item.subTitle;
    }
    if (item.runtimeMs !== undefined && item.runtimeMs > 0) {
      return formatDuration(item.runtimeMs);
    }
    if (item.itemType === 'audio') {
      return '音乐';
    }
    return item.size > 0 ? formatSize(item.size) : '视频';
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  private async selectSource(s: SourceConfig): Promise<void> {
    if (s.id === this.activeId) {
      return;
    }
    this.activeId = s.id;
    this.resetHistory();
    this.items = [];
    this.rawItems = [];
    await this.loadItems();
  }

  private async loadJellyfinHome(src: SourceConfig): Promise<void> {
    this.loading = true;
    this.loadingText = '正在加载首页…';
    this.homeError = '';
    this.items = [];
    this.rawItems = [];
    this.musicFetchSeq++;
    this.musicTracks = [];
    try {
      const provider = SourceManager.provider(src.type);
      const resume = await provider.list(src, 'home:resume');
      const nextUp = await provider.list(src, 'home:nextup');
      const latest = await provider.list(src, 'home:latest');
      let audioList: MediaItem[] = [];
      try {
        audioList = await provider.list(src, 'home:audio');
      } catch (e) {
        audioList = [];
      }
      await SourceManager.persist();
      this.homeResume = resume;
      this.homeNextUp = nextUp;
      this.homeLatest = latest;
      this.homeAudio = audioList;
    } catch (err) {
      const e = err as Error;
      this.homeError = e.message ? e.message : '首页加载失败';
      this.homeResume = [];
      this.homeNextUp = [];
      this.homeLatest = [];
      this.homeAudio = [];
    } finally {
      this.loading = false;
      this.loadingText = '';
    }
  }

  private async loadItems(): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      this.items = [];
      return;
    }
    if (src.type === SourceType.JELLYFIN && this.currentPath.length === 0) {
      await this.loadJellyfinHome(src);
      return;
    }
    if (src.type === SourceType.JELLYFIN) {
      await this.loadJellyfinList(true);
      return;
    }
    this.musicFetchSeq++;
    this.musicTracks = [];
    this.loading = true;
    this.loadingText = '正在加载…';
    try {
      const list = await SourceManager.provider(src.type).list(src, this.currentPath);
      await SourceManager.persist();
      this.rawItems = list.slice();
      this.rebuildClientItems();
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '加载失败');
      this.rawItems = [];
      this.items = [];
    } finally {
      this.loading = false;
      this.loadingText = '';
    }
  }

  /** 客户端筛选：全部 / 文件夹 / 视频 / 电影 / 剧集 */
  private matchesClientType(item: MediaItem): boolean {
    const t = item.itemType !== undefined ? item.itemType : '';
    if (this.clientType === 'folder') {
      return item.isDir && t !== 'series';
    }
    if (this.clientType === 'video') {
      return !item.isDir && t !== 'movie' && t !== 'episode' && t !== 'audio';
    }
    if (this.clientType === 'movie') {
      return !item.isDir && t === 'movie';
    }
    if (this.clientType === 'series') {
      return t === 'series' || t === 'episode';
    }
    return true;
  }

  /** 客户端排序：目录始终优先，同级内按名称/修改时间/大小 + 方向，默认名称升序（与原逻辑一致） */
  private compareClientItems(a: MediaItem, b: MediaItem): number {
    if (a.isDir !== b.isDir) {
      return a.isDir ? -1 : 1;
    }
    const dir = this.clientSortOrder === 'desc' ? -1 : 1;
    let cmp = 0;
    if (this.clientSortKey === 'modified') {
      const am = a.modified > 0 ? a.modified : 0;
      const bm = b.modified > 0 ? b.modified : 0;
      if (am !== bm) {
        cmp = am < bm ? -1 : 1;
      }
    } else if (this.clientSortKey === 'size') {
      const as = a.size > 0 ? a.size : 0;
      const bs = b.size > 0 ? b.size : 0;
      if (as !== bs) {
        cmp = as < bs ? -1 : 1;
      }
    } else {
      cmp = a.name.localeCompare(b.name);
    }
    if (cmp === 0) {
      return a.name.localeCompare(b.name);
    }
    return cmp * dir;
  }

  private rebuildClientItems(): void {
    const filtered: MediaItem[] = [];
    for (const it of this.rawItems) {
      if (this.matchesClientType(it)) {
        filtered.push(it);
      }
    }
    filtered.sort((a: MediaItem, b: MediaItem) => this.compareClientItems(a, b));
    this.items = filtered;
  }

  private onClientSortTap(key: string): void {
    if (this.clientSortKey === key) {
      this.clientSortOrder = this.clientSortOrder === 'asc' ? 'desc' : 'asc';
    } else {
      this.clientSortKey = key;
      this.clientSortOrder = (key === 'modified' || key === 'size') ? 'desc' : 'asc';
    }
    if (!this.isJellyfinActive()) {
      this.rebuildClientItems();
    }
  }

  private onClientTypeTap(key: string): void {
    if (this.clientType === key) {
      return;
    }
    this.clientType = key;
    if (!this.isJellyfinActive()) {
      this.rebuildClientItems();
    }
  }

  private async onRefreshTap(): Promise<void> {
    this.resetClientFilter();
    await this.loadItems();
  }

  private buildJfOptions(startIndex: number): ListOptions {
    const opt: ListOptions = {
      sortBy: this.jfSortBy,
      sortOrder: this.jfSortOrder,
      startIndex: startIndex,
      limit: this.jfPageSize
    };
    if (this.jfType.length > 0) {
      opt.itemTypes = this.jfType;
    }
    return opt;
  }

  private async loadJellyfinList(reset: boolean): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      this.items = [];
      return;
    }
    if (reset) {
      this.jfReqSeq++;
      this.musicFetchSeq++;
      this.musicTracks = [];
      this.loading = true;
      this.loadingText = '正在加载…';
      this.items = [];
      this.rawItems = [];
      this.jfHasMore = false;
      this.jfLoadingMore = false;
    } else {
      if (this.jfLoadingMore || !this.jfHasMore) {
        return;
      }
      this.jfLoadingMore = true;
    }
    const seq = this.jfReqSeq;
    try {
      const start = reset ? 0 : this.items.length;
      const options = this.buildJfOptions(start);
      const list = await SourceManager.provider(src.type).list(src, this.currentPath, options);
      if (seq !== this.jfReqSeq) {
        return;
      }
      await SourceManager.persist();
      if (reset) {
        this.items = list;
      } else {
        this.items = this.items.concat(list);
      }
      this.jfHasMore = list.length >= this.jfPageSize;
      if (reset) {
        const mseq = this.musicFetchSeq;
        this.refreshMusicTracks(mseq);
      }
    } catch (err) {
      if (seq !== this.jfReqSeq) {
        return;
      }
      const e = err as Error;
      this.toast(e.message ? e.message : '加载失败');
      if (reset) {
        this.items = [];
        this.jfHasMore = false;
      }
    } finally {
      if (seq === this.jfReqSeq) {
        this.loading = false;
        this.loadingText = '';
        this.jfLoadingMore = false;
      }
    }
  }

  private async loadMoreJellyfin(): Promise<void> {
    await this.loadJellyfinList(false);
  }

  // ==================== 音乐目录头部 / 音频队列 ====================

  private isMusicBrowsePath(): boolean {
    return this.isJellyfinActive() && (this.currentPath.startsWith('album:')
      || this.currentPath.startsWith('artist:') || this.currentPath.startsWith('musiclib:'));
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

  private async refreshMusicTracks(seq: number): Promise<void> {
    const src = this.activeSource();
    if (!src || !this.isMusicBrowsePath()) {
      if (seq === this.musicFetchSeq) {
        this.musicTracks = [];
      }
      return;
    }
    const direct = this.audioItemsOf(this.items);
    if (direct.length > 0) {
      this.musicTracks = direct;
      return;
    }
    this.musicTracks = [];
    try {
      const provider = SourceManager.provider(src.type);
      const tracks = await provider.list(src, this.currentPath, { itemTypes: 'Audio' });
      if (seq !== this.musicFetchSeq) {
        return;
      }
      await SourceManager.persist();
      this.musicTracks = this.audioItemsOf(tracks);
    } catch (e) {
      if (seq === this.musicFetchSeq) {
        this.musicTracks = [];
      }
    }
  }

  private musicHeaderPoster(): string {
    for (const t of this.musicTracks) {
      if (t.poster !== undefined && t.poster.length > 0) {
        return t.poster;
      }
    }
    for (const it of this.items) {
      if (it.poster !== undefined && it.poster.length > 0) {
        return it.poster;
      }
    }
    return '';
  }

  private musicHeaderTitle(): string {
    if (this.currentLabel.length > 0 && this.currentLabel !== '/') {
      return this.currentLabel;
    }
    return '音乐';
  }

  private musicHeaderSubTitle(): string {
    const parts: string[] = [];
    if (this.currentPath.startsWith('artist:')) {
      parts.push('艺术家');
    } else if (this.currentPath.startsWith('musiclib:')) {
      parts.push('音乐库');
    } else if (this.currentPath.startsWith('album:')) {
      parts.push('专辑');
    }
    const tracks = this.musicTracks;
    if (tracks.length === 0) {
      return parts.join(' · ');
    }
    const first = tracks[0];
    if (first.subTitle !== undefined && first.subTitle.length > 0) {
      parts.push(first.subTitle);
    }
    parts.push(`${tracks.length} 首歌曲`);
    return parts.join(' · ');
  }

  private shuffledItems(list: MediaItem[]): MediaItem[] {
    const out = list.slice();
    for (let i = out.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      const tmp = out[i];
      out[i] = out[j];
      out[j] = tmp;
    }
    return out;
  }

  private async playMusicTracks(shuffle: boolean): Promise<void> {
    const src = this.activeSource();
    if (!src) {
      return;
    }
    const tracks = this.musicTracks.slice();
    if (tracks.length === 0) {
      this.toast('暂无可播放的曲目');
      return;
    }
    const playlist = shuffle ? this.shuffledItems(tracks) : tracks;
    const first = playlist[0];
    this.loading = true;
    this.loadingText = '正在准备播放…';
    try {
      const res = await SourceManager.provider(src.type).resolve(src, first);
      await SourceManager.persist();
      this.loading = false;
      this.loadingText = '';
      const params: PlayerParams = {
        resource: res,
        playlist: playlist,
        playlistIndex: 0,
        playlistTitle: this.currentLabel,
        poster: first.poster !== undefined ? first.poster : '',
        shuffle: shuffle,
        repeatMode: 'off'
      };
      router.pushUrl({ url: 'pages/PlayerPage', params: params });
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '播放失败');
    } finally {
      this.loading = false;
      this.loadingText = '';
    }
  }

  private audioPlaylistTitle(): string {
    if (this.isJellyfinHome()) {
      return '最近音乐';
    }
    if (this.currentLabel.length > 0 && this.currentLabel !== '/') {
      return this.currentLabel;
    }
    return '音乐';
  }

  private buildAudioPlayerParams(item: MediaItem, res: PlaybackResource): PlayerParams {
    let pool: MediaItem[] = this.items;
    if (this.isJellyfinHome()) {
      pool = this.homeAudio;
    } else if (this.currentPath === 'home:audio' && this.items.length === 0) {
      pool = this.homeAudio;
    }
    const visible = this.audioItemsOf(pool);
    let idx = -1;
    for (let i = 0; i < visible.length; i++) {
      if (visible[i].id === item.id && visible[i].path === item.path) {
        idx = i;
        break;
      }
    }
    if (idx >= 0) {
      return {
        resource: res,
        playlist: visible,
        playlistIndex: idx,
        playlistTitle: this.audioPlaylistTitle(),
        poster: item.poster !== undefined ? item.poster : '',
        shuffle: false,
        repeatMode: 'off'
      };
    }
    // 当前项不在可见音频列表（如其他货架/混合搜索）：放到队列开头
    const playlist: MediaItem[] = [item];
    for (const it of visible) {
      if (it.id !== item.id || it.path !== item.path) {
        playlist.push(it);
      }
    }
    return {
      resource: res,
      playlist: playlist,
      playlistIndex: 0,
      playlistTitle: this.audioPlaylistTitle(),
      poster: item.poster !== undefined ? item.poster : '',
      shuffle: false,
      repeatMode: 'off'
    };
  }

  private onJfSortTap(key: string): void {
    if (this.jfSortBy === key) {
      this.jfSortOrder = this.jfSortOrder === 'Ascending' ? 'Descending' : 'Ascending';
    } else {
      this.jfSortBy = key;
      if (key === 'DateCreated' || key === 'CommunityRating') {
        this.jfSortOrder = 'Descending';
      } else {
        this.jfSortOrder = 'Ascending';
      }
    }
    this.loadItems();
  }

  private onJfTypeTap(key: string): void {
    if (this.jfType === key) {
      return;
    }
    this.jfType = key;
    this.loadItems();
  }

  private async goBack(): Promise<void> {
    if (this.history.length <= 1) {
      return;
    }
    this.history.pop();
    const top = this.history[this.history.length - 1];
    this.currentPath = top.path;
    this.currentLabel = top.label;
    this.resetJfToolbar();
    this.resetClientFilter();
    await this.loadItems();
  }

  private async onItemTap(item: MediaItem): Promise<void> {
    if (item.isDir) {
      if (this.isJellyfinActive() && item.itemType === 'series') {
        // 剧集（Series）进入详情页，可选择季与单集
        this.openDetail(item);
        return;
      }
      this.history.push({ path: item.path, label: item.name });
      this.currentPath = item.path;
      this.currentLabel = item.name;
      this.resetJfToolbar();
      this.resetClientFilter();
      await this.loadItems();
      return;
    }
    const src = this.activeSource();
    if (!src) {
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
      this.loading = false;
      this.loadingText = '';
      const isAudioItem = !item.isDir && (item.itemType === 'audio' || item.mimeType === 'Audio');
      const params: PlayerParams = src.type === SourceType.JELLYFIN && isAudioItem
        ? this.buildAudioPlayerParams(item, res)
        : { resource: res };
      router.pushUrl({ url: 'pages/PlayerPage', params: params });
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '播放失败');
    } finally {
      this.loading = false;
      this.loadingText = '';
    }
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
      // 确保已通过 DOWNLOAD 模式获得 Download/<bundleName> 目录授权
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
          // Download 目录不可写时回退到应用沙箱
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
        msg = `已导入 ${toDownload} 个视频到 Download/${DownloadLibrary.bundleName()}`;
      }
      if (toSandbox > 0) {
        msg += `${msg.length > 0 ? '；' : ''}${toSandbox} 个保存到应用沙箱`;
      }
      if (failed > 0) {
        msg += `；${failed} 个失败`;
      }
      this.toast(msg);
      let local: SourceConfig | undefined = undefined;
      for (const s of this.sources) {
        if (s.type === SourceType.LOCAL) {
          local = s;
        }
      }
      if (local) {
        this.activeId = local.id;
        this.resetHistory();
        if (toDownload > 0) {
          this.history.push({ path: DOWNLOAD_PREFIX, label: 'Download 媒体库' });
          this.currentPath = DOWNLOAD_PREFIX;
          this.currentLabel = 'Download 媒体库';
          this.resetJfToolbar();
          this.resetClientFilter();
        }
        await this.loadItems();
      }
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '导入失败');
    }
  }

  private async submitAdd(): Promise<void> {
    const type = TYPE_VALUES[this.formTypeIndex];
    const url = this.formUrl.trim();
    const name = this.formName.trim();
    if (type === SourceType.WEBDAV || type === SourceType.JELLYFIN) {
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        this.toast('请填写以 http:// 或 https:// 开头的地址');
        return;
      }
    }
    const src: SourceConfig = {
      id: SourceManager.newId(),
      type: type,
      name: name.length > 0 ? name : TYPE_LABELS[this.formTypeIndex],
      url: url,
      username: this.formUser.trim(),
      password: this.formPass,
      token: '',
      userId: ''
    };
    await SourceManager.add(src);
    const list = await SourceManager.load();
    this.sources = list.slice();
    this.showAdd = false;
    this.formName = '';
    this.formUrl = '';
    this.formUser = '';
    this.formPass = '';
    this.activeId = src.id;
    this.resetHistory();
    await this.loadItems();
  }

  private removeSource(s: SourceConfig): void {
    if (s.type === SourceType.LOCAL) {
      this.toast('本机存储不可删除');
      return;
    }
    AlertDialog.show({
      title: '删除来源',
      message: `确定删除「${s.name}」吗？`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#FF6B6B',
        action: () => {
          this.doRemove(s);
        }
      }
    });
  }

  private async doRemove(s: SourceConfig): Promise<void> {
    await SourceManager.remove(s.id);
    const list = await SourceManager.load();
    this.sources = list.slice();
    if (this.activeId === s.id) {
      this.activeId = this.sources.length > 0 ? this.sources[0].id : '';
      this.resetHistory();
      await this.loadItems();
    }
  }

  @Builder
  MusicHeader() {
    Column() {
      Column() {
        Row() {
          if (this.musicHeaderPoster().length > 0) {
            ArtworkImage({
              source: this.activeSource(),
              sourceId: this.activeId,
              url: this.musicHeaderPoster(),
              widthV: 96,
              heightV: 96,
              radius: 12,
              fit: ImageFit.Cover,
              bgColor: '#21262D',
              marginRight: 14
            })
          } else {
            Stack() {
              Text(this.currentPath.startsWith('artist:') ? '🎤'
                : (this.currentPath.startsWith('musiclib:') ? '🎵' : '💿'))
                .fontSize(36)
            }
            .width(96)
            .height(96)
            .borderRadius(12)
            .backgroundColor('#21262D')
            .margin({ right: 14 })
            .alignContent(Alignment.Center)
          }
          Column() {
            Text(this.musicHeaderTitle())
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.musicHeaderSubTitle().length > 0) {
              Text(this.musicHeaderSubTitle())
                .fontSize(12)
                .fontColor('#9AA4B2')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 4 })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.musicTracks.length > 0) {
          Row() {
            Button('播放全部')
              .fontSize(13)
              .height(36)
              .backgroundColor(this.accent)
              .fontColor(this.onAccent)
              .layoutWeight(1)
              .onClick(() => {
                this.playMusicTracks(false);
              })
            Button('随机播放')
              .fontSize(13)
              .height(36)
              .backgroundColor('#21262D')
              .fontColor('#E6EDF3')
              .layoutWeight(1)
              .margin({ left: 10 })
              .onClick(() => {
                this.playMusicTracks(true);
              })
          }
          .width('100%')
          .margin({ top: 14 })
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor('#161B22')
      .borderRadius(14)
      .border({ width: 1, color: '#22FFFFFF' })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 2, bottom: 8 })
  }

  build() {
    Stack() {
      Column() {
        Row() {
          Column() {
            Text('L')
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.accent)
          }
          .width(40)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.accentSoft)
          .borderRadius(13)
          .border({ width: 1, color: this.accentDim })

          Column() {
            Text('流光播放器')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text('LUMEN PLAYER')
              .fontSize(10)
              .fontColor(Ui.TEXT_MUTED)
              .letterSpacing(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 10, right: 8 })

          Button('离线')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .height(34)
            .padding({ left: 10, right: 10 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(this.accent)
            .borderRadius(11)
            .border({ width: 1, color: Ui.BORDER })
            .margin({ right: 6 })
            .onClick(() => {
              router.pushUrl({ url: 'pages/OfflinePage' });
            })

          Button('设置')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .height(34)
            .padding({ left: 10, right: 10 })
            .backgroundColor(Ui.CHIP_BG)
            .fontColor(this.accent)
            .borderRadius(11)
            .border({ width: 1, color: Ui.BORDER })
            .margin({ right: 6 })
            .onClick(() => {
              router.pushUrl({ url: 'pages/SettingsPage' });
            })

          Button(this.showAdd ? '收起' : '＋ 来源')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .height(34)
            .padding({ left: 10, right: 10 })
            .backgroundColor(this.showAdd ? Ui.CHIP_BG : this.accent)
            .fontColor(this.showAdd ? this.accent : this.onAccent)
            .borderRadius(11)
            .border({ width: 1, color: this.showAdd ? Ui.BORDER : this.accent })
            .onClick(() => {
              this.showAdd = !this.showAdd;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 14, right: 14, top: 14, bottom: 12 })

        Scroll() {
          Row() {
            ForEach(this.sources, (s: SourceConfig) => {
              Text(s.name)
                .fontSize(13)
                .fontWeight(s.id === this.activeId ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(s.id === this.activeId ? this.onAccent : Ui.TEXT_SOFT)
                .backgroundColor(s.id === this.activeId ? this.accent : Ui.CHIP_BG)
                .border({ width: 1, color: s.id === this.activeId ? this.accent : Ui.BORDER_SOFT })
                .padding({ left: 16, right: 16, top: 9, bottom: 9 })
                .borderRadius(18)
                .margin({ right: 8 })
                .onClick(() => {
                  this.selectSource(s);
                })
                .gesture(LongPressGesture().onAction(() => {
                  this.removeSource(s);
                }))
            }, (s: SourceConfig) => s.id)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 8 })

        if (this.showAdd) {
          Column() {
            Column() {
              Row() {
                Column() {
                  Text('添加数据源')
                    .fontColor(Ui.TEXT)
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                  Text(TYPE_VALUES[this.formTypeIndex] === SourceType.JELLYFIN
                    ? '连接你的 Jellyfin 媒体服务器' : '连接 WebDAV 或局域网存储')
                    .fontColor(Ui.TEXT_MUTED)
                    .fontSize(12)
                    .margin({ top: 3 })
                }
                .alignItems(HorizontalAlign.Start)

                Blank()

                Text('关闭')
                  .fontColor(Ui.TEXT_MUTED)
                  .fontSize(14)
                  .padding({ left: 10, right: 4, top: 6, bottom: 6 })
                  .onClick(() => {
                    this.showAdd = false;
                  })
              }
              .width('100%')
              .margin({ bottom: 14 })

              Text('服务类型')
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .width('100%')
                .margin({ bottom: 6 })
              Row() {
                ForEach(TYPE_LABELS, (label: string, idx: number) => {
                  Text(label)
                    .fontSize(14)
                    .fontWeight(this.formTypeIndex === idx ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.formTypeIndex === idx ? this.onAccent : Ui.TEXT_SOFT)
                    .backgroundColor(this.formTypeIndex === idx ? this.accent : Ui.CHIP_BG)
                    .border({ width: 1, color: this.formTypeIndex === idx ? this.accent : Ui.BORDER_SOFT })
                    .textAlign(TextAlign.Center)
                    .height(42)
                    .layoutWeight(1)
                    .borderRadius(13)
                    .padding({ top: 11 })
                    .margin({ right: idx < TYPE_LABELS.length - 1 ? 8 : 0 })
                    .onClick(() => {
                      this.formTypeIndex = idx;
                    })
                }, (label: string) => label)
              }
              .width('100%')

              if (TYPE_VALUES[this.formTypeIndex] !== SourceType.SMB) {
                Text('名称（可选）')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ top: 14, bottom: 6 })
                TextInput({ placeholder: '例如：客厅 Jellyfin', text: this.formName })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(48)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formName = v;
                  })

                Text('服务器地址')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ top: 14, bottom: 6 })
                TextInput({
                  placeholder: TYPE_VALUES[this.formTypeIndex] === SourceType.JELLYFIN
                    ? 'http://192.168.1.10:8096' : 'http://192.168.1.10:5005/dav',
                  text: this.formUrl
                })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(48)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formUrl = v;
                  })

                Text('用户名')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ top: 14, bottom: 6 })
                TextInput({ placeholder: '输入账号', text: this.formUser })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(48)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formUser = v;
                  })

                Text('密码')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ top: 14, bottom: 6 })
                TextInput({ placeholder: '输入密码', text: this.formPass })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(48)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .type(InputType.Password)
                  .onChange((v: string) => {
                    this.formPass = v;
                  })
              } else {
                Text('SMB 数据源将在下一阶段开放（当前版本为架构预留）。')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .margin({ top: 12 })
              }

              Button('保存并连接')
                .width('100%')
                .height(48)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .margin({ top: 18 })
                .backgroundColor(this.accent)
                .fontColor(this.onAccent)
                .border({ width: 1, color: this.accent })
                .borderRadius(14)
                .onClick(() => {
                  this.submitAdd();
                })
            }
            .width('100%')
            .padding(18)
            .backgroundColor(Ui.SURFACE)
            .borderRadius(18)
            .border({ width: 1, color: Ui.BORDER })
            .shadow({ radius: 24, color: '#55000000', offsetX: 0, offsetY: 10 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 10 })
        }

        Row() {
          if (this.history.length > 1) {
            Text('‹ 上级')
              .fontSize(14)
              .fontColor(this.accent)
              .onClick(() => {
                this.goBack();
              })
              .margin({ right: 12 })
          }
          Text(this.currentLabel)
            .fontSize(13)
            .fontColor('#8B949E')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('刷新')
            .fontSize(14)
            .fontColor(this.accent)
            .onClick(() => {
              this.onRefreshTap();
            })
            .margin({ left: 12 })
          if (this.isLocalActive()) {
            Text('导入视频')
              .fontSize(14)
              .fontColor(this.accent)
              .onClick(() => {
                this.importLocal();
              })
              .margin({ left: 12 })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 6 })

        if (this.showSearchBar()) {
          Row() {
            TextInput({
              placeholder: this.isJellyfinActive() ? '搜索电影 / 剧集 / 音乐' : '搜索媒体库',
              text: this.searchText
            })
              .fontSize(14)
              .fontColor(Ui.TEXT)
              .placeholderColor(Ui.TEXT_FAINT)
              .caretColor(this.accent)
              .backgroundColor(Ui.SURFACE_INPUT)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(12)
              .padding({ left: 14, right: 14 })
              .layoutWeight(1)
              .height(44)
              .onChange((v: string) => {
                this.searchText = v;
              })
              .onSubmit(() => {
                this.doSearch();
              })
            Button('搜索')
              .fontSize(13)
              .height(44)
              .width(64)
              .margin({ left: 8 })
              .fontColor(this.accent)
              .backgroundColor(Ui.CHIP_BG)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(12)
              .onClick(() => {
                this.doSearch();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })

          if (this.currentPath.length === 0) {
            Row() {
              Text('★ 我的收藏')
                .fontSize(13)
                .fontColor('#F0B429')
                .backgroundColor('#1C2128')
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(14)
                .onClick(() => {
                  this.openVirtual('home:favorites', '我的收藏');
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 8 })
          }
        }

        if (this.showJellyfinToolbar()) {
          Column() {
            Scroll() {
              Row() {
                ForEach(JF_SORT_OPTIONS, (opt: JfSortOption) => {
                  Text(this.jfSortBy === opt.key
                    ? `${opt.label} ${this.jfSortOrder === 'Ascending' ? '↑' : '↓'}` : opt.label)
                    .fontSize(12)
                    .fontColor(this.jfSortBy === opt.key ? this.onAccent : Ui.TEXT_SOFT)
                    .backgroundColor(this.jfSortBy === opt.key ? this.accent : Ui.CHIP_BG)
                    .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                    .borderRadius(12)
                    .margin({ right: 6 })
                    .onClick(() => {
                      this.onJfSortTap(opt.key);
                    })
                }, (opt: JfSortOption) => `${opt.key}_${this.jfSortBy === opt.key ? 1 : 0}_${this.jfSortOrder}`)
              }
              .padding({ left: 16, right: 16 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            if (this.jfTypeOptions().length > 0) {
              Scroll() {
                Row() {
                  ForEach(this.jfTypeOptions(), (opt: JfTypeOption) => {
                    Text(opt.label)
                      .fontSize(12)
                      .fontColor(this.jfType === opt.key ? this.onAccent : Ui.TEXT_SOFT)
                      .backgroundColor(this.jfType === opt.key ? this.accent : Ui.CHIP_BG)
                      .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                      .borderRadius(12)
                      .margin({ right: 6 })
                      .onClick(() => {
                        this.onJfTypeTap(opt.key);
                      })
                  }, (opt: JfTypeOption) => `${opt.key}_${this.jfType === opt.key ? 1 : 0}`)
                }
                .padding({ left: 16, right: 16 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
              .margin({ top: 6 })
            }
          }
          .width('100%')
          .padding({ top: 2, bottom: 8 })
          .alignItems(HorizontalAlign.Start)
        }

        if (this.showViewToggle()) {
          Row() {
            Row() {
              Text('列表')
                .fontSize(12)
                .fontColor(this.viewMode === 'list' ? this.onAccent : Ui.TEXT_SOFT)
                .backgroundColor(this.viewMode === 'list' ? this.accent : Ui.CHIP_BG)
                .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                .borderRadius(12)
                .onClick(() => {
                  this.setViewMode('list');
                })
              Text('海报墙')
                .fontSize(12)
                .fontColor(this.viewMode === 'grid' ? this.onAccent : Ui.TEXT_SOFT)
                .backgroundColor(this.viewMode === 'grid' ? this.accent : Ui.CHIP_BG)
                .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                .borderRadius(12)
                .onClick(() => {
                  this.setViewMode('grid');
                })
            }
            .backgroundColor(Ui.SURFACE_INPUT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(12)

            Blank()

            if (!this.loading && this.items.length > 0) {
              Text(`${this.items.length} 项`)
                .fontSize(12)
                .fontColor('#6E7681')
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 2, bottom: 6 })
          .alignItems(VerticalAlign.Center)
        }

        if (this.showClientToolbar()) {
          Column() {
            Scroll() {
              Row() {
                ForEach(CLIENT_SORT_OPTIONS, (opt: ClientSortOption) => {
                  Text(this.clientSortKey === opt.key
                    ? `${opt.label} ${this.clientSortOrder === 'asc' ? '↑' : '↓'}` : opt.label)
                    .fontSize(12)
                    .fontColor(this.clientSortKey === opt.key ? this.onAccent : Ui.TEXT_SOFT)
                    .backgroundColor(this.clientSortKey === opt.key ? this.accent : Ui.CHIP_BG)
                    .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                    .borderRadius(12)
                    .margin({ right: 6 })
                    .onClick(() => {
                      this.onClientSortTap(opt.key);
                    })
                }, (opt: ClientSortOption) => `${opt.key}_${this.clientSortKey === opt.key ? 1 : 0}_${this.clientSortOrder}`)
              }
              .padding({ left: 16, right: 16 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            Scroll() {
              Row() {
                ForEach(CLIENT_TYPE_OPTIONS, (opt: ClientTypeOption) => {
                  Text(opt.label)
                    .fontSize(12)
                    .fontColor(this.clientType === opt.key ? this.onAccent : Ui.TEXT_SOFT)
                    .backgroundColor(this.clientType === opt.key ? this.accent : Ui.CHIP_BG)
                    .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                    .borderRadius(12)
                    .margin({ right: 6 })
                    .onClick(() => {
                      this.onClientTypeTap(opt.key);
                    })
                }, (opt: ClientTypeOption) => `${opt.key}_${this.clientType === opt.key ? 1 : 0}`)
              }
              .padding({ left: 16, right: 16 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
            .margin({ top: 6 })
          }
          .width('100%')
          .padding({ top: 2, bottom: 8 })
          .alignItems(HorizontalAlign.Start)
        }

        if (this.isMusicBrowsePath() && !this.loading) {
          this.MusicHeader()
        }

        if (this.isJellyfinHome()) {
          if (this.homeError.length > 0) {
            Column() {
              Text('⚠️').fontSize(36)
              Text(this.homeError)
                .fontSize(14)
                .fontColor('#FF8080')
                .textAlign(TextAlign.Center)
                .margin({ top: 12, left: 24, right: 24 })
              Text('请检查网络或来源账号密码后重试')
                .fontSize(12)
                .fontColor('#8B949E')
                .margin({ top: 6 })
              Button('重试')
                .fontSize(14)
                .height(36)
                .margin({ top: 16 })
                .backgroundColor('#1C2128')
                .fontColor('#4CC4FF')
                .onClick(() => {
                  this.loadItems();
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            Scroll() {
              Column() {
                HomeShelf({
                  title: '继续观看',
                  showProgress: true,
                  items: this.homeResume,
                  onPick: (item: MediaItem): void => {
                    this.onItemTap(item);
                  },
                  onHold: (item: MediaItem): void => {
                    this.onItemLongPress(item);
                  }
                })
                HomeShelf({
                  title: '下一集',
                  showProgress: false,
                  items: this.homeNextUp,
                  onPick: (item: MediaItem): void => {
                    this.onItemTap(item);
                  },
                  onHold: (item: MediaItem): void => {
                    this.onItemLongPress(item);
                  }
                })
                HomeShelf({
                  title: '最近添加',
                  showProgress: false,
                  items: this.homeLatest,
                  onPick: (item: MediaItem): void => {
                    this.onItemTap(item);
                  },
                  onHold: (item: MediaItem): void => {
                    this.onItemLongPress(item);
                  }
                })
                if (this.homeAudio.length > 0) {
                  HomeShelf({
                    title: '最近音乐',
                    unit: '首',
                    showProgress: false,
                    items: this.homeAudio,
                    onPick: (item: MediaItem): void => {
                      this.onItemTap(item);
                    },
                    onHold: (item: MediaItem): void => {
                      this.onItemLongPress(item);
                    }
                  })
                }
                Column() {
                  Column() {
                    Row() {
                      Text('我的媒体库')
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor('#E6EDF3')
                      Blank()
                      Text('查看全部 ›')
                        .fontSize(13)
                        .fontColor('#4CC4FF')
                    }
                    .width('100%')
                    Text('电影 · 剧集 · 文件夹')
                      .fontSize(12)
                      .fontColor('#8B949E')
                      .margin({ top: 4 })
                      .width('100%')
                  }
                  .width('100%')
                  .padding(16)
                  .backgroundColor('#161B22')
                  .borderRadius(12)
                  .onClick(() => {
                    this.openVirtual('libraries', '我的媒体库');
                  })
                }
                .width('100%')
                .padding({ left: 16, right: 16 })
              }
              .width('100%')
              .padding({ top: 4, bottom: 24 })
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .align(Alignment.Top)
          }
        } else if (!this.loading && this.items.length === 0) {
          if (this.rawItems.length > 0) {
            Column() {
              Text('🔍').fontSize(36)
              Text('没有符合筛选条件的内容')
                .fontSize(14)
                .fontColor('#8B949E')
                .margin({ top: 12 })
              Button('清除筛选')
                .fontSize(13)
                .height(32)
                .margin({ top: 14 })
                .backgroundColor('#1C2128')
                .fontColor('#4CC4FF')
                .onClick(() => {
                  this.onClientTypeTap('');
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            Column() {
              Text('📼').fontSize(40)
              Text(this.emptyText())
                .fontSize(14)
                .fontColor('#8B949E')
                .margin({ top: 12 })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
        } else if (this.viewMode === ViewPrefs.GRID) {
          PosterGrid({
            items: this.items,
            sourceId: this.activeId,
            source: this.activeSource(),
            isJellyfin: this.isJellyfinActive(),
            hasMore: this.jfHasMore,
            loadingMore: this.jfLoadingMore,
            subTextOf: (item: MediaItem): string => this.itemSubText(item),
            onPick: (item: MediaItem): void => {
              this.onItemTap(item);
            },
            onHold: (item: MediaItem): void => {
              this.onItemLongPress(item);
            },
            onLoadMore: (): void => {
              this.loadMoreJellyfin();
            }
          })
        } else {
          List({ space: 2 }) {
            ForEach(this.items, (item: MediaItem) => {
              ListItem() {
                Row() {
                  if (item.poster !== undefined && item.poster.length > 0) {
                    ArtworkImage({
                      source: this.activeSource(),
                      sourceId: this.activeId,
                      url: this.posterUrl(item),
                      widthV: 46,
                      heightV: 64,
                      radius: 6,
                      fit: ImageFit.Cover,
                      bgColor: '#1C2128',
                      marginRight: 12
                    })
                  } else {
                    Text(item.itemType === 'audio' ? '🎵'
                      : (item.itemType === 'album' ? '💿'
                        : (item.itemType === 'artist' ? '🎤' : (item.isDir ? '📁' : '🎬'))))
                      .fontSize(20)
                      .width(30)
                  }
                  Column() {
                    Text(item.name)
                      .fontSize(15)
                      .fontColor('#E6EDF3')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.itemSubText(item))
                      .fontSize(12)
                      .fontColor('#8B949E')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 2 })
                    if (item.playedPercent !== undefined && item.playedPercent > 0) {
                      Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
                        .width('100%')
                        .height(3)
                        .color('#4CC4FF')
                        .backgroundColor('#30363D')
                        .margin({ top: 4 })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (item.favorite === true) {
                    Text('★')
                      .fontSize(16)
                      .fontColor('#F0B429')
                      .margin({ left: 6 })
                  }

                  if (item.isDir) {
                    Text('›')
                      .fontSize(20)
                      .fontColor('#8B949E')
                      .margin({ left: 8 })
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                .onClick(() => {
                  this.onItemTap(item);
                })
                .gesture(LongPressGesture().onAction(() => {
                  this.onItemLongPress(item);
                }))
              }
            }, (item: MediaItem) => `${item.path}_${item.isDir}_${item.playedPercent ? item.playedPercent : 0}_${item.favorite ? 1 : 0}`)
            if (this.isJellyfinActive()) {
              ListItem() {
                Column() {
                  Text(`已加载 ${this.items.length} 项`)
                    .fontSize(12)
                    .fontColor('#6E7681')
                  if (this.jfHasMore) {
                    Button(this.jfLoadingMore ? '加载中…' : '加载更多')
                      .fontSize(13)
                      .height(32)
                      .margin({ top: 8 })
                      .backgroundColor('#1C2128')
                      .fontColor('#4CC4FF')
                      .enabled(!this.jfLoadingMore)
                      .onClick(() => {
                        this.loadMoreJellyfin();
                      })
                  }
                }
                .width('100%')
                .padding({ top: 10, bottom: 28 })
                .alignItems(HorizontalAlign.Center)
              }
            }
          }
          .width('100%')
          .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0A0E14')
      .linearGradient({
        angle: 180,
        colors: [['#111C27', 0], ['#0A0E14', 0.24], ['#0A0E14', 1]]
      })

      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(48)
            .height(48)
            .color(this.accent)
          Text(this.loadingText)
            .fontSize(14)
            .fontColor(Ui.TEXT_SOFT)
            .margin({ top: 12 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(Ui.OVERLAY)
      }
    }
    .width('100%')
    .height('100%')
  }
}

@Component
struct HomeShelf {
  @Prop title: string = '';
  @Prop unit: string = '部';
  @Prop showProgress: boolean = false;
  @Prop items: MediaItem[] = [];
  onPick: (item: MediaItem) => void = (item: MediaItem) => {
  };
  onHold: (item: MediaItem) => void = (item: MediaItem) => {
  };

  build() {
    Column() {
      Row() {
        Text(this.title)
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E6EDF3')
        Blank()
        Text(`${this.items.length} ${this.unit}`)
          .fontSize(12)
          .fontColor('#6E7681')
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })

      if (this.items.length === 0) {
        Text('暂无内容')
          .fontSize(13)
          .fontColor('#6E7681')
          .padding({ left: 16, bottom: 6 })
      } else {
        List({ space: 12 }) {
          ForEach(this.items, (item: MediaItem) => {
            ListItem() {
              Column() {
                Stack({ alignContent: Alignment.BottomStart }) {
                  if (item.poster !== undefined && item.poster.length > 0) {
                    Image(item.poster)
                      .width(124)
                      .height(186)
                      .objectFit(ImageFit.Cover)
                      .borderRadius(8)
                      .backgroundColor('#1C2128')
                  } else {
                    Column() {
                      Text(item.itemType === 'series' ? '📺'
                        : (item.itemType === 'audio' ? '🎵'
                          : (item.itemType === 'album' ? '💿' : '🎬')))
                        .fontSize(30)
                    }
                    .width(124)
                    .height(186)
                    .justifyContent(FlexAlign.Center)
                    .backgroundColor('#1C2128')
                    .borderRadius(8)
                  }
                  if (this.showProgress && item.playedPercent !== undefined && item.playedPercent > 0) {
                    Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
                      .width(116)
                      .height(4)
                      .color('#4CC4FF')
                      .backgroundColor('#30363D')
                      .margin({ left: 4, bottom: 4 })
                  }
                  if (item.favorite === true) {
                    Text('★')
                      .fontSize(14)
                      .fontColor('#F0B429')
                      .backgroundColor('#99000000')
                      .borderRadius(10)
                      .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                      .position({ right: 6, top: 6 })
                  }
                }
                .width(124)
                .height(186)

                Text(item.name)
                  .fontSize(13)
                  .fontColor('#E6EDF3')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(124)
                  .margin({ top: 6 })
                Text(shelfCardSubText(item))
                  .fontSize(11)
                  .fontColor('#8B949E')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(124)
                  .margin({ top: 2 })
              }
              .width(124)
              .alignItems(HorizontalAlign.Start)
              .onClick(() => {
                this.onPick(item);
              })
              .gesture(LongPressGesture().onAction(() => {
                this.onHold(item);
              }))
            }
          }, (item: MediaItem) => `${item.id}_${item.playedPercent !== undefined ? item.playedPercent : 0}_${item.favorite === true ? 1 : 0}`)
        }
        .listDirection(Axis.Horizontal)
        .width('100%')
        .height(234)
        .padding({ left: 16, right: 16 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ bottom: 14 })
  }
}
