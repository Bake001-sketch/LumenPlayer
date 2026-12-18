import { router } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import { SourceConfig } from '../model/MediaModels';
import {
  JellyfinLibraryItem,
  fetchPhotos,
  loadJellyfinSources,
  photoFullUrl,
  photoThumbUrl
} from '../datasource/jellyfin/JellyfinMediaLibrary';

const VIEWER_BG = '#030507';
const VIEWER_PANEL = '#10161F';
const MIN_SCALE = 1;
const MAX_SCALE = 4;

@Component
struct PhotoCell {
  item: JellyfinLibraryItem = { id: '', name: '', overview: '', year: 0, genres: '', imageTag: '' };
  @Prop @Watch('onThumbChange') thumbUrl: string = '';
  onSelect: () => void = () => {
  };
  @State imageFailed: boolean = false;

  onThumbChange(): void {
    this.imageFailed = false;
  }

  private caption(): string {
    if (this.item.year > 0) {
      return `${this.item.year} · ${this.item.name}`;
    }
    return this.item.name;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.thumbUrl.length > 0 && !this.imageFailed) {
        Image(this.thumbUrl)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .onError(() => {
            this.imageFailed = true;
          })
      } else {
        Column() {
          Text('🖼')
            .fontSize(30)
            .fontColor(Ui.TEXT_SOFT)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      }

      Text(this.caption())
        .fontSize(10)
        .fontColor(Ui.TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .padding({ left: 6, right: 6, top: 9, bottom: 5 })
        .backgroundColor('#B30A0E14')
    }
    .width('100%')
    .aspectRatio(1)
    .backgroundColor(Ui.SURFACE_ALT)
    .borderRadius(8)
    .clip(true)
    .onClick(() => {
      this.onSelect();
    })
  }
}

