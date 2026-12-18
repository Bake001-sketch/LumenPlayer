import { window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { vibrator } from '@kit.SensorServiceKit';
import { BusinessError } from '@kit.BasicServicesKit';

function clampUnit(v: number): number {
  if (isNaN(v)) {
    return 0;
  }
  if (v < 0) {
    return 0;
  }
  if (v > 1) {
    return 1;
  }
  return v;
}

/** 短触感反馈（10~20ms），受设置项 haptics 控制；失败静默 */
export function hapticTap(enabled: boolean, durationMs: number = 15): void {
  if (!enabled) {
    return;
  }
  const duration = durationMs < 10 ? 10 : (durationMs > 20 ? 20 : durationMs);
  try {
    const effect: vibrator.VibrateTime = { type: 'time', duration: duration };
    const attribute: vibrator.VibrateAttribute = { usage: 'touch' };
    vibrator.startVibration(effect, attribute).catch((err: BusinessError) => {
      console.warn(`[LumenPlayer] vibrate failed code=${err.code} msg=${err.message}`);
    });
  } catch (e) {
    const err = e as BusinessError;
    console.warn(`[LumenPlayer] vibrate threw code=${err.code} msg=${err.message}`);
  }
}

/**
 * 系统窗口亮度控制：
 * - window.getLastWindow(context) 缓存主窗口
 * - setWindowBrightness(0~1) 调整当前窗口亮度；-1 恢复系统默认
 * - 任意失败（取窗口失败 / 设置失败）自动回退到模拟亮度遮罩，并通过 onFallback 通知页面
 */
export class SystemBrightness {
  private win: window.Window | undefined = undefined;
  private winPromise: Promise<window.Window | undefined> | undefined = undefined;
  private requested: boolean = false;
  private fallback: boolean = false;
  private disposed: boolean = false;
  private applyTimer: number = -1;
  private pendingValue: number = -1;
  private lastApplyAt: number = 0;
  onFallback: ((fallback: boolean) => void) | undefined = undefined;

  isFallback(): boolean {
    return this.fallback;
  }

  private setFallback(v: boolean): void {
    if (this.fallback === v) {
      return;
    }
    this.fallback = v;
    const cb = this.onFallback;
    if (cb) {
      cb(v);
    }
  }

  private resolveWindow(ctx: common.UIAbilityContext): Promise<window.Window | undefined> {
    if (this.win) {
      return Promise.resolve(this.win);
    }
    if (this.winPromise) {
      return this.winPromise;
    }
    try {
      const p: Promise<window.Window | undefined> = window.getLastWindow(ctx)
        .then((w: window.Window): window.Window | undefined => {
          this.win = w;
          return w;
        })
        .catch((e: BusinessError): window.Window | undefined => {
          this.winPromise = undefined;
          this.setFallback(true);
          console.warn(`[LumenPlayer] getLastWindow failed code=${e.code} msg=${e.message}`);
          return undefined;
        });
      this.winPromise = p;
      return p;
    } catch (e) {
      const err = e as BusinessError;
      this.setFallback(true);
      console.warn(`[LumenPlayer] getLastWindow threw code=${err.code} msg=${err.message}`);
      return Promise.resolve(undefined);
    }
  }

  /** 节流应用窗口亮度（拖动过程中高频调用） */
  apply(ctx: common.UIAbilityContext, value: number): void {
    if (this.disposed || this.fallback) {
      return;
    }
    const v = clampUnit(value);
    this.requested = true;
    this.pendingValue = v;
    const now = Date.now();
    if (now - this.lastApplyAt >= 70) {
      this.push(ctx, v);
    } else if (this.applyTimer < 0) {
      this.applyTimer = setTimeout(() => {
        this.applyTimer = -1;
        if (!this.disposed && !this.fallback && this.pendingValue >= 0) {
          this.push(ctx, this.pendingValue);
        }
      }, 70);
    }
  }

  /** 松手时立即应用最终值 */
  flush(ctx: common.UIAbilityContext, value: number): void {
    if (this.applyTimer >= 0) {
      clearTimeout(this.applyTimer);
      this.applyTimer = -1;
    }
    if (this.disposed || this.fallback) {
      return;
    }
    this.requested = true;
    this.pendingValue = -1;
    this.push(ctx, clampUnit(value));
  }

  private push(ctx: common.UIAbilityContext, value: number): void {
    if (this.disposed || this.fallback) {
      return;
    }
    this.lastApplyAt = Date.now();
    this.pendingValue = -1;
    this.resolveWindow(ctx).then((win: window.Window | undefined) => {
      if (!win || this.disposed || this.fallback) {
        return;
      }
      try {
        win.setWindowBrightness(value).then(() => {
          if (!this.disposed) {
            this.setFallback(false);
          }
        }).catch((err: BusinessError) => {
          this.setFallback(true);
          console.warn(`[LumenPlayer] setWindowBrightness failed code=${err.code} msg=${err.message}`);
        });
      } catch (e) {
        const err = e as BusinessError;
        this.setFallback(true);
        console.warn(`[LumenPlayer] setWindowBrightness threw code=${err.code} msg=${err.message}`);
      }
    });
  }

  /** 离开页面时恢复系统默认亮度（-1） */
  restore(ctx: common.UIAbilityContext): void {
    if (this.applyTimer >= 0) {
      clearTimeout(this.applyTimer);
      this.applyTimer = -1;
    }
    this.pendingValue = -1;
    if (!this.requested || this.disposed) {
      this.disposed = true;
      return;
    }
    this.requested = false;
    this.disposed = true;
    const win = this.win;
    if (win) {
      try {
        win.setWindowBrightness(-1).catch((err: BusinessError) => {
          console.warn(`[LumenPlayer] restore brightness failed code=${err.code} msg=${err.message}`);
        });
      } catch (e) {
        const err = e as BusinessError;
        console.warn(`[LumenPlayer] restore brightness threw code=${err.code} msg=${err.message}`);
      }
      return;
    }
    try {
      window.getLastWindow(ctx).then((w: window.Window) => {
        w.setWindowBrightness(-1).catch((err: BusinessError) => {
          console.warn(`[LumenPlayer] restore brightness failed code=${err.code} msg=${err.message}`);
        });
      }).catch((err: BusinessError) => {
        console.warn(`[LumenPlayer] restore getLastWindow failed code=${err.code} msg=${err.message}`);
      });
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] restore getLastWindow threw code=${err.code} msg=${err.message}`);
    }
  }
}

/**
 * 系统媒体音量控制：
 * - 查询：AudioVolumeManager.getVolumeByStream / getMinVolumeByStream / getMaxVolumeByStream
 * - 设置：API 26 SDK 中 AudioVolumeManager 只有查询接口；唯一可写系统媒体音量的是
 *   AudioManager.setVolume(AudioVolumeType.MEDIA, level)（d.ts 标记 deprecated）。
 *   这里封装置换为归一化 [0,1]，失败（权限/设备/接口不可用）后记录日志并停止继续尝试，
 *   页面保留 HUD 模拟值，不影响播放。
 */
export class MediaVolume {
  private manager: audio.AudioManager | undefined = undefined;
  private usage: audio.StreamUsage = audio.StreamUsage.STREAM_USAGE_MUSIC;
  private systemWritable: boolean = true;
  private applyTimer: number = -1;
  private pendingValue: number = -1;
  private lastApplyAt: number = 0;

  private getManager(): audio.AudioManager | undefined {
    if (this.manager) {
      return this.manager;
    }
    try {
      this.manager = audio.getAudioManager();
    } catch (e) {
      const err = e as BusinessError;
      this.systemWritable = false;
      console.warn(`[LumenPlayer] getAudioManager failed code=${err.code} msg=${err.message}`);
    }
    return this.manager;
  }

  /** 查询当前媒体音量归一化值 [0,1]；失败返回 -1 */
  queryNormalized(): number {
    const mgr = this.getManager();
    if (!mgr) {
      return -1;
    }
    try {
      const vm: audio.AudioVolumeManager = mgr.getVolumeManager();
      const min = vm.getMinVolumeByStream(this.usage);
      const max = vm.getMaxVolumeByStream(this.usage);
      const cur = vm.getVolumeByStream(this.usage);
      if (max <= min) {
        return -1;
      }
      return clampUnit((cur - min) / (max - min));
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] query volume failed code=${err.code} msg=${err.message}`);
      return -1;
    }
  }

  /** 节流应用系统媒体音量 */
  apply(value: number): void {
    if (!this.systemWritable) {
      return;
    }
    const v = clampUnit(value);
    this.pendingValue = v;
    const now = Date.now();
    if (now - this.lastApplyAt >= 70) {
      this.push(v);
    } else if (this.applyTimer < 0) {
      this.applyTimer = setTimeout(() => {
        this.applyTimer = -1;
        if (this.systemWritable && this.pendingValue >= 0) {
          this.push(this.pendingValue);
        }
      }, 70);
    }
  }

  /** 松手时立即应用最终值 */
  flush(value: number): void {
    if (this.applyTimer >= 0) {
      clearTimeout(this.applyTimer);
      this.applyTimer = -1;
    }
    if (!this.systemWritable) {
      return;
    }
    this.pendingValue = -1;
    this.push(clampUnit(value));
  }

  private push(value: number): void {
    if (!this.systemWritable) {
      return;
    }
    this.lastApplyAt = Date.now();
    this.pendingValue = -1;
    const mgr = this.getManager();
    if (!mgr) {
      return;
    }
    try {
      const vm: audio.AudioVolumeManager = mgr.getVolumeManager();
      const min = vm.getMinVolumeByStream(this.usage);
      const max = vm.getMaxVolumeByStream(this.usage);
      if (max <= min) {
        return;
      }
      const level = Math.round(min + value * (max - min));
      const ret: Promise<void> = mgr.setVolume(audio.AudioVolumeType.MEDIA, level);
      ret.then(() => {
        this.systemWritable = true;
      }).catch((err: BusinessError) => {
        this.systemWritable = false;
        console.warn(`[LumenPlayer] setVolume failed code=${err.code} msg=${err.message}`);
      });
    } catch (e) {
      this.systemWritable = false;
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] setVolume threw code=${err.code} msg=${err.message}`);
    }
  }
}
