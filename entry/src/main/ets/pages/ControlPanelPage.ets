import { router, promptAction } from '@kit.ArkUI';
import { Ui } from '../common/UiTheme';
import { SourceManager } from '../datasource/SourceManager';
import { SourceConfig, SourceType } from '../model/MediaModels';
import {
  JellyfinAdmin,
  JfSystemInfo,
  JfSessionInfo,
  JfTaskInfo,
  JfLibraryInfo,
  JfUserInfo,
  formatJfTime
} from '../datasource/jellyfin/JellyfinAdmin';

const CP_TABS: string[] = ['概览', '会话', '任务', '媒体库', '用户'];

function emptySystemInfo(): JfSystemInfo {
  return {
    serverName: '',
    version: '',
    operatingSystem: '',
    architecture: '',
    productName: '',
    hasPendingRestart: false,
    startupWizardCompleted: false,
    serverId: ''
  };
}

@Entry
@Component
struct ControlPanelPage {
  @State booting: boolean = true;
  @State sources: SourceConfig[] = [];
  @State selectedSourceId: string = '';
  @State activeTab: number = 0;

  @State systemInfo: JfSystemInfo = emptySystemInfo();
  @State hasSystemInfo: boolean = false;
  @State systemLoading: boolean = false;
  @State systemError: string = '';

  @State sessions: JfSessionInfo[] = [];
  @State sessionsLoading: boolean = false;
  @State sessionsError: string = '';

  @State tasks: JfTaskInfo[] = [];
  @State tasksLoading: boolean = false;
  @State tasksError: string = '';

  @State libraries: JfLibraryInfo[] = [];
  @State librariesLoading: boolean = false;
  @State librariesError: string = '';

  @State users: JfUserInfo[] = [];
  @State usersLoading: boolean = false;
  @State usersError: string = '';

  @State taskBusyIds: string[] = [];

  private admin: JellyfinAdmin | null = null;
  private adminSourceId: string = '';
  private dataToken: number = 0;

  aboutToAppear(): void {
    this.initSources();
  }

  private toast(msg: string): void {
    promptAction.showToast({ message: msg, duration: 2200 });
  }

  private async initSources(): Promise<void> {
    this.booting = true;
    let jf: SourceConfig[] = [];
    try {
      const all = await SourceManager.load();
      for (const s of all) {
        if (s.type === SourceType.JELLYFIN) {
          jf.push(s);
        }
      }
    } catch (e) {
      jf = [];
    }
    this.sources = jf;
    if (jf.length > 0) {
      let prefer = jf[0];
      for (const s of jf) {
        if (s.token.length > 0 && s.userId.length > 0) {
          prefer = s;
          break;
        }
      }
      this.selectedSourceId = prefer.id;
    }
    this.booting = false;
    if (jf.length > 0) {
      this.refreshAll();
    }
  }

  private currentSource(): SourceConfig | undefined {
    for (const s of this.sources) {
      if (s.id === this.selectedSourceId) {
        return s;
      }
    }
    return undefined;
  }

  private getAdmin(): JellyfinAdmin | null {
    const src = this.currentSource();
    if (!src) {
      return null;
    }
    if (!this.admin || this.adminSourceId !== src.id) {
      this.admin = new JellyfinAdmin(src);
      this.adminSourceId = src.id;
    }
    return this.admin;
  }

  private isAnyLoading(): boolean {
    return this.systemLoading || this.sessionsLoading || this.tasksLoading ||
      this.librariesLoading || this.usersLoading;
  }

  private selectSource(id: string): void {
    if (id === this.selectedSourceId) {
      return;
    }
    this.selectedSourceId = id;
    this.admin = null;
    this.adminSourceId = '';
    this.dataToken++;
    this.resetData();
    this.refreshAll();
  }

  private resetData(): void {
    this.systemInfo = emptySystemInfo();
    this.hasSystemInfo = false;
    this.systemError = '';
    this.sessions = [];
    this.sessionsError = '';
    this.tasks = [];
    this.tasksError = '';
    this.libraries = [];
    this.librariesError = '';
    this.users = [];
    this.usersError = '';
    this.taskBusyIds = [];
  }

