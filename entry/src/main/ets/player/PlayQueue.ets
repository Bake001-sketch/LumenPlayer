import { MediaItem } from '../model/MediaModels';

/** 循环模式：关 / 列表循环 / 单曲循环 */
export enum RepeatMode {
  OFF = 'off',
  ALL = 'all',
  ONE = 'one'
}

export function repeatModeFromString(value: string | undefined): RepeatMode {
  if (value === 'all') {
    return RepeatMode.ALL;
  }
  if (value === 'one') {
    return RepeatMode.ONE;
  }
  return RepeatMode.OFF;
}

export function repeatModeText(mode: string): string {
  if (mode === 'all') {
    return '列表';
  }
  if (mode === 'one') {
    return '单曲';
  }
  return '关';
}

/**
 * 播放队列（支持两类语义）：
 * 1) playlist 模式：items 为完整播放列表，currentIndex 指向当前项，内部维护播放顺序 order（随机播放时为乱序）；
 * 2) upcoming 模式（旧剧集 queue 语义）：items 仅为「后续项」，当前 resource 不在 items 中（pos = -1）。
 * 仅依赖 MediaItem，不改 MediaModels。
 */
export class PlayQueue {
  private list: MediaItem[] = [];
  /** 播放顺序：元素为 list 的下标 */
  private order: number[] = [];
  /** 当前在 order 中的位置；upcoming 模式初始为 -1 */
  private pos: number = -1;
  private repeat: RepeatMode = RepeatMode.OFF;
  private shuffleOn: boolean = false;
  private upcomingOnly: boolean = false;

  /** 从完整 playlist + 当前下标初始化；可传入已保存的随机顺序与位置以跨页面保持顺序 */
  static fromPlaylist(items: MediaItem[], index: number, shuffle: boolean = false,
    repeat: RepeatMode = RepeatMode.OFF, savedOrder?: number[], savedPos?: number): PlayQueue {
    const q = new PlayQueue();
    q.list = items.slice();
    q.repeat = repeat;
    const n = q.list.length;
    if (n === 0) {
      return q;
    }
    let idx = index;
    if (idx < 0) {
      idx = 0;
    }
    if (idx >= n) {
      idx = n - 1;
    }
    if (savedOrder !== undefined && savedPos !== undefined && savedOrder.length === n &&
      savedPos >= 0 && savedPos < n && q.isValidOrder(savedOrder) && savedOrder[savedPos] === idx) {
      q.shuffleOn = shuffle;
      q.order = savedOrder.slice();
      q.pos = savedPos;
      return q;
    }
    q.buildOrder(idx, shuffle);
    return q;
  }

  private isValidOrder(order: number[]): boolean {
    const n = this.list.length;
    if (order.length !== n) {
      return false;
    }
    const seen: boolean[] = [];
    for (let i = 0; i < n; i++) {
      seen.push(false);
    }
    for (const v of order) {
      if (v < 0 || v >= n || seen[v]) {
        return false;
      }
      seen[v] = true;
    }
    return true;
  }

  getOrder(): number[] {
    return this.order.slice();
  }

  getPos(): number {
    return this.pos;
  }

  /** 仅 upcoming queue（旧剧集语义：当前项不在 items 中） */
  static fromUpcoming(items: MediaItem[]): PlayQueue {
    const q = new PlayQueue();
    q.list = items.slice();
    q.upcomingOnly = true;
    q.shuffleOn = false;
    q.repeat = RepeatMode.OFF;
    q.order = [];
    for (let i = 0; i < q.list.length; i++) {
      q.order.push(i);
    }
    q.pos = -1;
    return q;
  }

  private buildOrder(currentIdx: number, shuffle: boolean): void {
    const n = this.list.length;
    this.shuffleOn = shuffle;
    this.order = [];
    if (!shuffle) {
      for (let i = 0; i < n; i++) {
        this.order.push(i);
      }
      this.pos = currentIdx;
      return;
    }
    const rest: number[] = [];
    for (let i = 0; i < n; i++) {
      if (i !== currentIdx) {
        rest.push(i);
      }
    }
    // Fisher-Yates 洗牌
    for (let i = rest.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      const tmp = rest[i];
      rest[i] = rest[j];
      rest[j] = tmp;
    }
    this.order.push(currentIdx);
    for (const r of rest) {
      this.order.push(r);
    }
    this.pos = 0;
  }

  isUpcomingOnly(): boolean {
    return this.upcomingOnly;
  }

  /** 原始顺序的完整列表副本 */
  items(): MediaItem[] {
    return this.list.slice();
  }

