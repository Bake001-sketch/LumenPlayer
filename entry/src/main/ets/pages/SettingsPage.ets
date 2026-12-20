import { router, promptAction } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import {
  ThumbSettings,
  SettingsStore,
  THUMB_LAYOUT_OPTIONS,
  THUMB_SKIP_CHOICES,
  THUMB_HIDE_DELAY_CHOICES,
  THUMB_BAR_LENGTH_OPTIONS,
  THUMB_SENSITIVITY_OPTIONS,
  ThumbLayoutOption,
  ThumbChoiceOption,
  ThumbHand
} from '../common/SettingsStore';
import { ThemePrefs, AccentPreset, ACCENT_PRESETS } from '../common/ThemePrefs';
import { AccountStore, JellyfinAccount } from '../common/AccountStore';
import { SourceManager } from '../datasource/SourceManager';
import { SourceConfig, SourceType } from '../model/MediaModels';
import { JellyfinAuth, JellyfinLoginResult, jellyfinBaseUrl } from '../datasource/jellyfin/JellyfinAuth';

interface ExtEntry {
  icon: string;
  title: string;
  subtitle: string;
  url: string;
}

const EXT_ENTRIES: ExtEntry[] = [
  { icon: '🔎', title: '发现（Seerr）', subtitle: '搜索并请求想看的影片', url: 'pages/SeerrPage' },
  { icon: '📚', title: '书籍', subtitle: '浏览与阅读电子书', url: 'pages/BooksPage' },
  { icon: '🖼️', title: '照片', subtitle: '查看照片图库', url: 'pages/PhotosPage' },
  { icon: '🛠️', title: '控制面板', subtitle: '管理服务器与插件', url: 'pages/ControlPanelPage' }
];

@Entry
@Component
struct SettingsPage {
  @State accentId: string = 'cyan';
  @State accent: string = Ui.ACCENT;
  @State onAccent: string = Ui.ON_ACCENT;
  @State accentSoft: string = Ui.ACCENT_SOFT;
  @State accentDim: string = '#29465C';
  @State thumb: ThumbSettings = new ThumbSettings();
  @State jfSources: SourceConfig[] = [];
  @State accounts: JellyfinAccount[] = [];
  @State addFormSourceId: string = '';
  @State formUrl: string = '';
  @State formUser: string = '';
  @State formPass: string = '';
  @State authBusy: boolean = false;

