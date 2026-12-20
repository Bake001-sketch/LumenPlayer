import { router, promptAction } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import { ThemePrefs } from '../common/ThemePrefs';
import { BrowseTarget, LibraryStore } from '../common/LibraryStore';
import { SourceConfig, SourceType } from '../model/MediaModels';
import { SourceManager } from '../datasource/SourceManager';

const ADD_LABELS: string[] = ['WebDAV', 'Jellyfin', 'SMB'];
const ADD_TYPES: SourceType[] = [SourceType.WEBDAV, SourceType.JELLYFIN, SourceType.SMB];

@Entry
@Component
struct SourceManagePage {
  @State sources: SourceConfig[] = [];
  @State accent: string = Ui.ACCENT;
  @State onAccent: string = Ui.ON_ACCENT;
  @State formTypeIndex: number = 0;
  @State formName: string = '';
  @State formUrl: string = '';
  @State formUser: string = '';
  @State formPass: string = '';
  @State saving: boolean = false;

  aboutToAppear(): void {
    this.applyTheme();
    this.loadSources();
  }

  onPageShow(): void {
    this.applyTheme();
  }

  private applyTheme(): void {
    const preset = ThemePrefs.loadAccent();
    this.accent = preset.accent;
    this.onAccent = preset.onAccent;
  }

