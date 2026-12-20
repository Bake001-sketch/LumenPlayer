import { router, promptAction } from '@kit.ArkUI';
import {
  MediaItem,
  MediaPerson,
  MediaProvider,
  MediaVersion,
  PlaybackResource,
  SourceConfig,
  SourceType,
  formatDuration,
  formatSize
} from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';
import { OfflineManager } from '../datasource/offline/OfflineManager';
import { OfflineStore } from '../datasource/offline/OfflineStore';
import { ArtworkImage } from '../components/ArtworkImage';
import { MediaPosterCard, PersonAvatarCard } from '../components/DetailSections';

interface PlayerParams {
  resource: PlaybackResource;
  queue?: MediaItem[];
}

interface DetailParams {
  sourceId: string;
  itemId: string;
  preview?: MediaItem;
}

interface DetailInfoRow {
  label: string;
  value: string;
}

function emptyMediaItem(): MediaItem {
  return {
    id: '',
    name: '',
    path: '',
    isDir: false,
    size: 0,
    mimeType: '',
    modified: 0
  };
}

@Entry
@Component
struct ItemDetailPage {
  @State detail: MediaItem = emptyMediaItem();
  @State hasDetail: boolean = false;
  @State loading: boolean = true;
  @State errorMsg: string = '';
  @State favorite: boolean = false;
  @State favBusy: boolean = false;
  @State playing: boolean = false;
  @State seasons: MediaItem[] = [];
  @State episodes: MediaItem[] = [];
  @State selectedSeasonId: string = '';
  @State episodesLoading: boolean = false;
  @State similarItems: MediaItem[] = [];
  @State similarLoading: boolean = false;
  @State collectionItems: MediaItem[] = [];
  @State collectionLoading: boolean = false;
  @State offlineStatus: string = '';
  @State offlineProgress: number = 0;
  @State offlineError: string = '';
  @State selectedVersionId: string = '';
  private sourceId: string = '';
  private itemId: string = '';
  private source: SourceConfig | undefined = undefined;
  private pageShown: boolean = false;
  /** 递增加载令牌：切换条目/离开页面后忽略过期的异步结果 */
  private loadToken: number = 0;
  private episodesToken: number = 0;
  private offlineTimer: number = -1;
  private offlineRefreshing: boolean = false;

  onPageShow(): void {
    if (!this.pageShown) {
      this.pageShown = true;
      return;
    }
    // 从播放页返回后刷新收藏/观看进度
    if (this.sourceId.length > 0 && this.itemId.length > 0) {
      this.loadDetail();
    }
  }

  aboutToAppear(): void {
    const params = router.getParams() as DetailParams;
    if (!params || !params.sourceId || !params.itemId) {
      this.errorMsg = '缺少条目参数';
      this.loading = false;
      return;
    }
    this.sourceId = params.sourceId;
    this.itemId = params.itemId;
    if (params.preview) {
      this.detail = params.preview;
      this.favorite = params.preview.favorite === true;
      this.hasDetail = true;
      this.syncSelectedVersion(false);
    }
    this.loadDetail();
    if (this.offlineTimer < 0) {
      this.offlineTimer = setInterval(() => {
        this.refreshOfflineStatus();
      }, 500);
    }
  }

  aboutToDisappear(): void {
    this.loadToken++;
    if (this.offlineTimer >= 0) {
      clearInterval(this.offlineTimer);
      this.offlineTimer = -1;
    }
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  private async refreshOfflineStatus(): Promise<void> {
    const src = this.source;
    if (!src || !this.hasDetail || src.type === SourceType.LOCAL) {
      if (this.offlineStatus.length > 0) {
        this.offlineStatus = '';
        this.offlineProgress = 0;
        this.offlineError = '';
      }
      return;
    }
    if (this.offlineRefreshing) {
      return;
    }
    this.offlineRefreshing = true;
    try {
      await OfflineStore.load();
      const entry = OfflineStore.get(src.id, this.detail.id);
      if (!entry) {
        if (this.offlineStatus.length > 0) {
          this.offlineStatus = '';
          this.offlineProgress = 0;
          this.offlineError = '';
        }
        return;
      }
      if (entry.status === 'done' && !OfflineStore.isDone(src.id, this.detail.id)) {
        this.offlineStatus = 'failed';
        this.offlineProgress = 0;
        this.offlineError = '离线文件缺失或损坏';
        return;
      }
      this.offlineStatus = entry.status;
      this.offlineProgress = entry.progress;
      this.offlineError = entry.error !== undefined ? entry.error : '';
    } catch (e) {
      // 忽略轮询异常
    } finally {
      this.offlineRefreshing = false;
    }
  }

  private isOfflineEligible(): boolean {
    const src = this.source;
    if (!src || !this.hasDetail || src.type === SourceType.LOCAL) {
      return false;
    }
    if (this.detail.isDir) {
      return false;
    }
    const t = this.detail.itemType !== undefined ? this.detail.itemType : '';
    if (t === 'series' || t === 'season' || t === 'folder' || t === 'library' ||
      t === 'album' || t === 'artist') {
      return false;
    }
    return true;
  }

  private offlineButtonLabel(): string {
    if (this.offlineStatus === 'done') {
      return '✓ 已下载 · 查看离线内容';
    }
    if (this.offlineStatus === 'downloading') {
      return this.offlineProgress > 0 ? `下载中 ${this.offlineProgress}%` : '下载中…';
    }
    if (this.offlineStatus === 'pending') {
      return '排队中…';
    }
    if (this.offlineStatus === 'failed') {
      return '↻ 重试下载';
    }
    return '⬇ 下载到离线';
  }

  private offlineButtonColor(): string {
    if (this.offlineStatus === 'done') {
      return '#4CC4FF';
    }
    if (this.offlineStatus === 'failed') {
      return '#FF8080';
    }
    return '#C9D1D9';
  }

  private async onOfflineAction(): Promise<void> {
    const src = this.source;
    if (!src) {
      return;
    }
    if (this.offlineStatus === 'done') {
      router.pushUrl({ url: 'pages/OfflinePage' });
      return;
    }
    if (this.offlineStatus === 'downloading' || this.offlineStatus === 'pending') {
      this.toast('正在离线下载…');
      return;
    }
    try {
      await OfflineManager.startDownload(src, this.detail);
      this.toast('已加入离线下载');
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '离线下载失败');
    }
    await this.refreshOfflineStatus();
  }

