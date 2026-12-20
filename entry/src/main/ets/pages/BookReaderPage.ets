import { router } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import { SourceConfig, SourceType } from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';
import {
  bookExtractDir,
  clearBookCache,
  downloadBookFile
} from '../datasource/jellyfin/JellyfinMediaLibrary';
import { BookChapter, BookPage, EpubReader } from '../datasource/books/EpubReader';
import { BookProgressEntry, BookProgressStore } from '../datasource/books/BookProgressStore';

interface BookReaderParams {
  sourceId?: string;
  itemId: string;
  name?: string;
}

const MIN_FONT_SIZE = 16;
const MAX_FONT_SIZE = 26;
const DEFAULT_FONT_SIZE = 19;
const READER_BG = '#0B1017';
const READER_TEXT = '#E8EEF5';

@Entry
@Component
struct BookReaderPage {
  @State loading: boolean = true;
  @State errorMsg: string = '';
  @State bookTitle: string = '阅读';
  @State pages: BookPage[] = [];
  @State currentPage: number = 0;
  private chapters: BookChapter[] = [];
  @State fontSize: number = DEFAULT_FONT_SIZE;
  @State chapterTitle: string = '';
  private sourceId: string = '';
  private itemId: string = '';
  private loadingBook: boolean = false;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    const params = router.getParams() as BookReaderParams;
    if (!params || !params.itemId || params.itemId.length === 0) {
      this.errorMsg = '缺少书籍参数';
      this.loading = false;
      return;
    }
    this.itemId = params.itemId;
    this.sourceId = params.sourceId ? params.sourceId : '';
    this.bookTitle = params.name && params.name.length > 0 ? params.name : '阅读';
    this.loadBook(false);
  }

  aboutToDisappear(): void {
    this.saveProgress();
  }

  private async resolveSource(): Promise<SourceConfig | undefined> {
    const list = await SourceManager.load();
    let found: SourceConfig | undefined = undefined;
    for (const s of list) {
      if (s.type !== SourceType.JELLYFIN) {
        continue;
      }
      if (this.sourceId.length > 0) {
        if (s.id === this.sourceId) {
          return s;
        }
      } else if (found === undefined) {
        found = s;
      }
    }
    return found;
  }

  private async loadBook(forceRetry: boolean): Promise<void> {
    if (this.loadingBook || this.itemId.length === 0) {
      if (this.itemId.length === 0 && this.errorMsg.length === 0) {
        this.errorMsg = '缺少书籍参数';
        this.loading = false;
      }
      return;
    }
    this.loadingBook = true;
    this.loading = true;
    this.errorMsg = '';
    try {
      const source = await this.resolveSource();
      if (source === undefined) {
        throw new Error('未找到对应的 Jellyfin 数据源，请在设置中检查');
      }
      if (forceRetry) {
        clearBookCache(this.itemId);
      }
      const zipPath = await downloadBookFile(source, this.itemId, false);
      const parsed = await EpubReader.parse(zipPath, bookExtractDir(this.itemId), this.bookTitle);
      if (parsed.pages.length === 0) {
        throw new Error('未解析到可读内容');
      }
      this.chapters = parsed.chapters;
      this.pages = parsed.pages;
      if (parsed.title.length > 0 && (this.bookTitle.length === 0 || this.bookTitle === '阅读')) {
        this.bookTitle = parsed.title;
      }
      let page = 0;
      let savedPercent = -1;
      const progress: BookProgressEntry | undefined = BookProgressStore.get(this.itemId);
      if (progress !== undefined) {
        if (progress.fontSize >= MIN_FONT_SIZE && progress.fontSize <= MAX_FONT_SIZE) {
          this.fontSize = Math.round(progress.fontSize);
        }
        page = Math.round(progress.page);
        if (progress.percent !== undefined && progress.percent >= 0 && progress.percent <= 1) {
          savedPercent = progress.percent;
        }
      }
      if (page < 0) {
        page = 0;
      }
      if (page >= parsed.pages.length) {
        page = parsed.pages.length - 1;
      }
      if (this.fontSize !== DEFAULT_FONT_SIZE) {
        // 先按保存的字号重新分页，再按全书进度恢复页码
        this.pages = EpubReader.reflow(this.chapters, this.fontSize);
        if (this.pages.length === 0) {
          this.pages = parsed.pages;
        }
        if (savedPercent >= 0) {
          this.currentPage = Math.round(savedPercent * (this.pages.length - 1));
        } else {
          // 兼容旧进度（无 percent）：按默认分页的页码映射到新分页
          this.reflowForFontSize(parsed.pages, page);
        }
        if (this.currentPage < 0) {
          this.currentPage = 0;
        }
        if (this.currentPage >= this.pages.length) {
          this.currentPage = this.pages.length - 1;
        }
        this.updateChapterTitle();
      } else {
        if (savedPercent >= 0) {
          this.currentPage = Math.round(savedPercent * (parsed.pages.length - 1));
        } else {
          this.currentPage = page;
        }
        this.updateChapterTitle();
      }
      this.loading = false;
      this.loadingBook = false;
    } catch (e) {
      const err = e as Error;
      this.errorMsg = err.message && err.message.length > 0 ? err.message : '加载书籍失败';
      this.loading = false;
      this.loadingBook = false;
    }
  }

  private updateChapterTitle(): void {
    if (this.pages.length === 0 || this.currentPage < 0 || this.currentPage >= this.pages.length) {
      this.chapterTitle = '';
      return;
    }
    this.chapterTitle = this.pages[this.currentPage].chapterTitle;
  }

  private currentPageText(): string {
    if (this.pages.length === 0 || this.currentPage < 0 || this.currentPage >= this.pages.length) {
      return '';
    }
    return this.pages[this.currentPage].text;
  }

  private saveProgress(): void {
    if (this.itemId.length === 0 || this.pages.length === 0) {
      return;
    }
    const percent = this.pages.length > 1 ? this.currentPage / (this.pages.length - 1) : 0;
    BookProgressStore.save(this.itemId, this.currentPage, this.fontSize, percent);
  }

  private goToPage(index: number): void {
    if (this.pages.length === 0) {
      return;
    }
    let target = index;
    if (target < 0) {
      target = 0;
    }
    if (target >= this.pages.length) {
      target = this.pages.length - 1;
    }
    if (target === this.currentPage) {
      return;
    }
    this.currentPage = target;
    this.updateChapterTitle();
    this.saveProgress();
    try {
      this.scroller.scrollEdge(Edge.Top);
    } catch (e) {
      // 滚动复位失败不影响阅读
    }
  }

  private reflowForFontSize(oldPages: BookPage[], oldIndex: number): void {
    if (this.chapters.length === 0 || oldPages.length === 0) {
      return;
    }
    const next = EpubReader.reflow(this.chapters, this.fontSize);
    if (next.length === 0) {
      return;
    }
    let target = -1;
    const oldPage = oldIndex >= 0 && oldIndex < oldPages.length ? oldPages[oldIndex] : undefined;
    if (oldPage !== undefined) {
      const needle = oldPage.text.trim().substring(0, Math.min(20, oldPage.text.trim().length));
      if (needle.length > 0) {
        for (let i = 0; i < next.length; i++) {
          if (next[i].chapterTitle === oldPage.chapterTitle && next[i].text.indexOf(needle) >= 0) {
            target = i;
            break;
          }
        }
      }
      if (target < 0) {
        let oldStart = 0;
        let oldEnd = oldPages.length;
        for (let i = 0; i < oldPages.length; i++) {
          if (oldPages[i].chapterTitle === oldPage.chapterTitle) {
            oldStart = i;
            break;
          }
        }
        for (let i = oldPages.length - 1; i >= 0; i--) {
          if (oldPages[i].chapterTitle === oldPage.chapterTitle) {
            oldEnd = i + 1;
            break;
          }
        }
        let newStart = -1;
        let newEnd = -1;
        for (let i = 0; i < next.length; i++) {
          if (next[i].chapterTitle === oldPage.chapterTitle) {
            if (newStart < 0) {
              newStart = i;
            }
            newEnd = i + 1;
          }
        }
        const oldCount = oldEnd - oldStart;
        const newCount = newStart >= 0 ? newEnd - newStart : 0;
        if (oldCount > 0 && newCount > 0) {
          const oldPos = oldIndex - oldStart;
          target = newStart + Math.min(newCount - 1, Math.floor(oldPos * newCount / oldCount));
        }
      }
    }
    if (target < 0) {
      target = Math.min(next.length - 1, Math.round(oldIndex * next.length / oldPages.length));
    }
    if (target < 0) {
      target = 0;
    }
    this.pages = next;
    this.currentPage = target;
    this.updateChapterTitle();
  }

  private changeFontSize(delta: number): void {
    let next = this.fontSize + delta;
    if (next < MIN_FONT_SIZE) {
      next = MIN_FONT_SIZE;
    }
    if (next > MAX_FONT_SIZE) {
      next = MAX_FONT_SIZE;
    }
    if (next === this.fontSize) {
      return;
    }
    const oldPages = this.pages;
    const oldIndex = this.currentPage;
    this.fontSize = next;
    this.reflowForFontSize(oldPages, oldIndex);
    this.saveProgress();
    try {
      this.scroller.scrollEdge(Edge.Top);
    } catch (e) {
      // 忽略滚动复位失败
    }
  }

  private lineHeightValue(): number {
    return Math.round(this.fontSize * 1.6);
  }

  private headerTitle(): string {
    return this.bookTitle.length > 0 ? this.bookTitle : '阅读';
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
        Column() {
          Text(this.headerTitle())
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(READER_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (!this.loading && this.errorMsg.length === 0 && this.chapterTitle.length > 0) {
            Text(this.chapterTitle)
              .fontSize(12)
              .fontColor(Ui.TEXT_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 2 })
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (!this.loading && this.errorMsg.length === 0 && this.pages.length > 0) {
          Text(`${this.currentPage + 1} / ${this.pages.length}`)
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ left: 10 })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 14, right: 16, top: 12, bottom: 10 })
      .backgroundColor(READER_BG)

      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(38)
            .height(38)
            .color(Ui.ACCENT)
          Text('正在下载并解析 EPUB…')
            .fontSize(14)
            .fontColor(Ui.TEXT_SOFT)
            .margin({ top: 14 })
          Text(this.headerTitle())
            .fontSize(12)
            .fontColor(Ui.TEXT_FAINT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 6 })
            .padding({ left: 28, right: 28 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.errorMsg.length > 0) {
        Column() {
          Text('📕')
            .fontSize(42)
          Text('打开失败')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(READER_TEXT)
            .margin({ top: 10 })
          Text(this.errorMsg)
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .textAlign(TextAlign.Center)
            .lineHeight(20)
            .margin({ top: 8 })
            .padding({ left: 26, right: 26 })
          Button('重试')
            .fontSize(14)
            .fontColor(Ui.ON_ACCENT)
            .backgroundColor(Ui.ACCENT)
            .borderRadius(10)
            .height(40)
            .padding({ left: 24, right: 24 })
            .margin({ top: 16 })
            .onClick(() => {
              this.loadBook(true);
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else {
        Scroll(this.scroller) {
          Column() {
            Text(this.currentPageText())
              .fontSize(this.fontSize)
              .lineHeight(this.lineHeightValue())
              .fontColor(READER_TEXT)
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 20, right: 20, top: 18, bottom: 28 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)

        Column() {
          Row() {
            Text('字号')
              .fontSize(12)
              .fontColor(Ui.TEXT_FAINT)
              .margin({ right: 8 })
            Button('A-')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.fontSize > MIN_FONT_SIZE ? Ui.TEXT : Ui.TEXT_FAINT)
              .backgroundColor(Ui.SURFACE_ALT)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(9)
              .height(32)
              .width(44)
              .enabled(this.fontSize > MIN_FONT_SIZE)
              .opacity(this.fontSize > MIN_FONT_SIZE ? 1 : 0.45)
              .onClick(() => {
                this.changeFontSize(-1);
              })
            Text(`${this.fontSize}`)
              .fontSize(13)
              .fontColor(Ui.TEXT_SOFT)
              .width(34)
              .textAlign(TextAlign.Center)
            Button('A+')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.fontSize < MAX_FONT_SIZE ? Ui.TEXT : Ui.TEXT_FAINT)
              .backgroundColor(Ui.SURFACE_ALT)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(9)
              .height(32)
              .width(44)
              .enabled(this.fontSize < MAX_FONT_SIZE)
              .opacity(this.fontSize < MAX_FONT_SIZE ? 1 : 0.45)
              .onClick(() => {
                this.changeFontSize(1);
              })
            if (this.chapterTitle.length > 0) {
              Text(this.chapterTitle)
                .fontSize(12)
                .fontColor(Ui.TEXT_FAINT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 12 })
                .layoutWeight(1)
                .textAlign(TextAlign.End)
            } else {
              Blank()
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row() {
            Button('上一页')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.currentPage > 0 ? Ui.TEXT : Ui.TEXT_FAINT)
              .backgroundColor(Ui.SURFACE_ALT)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(10)
              .height(38)
              .padding({ left: 14, right: 14 })
              .enabled(this.currentPage > 0)
              .opacity(this.currentPage > 0 ? 1 : 0.45)
              .onClick(() => {
                this.goToPage(this.currentPage - 1);
              })
            if (this.pages.length > 1) {
              Slider({
                value: this.currentPage,
                min: 0,
                max: this.pages.length - 1,
                step: 1
              })
                .layoutWeight(1)
                .margin({ left: 10, right: 10 })
                .selectedColor(Ui.ACCENT)
                .trackColor(Ui.BORDER)
                .blockColor(Ui.ACCENT)
                .onChange((value: number, mode: SliderChangeMode) => {
                  const target = Math.round(value);
                  if (target !== this.currentPage) {
                    this.goToPage(target);
                  }
                })
            } else {
              Blank()
            }
            Button('下一页')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.currentPage < this.pages.length - 1 ? Ui.TEXT : Ui.TEXT_FAINT)
              .backgroundColor(Ui.SURFACE_ALT)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(10)
              .height(38)
              .padding({ left: 14, right: 14 })
              .enabled(this.currentPage < this.pages.length - 1)
              .opacity(this.currentPage < this.pages.length - 1 ? 1 : 0.45)
              .onClick(() => {
                this.goToPage(this.currentPage + 1);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 10 })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 16 })
        .backgroundColor(Ui.SURFACE)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(READER_BG)
  }
}
