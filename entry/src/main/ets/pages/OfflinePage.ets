import { router, promptAction } from '@kit.ArkUI';
import { PlaybackResource, formatSize } from '../model/MediaModels';
import { Ui } from '../common/UiTheme';
import { OfflineEntry, OfflineStore } from '../datasource/offline/OfflineStore';
import { OfflineManager } from '../datasource/offline/OfflineManager';

interface PlayerParams {
  resource: PlaybackResource;
}

@Entry
@Component
struct OfflinePage {
  @State entries: OfflineEntry[] = [];
  @State ready: boolean = false;
  @State doneCount: number = 0;
  @State activeCount: number = 0;
  @State usedBytes: number = 0;
  private timer: number = -1;
  private lastKey: string = '';
  private refreshing: boolean = false;

  aboutToAppear(): void {
    this.refresh(true);
    this.timer = setInterval(() => {
      this.refresh(false);
    }, 600);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  private async refresh(force: boolean): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    try {
      await OfflineStore.load();
      const list = OfflineStore.list();
      const key = JSON.stringify(list);
      if (!force && key === this.lastKey) {
        return;
      }
      this.lastKey = key;
      let done = 0;
      let active = 0;
      let used = 0;
      for (const e of list) {
        if (e.status === 'done') {
          done++;
          used += e.size;
        } else if (e.status === 'downloading' || e.status === 'pending') {
          active++;
        }
      }
      this.entries = list;
      this.doneCount = done;
      this.activeCount = active;
      this.usedBytes = used;
      this.ready = true;
    } catch (e) {
      this.ready = true;
    } finally {
      this.refreshing = false;
    }
  }

  private spaceText(): string {
    return this.usedBytes > 0 ? formatSize(this.usedBytes) : '0 B';
  }

  private subLine(entry: OfflineEntry): string {
    if (entry.status === 'done') {
      let line = `已下载 · ${formatSize(entry.size)}`;
      if (entry.subtitleFiles && entry.subtitleFiles.length > 0) {
        line = `${line} · ${entry.subtitleFiles.length} 个字幕`;
      }
      return line;
    }
    if (entry.status === 'downloading') {
      if (entry.progress > 0) {
        const totalText = entry.size > 0 ? formatSize(entry.size) : '未知大小';
        return `下载中 ${entry.progress}% · ${formatSize(entry.downloadedBytes)} / ${totalText}`;
      }
      return entry.downloadedBytes > 0 ? `下载中 · ${formatSize(entry.downloadedBytes)}` : '下载中…';
    }
    if (entry.status === 'pending') {
      return '排队中…';
    }
    return '下载失败';
  }

  private play(entry: OfflineEntry): void {
    const res = OfflineStore.getPlaybackResource(entry);
    if (!res) {
      this.toast('离线文件不存在或已损坏');
      this.refresh(true);
      return;
    }
    const params: PlayerParams = { resource: res };
    router.pushUrl({ url: 'pages/PlayerPage', params: params });
  }