  private async loadDetail(): Promise<void> {
    const token = ++this.loadToken;
    this.loading = true;
    this.errorMsg = '';
    try {
      const list = await SourceManager.load();
      if (token !== this.loadToken) {
        return;
      }
      let src: SourceConfig | undefined = undefined;
      for (const s of list) {
        if (s.id === this.sourceId) {
          src = s;
        }
      }
      if (!src) {
        throw new Error('未找到对应的数据源');
      }
      this.source = src;
      const provider = SourceManager.provider(src.type);
      // 相似推荐与主详情并行加载，失败/不支持不影响主体
      this.loadSimilar(token, src, provider);
      if (provider.getItem) {
        const d = await provider.getItem(src, this.itemId);
        if (token !== this.loadToken) {
          return;
        }
        this.detail = d;
        this.favorite = d.favorite === true;
        this.hasDetail = true;
        this.syncSelectedVersion(true);
      } else if (!this.hasDetail) {
        throw new Error('当前数据源不支持查看详情');
      }
      await SourceManager.persist();
      if (token !== this.loadToken) {
        return;
      }

      if (this.hasDetail && this.isCollectionDetail(this.detail)) {
        this.loadCollection(token, src, provider, this.detail.id);
      } else {
        this.collectionItems = [];
        this.collectionLoading = false;
      }

      if (this.hasDetail && this.detail.itemType === 'series') {
        const rawSeasons = await provider.list(src, `seasons:${this.detail.id}`);
        if (token !== this.loadToken) {
          return;
        }
        rawSeasons.sort((a: MediaItem, b: MediaItem) => {
          const sa = a.seasonNumber !== undefined ? a.seasonNumber : 0;
          const sb = b.seasonNumber !== undefined ? b.seasonNumber : 0;
          return sa - sb;
        });
        this.seasons = rawSeasons;
        let target: MediaItem | undefined = undefined;
        // 刷新时尽量保持当前选中的季
        for (const s of rawSeasons) {
          if (s.id === this.selectedSeasonId) {
            target = s;
            break;
          }
        }
        if (!target) {
          for (const s of rawSeasons) {
            if (s.seasonNumber !== undefined && s.seasonNumber > 0) {
              target = s;
              break;
            }
          }
        }
        if (!target && rawSeasons.length > 0) {
          target = rawSeasons[0];
        }
        if (target) {
          this.selectedSeasonId = target.id;
          await this.loadEpisodes(target.id);
        } else {
          this.episodes = [];
        }
      }
    } catch (err) {
      if (token !== this.loadToken) {
        return;
      }
      const e = err as Error;
      this.errorMsg = e.message ? e.message : '加载详情失败';
      if (!this.hasDetail) {
        this.toast(this.errorMsg);
      }
    } finally {
      if (token === this.loadToken) {
        this.loading = false;
        this.refreshOfflineStatus();
      }
    }
  }

  /** 异步加载相似推荐（过期/失败忽略，不阻塞主体） */
  private async loadSimilar(token: number, src: SourceConfig, provider: MediaProvider): Promise<void> {
    if (!provider.getSimilar) {
      this.similarItems = [];
      this.similarLoading = false;
      return;
    }
    this.similarLoading = true;
    try {
      const items = await provider.getSimilar(src, this.itemId);
      if (token !== this.loadToken) {
        return;
      }
      this.similarItems = items;
    } catch (e) {
      if (token === this.loadToken) {
        this.similarItems = [];
      }
    } finally {
      if (token === this.loadToken) {
        this.similarLoading = false;
      }
    }
  }

