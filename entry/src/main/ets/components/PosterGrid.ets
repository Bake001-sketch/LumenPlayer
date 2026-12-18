/**
 * 海报墙（Grid 视图）：
 * - 响应式列数：手机 3 列，窗口宽 >= 700vp 4 列，>= 1080vp 5 列；
 * - 卡片：2:3 竖向海报（复用 ArtworkImage 以支持 WebDAV 鉴权与本地 file://）、
 *   标题最多 2 行、副标题（由父组件 itemSubText 提供）、收藏★/类型角标、播放进度条；
 * - 点击/长按回调与列表视图共用同一 onItemTap / onItemLongPress；
 * - Jellyfin 分页时底部保留「已加载 N 项 / 加载更多」。
 */
import { MediaItem, SourceConfig } from '../model/MediaModels';
import { ArtworkImage } from './ArtworkImage';

@Component
export struct PosterGrid {
  @Prop items: MediaItem[] = [];
  @Prop sourceId: string = '';
  @Prop isJellyfin: boolean = false;
  @Prop hasMore: boolean = false;
  @Prop loadingMore: boolean = false;
  /** 由父组件传入当前数据源（与 ArtworkImage 的 source 约定一致） */
  source: SourceConfig | undefined = undefined;
  subTextOf: (item: MediaItem) => string = (item: MediaItem): string => {
    return '';
  };
  onPick: (item: MediaItem) => void = (item: MediaItem): void => {
  };
  onHold: (item: MediaItem) => void = (item: MediaItem): void => {
  };
  onLoadMore: () => void = (): void => {
  };
  @State gridWidth: number = 328;

  private columnCount(): number {
    if (this.gridWidth >= 1080) {
      return 5;
    }
    if (this.gridWidth >= 700) {
      return 4;
    }
    return 3;
  }

  private columnsTemplate(): string {
    const n = this.columnCount();
    let tpl = '';
    for (let i = 0; i < n; i++) {
      tpl += i === 0 ? '1fr' : ' 1fr';
    }
    return tpl;
  }

  private cardWidth(): number {
    const n = this.columnCount();
    const gap = 12;
    const w = (this.gridWidth - gap * (n - 1)) / n;
    return w > 56 ? w : 56;
  }

  private posterHeight(): number {
    return Math.round(this.cardWidth() * 1.5);
  }

  private cardHeight(): number {
    // 海报 + 标题(2 行) + 副标题(1 行) + 间距
    return this.posterHeight() + 56;
  }

  private placeholderIcon(item: MediaItem): string {
    if (item.itemType === 'audio') {
      return '🎵';
    }
    if (item.itemType === 'album') {
      return '💿';
    }
    if (item.itemType === 'artist') {
      return '🎤';
    }
    if (item.itemType === 'series') {
      return '📺';
    }
    if (item.isDir) {
      return '📁';
    }
    return '🎬';
  }

  private typeBadge(item: MediaItem): string {
    const t = item.itemType;
    if (t === 'series') {
      return '剧集';
    }
    if (t === 'season') {
      return '季';
    }
    if (t === 'album') {
      return '专辑';
    }
    if (t === 'artist') {
      return '艺术家';
    }
    if (t === 'library') {
      return '媒体库';
    }
    if (item.isDir) {
      return '📁';
    }
    if (t === 'movie') {
      return '电影';
    }
    if (t === 'episode') {
      return '单集';
    }
    return '';
  }

  build() {
    Column() {
      Grid() {
        ForEach(this.items, (item: MediaItem) => {
          GridItem() {
            Column() {
              Stack({ alignContent: Alignment.BottomStart }) {
                if (item.poster !== undefined && item.poster.length > 0) {
                  ArtworkImage({
                    source: this.source,
                    sourceId: this.sourceId,
                    url: item.poster,
                    widthV: this.cardWidth(),
                    heightV: this.posterHeight(),
                    radius: 10,
                    fit: ImageFit.Cover,
                    bgColor: '#1C2128',
                    marginRight: 0
                  })
                } else {
                  Column() {
                    Text(this.placeholderIcon(item))
                      .fontSize(30)
                  }
                  .width(this.cardWidth())
                  .height(this.posterHeight())
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor('#1C2128')
                  .borderRadius(10)
                }
                if (this.typeBadge(item).length > 0) {
                  Text(this.typeBadge(item))
                    .fontSize(10)
                    .fontColor('#E6EDF3')
                    .backgroundColor('#99000000')
                    .borderRadius(8)
                    .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                    .position({ left: 6, top: 6 })
                }
                if (item.favorite === true) {
                  Text('★')
                    .fontSize(13)
                    .fontColor('#F0B429')
                    .backgroundColor('#99000000')
                    .borderRadius(10)
                    .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                    .position({ right: 6, top: 6 })
                }
                if (!item.isDir && item.playedPercent !== undefined && item.playedPercent > 0) {
                  Progress({ value: item.playedPercent, total: 100, type: ProgressType.Linear })
                    .width(this.cardWidth() - 12)
                    .height(3)
                    .color('#4CC4FF')
                    .backgroundColor('#30363D')
                    .margin({ left: 6, bottom: 6 })
                }
              }
              .width(this.cardWidth())
              .height(this.posterHeight())

              Text(item.name)
                .fontSize(12)
                .lineHeight(16)
                .fontColor('#E6EDF3')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 6 })
              Text(this.subTextOf(item))
                .fontSize(11)
                .lineHeight(14)
                .fontColor('#8B949E')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .margin({ top: 2 })
            }
            .width('100%')
            .height(this.cardHeight())
            .alignItems(HorizontalAlign.Start)
            .onClick(() => {
              this.onPick(item);
            })
            .gesture(LongPressGesture().onAction(() => {
              this.onHold(item);
            }))
          }
          .height(this.cardHeight())
        }, (item: MediaItem) => `${item.id}_${item.path}_${item.isDir ? 1 : 0}_${item.playedPercent !== undefined ? item.playedPercent : 0}_${item.favorite === true ? 1 : 0}`)
      }
      .columnsTemplate(this.columnsTemplate())
      .columnsGap(12)
      .rowsGap(14)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .onAreaChange((oldValue: Area, newValue: Area) => {
        const ww = Number(newValue.width);
        if (!isNaN(ww) && ww > 0 && Math.abs(ww - this.gridWidth) > 0.5) {
          this.gridWidth = ww;
        }
      })

      if (this.isJellyfin) {
        Column() {
          Text(`已加载 ${this.items.length} 项`)
            .fontSize(12)
            .fontColor('#6E7681')
          if (this.hasMore) {
            Button(this.loadingMore ? '加载中…' : '加载更多')
              .fontSize(13)
              .height(32)
              .margin({ top: 8 })
              .backgroundColor('#1C2128')
              .fontColor('#4CC4FF')
              .enabled(!this.loadingMore)
              .onClick(() => {
                this.onLoadMore();
              })
          }
        }
        .width('100%')
        .padding({ top: 8, bottom: 16 })
        .alignItems(HorizontalAlign.Center)
      }
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 16, right: 16, top: 4 })
  }
}
