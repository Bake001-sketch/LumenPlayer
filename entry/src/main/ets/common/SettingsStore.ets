import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';

/** 横屏拇指控制布局标识 */
export class ThumbLayout {
  static readonly OFF: string = 'off';
  static readonly CORNER: string = 'corner';
  static readonly BOTTOM_CENTER: string = 'bottomCenter';
  static readonly EDGE_RAIL: string = 'edgeRail';
  static readonly FLOATING: string = 'floating';
  static readonly GESTURES: string = 'gestures';
  static readonly HALF_BAR: string = 'halfBar';
  static readonly ARC: string = 'arc';
  static readonly ARC_TRACK: string = 'arcTrack';
  static readonly ZONES: string = 'zones';
  static readonly DOUYIN: string = 'douyin';
}

export class ThumbHand {
  static readonly RIGHT: string = 'right';
  static readonly LEFT: string = 'left';
}

export class ThumbSensitivity {
  static readonly AUTO: string = 'auto';
  static readonly FINE: string = 'fine';
  static readonly MEDIUM: string = 'medium';
  static readonly COARSE: string = 'coarse';
}

export class ThumbBarLength {
  static readonly SHORT: string = 'short';
  static readonly MEDIUM: string = 'medium';
  static readonly LONG: string = 'long';
}

export interface ThumbLayoutOption {
  id: string;
  name: string;
  blurb: string;
}

export const THUMB_LAYOUT_OPTIONS: ThumbLayoutOption[] = [
  { id: ThumbLayout.OFF, name: '关闭', blurb: '使用原来的播放控件。' },
  { id: ThumbLayout.CORNER, name: '角落按钮', blurb: '拇指侧底角的大按钮加一条够得着的进度条。' },
  { id: ThumbLayout.BOTTOM_CENTER, name: '底部居中', blurb: '整条底边进度条，按钮居中。适合把手机放下或双手握。' },
  { id: ThumbLayout.EDGE_RAIL, name: '侧边轨道', blurb: '拇指侧竖排按钮和竖向进度条，避开屏幕最外缘。' },
  { id: ThumbLayout.FLOATING, name: '悬浮条', blurb: '可拖到顺手的位置，松手后记住。' },
  { id: ThumbLayout.GESTURES, name: '手势拖动', blurb: '横向拖动是主操作，角落留一组兜底按钮。' },
  { id: ThumbLayout.HALF_BAR, name: '半宽进度条', blurb: '整段进度压进拇指侧的一条短条里，长度可另设。' },
  { id: ThumbLayout.ARC, name: '拇指弧', blurb: '按钮排在拇指自然划过的弧线上，不压进最角落。' },
  { id: ThumbLayout.ARC_TRACK, name: '边弧进度条', blurb: '进度条本身是贴着拇指侧底角的四分之一圆弧，按钮在弧内。' },
  { id: ThumbLayout.ZONES, name: '双击分区', blurb: '左右半屏双击跳转，并保留一组拇指侧按钮。' },
  { id: ThumbLayout.DOUYIN, name: '抖音式进度条', blurb: '平时是贴底的细线。按住变粗，正中弹出预览和时间，左右拖动按位置跳转。' }
];

export const THUMB_SKIP_CHOICES: number[] = [5, 10, 15, 30, 60];
export const THUMB_HIDE_DELAY_CHOICES: number[] = [2000, 4000, 6000, 10000];

export interface ThumbChoiceOption {
  id: string;
  name: string;
}

export const THUMB_BAR_LENGTH_OPTIONS: ThumbChoiceOption[] = [
  { id: ThumbBarLength.SHORT, name: '短（240）' },
  { id: ThumbBarLength.MEDIUM, name: '中（320）' },
  { id: ThumbBarLength.LONG, name: '长（420）' }
];

export const THUMB_SENSITIVITY_OPTIONS: ThumbChoiceOption[] = [
  { id: ThumbSensitivity.AUTO, name: '自动（按时长）' },
  { id: ThumbSensitivity.FINE, name: '每屏 2.5 分钟' },
  { id: ThumbSensitivity.MEDIUM, name: '每屏 5 分钟' },
  { id: ThumbSensitivity.COARSE, name: '每屏 10 分钟' }
];

export function layoutOptionName(layout: string): string {
  for (const opt of THUMB_LAYOUT_OPTIONS) {
    if (opt.id === layout) {
      return opt.name;
    }
  }
  return '关闭';
}

export function barLengthDp(name: string): number {
  if (name === ThumbBarLength.MEDIUM) {
    return 320;
  }
  if (name === ThumbBarLength.LONG) {
    return 420;
  }
  return 240;
}

