import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';

/**
 * 列表视图偏好（独立于 settings.json 的轻量 JSON 文件）：
 * 目前仅保存 viewMode: 'list' | 'grid'，任何读写异常都回退默认值。
 */
export class ViewPrefs {
  static readonly LIST: string = 'list';
  static readonly GRID: string = 'grid';
  static readonly FILE_NAME: string = 'view_prefs.json';

  private static filePath(): string {
    if (AppEnv.filesDir.length === 0) {
      return '';
    }
    return `${AppEnv.filesDir}/${ViewPrefs.FILE_NAME}`;
  }

  static loadViewMode(): string {
    const path = ViewPrefs.filePath();
    if (path.length === 0) {
      return ViewPrefs.LIST;
    }
    try {
      if (!fs.accessSync(path)) {
        return ViewPrefs.LIST;
      }
      const text = fs.readTextSync(path);
      if (!text || text.length === 0) {
        return ViewPrefs.LIST;
      }
      const root = JSON.parse(text) as Record<string, Object>;
      if (!root) {
        return ViewPrefs.LIST;
      }
      const v = root['viewMode'];
      if (v !== undefined && v !== null && typeof v === 'string' && (v as string) === ViewPrefs.GRID) {
        return ViewPrefs.GRID;
      }
      return ViewPrefs.LIST;
    } catch (e) {
      return ViewPrefs.LIST;
    }
  }

  static saveViewMode(mode: string): void {
    const path = ViewPrefs.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      const root: Record<string, Object> = {
        'viewMode': mode === ViewPrefs.GRID ? ViewPrefs.GRID : ViewPrefs.LIST
      };
      AppEnv.writeText(path, JSON.stringify(root));
    } catch (e) {
      // 偏好持久化失败不影响当前会话
    }
  }
}