  private async loadSources(): Promise<void> {
    const list = await SourceManager.load();
    this.sources = list.slice();
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  private typeLabel(type: string): string {
    if (type === SourceType.LOCAL) {
      return '本机';
    }
    if (type === SourceType.WEBDAV) {
      return 'WebDAV';
    }
    if (type === SourceType.JELLYFIN) {
      return 'Jellyfin';
    }
    if (type === SourceType.SMB) {
      return 'SMB';
    }
    return type;
  }

  private sourceSubtitle(s: SourceConfig): string {
    if (s.type === SourceType.LOCAL) {
      return 'Download/com.lumen.player 本地媒体库';
    }
    const parts: string[] = [];
    if (s.url.trim().length > 0) {
      parts.push(s.url.trim());
    }
    if (s.username.trim().length > 0) {
      parts.push(s.username.trim());
    }
    return parts.join(' · ');
  }

  private async submitAdd(): Promise<void> {
    const type = ADD_TYPES[this.formTypeIndex];
    if (type === SourceType.SMB) {
      this.toast('SMB 支持即将开放');
      return;
    }
    const url = this.formUrl.trim();
    const name = this.formName.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      this.toast('请填写以 http:// 或 https:// 开头的地址');
      return;
    }
    const src: SourceConfig = {
      id: SourceManager.newId(),
      type: type,
      name: name.length > 0 ? name : ADD_LABELS[this.formTypeIndex],
      url: url,
      username: this.formUser.trim(),
      password: this.formPass,
      token: '',
      userId: ''
    };
    this.saving = true;
    try {
      // 保存前先验证地址与账号可用，避免无效来源被保存后首页无任何提示
      const provider = SourceManager.provider(type);
      if (type === SourceType.WEBDAV) {
        await provider.list(src, '');
      } else if (type === SourceType.JELLYFIN) {
        await provider.list(src, 'libraries');
      }
      await SourceManager.add(src);
      LibraryStore.markDirty();
      try {
        const all = await SourceManager.all();
        const cached = await LibraryStore.loadCachedTargets(all);
        const libs = await LibraryStore.discoverTargets(all, cached);
        const mine: BrowseTarget[] = LibraryStore.targetsOfSource(libs, src.id);
        if (mine.length > 0) {
          LibraryStore.saveLastId(mine[0].id);
        }
      } catch (e) {
        // 媒体库发现失败时仍返回首页，由首页展示连接错误与重试
      }
      this.formName = '';
      this.formUrl = '';
      this.formUser = '';
      this.formPass = '';
      await this.loadSources();
      this.toast(`已添加 ${src.name}`);
      router.back();
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '添加失败');
    } finally {
      this.saving = false;
    }
  }

  private confirmRemove(s: SourceConfig): void {
    if (s.type === SourceType.LOCAL) {
      this.toast('本机存储不可删除');
      return;
    }
    AlertDialog.show({
      title: '删除来源',
      message: `确定删除「${s.name}」吗？其内容入口将从首页移除。`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: Ui.DANGER,
        action: () => {
          this.doRemove(s);
        }
      }
    });
  }

  private async doRemove(s: SourceConfig): Promise<void> {
    await SourceManager.remove(s.id);
    LibraryStore.markDirty();
    await this.loadSources();
    this.toast(`已删除 ${s.name}`);
  }

  @Builder
  HeaderBar() {
    Row() {
      Stack() {
        Text('‹')
          .fontSize(28)
          .fontColor(Ui.TEXT)
          .margin({ bottom: 2 })
      }
      .width(38)
      .height(38)
      .borderRadius(19)
      .backgroundColor(Ui.CHIP_BG)
      .onClick(() => {
        router.back();
      })

      Text('媒体来源')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
        .margin({ left: 12 })
      Blank()
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  FieldLabel(text: string, top: number) {
    Text(text)
      .fontSize(12)
      .fontColor(Ui.TEXT_MUTED)
      .width('100%')
      .margin({ top: top, bottom: 6 })
  }

  build() {
    Stack() {
      Column() {
        this.HeaderBar()
        Scroll() {
          Column() {
            Text('已添加')
              .fontSize(13)
              .fontColor(Ui.TEXT_MUTED)
              .width('100%')
              .margin({ bottom: 8 })

            ForEach(this.sources, (s: SourceConfig) => {
              Row() {
                Column() {
                  Row() {
                    Text(s.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Ui.TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.typeLabel(s.type))
                      .fontSize(10)
                      .fontColor(this.accent)
                      .backgroundColor('#1B3444')
                      .borderRadius(8)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .margin({ left: 8 })
                  }
                  .alignItems(VerticalAlign.Center)
                  if (this.sourceSubtitle(s).length > 0) {
                    Text(this.sourceSubtitle(s))
                      .fontSize(12)
                      .fontColor(Ui.TEXT_MUTED)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .margin({ top: 4 })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if (s.type !== SourceType.LOCAL) {
                  Text('删除')
                    .fontSize(13)
                    .fontColor(Ui.DANGER)
                    .padding({ left: 12, top: 8, bottom: 8 })
                    .onClick(() => {
                      this.confirmRemove(s);
                    })
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(Ui.SURFACE)
              .borderRadius(14)
              .border({ width: 1, color: Ui.BORDER })
              .margin({ bottom: 10 })
              .alignItems(VerticalAlign.Center)
            }, (s: SourceConfig) => `${s.id}_${s.name}_${s.url}`)

            Column() {
              Text('添加来源')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Ui.TEXT)
                .width('100%')
              Text('选择协议并填写连接信息，添加后自动发现可浏览内容')
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .width('100%')
                .margin({ top: 3, bottom: 14 })

              Row() {
                ForEach(ADD_LABELS, (label: string, idx: number) => {
                  Text(label)
                    .fontSize(13)
                    .fontWeight(this.formTypeIndex === idx ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.formTypeIndex === idx ? this.onAccent : Ui.TEXT_SOFT)
                    .backgroundColor(this.formTypeIndex === idx ? this.accent : Ui.CHIP_BG)
                    .border({ width: 1, color: this.formTypeIndex === idx ? this.accent : Ui.BORDER_SOFT })
                    .textAlign(TextAlign.Center)
                    .height(40)
                    .layoutWeight(1)
                    .borderRadius(12)
                    .padding({ top: 10 })
                    .margin({ right: idx < ADD_LABELS.length - 1 ? 8 : 0 })
                    .onClick(() => {
                      this.formTypeIndex = idx;
                    })
                }, (label: string) => label)
              }
              .width('100%')

              if (ADD_TYPES[this.formTypeIndex] === SourceType.SMB) {
                Column() {
                  Text('SMB 支持即将开放')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Ui.TEXT_SOFT)
                  Text('当前版本已预留 SMB 数据源架构与入口，后续接入后可在此配置共享地址与凭据。')
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(Ui.TEXT_MUTED)
                    .margin({ top: 6 })
                }
                .width('100%')
                .padding(14)
                .backgroundColor(Ui.SURFACE_ALT)
                .borderRadius(12)
                .border({ width: 1, color: Ui.BORDER_SOFT })
                .margin({ top: 14 })
                .alignItems(HorizontalAlign.Start)
              } else {
                this.FieldLabel('名称（可选）', 14)
                TextInput({ placeholder: '例如：客厅 Jellyfin', text: this.formName })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(46)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formName = v;
                  })

                this.FieldLabel('服务器地址', 14)
                TextInput({
                  placeholder: ADD_TYPES[this.formTypeIndex] === SourceType.JELLYFIN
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
                  .height(46)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formUrl = v;
                  })

                this.FieldLabel('用户名', 14)
                TextInput({ placeholder: '输入账号', text: this.formUser })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(46)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formUser = v;
                  })

                this.FieldLabel('密码', 14)
                TextInput({ placeholder: '输入密码', text: this.formPass })
                  .fontSize(15)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(12)
                  .height(46)
                  .padding({ left: 14, right: 14 })
                  .width('100%')
                  .type(InputType.Password)
                  .onChange((v: string) => {
                    this.formPass = v;
                  })

                Button(this.saving ? '正在连接…' : '保存并连接')
                  .width('100%')
                  .height(46)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .margin({ top: 18 })
                  .backgroundColor(this.accent)
                  .fontColor(this.onAccent)
                  .borderRadius(14)
                  .enabled(!this.saving)
                  .onClick(() => {
                    this.submitAdd();
                  })
              }
            }
            .width('100%')
            .padding(16)
            .backgroundColor(Ui.SURFACE)
            .borderRadius(16)
            .border({ width: 1, color: Ui.BORDER })
            .margin({ top: 14, bottom: 32 })
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Ui.BG)

      if (this.saving) {
        Column() {
          LoadingProgress()
            .width(40)
            .height(40)
            .color(this.accent)
          Text('正在连接并发现内容…')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
            .margin({ top: 10 })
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
