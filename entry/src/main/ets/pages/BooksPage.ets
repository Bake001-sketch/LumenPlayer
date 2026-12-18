import { router } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import { SourceConfig } from '../model/MediaModels';
import {
  JellyfinLibraryItem,
  bookCoverUrl,
  fetchBooks,
  loadJellyfinSources
} from '../datasource/jellyfin/JellyfinMediaLibrary';

interface BookReaderParams {
  sourceId: string;
  itemId: string;
  name: string;
}

@Component
struct BookCard {
  item: JellyfinLibraryItem = { id: '', name: '', overview: '', year: 0, genres: '', imageTag: '' };
  @Prop @Watch('onCoverChange') coverUrl: string = '';
  onSelect: (item: JellyfinLibraryItem) => void = () => {
  };
  @State imageFailed: boolean = false;

  onCoverChange(): void {
    this.imageFailed = false;
  }

  private metaText(): string {
    const parts: string[] = [];
    if (this.item.year > 0) {
      parts.push(`${this.item.year}`);
    }
    if (this.item.genres.length > 0) {
      parts.push(this.item.genres);
    }
    return parts.join(' · ');
  }

  private overviewText(): string {
    return this.item.overview.replace(/\s+/g, ' ').trim();
  }

  build() {
    Row() {
      Stack() {
        if (this.coverUrl.length > 0 && !this.imageFailed) {
          Image(this.coverUrl)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .onError(() => {
              this.imageFailed = true;
            })
        } else {
          Column() {
            Text('📖')
              .fontSize(30)
              .fontColor(Ui.TEXT_SOFT)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        }
      }
      .width(72)
      .height(104)
      .backgroundColor(Ui.SURFACE_ALT)
      .borderRadius(8)
      .clip(true)

      Column() {
        Text(this.item.name)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.metaText().length > 0) {
          Text(this.metaText())
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 4 })
            .width('100%')
        }
        if (this.overviewText().length > 0) {
          Text(this.overviewText())
            .fontSize(12)
            .fontColor(Ui.TEXT_FAINT)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 6 })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 12 })
    }
    .width('100%')
    .padding(10)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(Ui.SURFACE)
    .borderRadius(12)
    .border({ width: 1, color: Ui.BORDER_SOFT })
    .onClick(() => {
      this.onSelect(this.item);
    })
  }
}

@Entry
@Component
struct BooksPage {
  @State sources: SourceConfig[] = [];
  @State activeSourceId: string = '';
  @State books: JellyfinLibraryItem[] = [];
  @State loading: boolean = true;
  @State errorMsg: string = '';
  private loadToken: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  private activeSource(): SourceConfig | undefined {
    for (const s of this.sources) {
      if (s.id === this.activeSourceId) {
        return s;
      }
    }
    return undefined;
  }

  private async init(): Promise<void> {
    this.loading = true;
    this.errorMsg = '';
    try {
      const list = await loadJellyfinSources();
      this.sources = list;
      if (list.length === 0) {
        this.activeSourceId = '';
        this.books = [];
        this.loading = false;
        return;
      }
      let id = this.activeSourceId;
      let exists = false;
      for (const s of list) {
        if (s.id === id) {
          exists = true;
          break;
        }
      }
      if (!exists) {
        id = list[0].id;
      }
      this.activeSourceId = id;
      await this.fetchActive();
    } catch (e) {
      const err = e as Error;
      this.books = [];
      this.errorMsg = err.message ? err.message : '加载书籍失败';
      this.loading = false;
    }
  }

  private async fetchActive(): Promise<void> {
    const token = ++this.loadToken;
    this.loading = true;
    this.errorMsg = '';
    const src = this.activeSource();
    if (src === undefined) {
      this.books = [];
      this.loading = false;
      return;
    }
    try {
      const items = await fetchBooks(src);
      if (token !== this.loadToken) {
        return;
      }
      this.books = items;
      this.loading = false;
    } catch (e) {
      if (token !== this.loadToken) {
        return;
      }
      const err = e as Error;
      this.books = [];
      this.errorMsg = err.message ? err.message : '加载书籍失败';
      this.loading = false;
    }
  }

