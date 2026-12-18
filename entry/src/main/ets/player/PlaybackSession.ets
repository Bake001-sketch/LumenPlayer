import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface SessionMetadata {
  assetId: string;
  title: string;
  artist: string;
  durationMs: number;
}

export interface SessionCallbacks {
  onPlay: () => void;
  onPause: () => void;
  onStop: () => void;
  onSeek: (ms: number) => void;
  onNext: () => void;
  onPrevious: () => void;
}

export interface SessionStateInfo {
  playing: boolean;
  completed: boolean;
  buffering: boolean;
  positionMs: number;
  durationMs: number;
  speed: number;
}

/**
 * 后台播放 + 媒体会话（AVSession）：
 * - startBackgroundRunning(AUDIO_PLAYBACK) 保证切后台/熄屏继续播放
 * - AVSession 同步元数据、播放状态与主控指令（播放/暂停/停止/seek/上一首/下一首）
 * - 所有系统调用 try/catch/日志，失败不影响前台播放
 */
export class PlaybackSession {
  private session: avSession.AVSession | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private callbacks: SessionCallbacks | undefined = undefined;
  private metadata: SessionMetadata | undefined = undefined;
  private lastState: SessionStateInfo | undefined = undefined;
  private lastSig: string = '';
  private lastStatePushAt: number = 0;
  private creating: boolean = false;
  private destroyed: boolean = false;
  private bgRequested: boolean = false;
  private bgStarted: boolean = false;
  private active: boolean = false;

