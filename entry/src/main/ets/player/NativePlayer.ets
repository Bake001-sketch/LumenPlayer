import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { PlaybackResource, SubtitleSource } from '../model/MediaModels';
import { AppEnv } from '../common/AppEnv';
import { httpRequest } from '../common/HttpClient';
import {
  SubtitleCue,
  subtitleCacheKey,
  subtitleExtForSource,
  parseSubtitleCues,
  findActiveCueText
} from './SubtitleUtil';

/** 可切换轨道（音频 / 内嵌字幕） */
export interface TrackInfo {
  index: number;
  /** 'audio' | 'subtitle' */
  kind: string;
  language: string;
  name: string;
  mime: string;
  selected: boolean;
  /** 可选：是否外挂字幕轨道（当前实现外挂字幕单独管理，不在该列表暴露） */
  external?: boolean;
  /** 可选：展示标签 */
  label?: string;
}

export interface PlayerListener {
  onStateChange: (state: string) => void;
  onTimeUpdate: (currentMs: number, durationMs: number) => void;
  onBufferingChange: (buffering: boolean) => void;
  onError: (code: number, message: string) => void;
  onCompleted: () => void;
  onTracksChange: (tracks: TrackInfo[]) => void;
  onVideoSizeChange: (width: number, height: number) => void;
  /** 字幕文本更新（空字符串表示清除字幕） */
  onSubtitleText?: (text: string) => void;
  /** 外挂字幕列表或选中项变化（selectedIndex=-1 表示未选外挂字幕） */
  onExternalSubtitlesChange?: (subtitles: SubtitleSource[], selectedIndex: number) => void;
  /** 外挂字幕加载失败（不阻塞播放） */
  onSubtitleError?: (message: string) => void;
  /** 音频焦点/中断事件（由 AVPlayer 的 audioInterrupt 事件转发） */
  onAudioInterrupt?: (event: audio.InterruptEvent) => void;
}

/**
 * 基于系统 AVPlayer + XComponent 的播放器封装。
 * - 支持网络流自定义请求头（WebDAV Basic / 自定义鉴权），由 createMediaSourceWithUrl 注入
 * - 支持本地文件 fd 直读（沙箱路径）
 * - 支持音轨/内嵌字幕切换、倍速、进度回调
 */
export class NativePlayer {
  private avPlayer: media.AVPlayer | undefined = undefined;
  private listener: PlayerListener | undefined = undefined;
  private surfaceId: string = '';
  private resource: PlaybackResource | undefined = undefined;
  private localFd: number = -1;
  private state: string = 'idle';
  private sourceApplied: boolean = false;
  private pendingPrepare: boolean = false;
  private durationMs: number = 0;
  private currentMs: number = 0;
  private pendingSeekMs: number = 0;
  /** 网络流 seek 串行化：同一时刻只允许一个 seek 在途，连续操作合并为最后一次目标 */
  private seekInFlight: boolean = false;
  private queuedSeekMs: number = -1;
  private seekTimer: number = -1;
  private playAfterSeek: boolean = false;
  private lastSeekTargetMs: number = -1;
  private lastSeekAt: number = 0;
  private released: boolean = false;
  private tracks: TrackInfo[] = [];
  private currentSpeed: number = 1;
  /** 画面缩放模式：fit（保持比例完整显示，默认）/ fill（保持比例铺满裁剪）/ stretch（拉伸填满） */
  private scaleMode: string = 'fit';
  // 外挂字幕状态
  private externalSubtitles: SubtitleSource[] = [];
  /** 每个外挂字幕解析后的本地可读路径（原始本地路径或缓存路径） */
  private externalLocalPaths: string[] = [];
  /** 每个外挂字幕解析后的时间轴条目（由 timeUpdate 驱动自渲染，不依赖系统 subtitleUpdate） */
  private externalCues: SubtitleCue[][] = [];
  /** 每个外挂字幕保持打开的 fd（addSubtitleFromFd 后需保持到 release） */
  private externalFds: number[] = [];
  /** 每个外挂字幕是否已成功挂载到 AVPlayer */
  private externalAttached: boolean[] = [];
  /** 防止同一外挂字幕并发重复挂载 */
  private externalAdding: boolean[] = [];
  /** 每个外挂字幕挂载后映射到的 AVPlayer 字幕轨道 index（无法映射为 -1） */
  private externalTrackMap: number[] = [];
  /** 已知的外挂字幕轨道 index（refreshTracks 中过滤，避免混入内嵌字幕列表） */
  private externalTrackIndexes: number[] = [];
  private selectedExternalIndex: number = -1;
  private selectedEmbeddedSubtitleIndex: number = -1;
  private subtitleText: string = '';
  private externalMountStarted: boolean = false;
  private externalRetryDone: boolean = false;
  private externalRetryPending: boolean = false;
  private pendingRetryTimer: number = -1;

