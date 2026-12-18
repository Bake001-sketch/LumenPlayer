import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';

/** Seerr / Overseerr 连接配置 */
export interface SeerrConfig {
  /** 服务地址，例如 http://192.168.1.10:5055（已去除末尾斜杠） */
  url: string;
  /** Seerr API Key */
  apiKey: string;
}

/** Seerr 配置持久化（filesDir/seerr.json） */
export class SeerrStore {
  private static filePath(): string {
    return `${AppEnv.filesDir}/seerr.json`;
  }

  /** 规范化服务地址：去除首尾空白与末尾斜杠 */
  static normalizeUrl(url: string): string {
    let u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  static empty(): SeerrConfig {
    return { url: '', apiKey: '' };
  }

  static load(): SeerrConfig {
    try {
      const file = SeerrStore.filePath();
      if (AppEnv.filesDir.length === 0 || !fs.accessSync(file)) {
        return SeerrStore.empty();
      }
      const text = fs.readTextSync(file).trim();
      if (text.length === 0) {
        return SeerrStore.empty();
      }
      const rec = JSON.parse(text) as Record<string, Object>;
      const rawUrl = rec['url'];
      const rawKey = rec['apiKey'];
      const url = typeof rawUrl === 'string' ? SeerrStore.normalizeUrl(rawUrl as string) : '';
      const apiKey = typeof rawKey === 'string' ? (rawKey as string).trim() : '';
      return { url: url, apiKey: apiKey };
    } catch (e) {
      return SeerrStore.empty();
    }
  }

  static save(url: string, apiKey: string): SeerrConfig {
    const cfg: SeerrConfig = {
      url: SeerrStore.normalizeUrl(url),
      apiKey: apiKey.trim()
    };
    try {
      if (AppEnv.filesDir.length > 0) {
        AppEnv.writeText(SeerrStore.filePath(), JSON.stringify(cfg));
      }
    } catch (e) {
      // 持久化失败不影响当前会话使用
    }
    return cfg;
  }

  static clear(): void {
    try {
      const file = SeerrStore.filePath();
      if (AppEnv.filesDir.length > 0 && fs.accessSync(file)) {
        fs.unlinkSync(file);
      }
    } catch (e) {
      // 忽略清理失败
    }
  }

  static isConfigured(cfg: SeerrConfig): boolean {
    return cfg.url.length > 0 && cfg.apiKey.length > 0;
  }
}