  async start(context: common.UIAbilityContext, meta: SessionMetadata, callbacks: SessionCallbacks): Promise<void> {
    this.context = context;
    this.callbacks = callbacks;
    this.metadata = meta;
    if (this.destroyed || this.session || this.creating) {
      return;
    }
    this.creating = true;
    this.startBackgroundTask(context);
    let created: avSession.AVSession | undefined = undefined;
    try {
      created = await avSession.createAVSession(context, 'LumenPlayer', 'audio');
      if (this.destroyed) {
        try {
          await created.destroy();
        } catch (e) {
          // 页面已离开，销毁失败忽略
        }
        return;
      }
      this.session = created;
      this.bindCommands(created);
      this.applyMetadata(created);
      this.applyState(created);
      try {
        await created.activate();
        this.active = true;
      } catch (e) {
        const err = e as BusinessError;
        console.warn(`[LumenPlayer] AVSession activate failed code=${err.code} msg=${err.message}`);
      }
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] createAVSession failed code=${err.code} msg=${err.message}`);
    } finally {
      this.creating = false;
    }
  }

  private startBackgroundTask(context: common.UIAbilityContext): void {
    if (this.bgRequested || this.bgStarted || this.destroyed) {
      return;
    }
    this.bgRequested = true;
    try {
      const want: Want = {
        bundleName: 'com.lumen.player',
        abilityName: 'EntryAbility'
      };
      const info: wantAgent.WantAgentInfo = {
        wants: [want],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      wantAgent.getWantAgent(info).then((agent: WantAgent) => {
        if (this.destroyed) {
          return;
        }
        try {
          const req: Promise<void> = backgroundTaskManager.startBackgroundRunning(
            context, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent);
          req.then(() => {
            this.bgStarted = true;
            console.info('[LumenPlayer] background running started');
          }).catch((err: BusinessError) => {
            console.warn(`[LumenPlayer] startBackgroundRunning failed code=${err.code} msg=${err.message}`);
          });
        } catch (e) {
          const err = e as BusinessError;
          console.warn(`[LumenPlayer] startBackgroundRunning threw code=${err.code} msg=${err.message}`);
        }
      }).catch((err: BusinessError) => {
        console.warn(`[LumenPlayer] getWantAgent failed code=${err.code} msg=${err.message}`);
      });
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] getWantAgent threw code=${err.code} msg=${err.message}`);
    }
  }

  private bindCommands(s: avSession.AVSession): void {
    try {
      s.on('play', () => {
        const cb = this.callbacks;
        if (cb) {
          cb.onPlay();
        }
      });
      s.on('pause', () => {
        const cb = this.callbacks;
        if (cb) {
          cb.onPause();
        }
      });
      s.on('stop', () => {
        const cb = this.callbacks;
        if (cb) {
          cb.onStop();
        }
      });
      s.on('seek', (time: number) => {
        const cb = this.callbacks;
        if (cb) {
          cb.onSeek(time);
        }
      });
      s.on('playNext', () => {
        const cb = this.callbacks;
        if (cb) {
          cb.onNext();
        }
      });
      s.on('playPrevious', () => {
        const cb = this.callbacks;
        if (cb) {
          cb.onPrevious();
        }
      });
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] AVSession bindCommands failed code=${err.code} msg=${err.message}`);
    }
  }

  updateMetadata(meta: SessionMetadata): void {
    const prev = this.metadata;
    if (prev && prev.assetId === meta.assetId && prev.title === meta.title
      && prev.artist === meta.artist && prev.durationMs === meta.durationMs) {
      return;
    }
    this.metadata = meta;
    const s = this.session;
    if (s) {
      this.applyMetadata(s);
    }
  }

  private applyMetadata(s: avSession.AVSession): void {
    const meta = this.metadata;
    if (!meta) {
      return;
    }
    const md: avSession.AVMetadata = {
      assetId: meta.assetId,
      title: meta.title
    };
    if (meta.artist.length > 0) {
      md.artist = meta.artist;
    }
    if (meta.durationMs > 0) {
      md.duration = meta.durationMs;
    }
    try {
      s.setAVMetadata(md).catch((err: BusinessError) => {
        console.warn(`[LumenPlayer] setAVMetadata failed code=${err.code} msg=${err.message}`);
      });
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] setAVMetadata threw code=${err.code} msg=${err.message}`);
    }
  }

  private stateSignature(info: SessionStateInfo): string {
    return `${info.playing ? 1 : 0}_${info.completed ? 1 : 0}_${info.buffering ? 1 : 0}` +
      `_${info.speed}_${info.durationMs}`;
  }

  /** 状态/进度同步：状态或倍速变化立即推送，纯进度变化约 1 秒节流一次 */
  updateState(info: SessionStateInfo, force: boolean = false): void {
    this.lastState = info;
    const s = this.session;
    if (!s) {
      return;
    }
    const sig = this.stateSignature(info);
    const stateChanged = sig !== this.lastSig;
    const now = Date.now();
    if (!force && !stateChanged && now - this.lastStatePushAt < 950) {
      return;
    }
    this.applyState(s);
  }

  private applyState(s: avSession.AVSession): void {
    const info = this.lastState;
    if (!info) {
      return;
    }
    const now = Date.now();
    let state: avSession.PlaybackState = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
    if (info.completed) {
      state = avSession.PlaybackState.PLAYBACK_STATE_COMPLETED;
    } else if (info.playing) {
      state = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
    } else if (info.buffering) {
      state = avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
    } else if (info.durationMs <= 0 && info.positionMs <= 0) {
      state = avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
    }
    let pos = info.positionMs < 0 ? 0 : info.positionMs;
    if (info.durationMs > 0 && pos > info.durationMs) {
      pos = info.durationMs;
    }
    const position: avSession.PlaybackPosition = {
      elapsedTime: pos,
      updateTime: now
    };
    const pb: avSession.AVPlaybackState = {
      state: state,
      speed: info.speed,
      position: position
    };
    if (info.durationMs > 0) {
      pb.duration = info.durationMs;
    }
    try {
      s.setAVPlaybackState(pb).catch((err: BusinessError) => {
        console.warn(`[LumenPlayer] setAVPlaybackState failed code=${err.code} msg=${err.message}`);
      });
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] setAVPlaybackState threw code=${err.code} msg=${err.message}`);
    }
    this.lastStatePushAt = now;
    this.lastSig = this.stateSignature(info);
  }

  private safeDestroySession(s: avSession.AVSession): void {
    try {
      const p: Promise<void> = s.destroy();
      p.catch((err: BusinessError) => {
        console.warn(`[LumenPlayer] AVSession destroy failed code=${err.code} msg=${err.message}`);
      });
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] AVSession destroy threw code=${err.code} msg=${err.message}`);
    }
  }

  private releaseSession(s: avSession.AVSession): void {
    try {
      s.off('play');
      s.off('pause');
      s.off('stop');
      s.off('seek');
      s.off('playNext');
      s.off('playPrevious');
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] AVSession off failed code=${err.code} msg=${err.message}`);
    }
    let deactivate: Promise<void> | undefined = undefined;
    try {
      deactivate = s.deactivate();
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] AVSession deactivate threw code=${err.code} msg=${err.message}`);
    }
    if (deactivate) {
      deactivate.then(() => {
        this.safeDestroySession(s);
      }).catch((err: BusinessError) => {
        console.warn(`[LumenPlayer] AVSession deactivate failed code=${err.code} msg=${err.message}`);
        this.safeDestroySession(s);
      });
    } else {
      this.safeDestroySession(s);
    }
  }

  /** 页面销毁或切集前调用：注销监听、deactivate/destroy、停止后台任务 */
  destroy(): void {
    if (this.destroyed) {
      return;
    }
    this.destroyed = true;
    this.callbacks = undefined;
    const s = this.session;
    this.session = undefined;
    this.active = false;
    if (s) {
      this.releaseSession(s);
    }
    const ctx = this.context;
    if (this.bgRequested || this.bgStarted) {
      this.bgRequested = false;
      this.bgStarted = false;
      if (ctx) {
        try {
          const stop: Promise<void> = backgroundTaskManager.stopBackgroundRunning(ctx);
          stop.catch((err: BusinessError) => {
            console.warn(`[LumenPlayer] stopBackgroundRunning failed code=${err.code} msg=${err.message}`);
          });
        } catch (e) {
          const err = e as BusinessError;
          console.warn(`[LumenPlayer] stopBackgroundRunning threw code=${err.code} msg=${err.message}`);
        }
      }
    }
    this.context = undefined;
  }
}