  /** 异步加载合集/BoxSet 子项（过期/失败忽略） */
  private async loadCollection(token: number, src: SourceConfig, provider: MediaProvider, parentId: string): Promise<void> {
    if (!provider.getChildren && !provider.list) {
      this.collectionItems = [];
      this.collectionLoading = false;
      return;
    }
    this.collectionLoading = true;
    this.collectionItems = [];
    try {
      let items: MediaItem[] = [];
      if (provider.getChildren) {
        items = await provider.getChildren(src, parentId);
      } else {
        items = await provider.list(src, parentId);
      }
      if (token !== this.loadToken) {
        return;
      }
      this.collectionItems = items;
    } catch (e) {
      if (token === this.loadToken) {
        this.collectionItems = [];
      }
    } finally {
      if (token === this.loadToken) {
        this.collectionLoading = false;
      }
    }
  }

  private isCollectionDetail(item: MediaItem): boolean {
    const t = item.itemType !== undefined ? item.itemType.toLowerCase() : '';
    return t === 'boxset' || t === 'collection' ||
      (item.collectionId !== undefined && item.collectionId.length > 0);
  }

  /** 覆盖当前页打开另一个条目的详情（相似推荐 / 合集内容点击） */
  private openRelated(itemId: string): void {
    if (itemId.length === 0 || itemId === this.itemId) {
      return;
    }
    this.itemId = itemId;
    this.episodesToken++;
    this.detail = emptyMediaItem();
    this.hasDetail = false;
    this.favorite = false;
    this.seasons = [];
    this.episodes = [];
    this.selectedSeasonId = '';
    this.episodesLoading = false;
    this.similarItems = [];
    this.similarLoading = false;
    this.collectionItems = [];
    this.collectionLoading = false;
    this.errorMsg = '';
    this.selectedVersionId = '';
    this.loadDetail();
  }

  private versionList(): MediaVersion[] {
    const list = this.detail.versions;
    return list !== undefined ? list : [];
  }

  /** 让已选版本与当前条目的版本列表保持一致：优先保留原选择，否则回退第一个 */
  private syncSelectedVersion(keepCurrent: boolean): void {
    const list = this.versionList();
    if (list.length === 0) {
      this.selectedVersionId = '';
      return;
    }
    if (keepCurrent && this.selectedVersionId.length > 0) {
      for (const v of list) {
        if (v.id === this.selectedVersionId) {
          return;
        }
      }
    }
    this.selectedVersionId = list[0].id;
  }

  private selectVersion(version: MediaVersion): void {
    if (this.selectedVersionId === version.id) {
      return;
    }
    this.selectedVersionId = version.id;
  }

  /** 将详情页选择的版本写入待播放条目（仅当该条目确实包含对应版本） */
  private applySelectedVersion(item: MediaItem): void {
    if (this.selectedVersionId.length === 0) {
      return;
    }
    const versions = item.versions;
    if (versions === undefined || versions.length <= 1) {
      return;
    }
    for (const v of versions) {
      if (v.id === this.selectedVersionId) {
        item.selectedVersionId = this.selectedVersionId;
        return;
      }
    }
  }

  private async loadEpisodes(seasonId: string): Promise<void> {
    const src = this.source;
    if (!src) {
      return;
    }
    const token = ++this.episodesToken;
    this.episodesLoading = true;
    try {
      const provider = SourceManager.provider(src.type);
      const eps = await provider.list(src, `episodes:${this.detail.id}:${seasonId}`);
      if (token !== this.episodesToken) {
        return;
      }
      eps.sort((a: MediaItem, b: MediaItem) => {
        const ea = a.episodeNumber !== undefined ? a.episodeNumber : 0;
        const eb = b.episodeNumber !== undefined ? b.episodeNumber : 0;
        return ea - eb;
      });
      this.episodes = eps;
      await SourceManager.persist();
    } catch (err) {
      if (token !== this.episodesToken) {
        return;
      }
      const e = err as Error;
      this.toast(e.message ? e.message : '加载剧集失败');
      this.episodes = [];
    } finally {
      if (token === this.episodesToken) {
        this.episodesLoading = false;
      }
    }
  }

  private async selectSeason(seasonId: string): Promise<void> {
    if (seasonId === this.selectedSeasonId) {
      return;
    }
    this.selectedSeasonId = seasonId;
    this.episodes = [];
    await this.loadEpisodes(seasonId);
  }

