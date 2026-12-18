import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../common/AppEnv';

/**
 * 播放器增强偏好（独立于 settings.json / view_prefs.json 的轻量 JSON 文件），
 * 目前保存自动跳过片头/片尾开关，任何读写异常都回退默认值。
 */
export class PlayerProPrefs {
  static readonly FILE_NAME: string = 'player_pro_prefs.json';

  private static filePath(): string {
    if (AppEnv.filesDir.length === 0) {
      return '';
    }
    return `${AppEnv.filesDir}/${PlayerProPrefs.FILE_NAME}`;
  }

  static loadAutoSkipSegments(): boolean {
    const path = PlayerProPrefs.filePath();
    if (path.length === 0) {
      return false;
    }
    try {
      if (!fs.accessSync(path)) {
        return false;
      }
      const text = fs.readTextSync(path);
      if (!text || text.length === 0) {
        return false;
      }
      const root = JSON.parse(text) as Record<string, Object>;
      if (!root) {
        return false;
      }
      const v = root['autoSkipSegments'];
      return v === true;
    } catch (e) {
      return false;
    }
  }

  static saveAutoSkipSegments(enabled: boolean): void {
    const path = PlayerProPrefs.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      const root: Record<string, Object> = {
        'autoSkipSegments': enabled === true
      };
      AppEnv.writeText(path, JSON.stringify(root));
    } catch (e) {
      // 偏好持久化失败不影响当前会话
    }
  }
}
