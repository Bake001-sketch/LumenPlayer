import { fileIo as fs } from '@kit.CoreFileKit';
import { AppEnv } from './AppEnv';

/** 强调色预设：accent 用于高亮/按钮底色，onAccent 为强调色上的文字色，soft/dim 为深色容器背景与描边 */
export interface AccentPreset {
  id: string;
  name: string;
  accent: string;
  onAccent: string;
  soft: string;
  dim: string;
}

export const ACCENT_PRESETS: AccentPreset[] = [
  { id: 'cyan', name: '流光青', accent: '#4CC4FF', onAccent: '#06131D', soft: '#1B3444', dim: '#29465C' },
  { id: 'amber', name: '琥珀金', accent: '#F5B942', onAccent: '#1E1503', soft: '#3A2E14', dim: '#5B4718' },
  { id: 'violet', name: '星云紫', accent: '#A78BFA', onAccent: '#140B2B', soft: '#2B2344', dim: '#44386B' },
  { id: 'teal', name: '碧海绿', accent: '#3DD6B5', onAccent: '#04201A', soft: '#123A33', dim: '#1E5A4F' },
  { id: 'rose', name: '玫瑰粉', accent: '#FF7A9C', onAccent: '#2B0710', soft: '#40202B', dim: '#632F41' }
];

/** 主题偏好（`${AppEnv.filesDir}/theme.json`，目前仅保存 accentId） */
export class ThemePrefs {
  static readonly FILE_NAME: string = 'theme.json';
  static readonly DEFAULT_ACCENT_ID: string = 'cyan';

  static filePath(): string {
    if (AppEnv.filesDir.length === 0) {
      return '';
    }
    return `${AppEnv.filesDir}/${ThemePrefs.FILE_NAME}`;
  }

  static defaultPreset(): AccentPreset {
    return ACCENT_PRESETS[0];
  }

  static isValidAccentId(id: string): boolean {
    for (const p of ACCENT_PRESETS) {
      if (p.id === id) {
        return true;
      }
    }
    return false;
  }

  static presetById(id: string): AccentPreset {
    for (const p of ACCENT_PRESETS) {
      if (p.id === id) {
        return p;
      }
    }
    return ThemePrefs.defaultPreset();
  }

  static loadAccentId(): string {
    const path = ThemePrefs.filePath();
    if (path.length === 0) {
      return ThemePrefs.DEFAULT_ACCENT_ID;
    }
    try {
      if (!fs.accessSync(path)) {
        return ThemePrefs.DEFAULT_ACCENT_ID;
      }
      const text = fs.readTextSync(path);
      if (!text || text.length === 0) {
        return ThemePrefs.DEFAULT_ACCENT_ID;
      }
      const root = JSON.parse(text) as Record<string, Object>;
      if (!root) {
        return ThemePrefs.DEFAULT_ACCENT_ID;
      }
      const raw = root['accentId'];
      if (raw !== undefined && raw !== null && typeof raw === 'string') {
        const id = raw as string;
        if (ThemePrefs.isValidAccentId(id)) {
          return id;
        }
      }
    } catch (e) {
      return ThemePrefs.DEFAULT_ACCENT_ID;
    }
    return ThemePrefs.DEFAULT_ACCENT_ID;
  }

  static loadAccent(): AccentPreset {
    return ThemePrefs.presetById(ThemePrefs.loadAccentId());
  }

  static saveAccentId(id: string): void {
    const path = ThemePrefs.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      const preset = ThemePrefs.presetById(id);
      const root: Record<string, Object> = {
        'accentId': preset.id
      };
      AppEnv.writeText(path, JSON.stringify(root));
    } catch (e) {
      // 持久化失败不影响当前会话
    }
  }
}
