import {
  ThumbLayout,
  ThumbSensitivity,
  barLengthDp
} from '../common/SettingsStore';

export interface ThumbInsets {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export const ZERO_INSETS: ThumbInsets = { left: 0, top: 0, right: 0, bottom: 0 };

export interface Point {
  x: number;
  y: number;
}

/** 拇指控制布局使用的尺寸常量与计算 */
export class ThumbMetrics {
  static readonly button: number = 52;
  static readonly buttonVisual: number = 46;
  static readonly arcButtonVisual: number = 42;
  static readonly gap: number = 6;
  /** 每个按钮占位（52 按钮 + 左右各 3 间距） */
  static readonly step: number = 58;
  /** 6 个标准按钮一行（含左右 3 间距）的总宽 */
  static readonly rowWidth6: number = 348;

  static rowWidth(count: number): number {
    return count * ThumbMetrics.button + Math.max(0, count - 1) * ThumbMetrics.gap;
  }

  static sideInset(right: boolean, safe: ThumbInsets): number {
    const s = right ? safe.right : safe.left;
    return Math.max(s, 20) + 4;
  }

  static bottomInset(safe: ThumbInsets): number {
    return Math.max(safe.bottom, 12) + 8;
  }

  static alpha(chromeOpacity: number, base: number): number {
    return clampNum(base * (chromeOpacity / 0.55), 0, 1);
  }