  setListener(listener: PlayerListener): void {
    this.listener = listener;
  }

  /** XComponent onLoad 回调中拿到 surfaceId 后调用 */
  attachSurface(surfaceId: string): void {
    console.info(`[LumenPlayer] attachSurface=${surfaceId}`);
    this.surfaceId = surfaceId;
    if (this.avPlayer && !this.released) {
      try {
        this.avPlayer.surfaceId = surfaceId;
      } catch (e) {
        // surface 绑定失败会在 prepare 阶段以 error 事件上报
      }
    }
  }

  async start(resource: PlaybackResource): Promise<void> {
    this.resource = resource;
    this.resetSeekState();
    this.pendingSeekMs = resource.startPositionMs !== undefined && resource.startPositionMs > 0
      ? resource.startPositionMs : 0;
    this.initExternalSubtitles(resource.subtitleSources ? resource.subtitleSources : []);
    if (this.released) {
      return;
    }
    if (!this.avPlayer) {
      try {
        const p = await media.createAVPlayer();
        if (this.released) {
          p.release();
          return;
        }
        this.avPlayer = p;
        this.bindEvents(p);
        this.state = 'idle';
        this.prepareSource();
      } catch (e) {
        const err = e as BusinessError;
        this.emitError(err.code ? err.code : -1, `创建播放器失败: ${err.message ? err.message : e}`);
      }
    } else {
      this.prepareSource();
    }
  }

