/**
 * 统一海报/背景图组件：
 * - WebDAV：通过 ArtworkCache 带 Basic 鉴权下载到沙箱后以 Image(file://...) 显示；
 * - 其他数据源（Jellyfin 等）：保持直接 Image(url) 逻辑；
 * - 加载中/失败：显示占位背景色（bgColor）。
 */
import { SourceConfig, SourceType } from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';
import { ArtworkCache } from '../common/ArtworkCache';

@Component
export struct ArtworkImage {
  @Prop @Watch('onInputsChange') url: string = '';
  @Prop @Watch('onInputsChange') sourceId: string = '';
  @Prop widthV: number = 46;
  @Prop heightV: number = 64;
  @Prop radius: number = 6;
  @Prop fit: ImageFit = ImageFit.Cover;
  @Prop bgColor: string = '#1C2128';
  @Prop marginRight: number = 0;
  /** 由父组件传入当前数据源；非响应式成员，若与 sourceId 不一致会按 sourceId 重新查找 */
  source: SourceConfig | undefined = undefined;
  @State localUri: string = '';
  @State directUri: string = '';
  private token: number = 0;

  aboutToAppear(): void {
    this.refresh();
  }

  onInputsChange(propName: string): void {
    this.refresh();
  }

  private dimWidth(): Length {
    return this.widthV > 0 ? this.widthV : '100%';
  }

  private dimHeight(): Length {
    return this.heightV > 0 ? this.heightV : '100%';
  }

  private async refresh(): Promise<void> {
    this.token++;
    const myToken = this.token;
    const url = this.url;
    if (url.length === 0) {
      this.localUri = '';
      this.directUri = '';
      return;
    }
    let src = this.source;
    if (this.sourceId.length > 0 && (src === undefined || src.id !== this.sourceId)) {
      const list = await SourceManager.load();
      let found: SourceConfig | undefined = undefined;
      for (const s of list) {
        if (s.id === this.sourceId) {
          found = s;
        }
      }
      if (myToken !== this.token) {
        return;
      }
      src = found;
      this.source = src;
    }
    if (src === undefined || src.type !== SourceType.WEBDAV) {
      this.localUri = '';
      this.directUri = url;
      return;
    }
    this.directUri = '';
    this.localUri = '';
    const uri = await ArtworkCache.resolve(src, url);
    if (myToken !== this.token) {
      return;
    }
    this.localUri = uri;
  }

  build() {
    Stack() {
      if (this.localUri.length > 0) {
        Image(this.localUri)
          .width('100%')
          .height('100%')
          .objectFit(this.fit)
      } else if (this.directUri.length > 0) {
        Image(this.directUri)
          .width('100%')
          .height('100%')
          .objectFit(this.fit)
      }
    }
    .width(this.dimWidth())
    .height(this.dimHeight())
    .backgroundColor(this.bgColor)
    .borderRadius(this.radius)
    .clip(true)
    .margin({ right: this.marginRight })
  }
}