export function coachMessage(layout: string, skipSeconds: number): string {
  if (layout === ThumbLayout.GESTURES) {
    return `左右拖动调节进度。上移手指进入精密模式。双击左侧后退 ${skipSeconds} 秒，右侧前进。`;
  }
  if (layout === ThumbLayout.ZONES) {
    return `双击左半屏后退 ${skipSeconds} 秒，右半屏前进。方向不随左右手改变。拖动可跳到任意时间。`;
  }
  return '';
}

/** 横屏拇指控制相关设置 */
export class ThumbSettings {
  layout: string = ThumbLayout.OFF;
  hand: string = ThumbHand.RIGHT;
  skipSeconds: number = 10;
  sensitivity: string = ThumbSensitivity.AUTO;
  barLength: string = ThumbBarLength.SHORT;
  chromeOpacity: number = 0.55;
  followThemeColor: boolean = true;
  precisionMode: boolean = true;
  haptics: boolean = true;
  doubleTapSkip: boolean = true;
  dragSeek: boolean = true;
  /** 悬浮条左上角比例，-1 表示未设置（使用默认拇指角落） */
  floatingLeft: number = -1;
  floatingTop: number = -1;
  coachSeen: string[] = [];
  /** 控件自动隐藏延迟（毫秒） */
  hideDelayMs: number = 4000;
  /** 按钮视觉缩放（0.7 ~ 1.4） */
  buttonScale: number = 1.0;
  /** 是否启用手势（双击、拖动、长按等） */
  gesturesEnabled: boolean = true;

  clone(): ThumbSettings {
    const s = new ThumbSettings();
    s.layout = this.layout;
    s.hand = this.hand;
    s.skipSeconds = this.skipSeconds;
    s.sensitivity = this.sensitivity;
    s.barLength = this.barLength;
    s.chromeOpacity = this.chromeOpacity;
    s.followThemeColor = this.followThemeColor;
    s.precisionMode = this.precisionMode;
    s.haptics = this.haptics;
    s.doubleTapSkip = this.doubleTapSkip;
    s.dragSeek = this.dragSeek;
    s.floatingLeft = this.floatingLeft;
    s.floatingTop = this.floatingTop;
    const seen: string[] = [];
    for (const item of this.coachSeen) {
      seen.push(item);
    }
    s.coachSeen = seen;
    s.hideDelayMs = this.hideDelayMs;
    s.buttonScale = this.buttonScale;
    s.gesturesEnabled = this.gesturesEnabled;
    return s;
  }

  isCoachPending(): boolean {
    if (this.layout !== ThumbLayout.GESTURES && this.layout !== ThumbLayout.ZONES) {
      return false;
    }
    return this.coachSeen.indexOf(this.layout) < 0;
  }
}

function clamp(v: number, lo: number, hi: number): number {
  if (v < lo) {
    return lo;
  }
  if (v > hi) {
    return hi;
  }
  return v;
}

function validLayout(raw: string): string {
  for (const opt of THUMB_LAYOUT_OPTIONS) {
    if (opt.id === raw) {
      return raw;
    }
  }
  return ThumbLayout.OFF;
}

function validHand(raw: string): string {
  return raw === ThumbHand.LEFT ? ThumbHand.LEFT : ThumbHand.RIGHT;
}

function validSensitivity(raw: string): string {
  for (const opt of THUMB_SENSITIVITY_OPTIONS) {
    if (opt.id === raw) {
      return raw;
    }
  }
  return ThumbSensitivity.AUTO;
}

function validBarLength(raw: string): string {
  for (const opt of THUMB_BAR_LENGTH_OPTIONS) {
    if (opt.id === raw) {
      return raw;
    }
  }
  return ThumbBarLength.SHORT;
}

function validSkip(raw: number): number {
  for (const s of THUMB_SKIP_CHOICES) {
    if (s === raw) {
      return raw;
    }
  }
  return 10;
}

/** 读写 `${AppEnv.filesDir}/settings.json`，目前保存 thumbControls 分组 */
export class SettingsStore {
  static readonly FILE_NAME: string = 'settings.json';

  static filePath(): string {
    if (AppEnv.filesDir.length === 0) {
      return '';
    }
    return `${AppEnv.filesDir}/${SettingsStore.FILE_NAME}`;
  }

  private static readString(rec: Record<string, Object>, key: string, fallback: string): string {
    const v = rec[key];
    if (v !== undefined && v !== null && typeof v === 'string') {
      return v as string;
    }
    return fallback;
  }

