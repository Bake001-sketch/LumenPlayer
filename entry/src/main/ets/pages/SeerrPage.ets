import { router, promptAction } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import { SeerrStore } from '../common/SeerrStore';
import { SeerrClient, SeerrMediaItem, SeerrRequestResult } from '../datasource/seerr/SeerrClient';

@Entry
@Component
struct SeerrPage {
  @State booting: boolean = true;
  @State savedUrl: string = '';
  @State savedKey: string = '';
  @State editingConfig: boolean = false;
  @State formUrl: string = '';
  @State formKey: string = '';
  @State testBusy: boolean = false;
  @State connMessage: string = '';
  @State connOk: boolean = false;
  @State activeTab: number = 0;
  @State query: string = '';
  @State searchedQuery: string = '';
  @State trending: SeerrMediaItem[] = [];
  @State searchResults: SeerrMediaItem[] = [];
  @State trendingLoading: boolean = false;
  @State searchLoading: boolean = false;
  @State trendingError: string = '';
  @State searchError: string = '';
  @State requestingKeys: string[] = [];
  @State failedPosters: string[] = [];

  aboutToAppear(): void {
    const cfg = SeerrStore.load();
    this.savedUrl = cfg.url;
    this.savedKey = cfg.apiKey;
    this.formUrl = cfg.url;
    this.formKey = cfg.apiKey;
    this.booting = false;
    if (cfg.url.length > 0 && cfg.apiKey.length > 0) {
      this.editingConfig = false;
      this.loadTrending();
    } else {
      this.editingConfig = true;
    }
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2200 });
  }

  private isConfigured(): boolean {
    return this.savedUrl.length > 0 && this.savedKey.length > 0;
  }

  private client(): SeerrClient {
    return new SeerrClient(this.savedUrl, this.savedKey);
  }

  private itemKey(item: SeerrMediaItem): string {
    return `${item.mediaType}_${item.id}`;
  }

  private rowKey(item: SeerrMediaItem): string {
    return `${this.itemKey(item)}_${item.requested ? 1 : 0}_${item.available ? 1 : 0}_${item.statusLabel}_${this.isRequesting(item) ? 1 : 0}_${this.isPosterFailed(item) ? 1 : 0}`;
  }

  private isPosterFailed(item: SeerrMediaItem): boolean {
    return this.failedPosters.indexOf(this.itemKey(item)) >= 0;
  }

  private markPosterFailed(item: SeerrMediaItem): void {
    const k = this.itemKey(item);
    if (this.failedPosters.indexOf(k) < 0) {
      const next = this.failedPosters.slice();
      next.push(k);
      this.failedPosters = next;
    }
  }

  private isRequesting(item: SeerrMediaItem): boolean {
    return this.requestingKeys.indexOf(this.itemKey(item)) >= 0;
  }

  private addRequesting(key: string): void {
    if (this.requestingKeys.indexOf(key) < 0) {
      const next = this.requestingKeys.slice();
      next.push(key);
      this.requestingKeys = next;
    }
  }

  private removeRequesting(key: string): void {
    if (this.requestingKeys.indexOf(key) >= 0) {
      const next: string[] = [];
      for (const k of this.requestingKeys) {
        if (k !== key) {
          next.push(k);
        }
      }
      this.requestingKeys = next;
    }
  }

  private statusColor(item: SeerrMediaItem): string {
    if (item.available) {
      return Ui.SUCCESS;
    }
    if (item.statusLabel === '请求失败' || item.statusLabel === '请求被拒绝' || item.statusLabel === '已拉黑') {
      return Ui.DANGER;
    }
    if (item.statusLabel === '处理中') {
      return Ui.ACCENT;
    }
    return Ui.STAR;
  }

  private statusBg(item: SeerrMediaItem): string {
    if (item.available) {
      return '#16301F';
    }
    if (item.statusLabel === '请求失败' || item.statusLabel === '请求被拒绝' || item.statusLabel === '已拉黑') {
      return '#3A1D1B';
    }
    if (item.statusLabel === '处理中') {
      return Ui.ACCENT_SOFT;
    }
    return '#3A2E12';
  }

  private requestLabel(item: SeerrMediaItem): string {
    if (item.requested || item.available) {
      return '已请求';
    }
    if (this.isRequesting(item)) {
      return '请求中…';
    }
    return '请求';
  }

  private openConfigEdit(): void {
    this.formUrl = this.savedUrl;
    this.formKey = this.savedKey;
    this.connMessage = '';
    this.connOk = false;
    this.editingConfig = true;
  }

  private cancelEdit(): void {
    if (!this.isConfigured()) {
      return;
    }
    this.formUrl = this.savedUrl;
    this.formKey = this.savedKey;
    this.connMessage = '';
    this.connOk = false;
    this.editingConfig = false;
  }

  private async saveAndTest(): Promise<void> {
    if (this.testBusy) {
      return;
    }
    const url = SeerrStore.normalizeUrl(this.formUrl);
    const key = this.formKey.trim();
    if (url.length === 0) {
      this.connOk = false;
      this.connMessage = '请输入 Seerr 服务器地址';
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      this.connOk = false;
      this.connMessage = '服务器地址需以 http:// 或 https:// 开头';
      return;
    }
    if (key.length === 0) {
      this.connOk = false;
      this.connMessage = '请输入 Seerr API Key';
      return;
    }
    this.testBusy = true;
    this.connMessage = '';
    try {
      const probe = new SeerrClient(url, key);
      const status = await probe.testConnection();
      const saved = SeerrStore.save(url, key);
      this.savedUrl = saved.url;
      this.savedKey = saved.apiKey;
      this.formUrl = saved.url;
      this.formKey = saved.apiKey;
      this.editingConfig = false;
      this.connOk = true;
      const ver = status.version.length > 0 ? ` · v${status.version}` : '';
      this.connMessage = `连接成功${ver}`;
      this.toast(this.connMessage);
      this.activeTab = 0;
      this.searchedQuery = '';
      this.searchResults = [];
      this.searchError = '';
      this.trending = [];
      this.trendingError = '';
      this.loadTrending();
    } catch (err) {
      const e = err as Error;
      this.connOk = false;
      this.connMessage = e && e.message ? e.message : '连接失败';
      this.toast(this.connMessage);
    } finally {
      this.testBusy = false;
    }
  }

  private async loadTrending(): Promise<void> {
    if (!this.isConfigured() || this.trendingLoading) {
      return;
    }
    this.trendingLoading = true;
    this.trendingError = '';
    try {
      const list = await this.client().getTrendingWithFallback();
      this.trending = list;
    } catch (err) {
      const e = err as Error;
      this.trendingError = e && e.message ? e.message : '加载失败';
    } finally {
      this.trendingLoading = false;
    }
  }

  private async doSearch(): Promise<void> {
    if (!this.isConfigured() || this.searchLoading) {
      return;
    }
    const q = this.query.trim();
    if (q.length === 0) {
      this.toast('请输入搜索关键词');
      return;
    }
    this.activeTab = 1;
    this.searchLoading = true;
    this.searchError = '';
    this.searchedQuery = q;
    try {
      const list = await this.client().search(q, 1);
      this.searchResults = list;
    } catch (err) {
      const e = err as Error;
      this.searchError = e && e.message ? e.message : '搜索失败';
      this.searchResults = [];
    } finally {
      this.searchLoading = false;
    }
  }

  private markItemRequested(item: SeerrMediaItem): SeerrMediaItem {
    if (item.available) {
      return item;
    }
    return {
      id: item.id,
      mediaType: item.mediaType,
      title: item.title,
      year: item.year,
      overview: item.overview,
      posterUrl: item.posterUrl,
      backdropUrl: item.backdropUrl,
      mediaStatus: 2,
      requestStatus: 1,
      requested: true,
      available: false,
      statusLabel: '已请求'
    };
  }

  private updateItemRequested(mediaType: string, id: number): void {
    const nextTrending: SeerrMediaItem[] = [];
    for (const it of this.trending) {
      if (it.mediaType === mediaType && it.id === id) {
        nextTrending.push(this.markItemRequested(it));
      } else {
        nextTrending.push(it);
      }
    }
    this.trending = nextTrending;
    const nextSearch: SeerrMediaItem[] = [];
    for (const it of this.searchResults) {
      if (it.mediaType === mediaType && it.id === id) {
        nextSearch.push(this.markItemRequested(it));
      } else {
        nextSearch.push(it);
      }
    }
    this.searchResults = nextSearch;
  }

  private async requestItem(item: SeerrMediaItem): Promise<void> {
    if (item.requested || item.available || !this.isConfigured()) {
      return;
    }
    const key = this.itemKey(item);
    if (this.requestingKeys.indexOf(key) >= 0) {
      return;
    }
    this.addRequesting(key);
    try {
      const result: SeerrRequestResult = await this.client().createRequest(item.mediaType, item.id);
      if (result.ok) {
        this.updateItemRequested(item.mediaType, item.id);
        this.toast('已提交请求');
      } else if (result.alreadyExists) {
        this.updateItemRequested(item.mediaType, item.id);
        this.toast(result.message);
      } else {
        this.toast(result.message);
      }
    } catch (err) {
      const e = err as Error;
      this.toast(e && e.message ? e.message : '请求失败');
    } finally {
      this.removeRequesting(key);
    }
  }

  @Builder
  header() {
    Row() {
      Text('‹ 返回')
        .fontColor(Ui.ACCENT)
        .fontSize(15)
        .padding({ top: 8, bottom: 8, right: 8 })
        .onClick(() => {
          router.back();
        })
      Text('发现')
        .fontColor(Ui.TEXT)
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .margin({ left: 8 })
      Text('Seerr')
        .fontColor(Ui.TEXT_MUTED)
        .fontSize(13)
        .margin({ left: 8, top: 3 })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  setupView() {
    Scroll() {
      Column() {
        Column() {
          Text('连接 Seerr')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .width('100%')
          Text('Seerr / Overseerr 是独立于 Jellyfin 的媒体请求服务，需要单独部署。请填写其访问地址与 API Key。')
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .lineHeight(18)
            .width('100%')
            .margin({ top: 8 })

          Text('服务器地址')
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .width('100%')
            .margin({ top: 16, bottom: 6 })
          TextInput({ placeholder: 'http://192.168.1.10:5055', text: this.formUrl })
            .fontSize(14)
            .fontColor(Ui.TEXT)
            .placeholderColor(Ui.TEXT_FAINT)
            .caretColor(Ui.ACCENT)
            .backgroundColor(Ui.SURFACE_INPUT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(10)
            .height(44)
            .padding({ left: 12, right: 12 })
            .width('100%')
            .onChange((v: string) => {
              this.formUrl = v;
            })

          Text('API Key')
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .width('100%')
            .margin({ top: 12, bottom: 6 })
          TextInput({ placeholder: '输入 Seerr API Key', text: this.formKey })
            .fontSize(14)
            .fontColor(Ui.TEXT)
            .placeholderColor(Ui.TEXT_FAINT)
            .caretColor(Ui.ACCENT)
            .backgroundColor(Ui.SURFACE_INPUT)
            .border({ width: 1, color: Ui.BORDER })
            .borderRadius(10)
            .height(44)
            .padding({ left: 12, right: 12 })
            .width('100%')
            .onChange((v: string) => {
              this.formKey = v;
            })

          if (this.connMessage.length > 0) {
            Text(this.connMessage)
              .fontSize(12)
              .fontColor(this.connOk ? Ui.SUCCESS : Ui.DANGER)
              .width('100%')
              .margin({ top: 12 })
          }

          Row() {
            if (this.isConfigured()) {
              Button('取消')
                .layoutWeight(1)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Ui.TEXT_SOFT)
                .backgroundColor(Ui.SURFACE_ALT)
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(11)
                .height(44)
                .enabled(!this.testBusy)
                .onClick(() => {
                  this.cancelEdit();
                })
                .margin({ right: 10 })
            }
            Button(this.testBusy ? '测试中…' : '保存并测试')
              .layoutWeight(1)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.ON_ACCENT)
              .backgroundColor(Ui.ACCENT)
              .border({ width: 1, color: Ui.ACCENT })
              .borderRadius(11)
              .height(44)
              .enabled(!this.testBusy)
              .onClick(() => {
                this.saveAndTest();
              })
          }
          .width('100%')
          .margin({ top: 16 })
        }
        .width('100%')
        .padding(16)
        .backgroundColor(Ui.SURFACE)
        .border({ width: 1, color: Ui.BORDER_SOFT })
        .borderRadius(14)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 20 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  @Builder
  mediaCard(item: SeerrMediaItem) {
    Row() {
      if (item.posterUrl.length > 0 && !this.isPosterFailed(item)) {
        Image(item.posterUrl)
          .width(72)
          .height(108)
          .borderRadius(8)
          .objectFit(ImageFit.Cover)
          .backgroundColor(Ui.SURFACE_ALT)
          .onError(() => {
            this.markPosterFailed(item);
          })
      } else {
        Column() {
          Text('🎬')
            .fontSize(22)
          Text('暂无封面')
            .fontSize(10)
            .fontColor(Ui.TEXT_FAINT)
            .margin({ top: 4 })
        }
        .width(72)
        .height(108)
        .borderRadius(8)
        .backgroundColor(Ui.SURFACE_ALT)
        .justifyContent(FlexAlign.Center)
      }

      Column() {
        Row() {
          Text(item.title.length > 0 ? item.title : '未命名')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (item.year.length > 0) {
            Text(item.year)
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .margin({ left: 6 })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row() {
          Text(item.mediaType === 'tv' ? '剧集' : '电影')
            .fontSize(10)
            .fontColor(Ui.ACCENT)
            .backgroundColor(Ui.ACCENT_SOFT)
            .borderRadius(4)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
          if (item.statusLabel.length > 0) {
            Text(item.statusLabel)
              .fontSize(10)
              .fontColor(this.statusColor(item))
              .backgroundColor(this.statusBg(item))
              .borderRadius(4)
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .margin({ left: 6 })
          }
        }
        .width('100%')
        .margin({ top: 5 })

        Text(item.overview.length > 0 ? item.overview : '暂无简介')
          .fontSize(12)
          .fontColor(item.overview.length > 0 ? Ui.TEXT_MUTED : Ui.TEXT_FAINT)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .lineHeight(16)
          .width('100%')
          .margin({ top: 5 })

        Row() {
          Blank()
          Button(this.requestLabel(item))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(item.requested || item.available ? Ui.TEXT_MUTED : Ui.ON_ACCENT)
            .backgroundColor(item.requested || item.available ? Ui.CHIP_BG : Ui.ACCENT)
            .border({ width: 1, color: item.requested || item.available ? Ui.BORDER : Ui.ACCENT })
            .borderRadius(8)
            .height(32)
            .padding({ left: 14, right: 14 })
            .enabled(!item.requested && !item.available && !this.isRequesting(item))
            .onClick(() => {
              this.requestItem(item);
            })
        }
        .width('100%')
        .margin({ top: 6 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 12 })
    }
    .width('100%')
    .padding(10)
    .backgroundColor(Ui.SURFACE)
    .border({ width: 1, color: Ui.BORDER_SOFT })
    .borderRadius(12)
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  trendingView() {
    if (this.trendingLoading && this.trending.length === 0) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在加载热门内容…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.trendingError.length > 0 && this.trending.length === 0) {
      Column() {
        Text('加载失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.trendingError)
          .fontSize(13)
          .fontColor(Ui.DANGER)
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
        Button('重试')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(Ui.ACCENT)
          .backgroundColor(Ui.SURFACE_ALT)
          .border({ width: 1, color: Ui.ACCENT })
          .borderRadius(10)
          .height(38)
          .padding({ left: 22, right: 22 })
          .margin({ top: 14 })
          .onClick(() => {
            this.loadTrending();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (this.trending.length === 0) {
      Column() {
        Text('暂无热门内容')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
        Button('刷新')
          .fontSize(13)
          .fontColor(Ui.ACCENT)
          .backgroundColor(Ui.SURFACE_ALT)
          .border({ width: 1, color: Ui.ACCENT })
          .borderRadius(10)
          .height(38)
          .padding({ left: 22, right: 22 })
          .margin({ top: 14 })
          .onClick(() => {
            this.loadTrending();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      List({ space: 10 }) {
        ForEach(this.trending, (item: SeerrMediaItem) => {
          ListItem() {
            this.mediaCard(item)
          }
        }, (item: SeerrMediaItem) => this.rowKey(item))
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 16, right: 16, top: 12, bottom: 16 })
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  searchView() {
    if (this.searchLoading) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在搜索…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.searchError.length > 0) {
      Column() {
        Text('搜索失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.searchError)
          .fontSize(13)
          .fontColor(Ui.DANGER)
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
        Button('重试')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(Ui.ACCENT)
          .backgroundColor(Ui.SURFACE_ALT)
          .border({ width: 1, color: Ui.ACCENT })
          .borderRadius(10)
          .height(38)
          .padding({ left: 22, right: 22 })
          .margin({ top: 14 })
          .onClick(() => {
            this.doSearch();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (this.searchedQuery.length === 0) {
      Column() {
        Text('输入关键词搜索电影或剧集')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.searchResults.length === 0) {
      Column() {
        Text(`未找到与「${this.searchedQuery}」相关的内容`)
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
          .textAlign(TextAlign.Center)
          .padding({ left: 24, right: 24 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      List({ space: 10 }) {
        ForEach(this.searchResults, (item: SeerrMediaItem) => {
          ListItem() {
            this.mediaCard(item)
          }
        }, (item: SeerrMediaItem) => this.rowKey(item))
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 16, right: 16, top: 12, bottom: 16 })
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  configuredView() {
    Column() {
      Column() {
        Row() {
          Column() {
            Text('已连接 Seerr')
              .fontSize(11)
              .fontColor(Ui.TEXT_FAINT)
            Text(this.savedUrl)
              .fontSize(13)
              .fontColor(Ui.TEXT_SOFT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button('修改配置')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(Ui.ACCENT)
            .backgroundColor(Ui.ACCENT_SOFT)
            .border({ width: 1, color: Ui.ACCENT })
            .borderRadius(8)
            .height(32)
            .padding({ left: 12, right: 12 })
            .margin({ left: 10 })
            .onClick(() => {
              this.openConfigEdit();
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 9, bottom: 9 })
        .backgroundColor(Ui.SURFACE)
        .border({ width: 1, color: Ui.BORDER_SOFT })
        .borderRadius(12)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      Row() {
        TextInput({ placeholder: '搜索电影或剧集…', text: this.query })
          .fontSize(14)
          .fontColor(Ui.TEXT)
          .placeholderColor(Ui.TEXT_FAINT)
          .caretColor(Ui.ACCENT)
          .backgroundColor(Ui.SURFACE_INPUT)
          .border({ width: 1, color: Ui.BORDER })
          .borderRadius(10)
          .height(42)
          .padding({ left: 12, right: 12 })
          .layoutWeight(1)
          .onChange((v: string) => {
            this.query = v;
          })
        Button(this.searchLoading ? '搜索中…' : '搜索')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.ON_ACCENT)
          .backgroundColor(Ui.ACCENT)
          .border({ width: 1, color: Ui.ACCENT })
          .borderRadius(10)
          .height(42)
          .margin({ left: 8 })
          .padding({ left: 16, right: 16 })
          .enabled(!this.searchLoading)
          .onClick(() => {
            this.doSearch();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .margin({ top: 12 })

      Row() {
        Text('热门')
          .fontSize(13)
          .fontWeight(this.activeTab === 0 ? FontWeight.Bold : FontWeight.Regular)
          .fontColor(this.activeTab === 0 ? Ui.ON_ACCENT : Ui.TEXT_SOFT)
          .backgroundColor(this.activeTab === 0 ? Ui.ACCENT : Ui.CHIP_BG)
          .border({ width: 1, color: this.activeTab === 0 ? Ui.ACCENT : Ui.BORDER })
          .borderRadius(16)
          .padding({ left: 16, right: 16, top: 7, bottom: 7 })
          .onClick(() => {
            this.activeTab = 0;
            if (this.trending.length === 0 && this.trendingError.length === 0 && !this.trendingLoading) {
              this.loadTrending();
            }
          })
        Text('搜索结果')
          .fontSize(13)
          .fontWeight(this.activeTab === 1 ? FontWeight.Bold : FontWeight.Regular)
          .fontColor(this.activeTab === 1 ? Ui.ON_ACCENT : Ui.TEXT_SOFT)
          .backgroundColor(this.activeTab === 1 ? Ui.ACCENT : Ui.CHIP_BG)
          .border({ width: 1, color: this.activeTab === 1 ? Ui.ACCENT : Ui.BORDER })
          .borderRadius(16)
          .padding({ left: 16, right: 16, top: 7, bottom: 7 })
          .margin({ left: 8 })
          .onClick(() => {
            this.activeTab = 1;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
      .margin({ top: 12 })

      if (this.activeTab === 0) {
        this.trendingView()
      } else {
        this.searchView()
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  build() {
    Column() {
      this.header()

      if (this.booting) {
        Column() {
          LoadingProgress()
            .width(36)
            .height(36)
            .color(Ui.ACCENT)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (!this.isConfigured() || this.editingConfig) {
        this.setupView()
      } else {
        this.configuredView()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
  }
}