  private refreshAll(): void {
    if (!this.getAdmin()) {
      return;
    }
    this.loadOverview();
    this.loadSessions();
    this.loadTasks();
    this.loadLibraries();
    this.loadUsers();
  }

  private async loadOverview(): Promise<void> {
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    const token = this.dataToken;
    this.systemLoading = true;
    this.systemError = '';
    try {
      const info = await admin.getSystemInfo();
      if (token !== this.dataToken) {
        return;
      }
      this.systemInfo = info;
      this.hasSystemInfo = true;
    } catch (err) {
      if (token !== this.dataToken) {
        return;
      }
      const e = err as Error;
      this.systemError = e && e.message ? e.message : '加载失败';
    } finally {
      if (token === this.dataToken) {
        this.systemLoading = false;
      }
    }
  }

  private async loadSessions(): Promise<void> {
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    const token = this.dataToken;
    this.sessionsLoading = true;
    this.sessionsError = '';
    try {
      const list = await admin.getSessions();
      if (token !== this.dataToken) {
        return;
      }
      this.sessions = list;
    } catch (err) {
      if (token !== this.dataToken) {
        return;
      }
      const e = err as Error;
      this.sessionsError = e && e.message ? e.message : '加载失败';
    } finally {
      if (token === this.dataToken) {
        this.sessionsLoading = false;
      }
    }
  }

  private async loadTasks(): Promise<void> {
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    const token = this.dataToken;
    this.tasksLoading = true;
    this.tasksError = '';
    try {
      const list = await admin.getScheduledTasks();
      if (token !== this.dataToken) {
        return;
      }
      this.tasks = list;
    } catch (err) {
      if (token !== this.dataToken) {
        return;
      }
      const e = err as Error;
      this.tasksError = e && e.message ? e.message : '加载失败';
    } finally {
      if (token === this.dataToken) {
        this.tasksLoading = false;
      }
    }
  }

  private async loadLibraries(): Promise<void> {
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    const token = this.dataToken;
    this.librariesLoading = true;
    this.librariesError = '';
    try {
      const list = await admin.getLibraries();
      if (token !== this.dataToken) {
        return;
      }
      this.libraries = list;
    } catch (err) {
      if (token !== this.dataToken) {
        return;
      }
      const e = err as Error;
      this.librariesError = e && e.message ? e.message : '加载失败';
    } finally {
      if (token === this.dataToken) {
        this.librariesLoading = false;
      }
    }
  }

  private async loadUsers(): Promise<void> {
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    const token = this.dataToken;
    this.usersLoading = true;
    this.usersError = '';
    try {
      const list = await admin.getUsers();
      if (token !== this.dataToken) {
        return;
      }
      this.users = list;
    } catch (err) {
      if (token !== this.dataToken) {
        return;
      }
      const e = err as Error;
      this.usersError = e && e.message ? e.message : '加载失败';
    } finally {
      if (token === this.dataToken) {
        this.usersLoading = false;
      }
    }
  }

  private switchTab(tab: number): void {
    this.activeTab = tab;
    if (tab === 0 && !this.hasSystemInfo && this.systemError.length === 0 && !this.systemLoading) {
      this.loadOverview();
    } else if (tab === 1 && this.sessions.length === 0 && this.sessionsError.length === 0 && !this.sessionsLoading) {
      this.loadSessions();
    } else if (tab === 2 && this.tasks.length === 0 && this.tasksError.length === 0 && !this.tasksLoading) {
      this.loadTasks();
    } else if (tab === 3 && this.libraries.length === 0 && this.librariesError.length === 0 && !this.librariesLoading) {
      this.loadLibraries();
    } else if (tab === 4 && this.users.length === 0 && this.usersError.length === 0 && !this.usersLoading) {
      this.loadUsers();
    }
  }

  private isTaskBusy(id: string): boolean {
    return this.taskBusyIds.indexOf(id) >= 0;
  }

  private addTaskBusy(id: string): void {
    if (this.taskBusyIds.indexOf(id) < 0) {
      const next = this.taskBusyIds.slice();
      next.push(id);
      this.taskBusyIds = next;
    }
  }

