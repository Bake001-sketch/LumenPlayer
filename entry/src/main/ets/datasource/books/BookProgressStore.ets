import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../../common/AppEnv';

export interface BookProgressEntry {
  page: number;
  fontSize: number;
  /** 全书进度比例（0~1），用于字号变化重新分页后恢复阅读位置 */
  percent?: number;
  updatedAt: number;
}

/** 阅读进度持久化：`${filesDir}/books_progress.json`，按 itemId 记录页码与字号 */
export class BookProgressStore {
  private static filePath(): string {
    return `${AppEnv.filesDir}/books_progress.json`;
  }

  private static loadAll(): Record<string, BookProgressEntry> {
    try {
      const path = BookProgressStore.filePath();
      if (!fs.accessSync(path)) {
        return {};
      }
      const text = fs.readTextSync(path);
      if (text.trim().length === 0) {
        return {};
      }
      const parsed = JSON.parse(text) as Record<string, BookProgressEntry>;
      if (!parsed || typeof parsed !== 'object') {
        return {};
      }
      return parsed;
    } catch (e) {
      return {};
    }
  }

  static get(itemId: string): BookProgressEntry | undefined {
    if (itemId.length === 0) {
      return undefined;
    }
    const all = BookProgressStore.loadAll();
    const entry = all[itemId];
    if (entry === undefined || entry === null || typeof entry !== 'object') {
      return undefined;
    }
    if (typeof entry.page !== 'number' || isNaN(entry.page)) {
      return undefined;
    }
    if (typeof entry.fontSize !== 'number' || isNaN(entry.fontSize)) {
      return undefined;
    }
    return entry;
  }

  static save(itemId: string, page: number, fontSize: number, percent: number = -1): void {
    if (itemId.length === 0) {
      return;
    }
    try {
      const all = BookProgressStore.loadAll();
      const entry: BookProgressEntry = {
        page: page,
        fontSize: fontSize,
        updatedAt: Date.now()
      };
      if (percent >= 0 && percent <= 1) {
        entry.percent = percent;
      }
      all[itemId] = entry;
      AppEnv.writeText(BookProgressStore.filePath(), JSON.stringify(all));
    } catch (e) {
      // 进度保存失败不影响阅读
    }
  }
}
