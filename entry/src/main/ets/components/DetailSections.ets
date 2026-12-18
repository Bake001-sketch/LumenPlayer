/**
 * 详情页附加区块复用组件：演职人员卡片、横向海报卡片（相似推荐 / 合集内容）。
 */
import { SourceConfig } from '../model/MediaModels';
import { ArtworkImage } from './ArtworkImage';

@Component
export struct PersonAvatarCard {
  @Prop name: string = '';
  @Prop role: string = '';
  @Prop imageUrl: string = '';
  @Prop avatarSize: number = 64;

  private initial(): string {
    const n = this.name.trim();
    if (n.length === 0) {
      return '?';
    }
    return n.substring(0, 1).toUpperCase();
  }

  build() {
    Column() {
      Stack() {
        Column() {
          Text(this.initial())
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor('#8B949E')
        }
        .width(this.avatarSize)
        .height(this.avatarSize)
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#1C2128')
        .borderRadius(this.avatarSize / 2)

        if (this.imageUrl.length > 0) {
          Image(this.imageUrl)
            .width(this.avatarSize)
            .height(this.avatarSize)
            .objectFit(ImageFit.Cover)
            .borderRadius(this.avatarSize / 2)
            .backgroundColor('#1C2128')
        }
      }
      .width(this.avatarSize)
      .height(this.avatarSize)

      Text(this.name)
        .fontSize(12)
        .fontColor('#E6EDF3')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .width(this.avatarSize + 20)
        .margin({ top: 6 })
      if (this.role.length > 0) {
        Text(this.role)
          .fontSize(11)
          .fontColor('#8B949E')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .width(this.avatarSize + 20)
          .margin({ top: 2 })
      }
    }
    .width(this.avatarSize + 20)
    .alignItems(HorizontalAlign.Center)
    .margin({ right: 8 })
  }
}

@Component
export struct MediaPosterCard {
  @Prop name: string = '';
  @Prop subText: string = '';
  @Prop url: string = '';
  @Prop sourceId: string = '';
  @Prop cardWidth: number = 112;
  @Prop cardHeight: number = 160;
  @Prop marginRight: number = 10;
  /** 父组件当前数据源（非响应式，与 ArtworkImage 传参方式一致） */
  source: SourceConfig | undefined = undefined;
  onTap: () => void = () => {
  };

  build() {
    Column() {
      if (this.url.length > 0) {
        ArtworkImage({
          source: this.source,
          sourceId: this.sourceId,
          url: this.url,
          widthV: this.cardWidth,
          heightV: this.cardHeight,
          radius: 8,
          fit: ImageFit.Cover,
          bgColor: '#1C2128'
        })
      } else {
        Column() {
          Text('🎬')
            .fontSize(28)
        }
        .width(this.cardWidth)
        .height(this.cardHeight)
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#1C2128')
        .borderRadius(8)
      }
      Text(this.name)
        .fontSize(12)
        .fontColor('#E6EDF3')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.cardWidth)
        .margin({ top: 6 })
      if (this.subText.length > 0) {
        Text(this.subText)
          .fontSize(11)
          .fontColor('#8B949E')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width(this.cardWidth)
          .margin({ top: 2 })
      }
    }
    .width(this.cardWidth)
    .alignItems(HorizontalAlign.Start)
    .margin({ right: this.marginRight })
    .onClick(() => {
      this.onTap();
    })
  }
}
