import { fileIo as fs } from '@kit.CoreFileKit';

/** 应用运行期目录与设备标识（EntryAbility.onCreate 中初始化） */
export class AppEnv {
  static filesDir: string = '';
  static cacheDir: string = '';
  static deviceId: string = '';

  static videoDir(): string {
    return `${AppEnv.filesDir}/videos`;
  }

  /** 覆盖写入文本文件（当前 SDK 的 fileIo 未导出 writeFileSync，统一走 fd） */
  static writeText(path: string, content: string): void {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, content);
    } finally {
      fs.closeSync(file);
    }
  }

  static initDeviceId(): void {
    const path = `${AppEnv.filesDir}/device_id`;
    try {
      if (fs.accessSync(path)) {
        AppEnv.deviceId = fs.readTextSync(path).trim();
      }
      if (AppEnv.deviceId.length === 0) {
        AppEnv.deviceId = `harmony-${Date.now().toString(36)}-${Math.floor(Math.random() * 100000).toString(36)}`;
        AppEnv.writeText(path, AppEnv.deviceId);
      }
    } catch (e) {
      AppEnv.deviceId = 'harmony-device';
    }
  }
}