  private bindEvents(p: media.AVPlayer): void {
    p.on('stateChange', (state: media.AVPlayerState) => {
      this.handleState(state);
    });
    p.on('error', (err: BusinessError) => {
      if (this.released) {
        return;
      }
      this.resetSeekState();
      this.listener?.onBufferingChange(false);
      this.emitError(err.code, this.mapError(err.code, err.message));
    });
    p.on('timeUpdate', (time: number) => {
      if (this.released) {
        return;
      }
      // seek 在途时忽略旧位置的进度回调，避免进度条回跳；seekDone 会统一同步目标位置
      if (this.seekInFlight) {
        return;
      }
      this.currentMs = time;
      this.updateExternalCue(time);
      this.listener?.onTimeUpdate(time, this.durationMs);
    });
    p.on('durationUpdate', (duration: number) => {
      if (this.released) {
        return;
      }
      this.durationMs = duration;
      this.listener?.onTimeUpdate(this.currentMs, duration);
    });
    p.on('seekDone', (time: number) => {
      if (this.released) {
        return;
      }
      console.info(`[LumenPlayer] seekDone time=${time} inFlight=${this.seekInFlight}` +
        ` queued=${this.queuedSeekMs}`);
      if (!this.seekInFlight) {
        return;
      }
      this.clearSeekTimer();
      this.seekInFlight = false;
      this.currentMs = time;
      this.updateExternalCue(time);
      this.listener?.onTimeUpdate(time, this.durationMs);
      if (this.queuedSeekMs >= 0) {
        const next = this.queuedSeekMs;
        this.queuedSeekMs = -1;
        this.issueSeek(next);
        return;
      }
      if (this.playAfterSeek) {
        this.playAfterSeek = false;
        this.play();
      }
    });
    p.on('bufferingUpdate', (infoType: media.BufferingInfoType) => {
      if (this.released) {
        return;
      }
      if (infoType === media.BufferingInfoType.BUFFERING_START) {
        this.listener?.onBufferingChange(true);
      } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
        this.listener?.onBufferingChange(false);
      }
    });
    p.on('endOfStream', () => {
      if (!this.released) {
        this.listener?.onCompleted();
      }
    });
    p.on('videoSizeChange', (width: number, height: number) => {
      if (!this.released) {
        this.listener?.onVideoSizeChange(width, height);
      }
    });
    p.on('trackChange', (index: number, isSelected: boolean) => {
      if (!this.released) {
        this.refreshTracks();
      }
    });
    p.on('subtitleUpdate', (info: media.SubtitleInfo) => {
      if (this.released) {
        return;
      }
      const raw = info && info.text !== undefined && info.text !== null ? info.text : '';
      this.handleSubtitleUpdate(raw);
    });
    p.on('audioInterrupt', (event: audio.InterruptEvent) => {
      if (this.released) {
        return;
      }
      console.info(`[LumenPlayer] audioInterrupt eventType=${event.eventType} forceType=${event.forceType}` +
        ` hintType=${event.hintType}`);
      const cb = this.listener?.onAudioInterrupt;
      if (cb) {
        cb(event);
      }
    });
  }

  private initExternalSubtitles(list: SubtitleSource[]): void {
    this.externalSubtitles = list;
    this.externalLocalPaths = [];
    this.externalCues = [];
    this.externalFds = [];
    this.externalAttached = [];
    this.externalAdding = [];
    this.externalTrackMap = [];
    for (let i = 0; i < list.length; i++) {
      this.externalLocalPaths.push('');
      this.externalCues.push([]);
      this.externalFds.push(-1);
      this.externalAttached.push(false);
      this.externalAdding.push(false);
      this.externalTrackMap.push(-1);
    }
    this.externalTrackIndexes = [];
    this.selectedExternalIndex = -1;
    this.selectedEmbeddedSubtitleIndex = -1;
    this.externalMountStarted = false;
    this.externalRetryDone = false;
    this.externalRetryPending = false;
    this.emitExternalChange();
  }

  private emitSubtitleText(text: string): void {
    const l = this.listener;
    if (!l) {
      return;
    }
    const cb = l.onSubtitleText;
    if (cb) {
      cb(text);
    }
  }

  private emitExternalChange(): void {
    const l = this.listener;
    if (!l) {
      return;
    }
    const cb = l.onExternalSubtitlesChange;
    if (cb) {
      cb(this.externalSubtitles, this.selectedExternalIndex);
    }
  }

  private reportSubtitleError(message: string): void {
    console.error(`[LumenPlayer] subtitle error: ${message}`);
    const l = this.listener;
    if (!l) {
      return;
    }
    const cb = l.onSubtitleError;
    if (cb) {
      cb(message);
    }
  }

  /** 仅当已选中外挂字幕或内嵌字幕时上屏，避免系统自动激活未选中的外挂字幕 */
  private handleSubtitleUpdate(raw: string): void {
    const active = this.selectedExternalIndex >= 0 || this.selectedEmbeddedSubtitleIndex >= 0;
    console.info(`[LumenPlayer] subtitleUpdate raw=${JSON.stringify(raw)} active=${active}` +
      ` ext=${this.selectedExternalIndex} emb=${this.selectedEmbeddedSubtitleIndex}`);
    let next = active ? raw.trim() : '';
    if (next === this.subtitleText) {
      return;
    }
    this.subtitleText = next;
    this.emitSubtitleText(next);
  }

  private clearSubtitleText(): void {
    if (this.subtitleText.length === 0) {
      return;
    }
    this.subtitleText = '';
    this.emitSubtitleText('');
  }

  private externalCanOperate(): boolean {
    return this.state === 'prepared' || this.state === 'playing' || this.state === 'paused';
  }

  private prepareSource(): void {
    const p = this.avPlayer;
    const res = this.resource;
    if (!p || !res || this.released || this.sourceApplied || this.state !== 'idle') {
      return;
    }
    this.sourceApplied = true;
    try {
      if (res.kind === 'local') {
        const file = fs.openSync(res.url, fs.OpenMode.READ_ONLY);
        this.localFd = file.fd;
        p.fdSrc = { fd: this.localFd };
      } else {
        const headers: Record<string, string> = res.headers ? res.headers : {};
        if (Object.keys(headers).length === 0) {
          // 无自定义请求头：直接设置 URL（普通 HTTP 渐进式流最稳妥的路径）
          p.url = res.url;
        } else {
          // 需要注入请求头（如 WebDAV Basic 鉴权）：通过 MediaSource 携带 header
          // 注意：部分系统版本该接口同步返回 void 而非 Promise，失败会走 error 事件，不要对其返回值调用 .catch
          const source = media.createMediaSourceWithUrl(res.url, headers);
          p.setMediaSource(source);
        }
      }
    } catch (e) {
      const err = e as BusinessError;
      this.setState('error');
      this.emitError(err.code ? err.code : -1, `打开媒体失败: ${err.message ? err.message : e}`);
    }
  }

  private handleState(state: media.AVPlayerState): void {
    if (this.released) {
      return;
    }
    console.info(`[LumenPlayer] state=${state} surface=${this.surfaceId}`);
    this.state = state;
    const p = this.avPlayer;
    if (!p) {
      return;
    }
    if (state === 'idle') {
      this.sourceApplied = false;
      this.prepareSource();
    } else if (state === 'initialized') {
      if (this.surfaceId.length > 0) {
        p.surfaceId = this.surfaceId;
      }
      p.prepare().catch((err: BusinessError) => {
        this.emitError(err.code ? err.code : -1, `准备播放失败: ${err.message ? err.message : ''}`);
      });
    } else if (state === 'prepared') {
      this.durationMs = p.duration;
      let startSeeking = false;
      if (this.pendingSeekMs > 0) {
        const target = Math.min(this.pendingSeekMs, Math.max(this.durationMs - 1000, 0));
        this.pendingSeekMs = 0;
        if (target > 0) {
          this.currentMs = target;
          this.issueSeek(target);
          startSeeking = this.seekInFlight;
        }
      }
      if (this.currentSpeed !== 1) {
        this.applySpeed(this.currentSpeed);
      }
      this.applyScaleMode();
      if (startSeeking) {
        // 等续播 seekDone 后再起播，避免 seek 与 play 并发导致网络流卡住
        this.playAfterSeek = true;
      } else {
        p.play().catch(() => {
        });
      }
      this.refreshTracks();
      this.mountExternalSubtitles().catch(() => {
      });
    } else if (state === 'playing') {
      if (this.externalRetryPending && !this.externalRetryDone) {
        this.externalRetryPending = false;
        this.retryExternalSubtitles().catch(() => {
        });
      }
    } else if (state === 'completed') {
      this.listener?.onCompleted();
    } else if (state === 'error') {
      this.resetSeekState();
      this.listener?.onBufferingChange(false);
    }
    this.listener?.onStateChange(state);
  }

  private setState(s: string): void {
    this.state = s;
    this.listener?.onStateChange(s);
  }

  private emitError(code: number, message: string): void {
    console.error(`[LumenPlayer] error code=${code} msg=${message}`);
    this.listener?.onError(code, message);
  }

  private mapError(code: number, raw: string): string {
    if (code === 5400106) {
      return '当前设备缺少该视频/音频编码的解码器（如 VP9/AV1/部分 FLV 编码），可改用 H.264/AAC 编码，或等待后续内置软解';
    }
    if (code === 5400105) {
      return '系统媒体服务异常，请重试';
    }
    if (code === 5400103) {
      return '网络 I/O 错误：请检查服务器地址、账号密码或网络连接';
    }
    if (code === 5400102) {
      return '当前状态不允许该操作';
    }
    if (code === 5400101) {
      return '内存不足';
    }
    return raw && raw.length > 0 ? `播放失败（${code}）：${raw}` : `播放失败（错误码 ${code}）`;
  }

  play(): void {
    const p = this.avPlayer;
    if (!p) {
      return;
    }
    // seek 在途时延后到 seekDone 再起播，避免网络流上 seek/play 竞争
    if (this.seekInFlight) {
      this.playAfterSeek = true;
      return;
    }
    this.playAfterSeek = false;
    p.play().catch(() => {
    });
  }

  pause(): void {
    const p = this.avPlayer;
    if (!p) {
      return;
    }
    this.playAfterSeek = false;
    p.pause().catch(() => {
    });
  }

  private clearSeekTimer(): void {
    if (this.seekTimer >= 0) {
      clearTimeout(this.seekTimer);
      this.seekTimer = -1;
    }
  }

  private resetSeekState(): void {
    this.clearSeekTimer();
    this.seekInFlight = false;
    this.queuedSeekMs = -1;
    this.playAfterSeek = false;
    this.lastSeekTargetMs = -1;
    this.lastSeekAt = 0;
  }

  /** 网络流用关键帧 seek（请求范围更小、更稳），本地文件用精确 seek */
  private seekMode(): media.SeekMode {
    if (this.resource && this.resource.kind === 'local') {
      return media.SeekMode.SEEK_CLOSEST;
    }
    return media.SeekMode.SEEK_PREV_SYNC;
  }

  private issueSeek(target: number): void {
    const p = this.avPlayer;
    if (!p || this.released) {
      return;
    }
    this.seekInFlight = true;
    this.lastSeekTargetMs = target;
    this.lastSeekAt = Date.now();
    const mode = this.seekMode();
    console.info(`[LumenPlayer] seek start target=${target} mode=${mode} state=${this.state}`);
    try {
      p.seek(target, mode);
      this.clearSeekTimer();
      this.seekTimer = setTimeout(() => {
        this.seekTimer = -1;
        if (this.released || !this.seekInFlight) {
          return;
        }
        console.warn(`[LumenPlayer] seek timeout target=${this.lastSeekTargetMs}` +
          ` queued=${this.queuedSeekMs}`);
        this.seekInFlight = false;
        if (this.queuedSeekMs >= 0) {
          const next = this.queuedSeekMs;
          this.queuedSeekMs = -1;
          this.issueSeek(next);
          return;
        }
        if (this.playAfterSeek) {
          this.playAfterSeek = false;
          this.play();
        }
      }, 8000);
    } catch (e) {
      this.seekInFlight = false;
      this.clearSeekTimer();
      console.error(`[LumenPlayer] seek failed target=${target}`);
      if (this.queuedSeekMs >= 0) {
        const next = this.queuedSeekMs;
        this.queuedSeekMs = -1;
        this.issueSeek(next);
      } else if (this.playAfterSeek) {
        this.playAfterSeek = false;
        this.play();
      }
    }
  }

  seekTo(ms: number): void {
    const p = this.avPlayer;
    if (!p || this.state !== 'prepared' && this.state !== 'playing' && this.state !== 'paused'
      && this.state !== 'completed') {
      return;
    }
    let target = ms;
    if (target < 0) {
      target = 0;
    }
    if (this.durationMs > 0 && target > this.durationMs) {
      target = this.durationMs;
    }
    this.currentMs = target;
    this.updateExternalCue(target);
    this.listener?.onTimeUpdate(target, this.durationMs);
    if (this.seekInFlight) {
      // 只保留最新目标，避免连续拖动/点击产生大量并发 HTTP Range 请求；
      // 若目标与在途 seek 相同则取消排队，等待当前 seek 完成即可
      if (target === this.lastSeekTargetMs) {
        this.queuedSeekMs = -1;
        return;
      }
      if (this.queuedSeekMs !== target) {
        this.queuedSeekMs = target;
        console.info(`[LumenPlayer] seek queued target=${target}`);
      }
      return;
    }
    if (this.lastSeekTargetMs === target && Date.now() - this.lastSeekAt < 400) {
      return;
    }
    this.issueSeek(target);
  }

  /** 相对当前位置快进/快退（毫秒，正数前进） */
  seekBy(deltaMs: number): void {
    this.seekTo(this.currentMs + deltaMs);
  }

  getCurrentMs(): number {
    return this.currentMs;
  }

  getDurationMs(): number {
    return this.durationMs;
  }

  getState(): string {
    return this.state;
  }

  private applySpeed(speed: number): void {
    const p = this.avPlayer;
    if (!p) {
      return;
    }
    let mode = media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
    if (speed === 0.5) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
    } else if (speed === 0.75) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
    } else if (speed === 1.25) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
    } else if (speed === 1.5) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
    } else if (speed === 1.75) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
    } else if (speed === 2) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
    } else if (speed === 3) {
      mode = media.PlaybackSpeed.SPEED_FORWARD_3_00_X;
    }
    this.currentSpeed = speed;
    try {
      p.setSpeed(mode);
    } catch (e) {
      // 某些流不支持倍速，忽略
    }
  }

  setSpeed(speed: number): void {
    this.applySpeed(speed);
  }

  /** 设置画面缩放模式；AVPlayer 仅在 prepared/playing/paused/completed 状态可写，未就绪时先记住并在 prepared 应用 */
  setScaleMode(mode: string): void {
    this.scaleMode = mode === 'fill' || mode === 'stretch' ? mode : 'fit';
    this.applyScaleMode();
  }

  private applyScaleMode(): void {
    const p = this.avPlayer;
    if (!p || this.released) {
      return;
    }
    if (this.state !== 'prepared' && this.state !== 'playing' && this.state !== 'paused'
      && this.state !== 'completed') {
      return;
    }
    let scale = media.VideoScaleType.VIDEO_SCALE_TYPE_SCALED_ASPECT;
    if (this.scaleMode === 'fill') {
      scale = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP;
    } else if (this.scaleMode === 'stretch') {
      scale = media.VideoScaleType.VIDEO_SCALE_TYPE_FIT;
    }
    try {
      p.videoScaleType = scale;
    } catch (e) {
      // 部分旧版本/流不支持动态切换缩放模式，保持当前模式
    }
  }

  // ==================== 外挂字幕 ====================

  private async prepareExternalLocalFiles(): Promise<void> {
    if (this.released || this.externalSubtitles.length === 0) {
      return;
    }
    const cacheDir = `${AppEnv.filesDir}/subtitles_cache`;
    try {
      if (!fs.accessSync(cacheDir)) {
        fs.mkdirSync(cacheDir, true);
      }
    } catch (e) {
      // 目录创建失败会在写入缓存时报错
    }
    for (let i = 0; i < this.externalSubtitles.length; i++) {
      if (this.released) {
        return;
      }
      if (this.externalLocalPaths[i] && this.externalLocalPaths[i].length > 0) {
        continue;
      }
      const src = this.externalSubtitles[i];
      if (src.kind === 'local') {
        let exists = false;
        try {
          exists = fs.accessSync(src.url);
        } catch (e) {
          exists = false;
        }
        if (exists) {
          this.externalLocalPaths[i] = src.url;
          this.loadExternalCues(i, src.url);
        } else {
          this.reportSubtitleError(`字幕文件不存在：${src.label}`);
        }
        continue;
      }
      const sourceId = this.resource && this.resource.sourceId ? this.resource.sourceId : '';
      const ext = subtitleExtForSource(src);
      const cachePath = `${cacheDir}/${subtitleCacheKey(sourceId, src.url)}.${ext}`;
      try {
        let cached = false;
        try {
          if (fs.accessSync(cachePath)) {
            cached = fs.statSync(cachePath).size > 0;
          }
        } catch (e) {
          cached = false;
        }
        if (!cached) {
          const resp = await httpRequest(src.url, 'GET', src.headers ? src.headers : {}, '', 20000);
          if (this.released) {
            return;
          }
          if (resp.status < 200 || resp.status >= 300) {
            throw new Error(`HTTP ${resp.status}`);
          }
          let text = resp.body;
          if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) {
            text = text.substring(1);
          }
          if (text.length === 0) {
            throw new Error('empty subtitle content');
          }
          AppEnv.writeText(cachePath, text);
        }
        this.externalLocalPaths[i] = cachePath;
        this.loadExternalCues(i, cachePath);
        console.info(`[LumenPlayer] external subtitle ready idx=${i} cues=${this.externalCues[i].length}` +
          ` path=${cachePath}`);
      } catch (e) {
        const err = e as Error;
        console.error(`[LumenPlayer] external subtitle load failed idx=${i} label=${src.label}` +
          ` err=${err.message ? err.message : e}`);
        this.reportSubtitleError(`字幕加载失败：${src.label}`);
      }
    }
  }

  /** 读取本地字幕文件并解析为时间轴条目 */
  private loadExternalCues(i: number, localPath: string): void {
    try {
      let raw = '';
      try {
        raw = fs.readTextSync(localPath);
      } catch (e) {
        raw = '';
      }
      if (raw.length === 0) {
        this.externalCues[i] = [];
        return;
      }
      const ext = subtitleExtForSource(this.externalSubtitles[i]);
      this.externalCues[i] = parseSubtitleCues(raw, ext);
    } catch (e) {
      this.externalCues[i] = [];
    }
  }

  /** 按当前播放时间计算选中外挂字幕的文本并回调（不依赖系统 subtitleUpdate） */
  private updateExternalCue(timeMs: number): void {
    if (this.released) {
      return;
    }
    const idx = this.selectedExternalIndex;
    if (idx < 0 || idx >= this.externalCues.length) {
      return;
    }
    const cues = this.externalCues[idx];
    const next = cues && cues.length > 0 ? findActiveCueText(cues, timeMs) : '';
    if (next === this.subtitleText) {
      return;
    }
    this.subtitleText = next;
    this.emitSubtitleText(next);
  }

  private async mountExternalSubtitles(): Promise<void> {
    if (this.released || this.externalSubtitles.length === 0 || this.externalMountStarted) {
      return;
    }
    this.externalMountStarted = true;
    await this.prepareExternalLocalFiles();
    if (this.released) {
      return;
    }
    await this.refreshTracks();
    this.emitExternalChange();
  }

  private requestExternalRetry(): void {
    if (this.released || this.externalRetryDone || this.pendingRetryTimer >= 0) {
      return;
    }
    this.externalRetryPending = true;
    this.pendingRetryTimer = setTimeout(() => {
      this.pendingRetryTimer = -1;
      this.retryExternalSubtitles().catch(() => {
      });
    }, 800);
  }

  private async retryExternalSubtitles(): Promise<void> {
    if (this.released || this.externalRetryDone || this.externalSubtitles.length === 0) {
      return;
    }
    if (!this.externalMountStarted) {
      return;
    }
    if (this.pendingRetryTimer >= 0) {
      clearTimeout(this.pendingRetryTimer);
      this.pendingRetryTimer = -1;
    }
    this.externalRetryDone = true;
    this.externalRetryPending = false;
    if (!this.externalCanOperate()) {
      return;
    }
    await this.prepareExternalLocalFiles();
    if (this.released) {
      return;
    }
    await this.refreshTracks();
    this.emitExternalChange();
  }

  private async getSubtitleTrackIndexes(): Promise<number[]> {
    const p = this.avPlayer;
    const out: number[] = [];
    if (!p) {
      return out;
    }
    try {
      const descs = await p.getTrackDescription();
      for (const d of descs) {
        const rec = d as Record<string, Object>;
        if (Number(rec['track_type']) === media.MediaType.MEDIA_TYPE_SUBTITLE) {
          const idx = Number(rec['track_index']);
          if (!isNaN(idx)) {
            out.push(idx);
          }
        }
      }
    } catch (e) {
      // 未 prepared 时忽略
    }
    return out;
  }

  private async addExternalSubtitleByIndex(i: number): Promise<void> {
    const p = this.avPlayer;
    if (!p || this.released) {
      return;
    }
    if (i < 0 || i >= this.externalSubtitles.length || this.externalAttached[i] || this.externalAdding[i]) {
      return;
    }
    const localPath = this.externalLocalPaths[i];
    if (!localPath || localPath.length === 0) {
      return;
    }
    if (!this.externalCanOperate()) {
      this.requestExternalRetry();
      return;
    }
    this.externalAdding[i] = true;
    try {
      let fd = this.externalFds[i];
      if (fd < 0) {
        try {
          const file = fs.openSync(localPath, fs.OpenMode.READ_ONLY);
          fd = file.fd;
          this.externalFds[i] = fd;
        } catch (e) {
          const err = e as BusinessError;
          console.error(`[LumenPlayer] open subtitle fd failed idx=${i} code=${err.code} msg=${err.message}`);
          this.reportSubtitleError(`字幕加载失败：${this.externalSubtitles[i].label}`);
          return;
        }
      }
      const before = await this.getSubtitleTrackIndexes();
      if (this.released) {
        return;
      }
      try {
        await p.addSubtitleFromFd(fd);
        this.externalAttached[i] = true;
        const after = await this.getSubtitleTrackIndexes();
        const added: number[] = [];
        for (const idx of after) {
          if (before.indexOf(idx) < 0) {
            added.push(idx);
          }
        }
        if (added.length > 0) {
          const newIdx = added[added.length - 1];
          if (this.externalTrackIndexes.indexOf(newIdx) < 0) {
            this.externalTrackIndexes.push(newIdx);
          }
          this.externalTrackMap[i] = newIdx;
        }
        console.info(`[LumenPlayer] addSubtitleFromFd ok idx=${i} path=${localPath}` +
          ` track=${this.externalTrackMap[i]}`);
      } catch (e) {
        const err = e as BusinessError;
        const code = err.code ? err.code : -1;
        console.error(`[LumenPlayer] addSubtitleFromFd failed idx=${i} code=${code} msg=${err.message}`);
        if (code === 5400102 && !this.externalRetryDone) {
          this.requestExternalRetry();
        } else {
          this.reportSubtitleError(`字幕加载失败：${this.externalSubtitles[i].label}`);
        }
      }
    } finally {
      this.externalAdding[i] = false;
    }
  }

  async selectExternalSubtitle(index: number): Promise<void> {
    if (index < 0 || index >= this.externalSubtitles.length) {
      return;
    }
    const p = this.avPlayer;
    if (!p || this.released) {
      return;
    }
    if (this.selectedEmbeddedSubtitleIndex >= 0) {
      try {
        await p.deselectTrack(this.selectedEmbeddedSubtitleIndex);
      } catch (e) {
        // 忽略
      }
    }
    this.selectedEmbeddedSubtitleIndex = -1;
    this.selectedExternalIndex = index;
    this.clearSubtitleText();
    if (!this.externalLocalPaths[index] || this.externalLocalPaths[index].length === 0) {
      await this.prepareExternalLocalFiles();
    }
    if (this.released) {
      return;
    }
    console.info(`[LumenPlayer] selectExternalSubtitle idx=${index} cues=${this.externalCues[index].length}` +
      ` time=${this.currentMs}`);
    this.updateExternalCue(this.currentMs);
    this.emitExternalChange();
  }

  async disableSubtitles(): Promise<void> {
    const p = this.avPlayer;
    const prevEmbedded = this.selectedEmbeddedSubtitleIndex;
    const prevExternal = this.selectedExternalIndex;
    this.selectedExternalIndex = -1;
    this.selectedEmbeddedSubtitleIndex = -1;
    this.clearSubtitleText();
    this.emitExternalChange();
    if (!p || this.released) {
      return;
    }
    const candidates: number[] = [];
    if (prevEmbedded >= 0) {
      candidates.push(prevEmbedded);
    }
    if (prevExternal >= 0 && this.externalTrackMap[prevExternal] >= 0) {
      candidates.push(this.externalTrackMap[prevExternal]);
    }
    try {
      const currentSub = await p.getCurrentTrack(media.MediaType.MEDIA_TYPE_SUBTITLE);
      if (currentSub >= 0 && candidates.indexOf(currentSub) < 0) {
        candidates.push(currentSub);
      }
    } catch (e) {
      // 忽略
    }
    for (const idx of candidates) {
      try {
        await p.deselectTrack(idx);
      } catch (e) {
        // 单条取消失败不影响其他
      }
    }
    await this.refreshTracks();
    this.emitExternalChange();
  }

  getExternalSubtitles(): SubtitleSource[] {
    return this.externalSubtitles;
  }

  getSelectedExternalIndex(): number {
    return this.selectedExternalIndex;
  }

  async selectTrack(index: number): Promise<void> {
    const p = this.avPlayer;
    if (!p) {
      return;
    }
    let isSubtitle = false;
    for (const t of this.tracks) {
      if (t.index === index && t.kind === 'subtitle') {
        isSubtitle = true;
      }
    }
    if (isSubtitle) {
      const prevExternal = this.selectedExternalIndex;
      this.selectedExternalIndex = -1;
      this.selectedEmbeddedSubtitleIndex = index;
      this.clearSubtitleText();
      this.emitExternalChange();
      if (prevExternal >= 0 && this.externalTrackMap[prevExternal] >= 0) {
        try {
          await p.deselectTrack(this.externalTrackMap[prevExternal]);
        } catch (e) {
          // 忽略
        }
      }
    }
    try {
      await p.selectTrack(index);
      await this.refreshTracks();
    } catch (e) {
      // 切换轨道失败时保持原轨道
    }
  }

  async deselectSubtitle(index: number): Promise<void> {
    const p = this.avPlayer;
    this.selectedExternalIndex = -1;
    this.selectedEmbeddedSubtitleIndex = -1;
    this.clearSubtitleText();
    this.emitExternalChange();
    if (!p || this.released) {
      return;
    }
    try {
      await p.deselectTrack(index);
      await this.refreshTracks();
    } catch (e) {
      // 关闭字幕失败时忽略
    }
  }

  getTracks(): TrackInfo[] {
    return this.tracks;
  }

  private async refreshTracks(): Promise<void> {
    const p = this.avPlayer;
    if (!p || this.released) {
      return;
    }
    try {
      const descs = await p.getTrackDescription();
      let selAudio = -1;
      let selSub = -1;
      try {
        selAudio = await p.getCurrentTrack(media.MediaType.MEDIA_TYPE_AUD);
      } catch (e) {
        selAudio = -1;
      }
      try {
        selSub = await p.getCurrentTrack(media.MediaType.MEDIA_TYPE_SUBTITLE);
      } catch (e) {
        selSub = -1;
      }
      const list: TrackInfo[] = [];
      let selEmbeddedSub = -1;
      for (const d of descs) {
        const rec = d as Record<string, Object>;
        const idx = Number(rec['track_index']);
        const type = Number(rec['track_type']);
        let kind = '';
        if (type === media.MediaType.MEDIA_TYPE_AUD) {
          kind = 'audio';
        } else if (type === media.MediaType.MEDIA_TYPE_SUBTITLE) {
          kind = 'subtitle';
        } else {
          continue;
        }
        if (kind === 'subtitle') {
          // 外挂字幕轨道独立管理，不混入内嵌字幕列表
          if (this.externalTrackIndexes.indexOf(idx) >= 0) {
            continue;
          }
          if (idx === selSub) {
            selEmbeddedSub = idx;
          }
        }
        const langObj = rec['language'];
        const nameObj = rec['track_name'];
        const mimeObj = rec['codec_mime'];
        const language = langObj !== undefined && langObj !== null ? String(langObj) : '';
        const name = nameObj !== undefined && nameObj !== null ? String(nameObj) : '';
        const mime = mimeObj !== undefined && mimeObj !== null ? String(mimeObj) : '';
        let selected = idx === selAudio;
        if (kind === 'subtitle') {
          selected = this.selectedExternalIndex < 0 && idx === selSub;
        }
        list.push({
          index: idx,
          kind: kind,
          language: language,
          name: name,
          mime: mime,
          selected: selected
        });
      }
      this.selectedEmbeddedSubtitleIndex = this.selectedExternalIndex >= 0 ? -1 : selEmbeddedSub;
      this.tracks = list;
      this.listener?.onTracksChange(list);
    } catch (e) {
      // 未 prepared 时忽略
    }
  }

  async release(): Promise<void> {
    if (this.released) {
      return;
    }
    this.released = true;
    this.resetSeekState();
    if (this.pendingRetryTimer >= 0) {
      clearTimeout(this.pendingRetryTimer);
      this.pendingRetryTimer = -1;
    }
    const p = this.avPlayer;
    this.avPlayer = undefined;
    if (p) {
      try {
        p.off('subtitleUpdate');
      } catch (e) {
        // ignore
      }
      try {
        p.off('audioInterrupt');
      } catch (e) {
        // ignore
      }
      try {
        await p.release();
      } catch (e) {
        // ignore
      }
    }
    if (this.localFd >= 0) {
      try {
        fs.closeSync(this.localFd);
      } catch (e) {
        // ignore
      }
      this.localFd = -1;
    }
    for (let i = 0; i < this.externalFds.length; i++) {
      const fd = this.externalFds[i];
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e) {
          // ignore
        }
        this.externalFds[i] = -1;
      }
    }
  }
}