  total(): number {
    return this.list.length;
  }

  /** 当前项在原始 items 中的下标（upcoming 模式 / 空队列为 -1） */
  currentIndex(): number {
    if (this.upcomingOnly || this.pos < 0 || this.pos >= this.order.length) {
      return -1;
    }
    return this.order[this.pos];
  }

  current(): MediaItem | undefined {
    const idx = this.currentIndex();
    return idx >= 0 ? this.list[idx] : undefined;
  }

  indexOfItem(item: MediaItem): number {
    for (let i = 0; i < this.list.length; i++) {
      if (this.list[i].id === item.id && this.list[i].path === item.path) {
        return i;
      }
    }
    for (let i = 0; i < this.list.length; i++) {
      if (this.list[i].id === item.id) {
        return i;
      }
    }
    return -1;
  }

  private nextOrderPos(): number {
    const n = this.order.length;
    if (n === 0) {
      return -1;
    }
    if (this.upcomingOnly) {
      return this.pos + 1 < n ? this.pos + 1 : -1;
    }
    if (this.pos + 1 < n) {
      return this.pos + 1;
    }
    if (this.repeat === RepeatMode.ALL) {
      return 0;
    }
    return -1;
  }

  private prevOrderPos(): number {
    const n = this.order.length;
    if (n === 0) {
      return -1;
    }
    if (this.upcomingOnly) {
      return this.pos - 1 >= 0 ? this.pos - 1 : -1;
    }
    if (this.pos - 1 >= 0) {
      return this.pos - 1;
    }
    if (this.repeat === RepeatMode.ALL) {
      return n - 1;
    }
    return -1;
  }

  peekNext(): MediaItem | undefined {
    const p = this.nextOrderPos();
    if (p < 0) {
      return undefined;
    }
    return this.list[this.order[p]];
  }

  hasNext(): boolean {
    return this.nextOrderPos() >= 0;
  }

  /** 前移一项并返回新的当前项（无法前进返回 undefined） */
  advance(): MediaItem | undefined {
    const p = this.nextOrderPos();
    if (p < 0) {
      return undefined;
    }
    this.pos = p;
    return this.current();
  }

  peekPrevious(): MediaItem | undefined {
    const p = this.prevOrderPos();
    if (p < 0) {
      return undefined;
    }
    return this.list[this.order[p]];
  }

  hasPrevious(): boolean {
    return this.prevOrderPos() >= 0;
  }

  /** 后移一项并返回新的当前项（无法后退返回 undefined） */
  prev(): MediaItem | undefined {
    const p = this.prevOrderPos();
    if (p < 0) {
      return undefined;
    }
    this.pos = p;
    return this.current();
  }

  /** 当前项之后的剩余待播项（按播放顺序，不跨尾部回绕；upcoming 模式返回剩余队列） */
  remainingQueue(): MediaItem[] {
    const out: MediaItem[] = [];
    const n = this.order.length;
    for (let p = this.pos + 1; p < n; p++) {
      out.push(this.list[this.order[p]]);
    }
    return out;
  }

  isShuffle(): boolean {
    return this.shuffleOn;
  }

  /** 切换随机播放：开启时保持当前项在首位、其余随机；关闭时恢复原始顺序并保持当前项 */
  toggleShuffle(): boolean {
    if (this.upcomingOnly || this.list.length === 0) {
      this.shuffleOn = !this.shuffleOn;
      return this.shuffleOn;
    }
    const cur = this.currentIndex();
    if (this.shuffleOn) {
      this.shuffleOn = false;
      this.order = [];
      for (let i = 0; i < this.list.length; i++) {
        this.order.push(i);
      }
      this.pos = cur >= 0 ? cur : 0;
      return false;
    }
    this.buildOrder(cur >= 0 ? cur : 0, true);
    return true;
  }

  setShuffle(on: boolean): void {
    if (on !== this.shuffleOn) {
      this.toggleShuffle();
    }
  }

  getRepeat(): RepeatMode {
    return this.repeat;
  }

  setRepeat(mode: RepeatMode): void {
    this.repeat = mode;
  }

  /** 循环模式轮换：关 -> 列表 -> 单曲 -> 关 */
  toggleRepeat(): RepeatMode {
    if (this.repeat === RepeatMode.OFF) {
      this.repeat = RepeatMode.ALL;
    } else if (this.repeat === RepeatMode.ALL) {
      this.repeat = RepeatMode.ONE;
    } else {
      this.repeat = RepeatMode.OFF;
    }
    return this.repeat;
  }
}
