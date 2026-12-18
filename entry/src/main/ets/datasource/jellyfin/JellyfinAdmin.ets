import { AppEnv } from '../../common/AppEnv';
import { httpRequest, HttpResult } from '../../common/HttpClient';
import { SourceConfig, formatDuration } from '../../model/MediaModels';
import { JellyfinAuth, JellyfinLoginResult } from './JellyfinAuth';

/** 系统信息（GET /System/Info） */
export interface JfSystemInfo {
  serverName: string;
  version: string;
  operatingSystem: string;
  architecture: string;
  productName: string;
  hasPendingRestart: boolean;
  startupWizardCompleted: boolean;
  serverId: string;
}

/** 会话当前播放条目 */
export interface JfNowPlaying {
  name: string;
  type: string;
  seriesName: string;
  subTitle: string;
}

/** 活动会话（GET /Sessions） */
export interface JfSessionInfo {
  id: string;
  userName: string;
  client: string;
  deviceName: string;
  deviceType: string;
  hasNowPlaying: boolean;
  nowPlaying: JfNowPlaying;
  isPaused: boolean;
  positionText: string;
}

/** 计划任务上次执行结果 */
export interface JfTaskResultInfo {
  status: string;
  startTimeUtc: string;
  endTimeUtc: string;
  errorMessage: string;
}

/** 计划任务（GET /ScheduledTasks） */
export interface JfTaskInfo {
  id: string;
  name: string;
  state: string;
  progress: number;
  hasProgress: boolean;
  category: string;
  description: string;
  hasLastResult: boolean;
  lastResult: JfTaskResultInfo;
}

/** 媒体库（GET /Library/VirtualFolders） */
export interface JfLibraryInfo {
  name: string;
  collectionType: string;
  itemId: string;
  locations: string[];
}

/** 用户（GET /Users） */
export interface JfUserInfo {
  id: string;
  name: string;
  isAdministrator: boolean;
  lastLoginDate: string;
  lastActivityDate: string;
}

interface RawSystemInfo {
  ServerName?: string;
  Version?: string;
  OperatingSystem?: string;
  OperatingSystemDisplayName?: string;
  SystemArchitecture?: string;
  ProductName?: string;
  HasPendingRestart?: boolean;
  StartupWizardCompleted?: boolean;
  Id?: string;
}

interface RawPlayState {
  IsPaused?: boolean;
  PositionTicks?: number;
}

interface RawNowPlayingItem {
  Name?: string;
  Type?: string;
  SeriesName?: string;
  SeasonNumber?: number;
  EpisodeNumber?: number;
}

interface RawSession {
  Id?: string;
  UserName?: string;
  Client?: string;
  DeviceName?: string;
  DeviceType?: string;
  NowPlayingItem?: RawNowPlayingItem;
  PlayState?: RawPlayState;
  LastActivityDate?: string;
}

interface RawTaskResult {
  Status?: string;
  StartTimeUtc?: string;
  EndTimeUtc?: string;
  ErrorMessage?: string;
}

interface RawTask {
  Id?: string;
  Name?: string;
  State?: string;
  CurrentProgressPercentage?: number;
  Category?: string;
  Description?: string;
  LastExecutionResult?: RawTaskResult;
}

interface RawLibrary {
  Name?: string;
  CollectionType?: string;
  ItemId?: string;
  Locations?: string[];
}

interface RawUserPolicy {
  IsAdministrator?: boolean;
}

interface RawUser {
  Id?: string;
  Name?: string;
  Policy?: RawUserPolicy;
  LastLoginDate?: string;
  LastActivityDate?: string;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

/** ISO 时间转本地可读时间 YYYY-MM-DD HH:mm */
export function formatJfTime(iso: string): string {
  if (!iso || iso.length === 0) {
    return '—';
  }
  const d = new Date(iso);
  const t = d.getTime();
  if (isNaN(t)) {
    return iso;
  }
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}

/**
 * Jellyfin 管理接口客户端（需要管理员权限）：
 * - Authorization: MediaBrowser Client="LumenPlayer", Device="HarmonyOS", DeviceId="...", Version="0.2.0", Token="..."
 * - 401/403 统一抛出「当前账号没有管理员权限」
 */
export class JellyfinAdmin {
  private source: SourceConfig;
  private base: string;
  private token: string;
  private loginPromise: Promise<string> | null = null;

  constructor(source: SourceConfig) {
    this.source = source;
    let u = source.url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    this.base = u;
    this.token = source.token;
  }

  private async login(): Promise<string> {
    let result: JellyfinLoginResult;
    try {
      result = await JellyfinAuth.login(this.source.url, this.source.username, this.source.password);
    } catch (err) {
      const e = err as Error;
      throw new Error(e && e.message ? e.message : 'Jellyfin 登录失败');
    }
    this.token = result.token;
    this.source.token = result.token;
    this.source.userId = result.userId;
    return this.token;
  }