  private static readNumber(rec: Record<string, Object>, key: string, fallback: number): number {
    const v = rec[key];
    if (v !== undefined && v !== null && typeof v === 'number') {
      return v as number;
    }
    return fallback;
  }

  private static readBool(rec: Record<string, Object>, key: string, fallback: boolean): boolean {
    const v = rec[key];
    if (v !== undefined && v !== null && typeof v === 'boolean') {
      return v as boolean;
    }
    return fallback;
  }

  private static readStringArray(rec: Record<string, Object>, key: string): string[] {
    const out: string[] = [];
    const v = rec[key];
    if (v === undefined || v === null) {
      return out;
    }
    if (Array.isArray(v)) {
      const arr = v as Object[];
      for (const item of arr) {
        if (item !== undefined && item !== null && typeof item === 'string') {
          out.push(item as string);
        }
      }
    }
    return out;
  }

  static load(): ThumbSettings {
    const s = new ThumbSettings();
    const path = SettingsStore.filePath();
    if (path.length === 0) {
      return s;
    }
    try {
      if (!fs.accessSync(path)) {
        return s;
      }
      const text = fs.readTextSync(path);
      if (!text || text.length === 0) {
        return s;
      }
      const root = JSON.parse(text) as Record<string, Object>;
      if (!root) {
        return s;
      }
      const rawThumb = root['thumbControls'];
      if (rawThumb === undefined || rawThumb === null || typeof rawThumb !== 'object') {
        return s;
      }
      const rec = rawThumb as Record<string, Object>;
      s.layout = validLayout(SettingsStore.readString(rec, 'layout', s.layout));
      s.hand = validHand(SettingsStore.readString(rec, 'hand', s.hand));
      s.skipSeconds = validSkip(SettingsStore.readNumber(rec, 'skipSeconds', s.skipSeconds));
      s.sensitivity = validSensitivity(SettingsStore.readString(rec, 'sensitivity', s.sensitivity));
      s.barLength = validBarLength(SettingsStore.readString(rec, 'barLength', s.barLength));
      s.chromeOpacity = clamp(SettingsStore.readNumber(rec, 'chromeOpacity', s.chromeOpacity), 0.1, 1.0);
      s.followThemeColor = SettingsStore.readBool(rec, 'followThemeColor', s.followThemeColor);
      s.precisionMode = SettingsStore.readBool(rec, 'precisionMode', s.precisionMode);
      s.haptics = SettingsStore.readBool(rec, 'haptics', s.haptics);
      s.doubleTapSkip = SettingsStore.readBool(rec, 'doubleTapSkip', s.doubleTapSkip);
      s.dragSeek = SettingsStore.readBool(rec, 'dragSeek', s.dragSeek);
      s.gesturesEnabled = SettingsStore.readBool(rec, 'gesturesEnabled', s.gesturesEnabled);
      const fl = SettingsStore.readNumber(rec, 'floatingLeft', -1);
      const ft = SettingsStore.readNumber(rec, 'floatingTop', -1);
      s.floatingLeft = fl >= 0 ? clamp(fl, 0, 1) : -1;
      s.floatingTop = ft >= 0 ? clamp(ft, 0, 1) : -1;
      s.coachSeen = SettingsStore.readStringArray(rec, 'coachSeen');
      s.hideDelayMs = clamp(SettingsStore.readNumber(rec, 'hideDelayMs', s.hideDelayMs), 1000, 30000);
      s.buttonScale = clamp(SettingsStore.readNumber(rec, 'buttonScale', s.buttonScale), 0.7, 1.4);
      return s;
    } catch (e) {
      return s;
    }
  }

  static save(s: ThumbSettings): void {
    const path = SettingsStore.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      const thumb: Record<string, Object> = {
        'layout': s.layout,
        'hand': s.hand,
        'skipSeconds': s.skipSeconds,
        'sensitivity': s.sensitivity,
        'barLength': s.barLength,
        'chromeOpacity': s.chromeOpacity,
        'followThemeColor': s.followThemeColor,
        'precisionMode': s.precisionMode,
        'haptics': s.haptics,
        'doubleTapSkip': s.doubleTapSkip,
        'dragSeek': s.dragSeek,
        'floatingLeft': s.floatingLeft,
        'floatingTop': s.floatingTop,
        'coachSeen': s.coachSeen,
        'hideDelayMs': s.hideDelayMs,
        'buttonScale': s.buttonScale,
        'gesturesEnabled': s.gesturesEnabled
      };
      const root: Record<string, Object> = {};
      root['thumbControls'] = thumb;
      const content = JSON.stringify(root);
      AppEnv.writeText(path, content);
    } catch (e) {
      // 持久化失败不影响播放
    }
  }
}