  private removeTaskBusy(id: string): void {
    if (this.taskBusyIds.indexOf(id) >= 0) {
      const next: string[] = [];
      for (const k of this.taskBusyIds) {
        if (k !== id) {
          next.push(k);
        }
      }
      this.taskBusyIds = next;
    }
  }

  private async runTask(task: JfTaskInfo): Promise<void> {
    if (this.isTaskBusy(task.id) || task.id.length === 0) {
      return;
    }
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    this.addTaskBusy(task.id);
    try {
      await admin.runTask(task.id);
      this.toast('已开始运行任务');
      await this.loadTasks();
    } catch (err) {
      const e = err as Error;
      this.toast(e && e.message ? e.message : '操作失败');
    } finally {
      this.removeTaskBusy(task.id);
    }
  }

  private async stopTask(task: JfTaskInfo): Promise<void> {
    if (this.isTaskBusy(task.id) || task.id.length === 0) {
      return;
    }
    const admin = this.getAdmin();
    if (!admin) {
      return;
    }
    this.addTaskBusy(task.id);
    try {
      await admin.stopTask(task.id);
      this.toast('已停止任务');
      await this.loadTasks();
    } catch (err) {
      const e = err as Error;
      this.toast(e && e.message ? e.message : '操作失败');
    } finally {
      this.removeTaskBusy(task.id);
    }
  }

  private taskStateLabel(state: string): string {
    if (state === 'Running') {
      return '运行中';
    }
    if (state === 'Cancelling') {
      return '取消中';
    }
    if (state === 'Idle') {
      return '空闲';
    }
    return state.length > 0 ? state : '未知';
  }

  private taskStateColor(state: string): string {
    if (state === 'Running') {
      return Ui.ACCENT;
    }
    if (state === 'Cancelling') {
      return Ui.STAR;
    }
    return Ui.TEXT_MUTED;
  }

  private taskStateBg(state: string): string {
    if (state === 'Running') {
      return Ui.ACCENT_SOFT;
    }
    if (state === 'Cancelling') {
      return '#3A2E12';
    }
    return Ui.CHIP_BG;
  }

  private resultLabel(status: string): string {
    if (status === 'Completed') {
      return '成功';
    }
    if (status === 'Failed') {
      return '失败';
    }
    if (status === 'Cancelled') {
      return '已取消';
    }
    if (status === 'Aborted') {
      return '已中止';
    }
    return status.length > 0 ? status : '未知';
  }

  private resultColor(status: string): string {
    if (status === 'Completed') {
      return Ui.SUCCESS;
    }
    if (status === 'Failed' || status === 'Aborted') {
      return Ui.DANGER;
    }
    return Ui.TEXT_MUTED;
  }

  private collectionTypeLabel(t: string): string {
    switch (t) {
      case 'movies':
        return '电影';
      case 'tvshows':
        return '剧集';
      case 'music':
        return '音乐';
      case 'musicvideos':
        return '音乐视频';
      case 'homevideos':
        return '家庭视频';
      case 'boxsets':
        return '合集';
      case 'books':
        return '书籍';
      case 'photos':
        return '照片';
      case 'livetv':
        return '直播电视';
      case 'playlists':
        return '播放列表';
      case 'folders':
        return '文件夹';
      default:
        return t.length > 0 ? t : '未分类';
    }
  }

