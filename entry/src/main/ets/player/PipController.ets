import { PiPWindow } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface PipStartResult {
  ok: boolean;
  message: string;
}

/**
 * 画中画封装：
 * - isPiPEnabled() 判断设备/系统是否支持
 * - PiPWindow.create({ context, componentController, templateType: VIDEO_PLAY })
 * - startPiP / stopPiP 全部捕获 BusinessError 并转换为中文提示，不向上抛出
 */
export class PipController {
  private controller: PiPWindow.PiPController | undefined = undefined;
  private active: boolean = false;
  private starting: boolean = false;
  private disposed: boolean = false;
  /** PiP 状态变化（进入/退出/被系统关闭）回调 */
  onActiveChange: ((active: boolean) => void) | undefined = undefined;
  /** 用户点击 PiP 窗口播放/暂停控件时回调（由页面切换播放状态） */
  onTogglePlay: (() => void) | undefined = undefined;

  isSupported(): boolean {
    try {
      return PiPWindow.isPiPEnabled();
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] isPiPEnabled failed code=${err.code} msg=${err.message}`);
      return false;
    }
  }

  isActive(): boolean {
    return this.active;
  }

  private mapError(err: BusinessError, fallback: string): string {
    const code = err && err.code ? err.code : 0;
    if (code === 801) {
      return '当前设备不支持画中画';
    }
    if (code === 401) {
      return '画中画参数异常，无法启动';
    }
    if (code === 1300012) {
      return '画中画状态异常，请稍后重试';
    }
    if (code === 1300013) {
      return '创建画中画窗口失败';
    }
    if (code === 1300014) {
      return '画中画内部错误，请稍后重试';
    }
    if (code === 1300015) {
      return '画中画正在运行，请勿重复操作';
    }
    return fallback;
  }

  private notify(active: boolean): void {
    if (this.active === active) {
      return;
    }
    this.active = active;
    const cb = this.onActiveChange;
    if (cb) {
      cb(active);
    }
  }

  async start(ctx: common.UIAbilityContext, componentController: XComponentController, playing: boolean): Promise<PipStartResult> {
    if (this.disposed) {
      return { ok: false, message: '页面已关闭，无法进入画中画' };
    }
    if (!this.isSupported()) {
      return { ok: false, message: '当前设备不支持画中画' };
    }
    if (this.starting) {
      return { ok: false, message: '正在进入画中画，请稍候' };
    }
    if (this.active) {
      return { ok: true, message: '' };
    }
    this.starting = true;
    try {
      if (!this.controller) {
        const config: PiPWindow.PiPConfiguration = {
          context: ctx,
          componentController: componentController,
          templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY
        };
        const ctrl = await PiPWindow.create(config);
        if (this.disposed) {
          await this.stopController(ctrl);
          return { ok: false, message: '页面已关闭，无法进入画中画' };
        }
        this.controller = ctrl;
        ctrl.on('stateChange', (state: PiPWindow.PiPState, reason: string) => {
          console.info(`[LumenPlayer] PiP state=${state} reason=${reason}`);
          if (state === PiPWindow.PiPState.STARTED || state === PiPWindow.PiPState.ABOUT_TO_START) {
            this.notify(true);
          } else if (state === PiPWindow.PiPState.STOPPED || state === PiPWindow.PiPState.ERROR) {
            this.notify(false);
          }
        });
        ctrl.on('controlEvent', (event: PiPWindow.ControlEventParam) => {
          if (event.controlType === PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE) {
            const cb = this.onTogglePlay;
            if (cb) {
              cb();
            }
          }
        });
      }
      await this.controller.startPiP();
      this.active = true;
      this.syncPlayState(playing);
      return { ok: true, message: '' };
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] startPiP failed code=${err.code} msg=${err.message}`);
      return { ok: false, message: this.mapError(err, '进入画中画失败，请稍后重试') };
    } finally {
      this.starting = false;
    }
  }

  /** 同步 PiP 窗口内播放/暂停控件状态（失败静默） */
  syncPlayState(playing: boolean): void {
    const ctrl = this.controller;
    if (!ctrl || !this.active || this.disposed) {
      return;
    }
    try {
      ctrl.updatePiPControlStatus(PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE,
        playing ? PiPWindow.PiPControlStatus.PLAY : PiPWindow.PiPControlStatus.PAUSE);
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] updatePiPControlStatus failed code=${err.code} msg=${err.message}`);
    }
  }

  private async stopController(ctrl: PiPWindow.PiPController): Promise<void> {
    try {
      ctrl.off('stateChange');
    } catch (e) {
      // ignore
    }
    try {
      ctrl.off('controlEvent');
    } catch (e) {
      // ignore
    }
    try {
      await ctrl.stopPiP();
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] stopPiP failed code=${err.code} msg=${err.message}`);
    }
  }

  async stop(): Promise<void> {
    const ctrl = this.controller;
    if (!ctrl) {
      this.notify(false);
      return;
    }
    this.controller = undefined;
    this.active = false;
    await this.stopController(ctrl);
    const cb = this.onActiveChange;
    if (cb) {
      cb(false);
    }
  }

  /** 页面离开时释放：注销监听并停止画中画，失败静默 */
  async dispose(): Promise<void> {
    this.disposed = true;
    this.onTogglePlay = undefined;
    await this.stop();
    this.onActiveChange = undefined;
  }
}