@Entry
@Component
struct PhotosPage {
  @State sources: SourceConfig[] = [];
  @State activeSourceId: string = '';
  @State photos: JellyfinLibraryItem[] = [];
  @State loading: boolean = true;
  @State errorMsg: string = '';
  @State viewerIndex: number = -1;
  @State zoomScale: number = 1;
  @State offsetX: number = 0;
  @State offsetY: number = 0;
  @State viewerError: boolean = false;
  private loadToken: number = 0;
  private pinchBaseScale: number = 1;
  private pinching: boolean = false;
  private panBaseX: number = 0;
  private panBaseY: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  onBackPress(): boolean {
    if (this.viewerIndex >= 0) {
      this.closeViewer();
      return true;
    }
    return false;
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
        this.photos = [];
        this.viewerIndex = -1;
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
      this.photos = [];
      this.errorMsg = err.message ? err.message : '加载照片失败';
      this.loading = false;
    }
  }

  private async fetchActive(): Promise<void> {
    const token = ++this.loadToken;
    this.loading = true;
    this.errorMsg = '';
    this.closeViewer();
    const src = this.activeSource();
    if (src === undefined) {
      this.photos = [];
      this.loading = false;
      return;
    }
    try {
      const items = await fetchPhotos(src);
      if (token !== this.loadToken) {
        return;
      }
      this.photos = items;
      this.loading = false;
    } catch (e) {
      if (token !== this.loadToken) {
        return;
      }
      const err = e as Error;
      this.photos = [];
      this.errorMsg = err.message ? err.message : '加载照片失败';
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

  private thumbOf(item: JellyfinLibraryItem): string {
    if (item.imageTag.length === 0) {
      return '';
    }
    const src = this.activeSource();
    if (src === undefined) {
      return '';
    }
    return photoThumbUrl(src, item.id);
  }

  private viewerValid(): boolean {
    return this.viewerIndex >= 0 && this.viewerIndex < this.photos.length;
  }

  private viewerImageUrl(): string {
    if (!this.viewerValid()) {
      return '';
    }
    const src = this.activeSource();
    if (src === undefined) {
      return '';
    }
    return photoFullUrl(src, this.photos[this.viewerIndex].id);
  }

  private viewerName(): string {
    if (!this.viewerValid()) {
      return '';
    }
    return this.photos[this.viewerIndex].name;
  }

  private viewerYear(): number {
    if (!this.viewerValid()) {
      return 0;
    }
    return this.photos[this.viewerIndex].year;
  }

  private viewerOverview(): string {
    if (!this.viewerValid()) {
      return '';
    }
    return this.photos[this.viewerIndex].overview.replace(/\s+/g, ' ').trim();
  }

  private viewerCounter(): string {
    if (!this.viewerValid()) {
      return '';
    }
    return `${this.viewerIndex + 1} / ${this.photos.length}`;
  }

  private resetZoom(): void {
    this.zoomScale = MIN_SCALE;
    this.offsetX = 0;
    this.offsetY = 0;
    this.pinchBaseScale = MIN_SCALE;
    this.pinching = false;
  }

  private clampOffset(): void {
    const maxX = (this.zoomScale - 1) * 200;
    const maxY = (this.zoomScale - 1) * 380;
    if (this.offsetX > maxX) {
      this.offsetX = maxX;
    }
    if (this.offsetX < -maxX) {
      this.offsetX = -maxX;
    }
    if (this.offsetY > maxY) {
      this.offsetY = maxY;
    }
    if (this.offsetY < -maxY) {
      this.offsetY = -maxY;
    }
  }

  private openViewer(index: number): void {
    if (index < 0 || index >= this.photos.length) {
      return;
    }
    this.resetZoom();
    this.viewerError = false;
    this.viewerIndex = index;
  }

  private closeViewer(): void {
    this.viewerIndex = -1;
    this.viewerError = false;
    this.resetZoom();
  }

  private stepViewer(delta: number): void {
    if (!this.viewerValid()) {
      return;
    }
    const next = this.viewerIndex + delta;
    if (next < 0 || next >= this.photos.length) {
      return;
    }
    this.resetZoom();
    this.viewerError = false;
    this.viewerIndex = next;
  }

  private onPinchStart(): void {
    this.pinchBaseScale = this.zoomScale;
    this.pinching = true;
  }

  private onPinchUpdate(event: GestureEvent): void {
    let next = this.pinchBaseScale * event.scale;
    if (isNaN(next) || next < MIN_SCALE) {
      next = MIN_SCALE;
    }
    if (next > MAX_SCALE) {
      next = MAX_SCALE;
    }
    this.zoomScale = next;
    if (next <= MIN_SCALE + 0.01) {
      this.offsetX = 0;
      this.offsetY = 0;
    } else {
      this.clampOffset();
    }
  }

  private onPinchEnd(): void {
    this.pinching = false;
    if (this.zoomScale < MIN_SCALE + 0.05) {
      this.resetZoom();
    } else {
      this.clampOffset();
    }
  }

  private onPanStart(): void {
    this.panBaseX = this.offsetX;
    this.panBaseY = this.offsetY;
  }

  private onPanUpdate(event: GestureEvent): void {
    if (this.pinching || this.zoomScale <= MIN_SCALE + 0.01) {
      return;
    }
    this.offsetX = this.panBaseX + event.offsetX;
    this.offsetY = this.panBaseY + event.offsetY;
    this.clampOffset();
  }

  private onDoubleTap(): void {
    if (this.zoomScale > MIN_SCALE + 0.05) {
      this.resetZoom();
    } else {
      this.zoomScale = 2;
      this.offsetX = 0;
      this.offsetY = 0;
    }
  }

  private viewerGesture(): GestureGroupInterface {
    return GestureGroup(GestureMode.Parallel,
      PinchGesture({ fingers: 2, distance: 5 })
        .onActionStart(() => {
          this.onPinchStart();
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onPinchUpdate(event);
        })
        .onActionEnd(() => {
          this.onPinchEnd();
        })
        .onActionCancel(() => {
          this.onPinchEnd();
        }),
      PanGesture({ fingers: 1, direction: PanDirection.All, distance: 1 })
        .onActionStart(() => {
          this.onPanStart();
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onPanUpdate(event);
        }),
      TapGesture({ count: 2 })
        .onAction(() => {
          this.onDoubleTap();
        })
    );
  }

  private zoomScaleText(): string {
    if (this.zoomScale > MIN_SCALE + 0.05) {
      return `${this.zoomScale.toFixed(1)}x`;
    }
    return '';
  }

  build() {
    Stack() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor(Ui.ACCENT)
            .padding({ left: 2, right: 10, top: 8, bottom: 8 })
            .onClick(() => {
              router.back();
            })
          Text('照片')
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
            Text('正在加载照片…')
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
            Text('🖼')
              .fontSize(44)
            Text('暂无 Jellyfin 数据源')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .margin({ top: 12 })
            Text('请先在设置中添加并登录 Jellyfin 媒体服务器，再回来查看照片。')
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
        } else if (this.photos.length === 0) {
          Column() {
            Text('🖼')
              .fontSize(44)
            Text('暂无照片')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .margin({ top: 12 })
            Text('暂无照片，请在 Jellyfin 媒体库中添加照片')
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
          Grid() {
            ForEach(this.photos, (p: JellyfinLibraryItem, index: number) => {
              GridItem() {
                PhotoCell({
                  item: p,
                  thumbUrl: this.thumbOf(p),
                  onSelect: () => {
                    this.openViewer(index);
                  }
                })
              }
            }, (p: JellyfinLibraryItem) => p.id)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(6)
          .rowsGap(6)
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 12, right: 12, top: 2, bottom: 12 })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Ui.BG)

      if (this.viewerIndex >= 0 && this.viewerIndex < this.photos.length) {
        Column() {
          Row() {
            Button('✕')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(Ui.TEXT)
              .backgroundColor(Ui.SURFACE_ALT)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(20)
              .width(40)
              .height(40)
              .onClick(() => {
                this.closeViewer();
              })
            Column() {
              Text(this.viewerName())
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Ui.TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .textAlign(TextAlign.Center)
              Text(this.viewerCounter())
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .margin({ top: 2 })
                .width('100%')
                .textAlign(TextAlign.Center)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)
            .padding({ left: 8, right: 8 })
            if (this.zoomScaleText().length > 0) {
              Text(this.zoomScaleText())
                .fontSize(12)
                .fontColor(Ui.ACCENT)
                .width(40)
                .textAlign(TextAlign.Center)
            } else {
              Blank()
                .width(40)
                .height(40)
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 14, right: 14, top: 12, bottom: 10 })
          .backgroundColor(VIEWER_PANEL)

          Stack() {
            Stack() {
              if (this.viewerError || this.viewerImageUrl().length === 0) {
                Column() {
                  Text('🖼')
                    .fontSize(46)
                    .fontColor(Ui.TEXT_MUTED)
                  Text('图片加载失败')
                    .fontSize(14)
                    .fontColor(Ui.TEXT_SOFT)
                    .margin({ top: 10 })
                  Text('请检查网络或尝试查看下一张')
                    .fontSize(12)
                    .fontColor(Ui.TEXT_FAINT)
                    .margin({ top: 4 })
                }
                .width('100%')
                .height('100%')
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
              } else {
                Image(this.viewerImageUrl())
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Contain)
                  .scale({ x: this.zoomScale, y: this.zoomScale })
                  .translate({ x: this.offsetX, y: this.offsetY })
                  .onError(() => {
                    this.viewerError = true;
                  })
              }
            }
            .width('100%')
            .height('100%')
            .clip(true)
            .backgroundColor(VIEWER_BG)
            .gesture(this.viewerGesture())

            Row() {
              Button('‹')
                .fontSize(26)
                .fontColor(this.viewerIndex > 0 ? Ui.TEXT : Ui.TEXT_FAINT)
                .backgroundColor('#990E141C')
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(22)
                .width(44)
                .height(64)
                .enabled(this.viewerIndex > 0)
                .opacity(this.viewerIndex > 0 ? 1 : 0.35)
                .onClick(() => {
                  this.stepViewer(-1);
                })
              Blank()
              Button('›')
                .fontSize(26)
                .fontColor(this.viewerIndex < this.photos.length - 1 ? Ui.TEXT : Ui.TEXT_FAINT)
                .backgroundColor('#990E141C')
                .border({ width: 1, color: Ui.BORDER })
                .borderRadius(22)
                .width(44)
                .height(64)
                .enabled(this.viewerIndex < this.photos.length - 1)
                .opacity(this.viewerIndex < this.photos.length - 1 ? 1 : 0.35)
                .onClick(() => {
                  this.stepViewer(1);
                })
            }
            .width('100%')
            .padding({ left: 10, right: 10 })
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .layoutWeight(1)
          .backgroundColor(VIEWER_BG)

          Column() {
            Row() {
              if (this.viewerYear() > 0) {
                Text(`${this.viewerYear()}`)
                  .fontSize(11)
                  .fontColor(Ui.ACCENT)
                  .backgroundColor(Ui.ACCENT_SOFT)
                  .borderRadius(8)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .margin({ right: 8 })
              }
              Text(`第 ${this.viewerIndex + 1} / ${this.photos.length} 张`)
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(this.viewerName())
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 8 })

            if (this.viewerOverview().length > 0) {
              Text(this.viewerOverview())
                .fontSize(12)
                .fontColor(Ui.TEXT_SOFT)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .lineHeight(18)
                .width('100%')
                .margin({ top: 5 })
            }

            Text('双指缩放 · 双击放大/还原 · 拖动查看')
              .fontSize(11)
              .fontColor(Ui.TEXT_FAINT)
              .margin({ top: 8 })
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 16, right: 16, top: 12, bottom: 18 })
          .backgroundColor(VIEWER_PANEL)
        }
        .width('100%')
        .height('100%')
        .backgroundColor(VIEWER_BG)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
  }
}