  private async ensureToken(): Promise<string> {
    if (this.token.length > 0) {
      return this.token;
    }
    if (this.source.username.trim().length === 0) {
      throw new Error('当前 Jellyfin 数据源尚未登录，请先在设置页登录账号');
    }
    if (this.loginPromise) {
      return this.loginPromise;
    }
    this.loginPromise = this.login();
    try {
      return await this.loginPromise;
    } finally {
      this.loginPromise = null;
    }
  }

  private clientInfo(token: string): string {
    return `MediaBrowser Client="LumenPlayer", Device="HarmonyOS", DeviceId="${AppEnv.deviceId}", Version="0.2.0", Token="${token}"`;
  }

  private async request(path: string, method: string, body: string): Promise<HttpResult> {
    const token = await this.ensureToken();
    const headers: Record<string, string> = {};
    headers['Authorization'] = this.clientInfo(token);
    headers['Accept'] = 'application/json';
    if (body.length > 0) {
      headers['Content-Type'] = 'application/json';
    }
    let res: HttpResult;
    try {
      res = await httpRequest(`${this.base}${path}`, method, headers, body, 15000);
    } catch (err) {
      const e = err as Error;
      const detail = e && e.message ? e.message : '网络错误';
      throw new Error(`无法连接 Jellyfin 服务器：${detail}`);
    }
    if (res.status === 401 || res.status === 403) {
      throw new Error('当前账号没有管理员权限');
    }
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`Jellyfin 请求失败：HTTP ${res.status}`);
    }
    return res;
  }

  private async get(path: string): Promise<string> {
    const res = await this.request(path, 'GET', '');
    return res.body;
  }

  /** GET /System/Info */
  async getSystemInfo(): Promise<JfSystemInfo> {
    const text = await this.get('/System/Info');
    let raw: RawSystemInfo;
    try {
      raw = JSON.parse(text) as RawSystemInfo;
    } catch (e) {
      throw new Error('Jellyfin 系统信息解析失败');
    }
    const os = raw.OperatingSystemDisplayName && raw.OperatingSystemDisplayName.length > 0
      ? raw.OperatingSystemDisplayName
      : (raw.OperatingSystem ? raw.OperatingSystem : '');
    return {
      serverName: raw.ServerName && raw.ServerName.length > 0 ? raw.ServerName : '未命名服务器',
      version: raw.Version ? raw.Version : '',
      operatingSystem: os,
      architecture: raw.SystemArchitecture ? raw.SystemArchitecture : '',
      productName: raw.ProductName ? raw.ProductName : '',
      hasPendingRestart: raw.HasPendingRestart === true,
      startupWizardCompleted: raw.StartupWizardCompleted === true,
      serverId: raw.Id ? raw.Id : ''
    };
  }

  /** GET /Sessions */
  async getSessions(): Promise<JfSessionInfo[]> {
    const text = await this.get('/Sessions');
    let rawList: RawSession[];
    try {
      rawList = JSON.parse(text) as RawSession[];
    } catch (e) {
      throw new Error('Jellyfin 会话信息解析失败');
    }
    if (!Array.isArray(rawList)) {
      return [];
    }
    const out: JfSessionInfo[] = [];
    for (const raw of rawList) {
      const np = raw.NowPlayingItem;
      const npName = np && np.Name ? np.Name : '';
      const npType = np && np.Type ? np.Type : '';
      const hasNow = npName.length > 0 || npType.length > 0;
      let nowPlaying: JfNowPlaying = { name: '', type: '', seriesName: '', subTitle: '' };
      if (np && hasNow) {
        let subTitle = '';
        if (npType === 'Episode') {
          const bits: string[] = [];
          if (np.SeriesName && np.SeriesName.length > 0) {
            bits.push(np.SeriesName);
          }
          if (typeof np.SeasonNumber === 'number' && typeof np.EpisodeNumber === 'number') {
            const s = np.SeasonNumber < 10 ? `S0${np.SeasonNumber}` : `S${np.SeasonNumber}`;
            const ep = np.EpisodeNumber < 10 ? `E0${np.EpisodeNumber}` : `E${np.EpisodeNumber}`;
            bits.push(`${s}${ep}`);
          }
          subTitle = bits.join(' · ');
        }
        nowPlaying = {
          name: npName.length > 0 ? npName : '未知内容',
          type: npType,
          seriesName: np.SeriesName ? np.SeriesName : '',
          subTitle: subTitle
        };
      }
      const ps = raw.PlayState;
      const isPaused = ps !== undefined && ps !== null && ps.IsPaused === true;
      const ticks = ps && typeof ps.PositionTicks === 'number' ? ps.PositionTicks : 0;
      out.push({
        id: raw.Id ? raw.Id : '',
        userName: raw.UserName && raw.UserName.length > 0 ? raw.UserName : '未知用户',
        client: raw.Client ? raw.Client : '',
        deviceName: raw.DeviceName ? raw.DeviceName : '',
        deviceType: raw.DeviceType ? raw.DeviceType : '',
        hasNowPlaying: hasNow,
        nowPlaying: nowPlaying,
        isPaused: isPaused,
        positionText: ticks > 0 ? formatDuration(ticks / 10000) : ''
      });
    }
    return out;
  }

  /** GET /ScheduledTasks */
  async getScheduledTasks(): Promise<JfTaskInfo[]> {
    const text = await this.get('/ScheduledTasks');
    let rawList: RawTask[];
    try {
      rawList = JSON.parse(text) as RawTask[];
    } catch (e) {
      throw new Error('Jellyfin 任务列表解析失败');
    }
    if (!Array.isArray(rawList)) {
      return [];
    }
    const out: JfTaskInfo[] = [];
    for (const raw of rawList) {
      const state = raw.State ? raw.State : 'Idle';
      const progress = typeof raw.CurrentProgressPercentage === 'number' ? raw.CurrentProgressPercentage : 0;
      const lr = raw.LastExecutionResult;
      let hasLastResult = false;
      let lastResult: JfTaskResultInfo = { status: '', startTimeUtc: '', endTimeUtc: '', errorMessage: '' };
      if (lr) {
        hasLastResult = true;
        lastResult = {
          status: lr.Status ? lr.Status : '',
          startTimeUtc: lr.StartTimeUtc ? lr.StartTimeUtc : '',
          endTimeUtc: lr.EndTimeUtc ? lr.EndTimeUtc : '',
          errorMessage: lr.ErrorMessage ? lr.ErrorMessage : ''
        };
      }
      out.push({
        id: raw.Id ? raw.Id : '',
        name: raw.Name && raw.Name.length > 0 ? raw.Name : '未命名任务',
        state: state,
        progress: progress,
        hasProgress: state === 'Running' && progress > 0,
        category: raw.Category ? raw.Category : '',
        description: raw.Description ? raw.Description : '',
        hasLastResult: hasLastResult,
        lastResult: lastResult
      });
    }
    return out;
  }

  /** GET /Library/VirtualFolders */
  async getLibraries(): Promise<JfLibraryInfo[]> {
    const text = await this.get('/Library/VirtualFolders');
    let rawList: RawLibrary[];
    try {
      rawList = JSON.parse(text) as RawLibrary[];
    } catch (e) {
      throw new Error('Jellyfin 媒体库信息解析失败');
    }
    if (!Array.isArray(rawList)) {
      return [];
    }
    const out: JfLibraryInfo[] = [];
    for (const raw of rawList) {
      const locations: string[] = [];
      if (raw.Locations) {
        for (const loc of raw.Locations) {
          if (typeof loc === 'string' && loc.length > 0) {
            locations.push(loc);
          }
        }
      }
      out.push({
        name: raw.Name && raw.Name.length > 0 ? raw.Name : '未命名媒体库',
        collectionType: raw.CollectionType ? raw.CollectionType : '',
        itemId: raw.ItemId ? raw.ItemId : '',
        locations: locations
      });
    }
    return out;
  }

  /** GET /Users */
  async getUsers(): Promise<JfUserInfo[]> {
    const text = await this.get('/Users');
    let rawList: RawUser[];
    try {
      rawList = JSON.parse(text) as RawUser[];
    } catch (e) {
      throw new Error('Jellyfin 用户信息解析失败');
    }
    if (!Array.isArray(rawList)) {
      return [];
    }
    const out: JfUserInfo[] = [];
    for (const raw of rawList) {
      const policy = raw.Policy;
      out.push({
        id: raw.Id ? raw.Id : '',
        name: raw.Name && raw.Name.length > 0 ? raw.Name : '未知用户',
        isAdministrator: policy !== undefined && policy !== null && policy.IsAdministrator === true,
        lastLoginDate: raw.LastLoginDate ? raw.LastLoginDate : '',
        lastActivityDate: raw.LastActivityDate ? raw.LastActivityDate : ''
      });
    }
    return out;
  }

  /** POST /ScheduledTasks/Running/{taskId} */
  async runTask(taskId: string): Promise<void> {
    await this.request(`/ScheduledTasks/Running/${encodeURIComponent(taskId)}`, 'POST', '');
  }

  /** DELETE /ScheduledTasks/Running/{taskId} */
  async stopTask(taskId: string): Promise<void> {
    await this.request(`/ScheduledTasks/Running/${encodeURIComponent(taskId)}`, 'DELETE', '');
  }
}