  private selectSource(s: SourceConfig): void {
    if (s.id === this.activeSourceId) {
      return;
    }
    this.activeSourceId = s.id;
    this.fetchActive();
  }

  private openBook(item: JellyfinLibraryItem): void {
    const params: BookReaderParams = {
      sourceId: this.activeSourceId,
      itemId: item.id,
      name: item.name
    };
    router.pushUrl({ url: 'pages/BookReaderPage', params: params });
  }

  private coverOf(item: JellyfinLibraryItem): string {
    if (item.imageTag.length === 0) {
      return '';
    }
    const src = this.activeSource();
    if (src === undefined) {
      return '';
    }
    return bookCoverUrl(src, item.id);
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回')
          .fontSize(15)
          .fontColor(Ui.ACCENT)
          .padding({ left: 2, right: 10, top: 8, bottom: 8 })
          .onClick(() => {
            router.back();
          })
        Text('书籍')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
          .margin({ left: 4 })
        Blank()
        Button('刷新')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .height(34)
          .padding({ left: 12, right: 12 })
          .backgroundColor(Ui.CHIP_BG)
          .fontColor(Ui.ACCENT)
          .borderRadius(11)
          .border({ width: 1, color: Ui.BORDER })
          .enabled(!this.loading)
          .opacity(this.loading ? 0.5 : 1)
          .onClick(() => {
            this.init();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 12, bottom: 10 })

      if (this.sources.length > 1) {
        Scroll() {
          Row() {
            ForEach(this.sources, (s: SourceConfig) => {
              Text(s.name)
                .fontSize(13)
                .fontWeight(s.id === this.activeSourceId ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(s.id === this.activeSourceId ? Ui.ON_ACCENT : Ui.TEXT_SOFT)
                .backgroundColor(s.id === this.activeSourceId ? Ui.ACCENT : Ui.CHIP_BG)
                .border({ width: 1, color: s.id === this.activeSourceId ? Ui.ACCENT : Ui.BORDER_SOFT })
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .borderRadius(18)
                .margin({ right: 8 })
                .onClick(() => {
                  this.selectSource(s);
                })
            }, (s: SourceConfig) => s.id)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 8 })
      }

      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(36)
            .height(36)
            .color(Ui.ACCENT)
          Text('正在加载书籍…')
            .fontSize(14)
            .fontColor(Ui.TEXT_SOFT)
            .margin({ top: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.errorMsg.length > 0) {
        Column() {
          Text('⚠️')
            .fontSize(38)
          Text('加载失败')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .margin({ top: 10 })
          Text(this.errorMsg)
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
            .padding({ left: 28, right: 28 })
          Button('重试')
            .fontSize(14)
            .fontColor(Ui.ON_ACCENT)
            .backgroundColor(Ui.ACCENT)
            .borderRadius(10)
            .height(40)
            .padding({ left: 24, right: 24 })
            .margin({ top: 16 })
            .onClick(() => {
              this.init();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.sources.length === 0) {
        Column() {
          Text('📚')
            .fontSize(44)
          Text('暂无 Jellyfin 数据源')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .margin({ top: 12 })
          Text('请先在设置中添加并登录 Jellyfin 媒体服务器，再回来查看书籍。')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
            .padding({ left: 32, right: 32 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.books.length === 0) {
        Column() {
          Text('📖')
            .fontSize(44)
          Text('暂无书籍')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .margin({ top: 12 })
          Text('暂无书籍，请在 Jellyfin 媒体库中添加书籍')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
            .padding({ left: 32, right: 32 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.books, (b: JellyfinLibraryItem) => {
            ListItem() {
              BookCard({
                item: b,
                coverUrl: this.coverOf(b),
                onSelect: (picked: JellyfinLibraryItem) => {
                  this.openBook(picked);
                }
              })
            }
          }, (b: JellyfinLibraryItem) => b.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 14, right: 14, top: 2, bottom: 12 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
  }
}