  aboutToAppear(): void {
    this.applyPreset(ThemePrefs.loadAccent());
    this.thumb = SettingsStore.load();
    this.loadSources();
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2200 });
  }

  private applyPreset(p: AccentPreset): void {
    this.accentId = p.id;
    this.accent = p.accent;
    this.onAccent = p.onAccent;
    this.accentSoft = p.soft;
    this.accentDim = p.dim;
  }

  private selectAccent(p: AccentPreset): void {
    ThemePrefs.saveAccentId(p.id);
    this.applyPreset(p);
    this.toast(`已应用主题：${p.name}`);
  }

  private updateThumb(mutator: (s: ThumbSettings) => void): void {
    const next = this.thumb.clone();
    mutator(next);
    this.thumb = next;
    SettingsStore.save(next);
  }

  private selectedLayoutOption(): ThumbLayoutOption {
    for (const opt of THUMB_LAYOUT_OPTIONS) {
      if (opt.id === this.thumb.layout) {
        return opt;
      }
    }
    return THUMB_LAYOUT_OPTIONS[0];
  }

  private async loadSources(): Promise<void> {
    const all = await SourceManager.load();
    const jf: SourceConfig[] = [];
    for (const s of all) {
      if (s.type === SourceType.JELLYFIN) {
        jf.push(s);
      }
    }
    this.jfSources = jf;
    this.reloadAccounts();
  }

  private reloadAccounts(): void {
    this.accounts = AccountStore.listAll();
  }

  private accountsFor(sourceId: string): JellyfinAccount[] {
    const out: JellyfinAccount[] = [];
    for (const a of this.accounts) {
      if (a.sourceId === sourceId) {
        out.push(a);
      }
    }
    out.sort((a: JellyfinAccount, b: JellyfinAccount): number => b.lastUsed - a.lastUsed);
    return out;
  }

  private isAccountActive(src: SourceConfig, acc: JellyfinAccount): boolean {
    if (src.token.length === 0 || src.userId.length === 0) {
      return false;
    }
    return src.token === acc.token && src.userId === acc.userId;
  }

  private activeAccountLabel(src: SourceConfig): string {
    if (src.username.length > 0) {
      return `当前登录：${src.username}`;
    }
    if (src.userId.length > 0) {
      return `当前用户 ID：${src.userId.substring(0, 8)}…`;
    }
    return '当前未登录';
  }

  private toggleAddForm(src: SourceConfig): void {
    if (this.addFormSourceId === src.id) {
      this.addFormSourceId = '';
      return;
    }
    this.addFormSourceId = src.id;
    this.formUrl = src.url;
    this.formUser = '';
    this.formPass = '';
  }

  private saveCurrentAccount(src: SourceConfig): void {
    if (src.token.length === 0 || src.userId.length === 0) {
      this.toast('当前数据源尚未登录，请先在首页连接它');
      return;
    }
    const display = src.username.length > 0 ? src.username : (src.name.length > 0 ? src.name : 'Jellyfin 账号');
    const draft: JellyfinAccount = {
      id: AccountStore.newId(),
      sourceId: src.id,
      name: display,
      serverUrl: jellyfinBaseUrl(src.url),
      username: src.username,
      password: src.password,
      token: src.token,
      userId: src.userId,
      lastUsed: Date.now()
    };
    const saved = AccountStore.upsert(draft);
    this.reloadAccounts();
    this.toast(`已保存当前账号：${saved.name}`);
  }

  private async switchToAccount(src: SourceConfig, acc: JellyfinAccount): Promise<void> {
    if (this.authBusy) {
      return;
    }
    this.authBusy = true;
    try {
      const pwd = acc.password.length > 0 ? acc.password
        : (acc.username === src.username ? src.password : '');
      const updated = await SourceManager.switchJellyfinAccount(src.id, acc.username, pwd, acc.token,
        acc.userId, acc.name, acc.serverUrl);
      if (!updated) {
        this.toast('切换失败：数据源不存在');
        return;
      }
      AccountStore.touch(acc.id);
      this.reloadAccounts();
      this.jfSources = this.jfSources.slice();
      this.toast(`已切换到 ${acc.name}`);
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '切换失败');
    } finally {
      this.authBusy = false;
    }
  }

  private async submitAddAccount(src: SourceConfig): Promise<void> {
    if (this.authBusy) {
      return;
    }
    const base = jellyfinBaseUrl(this.formUrl);
    const username = this.formUser.trim();
    const password = this.formPass;
    if (base.length === 0) {
      this.toast('请输入服务器地址');
      return;
    }
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      this.toast('服务器地址需以 http:// 或 https:// 开头');
      return;
    }
    if (username.length === 0) {
      this.toast('请输入用户名');
      return;
    }
    if (password.length === 0) {
      this.toast('请输入密码');
      return;
    }
    this.authBusy = true;
    try {
      const result: JellyfinLoginResult = await JellyfinAuth.login(base, username, password);
      const draft: JellyfinAccount = {
        id: AccountStore.newId(),
        sourceId: src.id,
        name: result.name,
        serverUrl: base,
        username: username,
        password: password,
        token: result.token,
        userId: result.userId,
        lastUsed: Date.now()
      };
      const saved = AccountStore.upsert(draft);
      const updated = await SourceManager.switchJellyfinAccount(src.id, saved.username, password, saved.token,
        saved.userId, saved.name, saved.serverUrl);
      if (!updated) {
        this.toast('添加失败：数据源不存在');
        return;
      }
      AccountStore.touch(saved.id);
      this.reloadAccounts();
      this.jfSources = this.jfSources.slice();
      this.addFormSourceId = '';
      this.formPass = '';
      this.toast(`已添加并切换到 ${saved.name}`);
    } catch (err) {
      const e = err as Error;
      this.toast(e.message ? e.message : '添加账号失败');
    } finally {
      this.authBusy = false;
    }
  }

  private confirmRemoveAccount(src: SourceConfig, acc: JellyfinAccount): void {
    if (this.isAccountActive(src, acc)) {
      this.toast('当前正在使用的账号不能删除');
      return;
    }
    AlertDialog.show({
      title: '删除账号',
      message: `确定从「${src.name}」移除账号「${acc.name}」吗？`,
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: Ui.DANGER,
        action: () => {
          AccountStore.remove(acc.id);
          this.reloadAccounts();
          this.toast('已删除账号');
        }
      }
    });
  }

  private openExtension(url: string): void {
    router.pushUrl({ url: url });
  }

  @Builder
  HeaderBar() {
    Row() {
      Text('‹ 返回')
        .fontSize(15)
        .fontColor(this.accent)
        .padding({ top: 6, bottom: 6, right: 10 })
        .onClick(() => {
          router.back();
        })
      Column() {
        Text('设置')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text('外观 · 拇指控制 · 多用户账号')
          .fontSize(11)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 6 })
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 16, right: 16, top: 14, bottom: 10 })
  }

  @Builder
  ThemeSection() {
    Column() {
      Text('外观 · 主题')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
      Text('选择强调色，应用于首页按钮、来源标签与加载指示')
        .fontSize(12)
        .fontColor(Ui.TEXT_MUTED)
        .margin({ top: 4 })

      Scroll() {
        Row() {
          ForEach(ACCENT_PRESETS, (p: AccentPreset) => {
            Column() {
              Stack() {
                Text(this.accentId === p.id ? '✓' : '')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(p.onAccent)
              }
              .width(34)
              .height(34)
              .borderRadius(17)
              .backgroundColor(p.accent)
              .border({ width: this.accentId === p.id ? 2 : 0, color: Ui.TEXT })

              Text(p.name)
                .fontSize(11)
                .fontWeight(this.accentId === p.id ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.accentId === p.id ? p.accent : Ui.TEXT_MUTED)
                .margin({ top: 6 })
            }
            .width(62)
            .padding({ top: 8, bottom: 8 })
            .margin({ right: 8 })
            .backgroundColor(this.accentId === p.id ? this.accentSoft : Ui.SURFACE_INPUT)
            .borderRadius(14)
            .border({ width: 1, color: this.accentId === p.id ? p.accent : Ui.BORDER_SOFT })
            .onClick(() => {
              this.selectAccent(p);
            })
          }, (p: AccentPreset) => `${p.id}_${this.accentId === p.id ? 1 : 0}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ top: 12 })

      Column() {
        Row() {
          Column() {
            Text('主题预览')
              .fontSize(11)
              .fontColor(Ui.TEXT_MUTED)
            Text('流光播放器')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(Ui.TEXT)
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button('示例按钮')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .height(32)
            .padding({ left: 12, right: 12 })
            .backgroundColor(this.accent)
            .fontColor(this.onAccent)
            .border({ width: 1, color: this.accent })
            .borderRadius(10)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row() {
          Text('选中标签')
            .fontSize(11)
            .fontColor(this.onAccent)
            .backgroundColor(this.accent)
            .border({ width: 1, color: this.accent })
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(12)
          Text('未选中标签')
            .fontSize(11)
            .fontColor(Ui.TEXT_SOFT)
            .backgroundColor(Ui.CHIP_BG)
            .border({ width: 1, color: Ui.BORDER })
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(12)
            .margin({ left: 8 })
          Text('强调文字')
            .fontSize(11)
            .fontColor(this.accent)
            .backgroundColor(this.accentSoft)
            .border({ width: 1, color: this.accentDim })
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(12)
            .margin({ left: 8 })
        }
        .width('100%')
        .margin({ top: 12 })
      }
      .width('100%')
      .padding(12)
      .backgroundColor(Ui.SURFACE_INPUT)
      .borderRadius(12)
      .border({ width: 1, color: Ui.BORDER_SOFT })
      .margin({ top: 12 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(Ui.SURFACE)
    .borderRadius(16)
    .border({ width: 1, color: Ui.BORDER })
  }

  @Builder
  ThumbSection() {
    Column() {
      Text('横屏拇指控制')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
      Text('横屏播放时的单手操作布局与交互偏好，修改后立即生效')
        .fontSize(12)
        .fontColor(Ui.TEXT_MUTED)
        .margin({ top: 4 })

      Text('布局')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 14 })
      Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
        ForEach(THUMB_LAYOUT_OPTIONS, (opt: ThumbLayoutOption) => {
          Text(opt.name)
            .fontSize(12)
            .fontWeight(this.thumb.layout === opt.id ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.thumb.layout === opt.id ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.thumb.layout === opt.id ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.thumb.layout === opt.id ? this.accent : Ui.BORDER_SOFT })
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(15)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.updateThumb((s: ThumbSettings) => {
                s.layout = opt.id;
              });
            })
        }, (opt: ThumbLayoutOption) => `${opt.id}_${this.thumb.layout === opt.id ? 1 : 0}`)
      }
      .width('100%')
      .margin({ top: 8 })

      Column() {
        Text(this.selectedLayoutOption().name)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.accent)
        Text(this.selectedLayoutOption().blurb)
          .fontSize(12)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 3 })
          .lineHeight(17)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(10)
      .backgroundColor(this.accentSoft)
      .borderRadius(10)
      .border({ width: 1, color: this.accentDim })

      Row() {
        Text('操作手')
          .fontSize(13)
          .fontColor(Ui.TEXT_SOFT)
          .layoutWeight(1)
        Text('右手')
          .fontSize(12)
          .fontWeight(this.thumb.hand === ThumbHand.RIGHT ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.thumb.hand === ThumbHand.RIGHT ? this.onAccent : Ui.TEXT_SOFT)
          .backgroundColor(this.thumb.hand === ThumbHand.RIGHT ? this.accent : Ui.CHIP_BG)
          .border({ width: 1, color: this.thumb.hand === ThumbHand.RIGHT ? this.accent : Ui.BORDER })
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(14)
          .onClick(() => {
            this.updateThumb((s: ThumbSettings) => {
              s.hand = ThumbHand.RIGHT;
            });
          })
        Text('左手')
          .fontSize(12)
          .fontWeight(this.thumb.hand === ThumbHand.LEFT ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.thumb.hand === ThumbHand.LEFT ? this.onAccent : Ui.TEXT_SOFT)
          .backgroundColor(this.thumb.hand === ThumbHand.LEFT ? this.accent : Ui.CHIP_BG)
          .border({ width: 1, color: this.thumb.hand === ThumbHand.LEFT ? this.accent : Ui.BORDER })
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(14)
          .margin({ left: 8 })
          .onClick(() => {
            this.updateThumb((s: ThumbSettings) => {
              s.hand = ThumbHand.LEFT;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 14 })

      Text('快进 / 快退步长')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 14 })
      Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
        ForEach(THUMB_SKIP_CHOICES, (sec: number) => {
          Text(`${sec} 秒`)
            .fontSize(12)
            .fontColor(this.thumb.skipSeconds === sec ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.thumb.skipSeconds === sec ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.thumb.skipSeconds === sec ? this.accent : Ui.BORDER_SOFT })
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(15)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.updateThumb((s: ThumbSettings) => {
                s.skipSeconds = sec;
              });
            })
        }, (sec: number) => `${sec}_${this.thumb.skipSeconds === sec ? 1 : 0}`)
      }
      .width('100%')
      .margin({ top: 8 })

      Text('控件自动隐藏延迟')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 6 })
      Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
        ForEach(THUMB_HIDE_DELAY_CHOICES, (ms: number) => {
          Text(`${ms / 1000} 秒`)
            .fontSize(12)
            .fontColor(this.thumb.hideDelayMs === ms ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.thumb.hideDelayMs === ms ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.thumb.hideDelayMs === ms ? this.accent : Ui.BORDER_SOFT })
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(15)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.updateThumb((s: ThumbSettings) => {
                s.hideDelayMs = ms;
              });
            })
        }, (ms: number) => `${ms}_${this.thumb.hideDelayMs === ms ? 1 : 0}`)
      }
      .width('100%')
      .margin({ top: 8 })

      Text('进度条长度')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 6 })
      Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
        ForEach(THUMB_BAR_LENGTH_OPTIONS, (opt: ThumbChoiceOption) => {
          Text(opt.name)
            .fontSize(12)
            .fontColor(this.thumb.barLength === opt.id ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.thumb.barLength === opt.id ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.thumb.barLength === opt.id ? this.accent : Ui.BORDER_SOFT })
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(15)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.updateThumb((s: ThumbSettings) => {
                s.barLength = opt.id;
              });
            })
        }, (opt: ThumbChoiceOption) => `${opt.id}_${this.thumb.barLength === opt.id ? 1 : 0}`)
      }
      .width('100%')
      .margin({ top: 8 })

      Text('拖动灵敏度')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 6 })
      Flex({ wrap: FlexWrap.Wrap, direction: FlexDirection.Row }) {
        ForEach(THUMB_SENSITIVITY_OPTIONS, (opt: ThumbChoiceOption) => {
          Text(opt.name)
            .fontSize(12)
            .fontColor(this.thumb.sensitivity === opt.id ? this.onAccent : Ui.TEXT_SOFT)
            .backgroundColor(this.thumb.sensitivity === opt.id ? this.accent : Ui.CHIP_BG)
            .border({ width: 1, color: this.thumb.sensitivity === opt.id ? this.accent : Ui.BORDER_SOFT })
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(15)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.updateThumb((s: ThumbSettings) => {
                s.sensitivity = opt.id;
              });
            })
        }, (opt: ThumbChoiceOption) => `${opt.id}_${this.thumb.sensitivity === opt.id ? 1 : 0}`)
      }
      .width('100%')
      .margin({ top: 8 })

      Row() {
        Column() {
          Text('触感反馈')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
          Text('点击按钮与进度吸附时轻微震动')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.thumb.haptics })
          .selectedColor(this.accent)
          .onChange((isOn: boolean) => {
            this.updateThumb((s: ThumbSettings) => {
              s.haptics = isOn;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 12 })

      Row() {
        Column() {
          Text('启用手势')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
          Text('拖动调进度、双击快进 / 快退、长按倍速')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.thumb.gesturesEnabled })
          .selectedColor(this.accent)
          .onChange((isOn: boolean) => {
            this.updateThumb((s: ThumbSettings) => {
              s.gesturesEnabled = isOn;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 10 })

      Row() {
        Column() {
          Text('精密模式')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
          Text('手指上移后降低拖动灵敏度，便于精确定位')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.thumb.precisionMode })
          .selectedColor(this.accent)
          .onChange((isOn: boolean) => {
            this.updateThumb((s: ThumbSettings) => {
              s.precisionMode = isOn;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 10 })

      Row() {
        Column() {
          Text('双击跳转')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
          Text('双击左右区域按步长快退 / 快进')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.thumb.doubleTapSkip })
          .selectedColor(this.accent)
          .onChange((isOn: boolean) => {
            this.updateThumb((s: ThumbSettings) => {
              s.doubleTapSkip = isOn;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 10 })

      Row() {
        Column() {
          Text('任意位置滑动调进度')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
          Text('在画面上横向拖动即可跳转进度')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.thumb.dragSeek })
          .selectedColor(this.accent)
          .onChange((isOn: boolean) => {
            this.updateThumb((s: ThumbSettings) => {
              s.dragSeek = isOn;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 10 })

      Row() {
        Column() {
          Text('跟随主题色')
            .fontSize(13)
            .fontColor(Ui.TEXT_SOFT)
          Text('播放器控件使用应用强调色')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.thumb.followThemeColor })
          .selectedColor(this.accent)
          .onChange((isOn: boolean) => {
            this.updateThumb((s: ThumbSettings) => {
              s.followThemeColor = isOn;
            });
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 10 })

      Text(`控件不透明度 ${Math.round(this.thumb.chromeOpacity * 100)}%`)
        .fontSize(13)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 14 })
      Slider({
        value: this.thumb.chromeOpacity,
        min: 0.1,
        max: 1,
        step: 0.05,
        style: SliderStyle.OutSet
      })
        .width('100%')
        .blockColor(Ui.TEXT)
        .trackColor(Ui.SURFACE_INPUT)
        .selectedColor(this.accent)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.updateThumb((s: ThumbSettings) => {
            let v = value;
            if (v < 0.1) {
              v = 0.1;
            }
            if (v > 1) {
              v = 1;
            }
            s.chromeOpacity = v;
          });
        })

      Text(`按钮缩放 ${Math.round(this.thumb.buttonScale * 100)}%`)
        .fontSize(13)
        .fontColor(Ui.TEXT_SOFT)
        .width('100%')
        .margin({ top: 10 })
      Slider({
        value: this.thumb.buttonScale,
        min: 0.7,
        max: 1.4,
        step: 0.05,
        style: SliderStyle.OutSet
      })
        .width('100%')
        .blockColor(Ui.TEXT)
        .trackColor(Ui.SURFACE_INPUT)
        .selectedColor(this.accent)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.updateThumb((s: ThumbSettings) => {
            let v = value;
            if (v < 0.7) {
              v = 0.7;
            }
            if (v > 1.4) {
              v = 1.4;
            }
            s.buttonScale = v;
          });
        })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(Ui.SURFACE)
    .borderRadius(16)
    .border({ width: 1, color: Ui.BORDER })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  AccountSection() {
    Column() {
      Text('账号与多用户')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
      Text('为 Jellyfin 数据源保存多个账号，随时切换观看进度与收藏')
        .fontSize(12)
        .fontColor(Ui.TEXT_MUTED)
        .margin({ top: 4 })

      if (this.jfSources.length === 0) {
        Column() {
          Text('请先在首页添加 Jellyfin 数据源')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(Ui.TEXT_SOFT)
          Text('添加并登录后，回到这里即可保存当前账号或添加更多账号。')
            .fontSize(11)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 4 })
            .lineHeight(16)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(12)
        .backgroundColor(Ui.SURFACE_ALT)
        .borderRadius(12)
        .border({ width: 1, color: Ui.BORDER_SOFT })
        .margin({ top: 12 })
      } else {
        ForEach(this.jfSources, (src: SourceConfig) => {
          Column() {
            Row() {
              Column() {
                Text(src.name)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Ui.TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(src.url)
                  .fontSize(11)
                  .fontColor(Ui.TEXT_MUTED)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ top: 2 })
                Text(this.activeAccountLabel(src))
                  .fontSize(11)
                  .fontColor(this.accent)
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')

            Row() {
              Button('保存当前账号')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .height(32)
                .padding({ left: 12, right: 12 })
                .backgroundColor(this.accentSoft)
                .fontColor(this.accent)
                .border({ width: 1, color: this.accentDim })
                .borderRadius(10)
                .onClick(() => {
                  this.saveCurrentAccount(src);
                })
              Blank()
              Button(this.addFormSourceId === src.id ? '收起' : '＋ 添加账号')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .height(32)
                .padding({ left: 12, right: 12 })
                .backgroundColor(this.addFormSourceId === src.id ? Ui.CHIP_BG : this.accent)
                .fontColor(this.addFormSourceId === src.id ? this.accent : this.onAccent)
                .border({ width: 1, color: this.addFormSourceId === src.id ? Ui.BORDER : this.accent })
                .borderRadius(10)
                .onClick(() => {
                  this.toggleAddForm(src);
                })
            }
            .width('100%')
            .margin({ top: 10 })

            if (this.accountsFor(src.id).length === 0) {
              Text('暂无已保存账号，可点击「保存当前账号」或「＋ 添加账号」')
                .fontSize(11)
                .fontColor(Ui.TEXT_MUTED)
                .width('100%')
                .margin({ top: 10 })
            } else {
              Column() {
                ForEach(this.accountsFor(src.id), (acc: JellyfinAccount) => {
                  Row() {
                    Column() {
                      Row() {
                        Text(acc.name)
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(Ui.TEXT)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (this.isAccountActive(src, acc)) {
                          Text('当前')
                            .fontSize(10)
                            .fontColor(this.onAccent)
                            .backgroundColor(this.accent)
                            .border({ width: 1, color: this.accent })
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .borderRadius(8)
                            .margin({ left: 6 })
                        }
                      }
                      .alignItems(VerticalAlign.Center)

                      Text(acc.username.length > 0 ? `${acc.username} · ${acc.serverUrl}` : acc.serverUrl)
                        .fontSize(11)
                        .fontColor(Ui.TEXT_MUTED)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .margin({ top: 2 })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (!this.isAccountActive(src, acc)) {
                      Button('切换')
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .height(30)
                        .padding({ left: 12, right: 12 })
                        .backgroundColor(this.accent)
                        .fontColor(this.onAccent)
                        .border({ width: 1, color: this.accent })
                        .borderRadius(9)
                        .onClick(() => {
                          this.switchToAccount(src, acc);
                        })
                      Button('删除')
                        .fontSize(12)
                        .height(30)
                        .padding({ left: 12, right: 12 })
                        .backgroundColor(Ui.SURFACE_INPUT)
                        .fontColor(Ui.DANGER)
                        .border({ width: 1, color: Ui.BORDER })
                        .borderRadius(9)
                        .margin({ left: 8 })
                        .onClick(() => {
                          this.confirmRemoveAccount(src, acc);
                        })
                    }
                  }
                  .width('100%')
                  .padding({ top: 9, bottom: 9 })
                  .alignItems(VerticalAlign.Center)
                  .border({ width: { bottom: 1 }, color: Ui.BORDER_SOFT })
                }, (acc: JellyfinAccount) => `${acc.id}_${this.isAccountActive(src, acc) ? 1 : 0}`)
              }
              .width('100%')
              .margin({ top: 8 })
            }

            if (this.addFormSourceId === src.id) {
              Column() {
                Text('服务器地址')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ bottom: 6 })
                TextInput({ placeholder: 'http://192.168.1.10:8096', text: this.formUrl })
                  .fontSize(14)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(10)
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formUrl = v;
                  })

                Text('用户名')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ top: 10, bottom: 6 })
                TextInput({ placeholder: '输入用户名', text: this.formUser })
                  .fontSize(14)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(10)
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .width('100%')
                  .onChange((v: string) => {
                    this.formUser = v;
                  })

                Text('密码')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width('100%')
                  .margin({ top: 10, bottom: 6 })
                TextInput({ placeholder: '输入密码', text: this.formPass })
                  .fontSize(14)
                  .fontColor(Ui.TEXT)
                  .placeholderColor(Ui.TEXT_FAINT)
                  .caretColor(this.accent)
                  .backgroundColor(Ui.SURFACE_INPUT)
                  .border({ width: 1, color: Ui.BORDER })
                  .borderRadius(10)
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .width('100%')
                  .type(InputType.Password)
                  .onChange((v: string) => {
                    this.formPass = v;
                  })

                Row() {
                  Button(this.authBusy ? '登录中…' : '登录并切换')
                    .layoutWeight(1)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .height(42)
                    .backgroundColor(this.accent)
                    .fontColor(this.onAccent)
                    .border({ width: 1, color: this.accent })
                    .borderRadius(11)
                    .enabled(!this.authBusy)
                    .onClick(() => {
                      this.submitAddAccount(src);
                    })
                  Button('取消')
                    .fontSize(13)
                    .height(42)
                    .width(72)
                    .margin({ left: 8 })
                    .backgroundColor(Ui.CHIP_BG)
                    .fontColor(Ui.TEXT_SOFT)
                    .border({ width: 1, color: Ui.BORDER })
                    .borderRadius(11)
                    .onClick(() => {
                      this.addFormSourceId = '';
                    })
                }
                .width('100%')
                .margin({ top: 12 })

                Text('仅保存登录令牌与用户信息，不保存明文密码')
                  .fontSize(11)
                  .fontColor(Ui.TEXT_FAINT)
                  .margin({ top: 8 })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding(12)
              .backgroundColor(Ui.SURFACE_INPUT)
              .borderRadius(12)
              .border({ width: 1, color: Ui.BORDER_SOFT })
              .margin({ top: 10 })
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(Ui.SURFACE_ALT)
          .borderRadius(14)
          .border({ width: 1, color: Ui.BORDER_SOFT })
          .margin({ top: 12 })
          .alignItems(HorizontalAlign.Start)
        }, (src: SourceConfig) => `${src.id}_${src.userId}_${src.token}_${src.username}_${this.addFormSourceId === src.id ? 1 : 0}`)
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(Ui.SURFACE)
    .borderRadius(16)
    .border({ width: 1, color: Ui.BORDER })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ExtensionSection() {
    Column() {
      Text('扩展功能')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
      Text('更多播放与媒体管理能力')
        .fontSize(12)
        .fontColor(Ui.TEXT_MUTED)
        .margin({ top: 4 })
      Column() {
        ForEach(EXT_ENTRIES, (entry: ExtEntry) => {
          Row() {
            Text(entry.icon)
              .fontSize(18)
              .width(32)
              .textAlign(TextAlign.Center)
            Column() {
              Text(entry.title)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Ui.TEXT)
              Text(entry.subtitle)
                .fontSize(11)
                .fontColor(Ui.TEXT_MUTED)
                .margin({ top: 2 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .margin({ left: 8 })
            Text('›')
              .fontSize(20)
              .fontColor(Ui.TEXT_MUTED)
              .margin({ left: 8 })
          }
          .width('100%')
          .padding({ top: 11, bottom: 11 })
          .alignItems(VerticalAlign.Center)
          .border({ width: { bottom: 1 }, color: Ui.BORDER_SOFT })
          .onClick(() => {
            this.openExtension(entry.url);
          })
        }, (entry: ExtEntry) => entry.url)
      }
      .width('100%')
      .margin({ top: 10 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(Ui.SURFACE)
    .borderRadius(16)
    .border({ width: 1, color: Ui.BORDER })
  }

  @Builder
  AboutSection() {
    Column() {
      Text('关于')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(Ui.TEXT)
      Row() {
        Column() {
          Text('L')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.accent)
        }
        .width(52)
        .height(52)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.accentSoft)
        .borderRadius(16)
        .border({ width: 1, color: this.accentDim })

        Column() {
          Text('流光播放器')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
          Text('LumenPlayer · 版本 0.1.0（HarmonyOS NEXT）')
            .fontSize(12)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 12 })
      }
      .width('100%')
      .margin({ top: 14 })
      .alignItems(VerticalAlign.Center)

      Text('以 MIT 许可发布，原生 ArkTS 独立实现。感谢 Fladder 等项目对界面与交互设计的启发。')
        .fontSize(12)
        .fontColor(Ui.TEXT_MUTED)
        .lineHeight(18)
        .width('100%')
        .margin({ top: 12 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(Ui.SURFACE)
    .borderRadius(16)
    .border({ width: 1, color: Ui.BORDER })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.HeaderBar()
      Scroll() {
        Column({ space: 14 }) {
          this.ThemeSection()
          this.ThumbSection()
          this.AccountSection()
          this.ExtensionSection()
          this.AboutSection()
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 32 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
    .linearGradient({
      angle: 180,
      colors: [['#111C27', 0], ['#0A0E14', 0.24], ['#0A0E14', 1]]
    })
  }
}