  private sessionDeviceText(s: JfSessionInfo): string {
    const bits: string[] = [];
    if (s.deviceName.length > 0) {
      bits.push(s.deviceName);
    }
    if (s.deviceType.length > 0 && s.deviceType !== s.deviceName) {
      bits.push(s.deviceType);
    }
    if (s.client.length > 0) {
      bits.push(s.client);
    }
    return bits.length > 0 ? bits.join(' · ') : '未知设备';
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
      Text('控制面板')
        .fontColor(Ui.TEXT)
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .margin({ left: 8 })
      Blank()
      if (this.sources.length > 0) {
        Button(this.isAnyLoading() ? '刷新中…' : '刷新')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(Ui.ACCENT)
          .backgroundColor(Ui.ACCENT_SOFT)
          .border({ width: 1, color: Ui.ACCENT })
          .borderRadius(8)
          .height(32)
          .padding({ left: 12, right: 12 })
          .enabled(!this.isAnyLoading())
          .onClick(() => {
            this.refreshAll();
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  sourceBar() {
    Scroll() {
      Row() {
        ForEach(this.sources, (s: SourceConfig) => {
          Text(s.name.length > 0 ? s.name : s.url)
            .fontSize(12)
            .fontWeight(s.id === this.selectedSourceId ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(s.id === this.selectedSourceId ? Ui.ON_ACCENT : Ui.TEXT_SOFT)
            .backgroundColor(s.id === this.selectedSourceId ? Ui.ACCENT : Ui.CHIP_BG)
            .border({ width: 1, color: s.id === this.selectedSourceId ? Ui.ACCENT : Ui.BORDER })
            .borderRadius(15)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .margin({ right: 8 })
            .maxLines(1)
            .onClick(() => {
              this.selectSource(s.id);
            })
        }, (s: SourceConfig) => s.id)
      }
      .padding({ left: 16, right: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .margin({ bottom: 6 })
  }

  @Builder
  tabBar() {
    Scroll() {
      Row() {
        ForEach(CP_TABS, (label: string, index: number) => {
          Text(label)
            .fontSize(13)
            .fontWeight(this.activeTab === index ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(this.activeTab === index ? Ui.ON_ACCENT : Ui.TEXT_SOFT)
            .backgroundColor(this.activeTab === index ? Ui.ACCENT : Ui.CHIP_BG)
            .border({ width: 1, color: this.activeTab === index ? Ui.ACCENT : Ui.BORDER })
            .borderRadius(16)
            .padding({ left: 16, right: 16, top: 7, bottom: 7 })
            .margin({ right: 8 })
            .onClick(() => {
              this.switchTab(index);
            })
        }, (label: string, index: number) => `${index}_${label}`)
      }
      .padding({ left: 16, right: 8, top: 4, bottom: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  overviewView() {
    if (this.systemLoading && !this.hasSystemInfo) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在获取服务器信息…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.systemError.length > 0 && !this.hasSystemInfo) {
      Column() {
        Text('加载失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.systemError)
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
            this.loadOverview();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (!this.hasSystemInfo) {
      Column() {
        Text('暂无服务器信息')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Scroll() {
        Column() {
          if (this.systemError.length > 0) {
            Row() {
              Text(this.systemError)
                .fontSize(12)
                .fontColor(Ui.DANGER)
                .layoutWeight(1)
              Text('重试')
                .fontSize(12)
                .fontColor(Ui.ACCENT)
                .margin({ left: 10 })
                .onClick(() => {
                  this.loadOverview();
                })
            }
            .width('100%')
            .padding(10)
            .margin({ bottom: 10 })
            .backgroundColor('#2B1716')
            .border({ width: 1, color: Ui.DANGER })
            .borderRadius(10)
            .alignItems(VerticalAlign.Center)
          }

          Column() {
            Row() {
              Row() {
                Text(this.systemInfo.serverName.length > 0
                  ? this.systemInfo.serverName.substring(0, 1).toUpperCase()
                  : 'J')
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Ui.ON_ACCENT)
              }
              .width(44)
              .height(44)
              .borderRadius(12)
              .backgroundColor(Ui.ACCENT)
              .justifyContent(FlexAlign.Center)

              Column() {
                Text(this.systemInfo.serverName)
                  .fontSize(17)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Ui.TEXT)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                Text(this.systemInfo.productName.length > 0 ? this.systemInfo.productName : 'Jellyfin Server')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .margin({ top: 3 })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 12 })

              Text(this.systemInfo.hasPendingRestart ? '需要重启' : '运行正常')
                .fontSize(11)
                .fontColor(this.systemInfo.hasPendingRestart ? Ui.STAR : Ui.SUCCESS)
                .backgroundColor(this.systemInfo.hasPendingRestart ? '#3A2E12' : '#16301F')
                .borderRadius(6)
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .margin({ left: 8 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Row() {
              Text('版本')
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .width(78)
              Text(this.systemInfo.version.length > 0 ? this.systemInfo.version : '—')
                .fontSize(13)
                .fontColor(Ui.TEXT_SOFT)
                .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 16 })
            .alignItems(VerticalAlign.Top)

            Row() {
              Text('操作系统')
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .width(78)
              Text(this.systemInfo.operatingSystem.length > 0 ? this.systemInfo.operatingSystem : '—')
                .fontSize(13)
                .fontColor(Ui.TEXT_SOFT)
                .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 10 })
            .alignItems(VerticalAlign.Top)

            Row() {
              Text('系统架构')
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .width(78)
              Text(this.systemInfo.architecture.length > 0 ? this.systemInfo.architecture : '—')
                .fontSize(13)
                .fontColor(Ui.TEXT_SOFT)
                .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 10 })
            .alignItems(VerticalAlign.Top)

            Row() {
              Text('安装向导')
                .fontSize(12)
                .fontColor(Ui.TEXT_MUTED)
                .width(78)
              Text(this.systemInfo.startupWizardCompleted ? '已完成' : '未完成')
                .fontSize(13)
                .fontColor(Ui.TEXT_SOFT)
                .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 10 })
            .alignItems(VerticalAlign.Top)

            if (this.systemInfo.serverId.length > 0) {
              Row() {
                Text('服务器 ID')
                  .fontSize(12)
                  .fontColor(Ui.TEXT_MUTED)
                  .width(78)
                Text(this.systemInfo.serverId)
                  .fontSize(12)
                  .fontColor(Ui.TEXT_SOFT)
                  .layoutWeight(1)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .margin({ top: 10 })
              .alignItems(VerticalAlign.Top)
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Ui.SURFACE)
          .border({ width: 1, color: Ui.BORDER_SOFT })
          .borderRadius(14)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 20 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  sessionsView() {
    if (this.sessionsLoading && this.sessions.length === 0) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在获取活动会话…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.sessionsError.length > 0 && this.sessions.length === 0) {
      Column() {
        Text('加载失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.sessionsError)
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
            this.loadSessions();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (this.sessions.length === 0) {
      Column() {
        Text('暂无活动会话')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Column() {
        if (this.sessionsError.length > 0) {
          Row() {
            Text(this.sessionsError)
              .fontSize(12)
              .fontColor(Ui.DANGER)
              .layoutWeight(1)
            Text('重试')
              .fontSize(12)
              .fontColor(Ui.ACCENT)
              .margin({ left: 10 })
              .onClick(() => {
                this.loadSessions();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
          .alignItems(VerticalAlign.Center)
        }
        List({ space: 10 }) {
          ForEach(this.sessions, (s: JfSessionInfo) => {
            ListItem() {
              Column() {
                Row() {
                  Row() {
                    Text(s.userName.length > 0 ? s.userName.substring(0, 1).toUpperCase() : '?')
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(Ui.ACCENT)
                  }
                  .width(36)
                  .height(36)
                  .borderRadius(18)
                  .backgroundColor(Ui.ACCENT_SOFT)
                  .justifyContent(FlexAlign.Center)

                  Column() {
                    Row() {
                      Text(s.userName)
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Ui.TEXT)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (s.client.length > 0) {
                        Text(s.client)
                          .fontSize(10)
                          .fontColor(Ui.ACCENT)
                          .backgroundColor(Ui.ACCENT_SOFT)
                          .borderRadius(4)
                          .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                          .margin({ left: 6 })
                          .maxLines(1)
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Text(this.sessionDeviceText(s))
                      .fontSize(12)
                      .fontColor(Ui.TEXT_MUTED)
                      .margin({ top: 4 })
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  .margin({ left: 10 })

                  Text(s.hasNowPlaying ? (s.isPaused ? '已暂停' : '播放中') : '空闲')
                    .fontSize(11)
                    .fontColor(s.hasNowPlaying ? (s.isPaused ? Ui.STAR : Ui.SUCCESS) : Ui.TEXT_MUTED)
                    .backgroundColor(s.hasNowPlaying ? (s.isPaused ? '#3A2E12' : '#16301F') : Ui.CHIP_BG)
                    .borderRadius(6)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .margin({ left: 8 })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (s.hasNowPlaying) {
                  Column() {
                    Text(`正在播放：${s.nowPlaying.name}`)
                      .fontSize(13)
                      .fontColor(Ui.TEXT)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (s.nowPlaying.subTitle.length > 0) {
                      Text(s.nowPlaying.subTitle)
                        .fontSize(11)
                        .fontColor(Ui.TEXT_MUTED)
                        .margin({ top: 3 })
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                    if (s.positionText.length > 0) {
                      Text(`进度 ${s.positionText}`)
                        .fontSize(11)
                        .fontColor(Ui.TEXT_FAINT)
                        .margin({ top: 3 })
                        .width('100%')
                    }
                  }
                  .width('100%')
                  .margin({ top: 10 })
                  .padding(10)
                  .backgroundColor(Ui.SURFACE_ALT)
                  .borderRadius(8)
                  .alignItems(HorizontalAlign.Start)
                } else {
                  Text('当前没有正在播放的媒体')
                    .fontSize(12)
                    .fontColor(Ui.TEXT_FAINT)
                    .width('100%')
                    .margin({ top: 8 })
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor(Ui.SURFACE)
              .border({ width: 1, color: Ui.BORDER_SOFT })
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
            }
          }, (s: JfSessionInfo) => `${s.id}_${s.userName}_${s.deviceName}_${s.hasNowPlaying ? 1 : 0}_${s.nowPlaying.name}_${s.isPaused ? 1 : 0}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 4, bottom: 16 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  tasksView() {
    if (this.tasksLoading && this.tasks.length === 0) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在获取计划任务…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.tasksError.length > 0 && this.tasks.length === 0) {
      Column() {
        Text('加载失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.tasksError)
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
            this.loadTasks();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (this.tasks.length === 0) {
      Column() {
        Text('暂无计划任务')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Column() {
        if (this.tasksError.length > 0) {
          Row() {
            Text(this.tasksError)
              .fontSize(12)
              .fontColor(Ui.DANGER)
              .layoutWeight(1)
            Text('重试')
              .fontSize(12)
              .fontColor(Ui.ACCENT)
              .margin({ left: 10 })
              .onClick(() => {
                this.loadTasks();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
          .alignItems(VerticalAlign.Center)
        }
        List({ space: 10 }) {
          ForEach(this.tasks, (t: JfTaskInfo) => {
            ListItem() {
              Column() {
                Row() {
                  Column() {
                    Text(t.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(Ui.TEXT)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    if (t.category.length > 0) {
                      Text(t.category)
                        .fontSize(11)
                        .fontColor(Ui.TEXT_FAINT)
                        .margin({ top: 3 })
                        .width('100%')
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text(this.taskStateLabel(t.state))
                    .fontSize(11)
                    .fontColor(this.taskStateColor(t.state))
                    .backgroundColor(this.taskStateBg(t.state))
                    .borderRadius(6)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .margin({ left: 8 })
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                if (t.hasProgress) {
                  Column() {
                    Progress({ value: Math.round(t.progress), total: 100, type: ProgressType.Linear })
                      .color(Ui.ACCENT)
                      .backgroundColor(Ui.SURFACE_ALT)
                      .width('100%')
                      .height(6)
                    Text(`${Math.round(t.progress)}%`)
                      .fontSize(11)
                      .fontColor(Ui.ACCENT)
                      .width('100%')
                      .margin({ top: 4 })
                  }
                  .width('100%')
                  .margin({ top: 8 })
                }

                if (t.hasLastResult) {
                  Row() {
                    Text('上次执行：')
                      .fontSize(11)
                      .fontColor(Ui.TEXT_FAINT)
                    Text(this.resultLabel(t.lastResult.status))
                      .fontSize(11)
                      .fontColor(this.resultColor(t.lastResult.status))
                    Text(` · ${formatJfTime(t.lastResult.startTimeUtc)}`)
                      .fontSize(11)
                      .fontColor(Ui.TEXT_MUTED)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                  }
                  .width('100%')
                  .margin({ top: 8 })
                  .alignItems(VerticalAlign.Center)

                  if (t.lastResult.errorMessage.length > 0) {
                    Text(t.lastResult.errorMessage)
                      .fontSize(11)
                      .fontColor(Ui.DANGER)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                      .margin({ top: 4 })
                  }
                }

                Row() {
                  Blank()
                  if (t.state === 'Running' || t.state === 'Cancelling') {
                    Button(this.isTaskBusy(t.id) ? '处理中…' : '停止')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Ui.DANGER)
                      .backgroundColor('#2B1716')
                      .border({ width: 1, color: Ui.DANGER })
                      .borderRadius(8)
                      .height(32)
                      .padding({ left: 16, right: 16 })
                      .enabled(!this.isTaskBusy(t.id) && t.id.length > 0)
                      .onClick(() => {
                        this.stopTask(t);
                      })
                  } else {
                    Button(this.isTaskBusy(t.id) ? '处理中…' : '运行')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Ui.ON_ACCENT)
                      .backgroundColor(Ui.ACCENT)
                      .border({ width: 1, color: Ui.ACCENT })
                      .borderRadius(8)
                      .height(32)
                      .padding({ left: 16, right: 16 })
                      .enabled(!this.isTaskBusy(t.id) && t.id.length > 0)
                      .onClick(() => {
                        this.runTask(t);
                      })
                  }
                }
                .width('100%')
                .margin({ top: 10 })
              }
              .width('100%')
              .padding(12)
              .backgroundColor(Ui.SURFACE)
              .border({ width: 1, color: Ui.BORDER_SOFT })
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
            }
          }, (t: JfTaskInfo) => `${t.id}_${t.state}_${t.hasProgress ? Math.round(t.progress) : 0}_${t.lastResult.status}_${this.isTaskBusy(t.id) ? 1 : 0}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 4, bottom: 16 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  librariesView() {
    if (this.librariesLoading && this.libraries.length === 0) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在获取媒体库…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.librariesError.length > 0 && this.libraries.length === 0) {
      Column() {
        Text('加载失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.librariesError)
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
            this.loadLibraries();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (this.libraries.length === 0) {
      Column() {
        Text('暂无媒体库')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Column() {
        if (this.librariesError.length > 0) {
          Row() {
            Text(this.librariesError)
              .fontSize(12)
              .fontColor(Ui.DANGER)
              .layoutWeight(1)
            Text('重试')
              .fontSize(12)
              .fontColor(Ui.ACCENT)
              .margin({ left: 10 })
              .onClick(() => {
                this.loadLibraries();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
          .alignItems(VerticalAlign.Center)
        }
        List({ space: 10 }) {
          ForEach(this.libraries, (lib: JfLibraryInfo) => {
            ListItem() {
              Column() {
                Row() {
                  Text(lib.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Ui.TEXT)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(this.collectionTypeLabel(lib.collectionType))
                    .fontSize(11)
                    .fontColor(Ui.ACCENT)
                    .backgroundColor(Ui.ACCENT_SOFT)
                    .borderRadius(6)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .margin({ left: 8 })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                if (lib.locations.length > 0) {
                  Column() {
                    ForEach(lib.locations, (loc: string, idx: number) => {
                      Text(`📁 ${loc}`)
                        .fontSize(12)
                        .fontColor(Ui.TEXT_SOFT)
                        .width('100%')
                        .margin({ top: idx === 0 ? 0 : 4 })
                    }, (loc: string, idx: number) => `${idx}_${loc}`)
                  }
                  .width('100%')
                  .margin({ top: 10 })
                  .padding(10)
                  .backgroundColor(Ui.SURFACE_ALT)
                  .borderRadius(8)
                  .alignItems(HorizontalAlign.Start)
                } else {
                  Text('未配置媒体路径')
                    .fontSize(12)
                    .fontColor(Ui.TEXT_FAINT)
                    .width('100%')
                    .margin({ top: 8 })
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor(Ui.SURFACE)
              .border({ width: 1, color: Ui.BORDER_SOFT })
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
            }
          }, (lib: JfLibraryInfo) => `${lib.itemId}_${lib.name}_${lib.locations.length}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 4, bottom: 16 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  usersView() {
    if (this.usersLoading && this.users.length === 0) {
      Column() {
        LoadingProgress()
          .width(36)
          .height(36)
          .color(Ui.ACCENT)
        Text('正在获取用户列表…')
          .fontSize(13)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 10 })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else if (this.usersError.length > 0 && this.users.length === 0) {
      Column() {
        Text('加载失败')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Ui.TEXT)
        Text(this.usersError)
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
            this.loadUsers();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else if (this.users.length === 0) {
      Column() {
        Text('暂无用户')
          .fontSize(14)
          .fontColor(Ui.TEXT_MUTED)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      Column() {
        if (this.usersError.length > 0) {
          Row() {
            Text(this.usersError)
              .fontSize(12)
              .fontColor(Ui.DANGER)
              .layoutWeight(1)
            Text('重试')
              .fontSize(12)
              .fontColor(Ui.ACCENT)
              .margin({ left: 10 })
              .onClick(() => {
                this.loadUsers();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
          .alignItems(VerticalAlign.Center)
        }
        List({ space: 10 }) {
          ForEach(this.users, (u: JfUserInfo) => {
            ListItem() {
              Row() {
                Row() {
                  Text(u.name.length > 0 ? u.name.substring(0, 1).toUpperCase() : '?')
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Ui.ACCENT)
                }
                .width(36)
                .height(36)
                .borderRadius(18)
                .backgroundColor(Ui.ACCENT_SOFT)
                .justifyContent(FlexAlign.Center)

                Column() {
                  Row() {
                    Text(u.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(Ui.TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (u.isAdministrator) {
                      Text('管理员')
                        .fontSize(10)
                        .fontColor(Ui.ACCENT)
                        .backgroundColor(Ui.ACCENT_SOFT)
                        .borderRadius(4)
                        .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                        .margin({ left: 6 })
                    }
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Text(`最近登录：${formatJfTime(u.lastLoginDate)}`)
                    .fontSize(11)
                    .fontColor(Ui.TEXT_MUTED)
                    .margin({ top: 4 })
                    .width('100%')
                  Text(`最近活动：${formatJfTime(u.lastActivityDate)}`)
                    .fontSize(11)
                    .fontColor(Ui.TEXT_FAINT)
                    .margin({ top: 2 })
                    .width('100%')
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .margin({ left: 10 })
              }
              .width('100%')
              .padding(12)
              .backgroundColor(Ui.SURFACE)
              .border({ width: 1, color: Ui.BORDER_SOFT })
              .borderRadius(12)
              .alignItems(VerticalAlign.Center)
            }
          }, (u: JfUserInfo) => u.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 4, bottom: 16 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .layoutWeight(1)
    }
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
          Text('正在读取数据源…')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .margin({ top: 10 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.sources.length === 0) {
        Column() {
          Text('👋')
            .fontSize(30)
          Text('尚未配置 Jellyfin 数据源')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.TEXT)
            .margin({ top: 12 })
          Text('请先在设置页添加并登录 Jellyfin 服务器，再返回此处使用控制面板。')
            .fontSize(13)
            .fontColor(Ui.TEXT_MUTED)
            .textAlign(TextAlign.Center)
            .lineHeight(19)
            .margin({ top: 8 })
            .padding({ left: 28, right: 28 })
          Button('返回设置')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(Ui.ACCENT)
            .backgroundColor(Ui.SURFACE_ALT)
            .border({ width: 1, color: Ui.ACCENT })
            .borderRadius(10)
            .height(40)
            .padding({ left: 22, right: 22 })
            .margin({ top: 18 })
            .onClick(() => {
              router.back();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        if (this.sources.length > 1) {
          this.sourceBar()
        }
        this.tabBar()
        Column() {
          if (this.activeTab === 0) {
            this.overviewView()
          } else if (this.activeTab === 1) {
            this.sessionsView()
          } else if (this.activeTab === 2) {
            this.tasksView()
          } else if (this.activeTab === 3) {
            this.librariesView()
          } else {
            this.usersView()
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Ui.BG)
  }
}
