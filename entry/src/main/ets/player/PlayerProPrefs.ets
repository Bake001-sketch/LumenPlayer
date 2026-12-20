import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from '../common/AppEnv';

/**
 * 播放器增强偏好（独立于 settings.json / view_prefs.json 的轻量 JSON 文件）：
 * - autoSkipSegments：自动跳过片头/片尾
 * - videoScaleMode：画面缩放模式 fit（适应）/ fill（铺满裁剪）/ stretch（拉伸铺满）
 * 任何读写异常都回退默认值。
 */
export class PlayerProPrefs {
  static readonly FILE_NAME: string = 'player_pro_prefs.json';

  private static filePath(): string {
    if (AppEnv.filesDir.length === 0) {
      return '';
    }
    return `${AppEnv.filesDir}/${PlayerProPrefs.FILE_NAME}`;
  }

  private static readRoot(): Record<string, Object> {
    const path = PlayerProPrefs.filePath();
    if (path.length === 0) {
      return {};
    }
    try {
      if (!fs.accessSync(path)) {
        return {};
      }
      const text = fs.readTextSync(path);
      if (!text || text.length === 0) {
        return {};
      }
      const root = JSON.parse(text) as Record<string, Object>;
      return root ? root : {};
    } catch (e) {
      return {};
    }
  }

  private static writeRoot(root: Record<string, Object>): void {
    const path = PlayerProPrefs.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      AppEnv.writeText(path, JSON.stringify(root));
    } catch (e) {
      // 偏好持久化失败不影响当前会话
    }
  }

  static loadAutoSkipSegments(): boolean {
    const root = PlayerProPrefs.readRoot();
    return root['autoSkipSegments'] === true;
  }

  static saveAutoSkipSegments(enabled: boolean): void {
    const root = PlayerProPrefs.readRoot();
    root['autoSkipSegments'] = enabled === true;
    PlayerProPrefs.writeRoot(root);
  }

  static loadVideoScaleMode(): string {
    const root = PlayerProPrefs.readRoot();
    const raw = root['videoScaleMode'];
    if (typeof raw === 'string') {
      const v = raw as string;
      if (v === 'fill' || v === 'stretch' || v === 'fit') {
        return v;
      }
    }
    return 'fit';
  }

  static saveVideoScaleMode(mode: string): void {
    const root = PlayerProPrefs.readRoot();
    root['videoScaleMode'] = mode === 'fill' || mode === 'stretch' ? mode : 'fit';
    PlayerProPrefs.writeRoot(root);
  }
}