  static iconAlpha(chromeOpacity: number, base: number): number {
    return clampNum(base * (0.45 + 0.55 * (chromeOpacity / 0.55)), 0.28, 1);
  }
}

export function clampNum(v: number, lo: number, hi: number): number {
  if (isNaN(v)) {
    return lo;
  }
  if (v < lo) {
    return lo;
  }
  if (v > hi) {
    return hi;
  }
  return v;
}

export function rgba(r: number, g: number, b: number, a: number): string {
  return `rgba(${Math.round(r)},${Math.round(g)},${Math.round(b)},${clampNum(a, 0, 1).toFixed(3)})`;
}

export function whiteA(a: number): string {
  return rgba(255, 255, 255, a);
}

export function blackA(a: number): string {
  return rgba(0, 0, 0, a);
}

export function accentA(a: number): string {
  return rgba(76, 196, 255, a);
}

/** 毫秒 -> mm:ss / h:mm:ss（负数按 0 处理） */
export function formatClock(ms: number): string {
  const safeMs = ms < 0 || isNaN(ms) ? 0 : ms;
  const totalSeconds = Math.floor(safeMs / 1000);
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor(totalSeconds / 60) % 60;
  const seconds = totalSeconds % 60;
  const mm = minutes < 10 ? `0${minutes}` : `${minutes}`;
  const ss = seconds < 10 ? `0${seconds}` : `${seconds}`;
  if (hours > 0) {
    return `${hours}:${mm}:${ss}`;
  }
  return `${mm}:${ss}`;
}

/** 带符号变化量：−mm:ss / +mm:ss */
export function formatDelta(ms: number): string {
  const sign = ms < 0 ? '−' : '+';
  return `${sign}${formatClock(Math.abs(ms))}`;
}

export function thumbBarWidthDp(barLength: string): number {
  return barLengthDp(barLength);
}

/** 灵敏度：满屏宽度横向拖动对应的片长（分钟） */
export function minutesPerScreen(sensitivity: string, durationMs: number): number {
  if (sensitivity === ThumbSensitivity.FINE) {
    return 2.5;
  }
  if (sensitivity === ThumbSensitivity.MEDIUM) {
    return 5;
  }
  if (sensitivity === ThumbSensitivity.COARSE) {
    return 10;
  }
  const minutes = durationMs / 60000;
  if (minutes < 30) {
    return 2.5;
  }
  if (minutes <= 120) {
    return 5;
  }
  return 10;
}

/** 弧线上的点：度数从“沿底边朝屏幕中心”开始，朝侧边（向上）增大 */
export function arcPoint(pivotX: number, pivotY: number, radius: number, degrees: number, right: boolean): Point {
  const radians = degrees * Math.PI / 180;
  const inward = Math.cos(radians) * radius;
  const up = Math.sin(radians) * radius;
  return { x: right ? pivotX - inward : pivotX + inward, y: pivotY - up };
}

export function arcPivot(layout: string, right: boolean, w: number, h: number, safe: ThumbInsets): Point {
  const side = layout === ThumbLayout.ARC_TRACK
    ? Math.max(ThumbMetrics.sideInset(right, safe), 20)
    : ThumbMetrics.sideInset(right, safe);
  const bottom = layout === ThumbLayout.ARC_TRACK
    ? Math.max(ThumbMetrics.bottomInset(safe), 20)
    : ThumbMetrics.bottomInset(safe);
  return { x: right ? w - side : side, y: h - bottom };
}

/** 标准 6 个按钮 id 顺序：index 0 最靠近拇指枢轴 */
export const STANDARD_IDS: string[] = ['play', 'forward', 'back', 'next', 'prev', 'more'];

export function standardIds(right: boolean, mirror: boolean): string[] {
  const out: string[] = [];
  if (mirror && right) {
    for (let i = STANDARD_IDS.length - 1; i >= 0; i--) {
      out.push(STANDARD_IDS[i]);
    }
    return out;
  }
  for (const id of STANDARD_IDS) {
    out.push(id);
  }
  return out;
}

/** arc / arcTrack 六个按钮中心点（i 顺序与 STANDARD_IDS 一致） */
export function arcButtonCenters(layout: string, right: boolean, w: number, h: number, safe: ThumbInsets): Point[] {
  const pv = arcPivot(layout, right, w, h, safe);
  const pts: Point[] = [];
  const isTrack = layout === ThumbLayout.ARC_TRACK;
  for (let i = 0; i < 6; i++) {
    let radius = 104;
    let angle = 18;
    if (isTrack) {
      if (i >= 4) {
        radius = 74;
        angle = i === 4 ? 26 : 66;
      } else {
        radius = 132;
        angle = i === 0 ? 14 : i === 1 ? 37 : i === 2 ? 60 : 83;
      }
    } else {
      if (i >= 3) {
        radius = 172;
        angle = i === 3 ? 18 : i === 4 ? 52 : 86;
      } else {
        radius = 104;
        angle = i === 0 ? 18 : i === 1 ? 52 : 86;
      }
    }
    pts.push(arcPoint(pv.x, pv.y, radius, angle, right));
  }
  return pts;
}

/** 弧线 SVG Path 命令（角度：0 为 +x，正方向在屏幕坐标里为顺时针/向下为 90°） */
export function arcPathCmd(cx: number, cy: number, r: number, start: number, sweep: number): string {
  if (Math.abs(sweep) < 0.0005) {
    return '';
  }
  const sx = cx + Math.cos(start) * r;
  const sy = cy + Math.sin(start) * r;
  const end = start + sweep;
  const ex = cx + Math.cos(end) * r;
  const ey = cy + Math.sin(end) * r;
  const large = Math.abs(sweep) > Math.PI ? 1 : 0;
  const flag = sweep >= 0 ? 1 : 0;
  return `M${sx.toFixed(2)} ${sy.toFixed(2)} A${r.toFixed(2)} ${r.toFixed(2)} 0 ${large} ${flag} ${ex.toFixed(2)} ${ey.toFixed(2)}`;
}

/** douyin 进度条：按 x 比例映射整条时间线 */
export function douyinFractionTarget(fraction: number, durationMs: number): number {
  if (durationMs <= 0) {
    return 0;
  }
  const f = isNaN(fraction) ? 0 : clampNum(fraction, 0, 1);
  return clampNum(Math.round(durationMs * f), 0, durationMs);
}

/** douyin 精密模式：从锚点继续移动，增益 1/10 */
export function douyinPrecisionTarget(anchorMs: number, dx: number, width: number, durationMs: number): number {
  if (durationMs <= 0) {
    return 0;
  }
  if (width <= 0 || dx === 0) {
    return clampNum(anchorMs, 0, durationMs);
  }
  const delta = dx / width * durationMs * 0.1;
  return clampNum(Math.round(anchorMs + delta), 0, durationMs);
}

/** 拖动手势：起点到当前点的水平位移 -> 目标时间 */
export interface ThumbSeekComputation {
  targetMs: number;
  deltaMs: number;
  precision: boolean;
  atStart: boolean;
  atEnd: boolean;
}

export function computeThumbSeek(originMs: number, durationMs: number, totalDx: number, screenWidth: number,
  minsPerScreen: number, precision: boolean): ThumbSeekComputation {
  const width = screenWidth <= 1 ? 1 : screenWidth;
  let seconds = (totalDx / width) * minsPerScreen * 60;
  if (precision) {
    seconds *= 0.1;
  }
  const deltaMs = Math.round(seconds * 1000);
  const maxMs = Math.max(0, durationMs);
  const raw = originMs + deltaMs;
  const target = clampNum(raw, 0, maxMs);
  return {
    targetMs: target,
    deltaMs: target - originMs,
    precision: precision,
    atStart: maxMs > 0 && raw <= 0,
    atEnd: maxMs > 0 && raw >= maxMs
  };
}

export interface ThumbHitContext {
  layout: string;
  right: boolean;
  w: number;
  h: number;
  x: number;
  y: number;
  barWidth: number;
  controlsVisible: boolean;
  locked: boolean;
  topBarHeight: number;
  floatingLeft: number;
  floatingTop: number;
  safe: ThumbInsets;
}

function insideRect(x: number, y: number, rx: number, ry: number, rw: number, rh: number): boolean {
  return x >= rx && x <= rx + rw && y >= ry && y <= ry + rh;
}

/** 锁定时解锁按钮位置（用于渲染与命中测试共用） */
export function unlockButtonRect(right: boolean, w: number): Point {
  return { x: right ? w - 24 - 52 : 24, y: 16 };
}

/**
 * 命中测试：触点在某个控件（按钮 / 进度条 / 顶部栏 / 悬浮面板 / 弧）上时，
 * 页面级手势引擎应忽略这次触摸，交给控件自身处理。
 */
export function hitThumbControl(c: ThumbHitContext): boolean {
  const w = c.w;
  const h = c.h;
  const x = c.x;
  const y = c.y;
  if (w <= 0 || h <= 0) {
    return false;
  }
  if (c.locked) {
    const u = unlockButtonRect(c.right, w);
    return insideRect(x, y, u.x - 4, u.y - 4, 60, 60);
  }
  if (c.controlsVisible && y <= c.topBarHeight) {
    return true;
  }
  const side = ThumbMetrics.sideInset(c.right, c.safe);
  const bottom = ThumbMetrics.bottomInset(c.safe);
  const layout = c.layout;
  if (layout === ThumbLayout.OFF) {
    return false;
  }
  if (layout === ThumbLayout.CORNER || layout === ThumbLayout.GESTURES
    || layout === ThumbLayout.HALF_BAR || layout === ThumbLayout.ZONES) {
    const rowW = ThumbMetrics.rowWidth6;
    const y0 = h - bottom - ThumbMetrics.button;
    const x0 = c.right ? w - side - rowW : side;
    if (insideRect(x, y, x0 - 3, y0 - 4, rowW + 6, 60)) {
      return true;
    }
    const compact = layout === ThumbLayout.GESTURES;
    const barH = compact ? 52 : 60;
    const barX = c.right ? w - side - c.barWidth : side;
    const barY = y0 - 8 - barH;
    return insideRect(x, y, barX - 6, barY - 2, c.barWidth + 12, barH + 4);
  }
  if (layout === ThumbLayout.BOTTOM_CENTER) {
    const rowW = ThumbMetrics.rowWidth6;
    const y0 = h - bottom - ThumbMetrics.button;
    const x0 = (w - rowW) / 2;
    if (insideRect(x, y, x0 - 4, y0 - 4, rowW + 8, 60)) {
      return true;
    }
    const barH = 60;
    const barY = y0 - 8 - barH;
    return insideRect(x, y, 10, barY - 2, w - 20, barH + 4);
  }
  if (layout === ThumbLayout.EDGE_RAIL) {
    const top = Math.max(c.safe.top, 8) + 56;
    const availH = h - top - bottom;
    const scale = Math.min(1, Math.max(0.4, availH / 342));
    const cw = 112 * scale;
    const ch = 342 * scale;
    const x0 = c.right ? w - side - cw : side;
    const y0 = h - bottom - ch;
    return insideRect(x, y, x0 - 3, y0 - 3, cw + 6, ch + 6);
  }
  if (layout === ThumbLayout.FLOATING) {
    const defaultLeft = c.right ? w - 400 - side : side;
    const defaultTop = h - 130 - bottom;
    const rawLeft = c.floatingLeft >= 0 ? c.floatingLeft * w : defaultLeft;
    const rawTop = c.floatingTop >= 0 ? c.floatingTop * h : defaultTop;
    const left = clampNum(rawLeft, 8, Math.max(8, w - 80));
    const top = clampNum(rawTop, 8, Math.max(8, h - 80));
    return insideRect(x, y, left - 4, top - 4, 408, 140);
  }
  if (layout === ThumbLayout.ARC) {
    const centers = arcButtonCenters(layout, c.right, w, h, c.safe);
    for (const p of centers) {
      if (insideRect(x, y, p.x - 28, p.y - 28, 56, 56)) {
        return true;
      }
    }
    const barH = 52;
    const barX = c.right ? w - side - 200 - c.barWidth : side + 200;
    const barY = h - bottom - barH;
    return insideRect(x, y, barX - 6, barY - 2, c.barWidth + 12, barH + 4);
  }
  if (layout === ThumbLayout.ARC_TRACK) {
    const centers = arcButtonCenters(layout, c.right, w, h, c.safe);
    for (const p of centers) {
      if (insideRect(x, y, p.x - 28, p.y - 28, 56, 56)) {
        return true;
      }
    }
    const pv = arcPivot(layout, c.right, w, h, c.safe);
    const inward = c.right ? pv.x - x : x - pv.x;
    const up = pv.y - y;
    if (inward < -36 || up < -36) {
      return false;
    }
    const dist = Math.sqrt(inward * inward + up * up);
    return Math.abs(dist - 188) <= 36;
  }
  if (layout === ThumbLayout.DOUYIN) {
    if (x >= 8 && x <= w - 8 && y >= h - 48 && y <= h) {
      return true;
    }
    const rowW = ThumbMetrics.rowWidth6;
    const x0 = c.right ? w - side - rowW : side;
    const y0 = h - bottom - 16 - ThumbMetrics.button;
    return insideRect(x, y, x0 - 3, y0 - 4, rowW + 6, 60);
  }
  return false;
}