  private async toggleFavorite(): Promise<void> {
    const src = this.source;
    if (!src || !this.hasDetail || this.favBusy) {
      return;
    }
    const provider = SourceManager.provider(src.type);
    if (!provider.toggleFavorite) {
      this.toast('当前数据源不支持收藏');
      return;
    }
    this.favBusy = true;
    try {
      const next = await provider.toggleFavorite(src, this.detail.id, this.favorite);
      this.favorite = next;
      await SourceManager.persist();
      this.toast(next ? '已加入收藏' : '已取消收藏');
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '收藏操作失败');
    } finally {
      this.favBusy = false;
    }
  }

  /** 当前季中位于指定集之后的剩余剧集（顺序与界面一致） */
  private episodesAfter(item: MediaItem): MediaItem[] {
    const out: MediaItem[] = [];
    let found = false;
    for (const ep of this.episodes) {
      if (found) {
        out.push(ep);
      } else if (ep.id === item.id) {
        found = true;
      }
    }
    return out;
  }

  private async playItem(item: MediaItem, queue?: MediaItem[]): Promise<void> {
    const src = this.source;
    if (!src) {
      this.toast('数据源未就绪');
      return;
    }
    if (this.playing) {
      return;
    }
    this.playing = true;
    try {
      this.applySelectedVersion(item);
      const provider = SourceManager.provider(src.type);
      const offline = await OfflineManager.tryOfflineResource(src, item);
      const resolved: PlaybackResource = offline !== null ? offline : await provider.resolve(src, item);
      if (offline === null) {
        await SourceManager.persist();
      }
      const sub = resolved.subTitle !== undefined && resolved.subTitle.length > 0
        ? resolved.subTitle
        : (item.subTitle !== undefined ? item.subTitle : '');
      const res: PlaybackResource = {
        kind: resolved.kind,
        url: resolved.url,
        headers: resolved.headers,
        title: resolved.title.length > 0 ? resolved.title : item.name,
        subTitle: sub,
        startPositionMs: resolved.startPositionMs !== undefined
          ? resolved.startPositionMs
          : (item.resumeMs !== undefined ? item.resumeMs : 0),
        sourceId: resolved.sourceId !== undefined ? resolved.sourceId : src.id,
        itemId: resolved.itemId !== undefined ? resolved.itemId : item.id
      };
      // 透传播放器所需元数据（自动下一集 / 音频态），保持原有字段逻辑不变
      const itemType = resolved.itemType !== undefined ? resolved.itemType : item.itemType;
      if (itemType !== undefined) {
        res.itemType = itemType;
      }
      const seriesId = resolved.seriesId !== undefined ? resolved.seriesId : item.seriesId;
      if (seriesId !== undefined) {
        res.seriesId = seriesId;
      }
      const seriesName = resolved.seriesName !== undefined ? resolved.seriesName : item.seriesName;
      if (seriesName !== undefined) {
        res.seriesName = seriesName;
      }
      const seasonNumber = resolved.seasonNumber !== undefined ? resolved.seasonNumber : item.seasonNumber;
      if (seasonNumber !== undefined) {
        res.seasonNumber = seasonNumber;
      }
      const episodeNumber = resolved.episodeNumber !== undefined ? resolved.episodeNumber : item.episodeNumber;
      if (episodeNumber !== undefined) {
        res.episodeNumber = episodeNumber;
      }
      if (resolved.isAudio === true || item.itemType === 'audio' || item.mimeType === 'Audio') {
        res.isAudio = true;
      }
      if (resolved.subtitleSources !== undefined && resolved.subtitleSources.length > 0) {
        res.subtitleSources = resolved.subtitleSources;
      }
      if (resolved.segments !== undefined && resolved.segments.length > 0) {
        res.segments = resolved.segments;
      }
      if (resolved.versions !== undefined && resolved.versions.length > 0) {
        res.versions = resolved.versions;
      }
      if (resolved.currentVersionId !== undefined && resolved.currentVersionId.length > 0) {
        res.currentVersionId = resolved.currentVersionId;
      }
      const params: PlayerParams = { resource: res };
      if (queue && queue.length > 0) {
        params.queue = queue;
      }
      router.pushUrl({ url: 'pages/PlayerPage', params: params });
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '播放失败');
    } finally {
      this.playing = false;
    }
  }

  private async playMain(): Promise<void> {
    if (!this.hasDetail) {
      return;
    }
    if (this.detail.itemType === 'series') {
      if (this.episodes.length === 0) {
        this.toast('暂无可播放的剧集');
        return;
      }
      let target: MediaItem = this.episodes[0];
      for (const ep of this.episodes) {
        if (ep.resumeMs !== undefined && ep.resumeMs > 0) {
          target = ep;
          break;
        }
      }
      await this.playItem(target, this.episodesAfter(target));
      return;
    }
    await this.playItem(this.detail);
  }

  private heroUrl(item: MediaItem): string {
    if (item.backdrop !== undefined && item.backdrop.length > 0) {
      return item.backdrop;
    }
    if (item.poster !== undefined && item.poster.length > 0) {
      return item.poster;
    }
    return '';
  }

  private posterUrl(item: MediaItem): string {
    return item.poster !== undefined && item.poster.length > 0 ? item.poster : '';
  }

  /** 信息标签行：年份 / 分级 / 类型 / 时长 / 评分 / 制片公司（空值隐藏） */
  private infoTags(item: MediaItem): string[] {
    const tags: string[] = [];
    if (item.itemType === 'episode' && item.seriesName !== undefined && item.seriesName.length > 0) {
      tags.push(item.seriesName);
    }
    if (item.productionYear !== undefined && item.productionYear > 0) {
      tags.push(`${item.productionYear}`);
    }
    if (item.officialRating !== undefined && item.officialRating.length > 0) {
      tags.push(item.officialRating);
    }
    if (item.genres !== undefined && item.genres.length > 0) {
      const genreParts = item.genres.split(' / ');
      for (const g of genreParts) {
        const trimmed = g.trim();
        if (trimmed.length > 0) {
          tags.push(trimmed);
        }
      }
    }
    if (item.runtimeMs !== undefined && item.runtimeMs > 0 && item.itemType !== 'series') {
      tags.push(formatDuration(item.runtimeMs));
    }
    if (item.communityRating !== undefined && item.communityRating > 0) {
      tags.push(`★ ${item.communityRating.toFixed(1)}`);
    }
    if (item.studios !== undefined && item.studios.length > 0) {
      tags.push(item.studios);
    }
    return tags;
  }

  private directorsText(): string {
    const list = this.detail.directors;
    if (list === undefined || list.length === 0) {
      return '';
    }
    return list.join(' / ');
  }

  private writersText(): string {
    const list = this.detail.writers;
    if (list === undefined || list.length === 0) {
      return '';
    }
    return list.join(' / ');
  }

  private castList(): MediaPerson[] {
    const list = this.detail.cast;
    return list !== undefined ? list : [];
  }

  private hasPeopleSection(): boolean {
    return this.directorsText().length > 0 || this.writersText().length > 0 ||
      this.castList().length > 0;
  }

  private formatBitrate(bps: number): string {
    if (bps >= 1000000) {
      return `${(bps / 1000000).toFixed(2)} Mbps`;
    }
    return `${Math.round(bps / 1000)} Kbps`;
  }

  private mediaInfoRows(): DetailInfoRow[] {
    const rows: DetailInfoRow[] = [];
    const d = this.detail;
    if (d.container !== undefined && d.container.length > 0) {
      rows.push({ label: '容器', value: d.container.toUpperCase() });
    }
    if (d.videoCodec !== undefined && d.videoCodec.length > 0) {
      rows.push({ label: '视频编码', value: d.videoCodec.toUpperCase() });
    }
    if (d.audioCodec !== undefined && d.audioCodec.length > 0) {
      rows.push({ label: '音频编码', value: d.audioCodec.toUpperCase() });
    }
    if (d.width !== undefined && d.height !== undefined && d.width > 0 && d.height > 0) {
      rows.push({ label: '分辨率', value: `${d.width} × ${d.height}` });
    }
    if (d.bitrate !== undefined && d.bitrate > 0) {
      rows.push({ label: '码率', value: this.formatBitrate(d.bitrate) });
    }
    if (d.size > 0) {
      rows.push({ label: '文件大小', value: formatSize(d.size) });
    }
    return rows;
  }

  private posterSubText(item: MediaItem): string {
    const parts: string[] = [];
    if (item.itemType === 'series') {
      parts.push('剧集');
    } else if (item.itemType === 'boxset' || item.itemType === 'collection') {
      parts.push('合集');
    }
    if (item.productionYear !== undefined && item.productionYear > 0) {
      parts.push(`${item.productionYear}`);
    }
    if (parts.length === 0 && item.genres !== undefined && item.genres.length > 0) {
      return item.genres;
    }
    return parts.join(' · ');
  }

  private mainPlayLabel(): string {
    if (!this.hasDetail) {
      return '▶ 播放';
    }
    if (this.detail.itemType === 'series') {
      let hasResume = false;
      for (const ep of this.episodes) {
        if (ep.resumeMs !== undefined && ep.resumeMs > 0) {
          hasResume = true;
          break;
        }
      }
      return hasResume ? '▶ 继续播放' : '▶ 播放剧集';
    }
    if (this.detail.playedPercent !== undefined && this.detail.playedPercent > 0) {
      return `▶ 继续播放 ${this.detail.playedPercent}%`;
    }
    return '▶ 播放';
  }

  private seasonLabel(s: MediaItem): string {
    if (s.seasonNumber !== undefined) {
      if (s.seasonNumber > 0) {
        return `第 ${s.seasonNumber} 季`;
      }
      return '特别篇';
    }
    return s.name;
  }

  private episodeLabel(ep: MediaItem): string {
    if (ep.episodeNumber !== undefined && ep.episodeNumber > 0) {
      return `第 ${ep.episodeNumber} 集`;
    }
    return '';
  }

  @Builder
  heroSection() {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (this.heroUrl(this.detail).length > 0) {
        ArtworkImage({
          source: this.source,
          sourceId: this.sourceId,
          url: this.heroUrl(this.detail),
          widthV: 0,
          heightV: 240,
          radius: 0,
          fit: ImageFit.Cover,
          bgColor: '#1C2128'
        })
      } else {
        Column() {
          Text(this.detail.itemType === 'series' ? '📺' : '🎬')
            .fontSize(56)
        }
        .width('100%')
        .height(240)
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#1C2128')
      }
      Column()
        .width('100%')
        .height(110)
        .linearGradient({
          angle: 180,
          colors: [['#000F1115', 0], ['#FF0F1115', 1]]
        })
      Text('‹ 返回')
        .fontSize(14)
        .fontColor('#FFFFFF')
        .backgroundColor('#66000000')
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(16)
        .position({ left: 16, top: 12 })
        .onClick(() => {
          router.back();
        })
    }
    .width('100%')
    .height(240)
  }

  @Builder
  seriesSection() {
    Column() {
      Text('季')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor('#E6EDF3')
      if (this.seasons.length === 0) {
        Text(this.loading ? '正在加载剧集…' : '暂无季信息')
          .fontSize(13)
          .fontColor('#6E7681')
          .margin({ top: 8 })
      } else {
        Scroll() {
          Row() {
            ForEach(this.seasons, (s: MediaItem) => {
              Text(this.seasonLabel(s))
                .fontSize(13)
                .fontColor(s.id === this.selectedSeasonId ? '#0F1115' : '#C9D1D9')
                .backgroundColor(s.id === this.selectedSeasonId ? '#4CC4FF' : '#1C2128')
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(18)
                .margin({ right: 8 })
                .onClick(() => {
                  this.selectSeason(s.id);
                })
            }, (s: MediaItem) => `${s.id}_${s.id === this.selectedSeasonId ? 1 : 0}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ top: 8 })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 20 })
    .alignItems(HorizontalAlign.Start)

    Column() {
      Row() {
        Text('剧集')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E6EDF3')
        Blank()
        if (this.episodesLoading) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#4CC4FF')
        } else {
          Text(`${this.episodes.length} 集`)
            .fontSize(12)
            .fontColor('#6E7681')
        }
      }
      .width('100%')

      if (!this.episodesLoading && this.episodes.length === 0) {
        Text('本季暂无剧集')
          .fontSize(13)
          .fontColor('#6E7681')
          .margin({ top: 10 })
      }

      ForEach(this.episodes, (ep: MediaItem) => {
        Row() {
          if (ep.poster !== undefined && ep.poster.length > 0) {
            ArtworkImage({
              source: this.source,
              sourceId: this.sourceId,
              url: this.posterUrl(ep),
              widthV: 96,
              heightV: 54,
              radius: 6,
              fit: ImageFit.Cover,
              bgColor: '#1C2128',
              marginRight: 10
            })
          } else {
            Column() {
              Text(ep.episodeNumber !== undefined && ep.episodeNumber > 0 ? `${ep.episodeNumber}` : '▶')
                .fontSize(16)
                .fontColor('#8B949E')
            }
            .width(96)
            .height(54)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#1C2128')
            .borderRadius(6)
            .margin({ right: 10 })
          }
          Column() {
            Text(ep.name)
              .fontSize(14)
              .fontColor('#E6EDF3')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row() {
              if (this.episodeLabel(ep).length > 0) {
                Text(this.episodeLabel(ep))
                  .fontSize(11)
                  .fontColor('#4CC4FF')
                  .margin({ right: 8 })
              }
              if (ep.runtimeMs !== undefined && ep.runtimeMs > 0) {
                Text(formatDuration(ep.runtimeMs))
                  .fontSize(11)
                  .fontColor('#8B949E')
              }
              if (ep.favorite === true) {
                Text('★')
                  .fontSize(11)
                  .fontColor('#F0B429')
                  .margin({ left: 8 })
              }
            }
            .margin({ top: 4 })

            if (ep.overview !== undefined && ep.overview.length > 0) {
              Text(ep.overview)
                .fontSize(12)
                .fontColor('#8B949E')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 4 })
            }
            if (ep.playedPercent !== undefined && ep.playedPercent > 0) {
              Progress({ value: ep.playedPercent, total: 100, type: ProgressType.Linear })
                .width('100%')
                .height(3)
                .color('#4CC4FF')
                .backgroundColor('#30363D')
                .margin({ top: 6 })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('▶')
            .fontSize(16)
            .fontColor('#4CC4FF')
            .margin({ left: 8 })
        }
        .width('100%')
        .padding({ top: 10, bottom: 10 })
        .onClick(() => {
          this.playItem(ep, this.episodesAfter(ep));
        })
      }, (ep: MediaItem) => `${ep.id}_${ep.playedPercent !== undefined ? ep.playedPercent : 0}_${ep.favorite === true ? 1 : 0}`)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 18 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  peopleSection() {
    Column() {
      Text('主创与演员')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor('#E6EDF3')
      if (this.directorsText().length > 0) {
        Row() {
          Text('导演')
            .fontSize(13)
            .fontColor('#8B949E')
            .width(44)
          Text(this.directorsText())
            .fontSize(13)
            .fontColor('#C9D1D9')
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ top: 10 })
      }
      if (this.writersText().length > 0) {
        Row() {
          Text('编剧')
            .fontSize(13)
            .fontColor('#8B949E')
            .width(44)
          Text(this.writersText())
            .fontSize(13)
            .fontColor('#C9D1D9')
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ top: 6 })
      }
      if (this.castList().length > 0) {
        Text('演员')
          .fontSize(13)
          .fontColor('#8B949E')
          .width('100%')
          .margin({ top: this.directorsText().length > 0 || this.writersText().length > 0 ? 14 : 10 })
        Scroll() {
          Row() {
            ForEach(this.castList(), (p: MediaPerson, idx: number) => {
              PersonAvatarCard({
                name: p.name,
                role: p.role !== undefined ? p.role : '',
                imageUrl: p.imageUrl !== undefined ? p.imageUrl : ''
              })
            }, (p: MediaPerson, idx: number) => `${p.name}_${idx}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ top: 8 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 20 })
  }

  @Builder
  mediaInfoSection() {
    Column() {
      Text('媒体信息')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor('#E6EDF3')
      Column() {
        ForEach(this.mediaInfoRows(), (row: DetailInfoRow, idx: number) => {
          Row() {
            Text(row.label)
              .fontSize(12)
              .fontColor('#8B949E')
              .width(72)
            Text(row.value)
              .fontSize(12)
              .fontColor('#C9D1D9')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
        }, (row: DetailInfoRow, idx: number) => `${row.label}_${row.value}_${idx}`)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 2, bottom: 2 })
      .backgroundColor('#161B22')
      .borderRadius(10)
      .margin({ top: 8 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 20 })
  }

  @Builder
  collectionSection() {
    Column() {
      Row() {
        Text('合集内容')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E6EDF3')
        Blank()
        if (this.collectionLoading) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#4CC4FF')
        } else {
          Text(`${this.collectionItems.length} 项`)
            .fontSize(12)
            .fontColor('#6E7681')
        }
      }
      .width('100%')

      if (this.collectionItems.length > 0) {
        Scroll() {
          Row() {
            ForEach(this.collectionItems, (item: MediaItem) => {
              MediaPosterCard({
                name: item.name,
                subText: this.posterSubText(item),
                url: this.posterUrl(item),
                sourceId: this.sourceId,
                source: this.source,
                onTap: () => {
                  this.openRelated(item.id);
                }
              })
            }, (item: MediaItem, idx: number) => `${item.id}_${idx}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  similarSection() {
    Column() {
      Row() {
        Text('相似推荐')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E6EDF3')
        Blank()
        if (this.similarLoading) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#4CC4FF')
        }
      }
      .width('100%')

      if (this.similarItems.length > 0) {
        Scroll() {
          Row() {
            ForEach(this.similarItems, (item: MediaItem) => {
              MediaPosterCard({
                name: item.name,
                subText: this.posterSubText(item),
                url: this.posterUrl(item),
                sourceId: this.sourceId,
                source: this.source,
                onTap: () => {
                  this.openRelated(item.id);
                }
              })
            }, (item: MediaItem, idx: number) => `${item.id}_${idx}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 20 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  detailContent() {
    Scroll() {
      Column() {
        this.heroSection()

        Column() {
          Text(this.detail.name)
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor('#E6EDF3')
            .width('100%')
          if (this.detail.itemType === 'episode' && this.detail.subTitle !== undefined && this.detail.subTitle.length > 0) {
            Text(this.detail.subTitle)
              .fontSize(13)
              .fontColor('#4CC4FF')
              .margin({ top: 4 })
              .width('100%')
          }
          if (this.infoTags(this.detail).length > 0) {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.infoTags(this.detail), (tag: string, idx: number) => {
                Text(tag)
                  .fontSize(12)
                  .fontColor('#C9D1D9')
                  .backgroundColor('#1C2128')
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(10)
                  .margin({ right: 6, bottom: 6 })
              }, (tag: string, idx: number) => `${tag}_${idx}`)
            }
            .width('100%')
            .margin({ top: 8 })
          }
          if (this.detail.taglines !== undefined && this.detail.taglines.length > 0) {
            Text(`“${this.detail.taglines}”`)
              .fontSize(13)
              .fontColor('#8B949E')
              .fontStyle(FontStyle.Italic)
              .margin({ top: 2 })
              .width('100%')
          }
          if (this.errorMsg.length > 0) {
            Text(`详情刷新失败：${this.errorMsg}`)
              .fontSize(12)
              .fontColor('#FF8080')
              .margin({ top: 6 })
              .width('100%')
          }

          Row() {
            Button(this.favorite ? '★ 已收藏' : '☆ 收藏')
              .fontSize(14)
              .height(40)
              .layoutWeight(1)
              .backgroundColor(this.favorite ? '#3A2E12' : '#1C2128')
              .fontColor(this.favorite ? '#F0B429' : '#C9D1D9')
              .margin({ right: 10 })
              .onClick(() => {
                this.toggleFavorite();
              })
            Button(this.mainPlayLabel())
              .fontSize(14)
              .height(40)
              .layoutWeight(2)
              .backgroundColor('#4CC4FF')
              .fontColor('#0F1115')
              .onClick(() => {
                this.playMain();
              })
          }
          .width('100%')
          .margin({ top: 14 })

          if (this.versionList().length > 1) {
            Column() {
              Row() {
                Text('播放版本')
                  .fontSize(13)
                  .fontColor('#8B949E')
                Text(`共 ${this.versionList().length} 个`)
                  .fontSize(11)
                  .fontColor('#6E7681')
                  .margin({ left: 8 })
              }
              .width('100%')
              .margin({ bottom: 8 })
              Scroll() {
                Row() {
                  ForEach(this.versionList(), (v: MediaVersion) => {
                    Text(v.name)
                      .fontSize(12)
                      .fontColor(v.id === this.selectedVersionId ? '#0F1115' : '#C9D1D9')
                      .backgroundColor(v.id === this.selectedVersionId ? '#4CC4FF' : '#1C2128')
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .borderRadius(16)
                      .margin({ right: 8 })
                      .onClick(() => {
                        this.selectVersion(v);
                      })
                  }, (v: MediaVersion) => `${v.id}_${v.id === this.selectedVersionId ? 1 : 0}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .margin({ top: 12 })
          }

          if (this.isOfflineEligible()) {
            Button(this.offlineButtonLabel())
              .fontSize(13)
              .height(36)
              .width('100%')
              .backgroundColor('#161B22')
              .fontColor(this.offlineButtonColor())
              .margin({ top: 10 })
              .onClick(() => {
                this.onOfflineAction();
              })
          }

          if (this.detail.overview !== undefined && this.detail.overview.length > 0) {
            Text('简介')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor('#E6EDF3')
              .margin({ top: 20 })
              .width('100%')
            Text(this.detail.overview)
              .fontSize(14)
              .fontColor('#C9D1D9')
              .lineHeight(22)
              .margin({ top: 8 })
              .width('100%')
          }

          if (this.hasPeopleSection()) {
            this.peopleSection()
          }

          if (this.mediaInfoRows().length > 0) {
            this.mediaInfoSection()
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14 })
        .alignItems(HorizontalAlign.Start)

        if (this.detail.itemType === 'series') {
          this.seriesSection()
        }

        if (this.isCollectionDetail(this.detail) && (this.collectionLoading || this.collectionItems.length > 0)) {
          this.collectionSection()
        }

        if (this.similarLoading || this.similarItems.length > 0) {
          this.similarSection()
        }
      }
      .width('100%')
      .padding({ bottom: 30 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  build() {
    Stack() {
      Column() {
        if (this.hasDetail) {
          this.detailContent()
        } else if (!this.loading) {
          Column() {
            Row() {
              Text('‹ 返回')
                .fontSize(15)
                .fontColor('#4CC4FF')
                .onClick(() => {
                  router.back();
                })
            }
            .width('100%')
            .padding({ left: 16, top: 14, bottom: 6 })

            Column() {
              Text('⚠️')
                .fontSize(36)
              Text(this.errorMsg.length > 0 ? this.errorMsg : '无法加载详情')
                .fontSize(14)
                .fontColor('#FF8080')
                .textAlign(TextAlign.Center)
                .margin({ top: 12, left: 24, right: 24 })
              Button('重试')
                .fontSize(14)
                .height(36)
                .margin({ top: 16 })
                .backgroundColor('#1C2128')
                .fontColor('#4CC4FF')
                .onClick(() => {
                  this.loadDetail();
                })
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          Column() {
            LoadingProgress()
              .width(48)
              .height(48)
              .color('#4CC4FF')
            Text('正在加载详情…')
              .fontSize(14)
              .fontColor('#C9D1D9')
              .margin({ top: 12 })
            Text('返回')
              .fontSize(14)
              .fontColor('#4CC4FF')
              .margin({ top: 16 })
              .onClick(() => {
                router.back();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#0F1115')

      if (this.loading && this.hasDetail) {
        Column() {
          LoadingProgress()
            .width(40)
            .height(40)
            .color('#4CC4FF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#660F1115')
        .hitTestBehavior(HitTestMode.None)
      }

      if (this.playing) {
        Column() {
          LoadingProgress()
            .width(48)
            .height(48)
            .color('#4CC4FF')
          Text('正在准备播放…')
            .fontSize(14)
            .fontColor('#C9D1D9')
            .margin({ top: 12 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#CC0F1115')
      }
    }
    .width('100%')
    .height('100%')
  }
}