  private confirmRemove(entry: OfflineEntry): void {
    AlertDialog.show({
      title: '删除离线内容',
      message: `确定删除「${entry.title}」及其离线文件吗？`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#FF6B6B',
        action: () => {
          this.doRemove(entry);
        }
      }
    });
  }

  private async doRemove(entry: OfflineEntry): Promise<void> {
    try {
      await OfflineManager.remove(entry.id);
      this.toast('已删除');
      await this.refresh(true);
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '删除失败');
    }
  }

  private async doCancel(entry: OfflineEntry): Promise<void> {
    try {
      await OfflineManager.cancel(entry.id);
      await this.refresh(true);
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '取消失败');
    }
  }

  private async doRetry(entry: OfflineEntry): Promise<void> {
    try {
      await OfflineManager.retry(entry.id);
      this.toast('已重新加入下载');
      await this.refresh(true);
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '重试失败');
    }
  }

  build() {
    Column() {
      Row() {
        Button('‹ 返回')
          .fontSize(13)
          .height(36)
          .backgroundColor(Ui.CHIP_BG)
          .fontColor(Ui.ACCENT)
          .border({ width: 1, color: Ui.BORDER })
          .borderRadius(12)
          .onClick(() => {
            router.back();
          })
        Text('离线下载')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
          .margin({ left: 14 })
        Blank()
        Button('刷新')
          .fontSize(13)
          .height(36)
          .backgroundColor(Ui.ACCENT)
          .fontColor(Ui.ON_ACCENT)
          .borderRadius(12)
          .onClick(() => {
            this.refresh(true);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 14, bottom: 12 })

      Row() {
        Column() {
          Text('已下载')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
          Text(`${this.doneCount} 项`)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column() {
          Text('占用空间')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
          Text(this.spaceText())
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.ACCENT)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column() {
          Text('下载中')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
          Text(`${this.activeCount} 项`)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('calc(100% - 32vp)')
      .padding(16)
      .margin({ bottom: 12 })
      .backgroundColor(Ui.SURFACE)
      .border({ width: 1, color: Ui.BORDER })
      .borderRadius(16)

      if (this.ready && this.entries.length === 0) {
        Column() {
          Column() {
            Text('📥')
              .fontSize(34)
          }
          .width(84)
          .height(84)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(Ui.SURFACE)
          .border({ width: 1, color: Ui.BORDER })
          .borderRadius(24)

          Text('还没有离线内容')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Ui.TEXT)
            .margin({ top: 16 })
          Text('在详情页点击下载，或长按列表项添加到离线')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .textAlign(TextAlign.Center)
            .margin({ top: 8, left: 24, right: 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.entries, (entry: OfflineEntry) => {
            ListItem() {
              Row() {
                if (entry.posterPath !== undefined && entry.posterPath.length > 0) {
                  Image(`file://${entry.posterPath}`)
                    .width(54)
                    .height(76)
                    .objectFit(ImageFit.Cover)
                    .borderRadius(6)
                    .backgroundColor('#1C2128')
                    .margin({ right: 12 })
                } else {
                  Column() {
                    Text(entry.isAudio === true ? '🎵' : '🎬')
                      .fontSize(22)
                  }
                  .width(54)
                  .height(76)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor('#1C2128')
                  .borderRadius(6)
                  .margin({ right: 12 })
                }

                Column() {
                  Text(entry.title)
                    .fontSize(15)
                    .fontColor('#E6EDF3')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.subLine(entry))
                    .fontSize(12)
                    .fontColor('#8B949E')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 3 })
                  if (entry.status === 'downloading') {
                    Progress({ value: entry.progress, total: 100, type: ProgressType.Linear })
                      .width('100%')
                      .height(4)
                      .color('#4CC4FF')
                      .backgroundColor('#30363D')
                      .margin({ top: 6 })
                  }
                  if (entry.status === 'failed' && entry.error !== undefined && entry.error.length > 0) {
                    Text(entry.error)
                      .fontSize(11)
                      .fontColor('#FF8080')
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 4 })
                  }

                  Row() {
                    if (entry.status === 'done') {
                      Button('播放')
                        .fontSize(13)
                        .height(30)
                        .backgroundColor('#4CC4FF')
                        .fontColor('#0F1115')
                        .margin({ right: 8 })
                        .onClick(() => {
                          this.play(entry);
                        })
                      Button('删除')
                        .fontSize(13)
                        .height(30)
                        .backgroundColor('#1C2128')
                        .fontColor('#C9D1D9')
                        .onClick(() => {
                          this.confirmRemove(entry);
                        })
                    } else if (entry.status === 'downloading') {
                      Button('取消')
                        .fontSize(13)
                        .height(30)
                        .backgroundColor('#1C2128')
                        .fontColor('#C9D1D9')
                        .onClick(() => {
                          this.doCancel(entry);
                        })
                    } else if (entry.status === 'pending') {
                      Button('删除')
                        .fontSize(13)
                        .height(30)
                        .backgroundColor('#1C2128')
                        .fontColor('#FF8080')
                        .onClick(() => {
                          this.confirmRemove(entry);
                        })
                    } else {
                      Button('重试')
                        .fontSize(13)
                        .height(30)
                        .backgroundColor('#4CC4FF')
                        .fontColor('#0F1115')
                        .margin({ right: 8 })
                        .onClick(() => {
                          this.doRetry(entry);
                        })
                      Button('删除')
                        .fontSize(13)
                        .height(30)
                        .backgroundColor('#1C2128')
                        .fontColor('#FF8080')
                        .onClick(() => {
                          this.confirmRemove(entry);
                        })
                    }
                  }
                  .margin({ top: 8 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(Ui.SURFACE)
              .border({ width: 1, color: Ui.BORDER })
              .borderRadius(16)
              .alignItems(VerticalAlign.Top)
            }
          }, (entry: OfflineEntry) => `${entry.id}_${entry.status}_${entry.progress}_${entry.updatedAt}` +
            `_${entry.posterPath !== undefined && entry.posterPath.length > 0 ? 1 : 0}` +
            `_${entry.subtitleFiles !== undefined ? entry.subtitleFiles.length : 0}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0A0E14')
    .linearGradient({
      angle: 180,
      colors: [['#111C27', 0], ['#0A0E14', 0.24], ['#0A0E14', 1]]
    })
  }
}
