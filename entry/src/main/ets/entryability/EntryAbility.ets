import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppEnv } from '../common/AppEnv';
import { DownloadLibrary } from '../datasource/local/DownloadLibrary';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppEnv.filesDir = this.context.filesDir;
    AppEnv.cacheDir = this.context.cacheDir;
    AppEnv.initDeviceId();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      const mainWindow = windowStage.getMainWindowSync();
      mainWindow.setWindowLayoutFullScreen(true);
      mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        statusBarContentColor: '#FFFFFF',
        navigationBarColor: '#00000000',
        navigationBarContentColor: '#FFFFFF'
      });
    } catch (e) {
      console.warn(`[LumenWindow] immersive window setup failed: ${e}`);
    }
    windowStage.loadContent('pages/LibraryHomePage', (err: BusinessError) => {
      if (err.code) {
        console.error(`loadContent failed: ${err.code} ${err.message}`);
        return;
      }
      // 通过 DOWNLOAD 模式 Picker 自动创建并授权 Download/<bundleName> 专属目录
      DownloadLibrary.prepareRoot(this.context).then((root: string) => {
        console.info(`[LumenLocal] download root ready: ${root}`);
        try {
          const moved = DownloadLibrary.migrateSandboxVideos(AppEnv.videoDir());
          if (moved > 0) {
            console.info(`[LumenLocal] migrated ${moved} sandbox videos to Download`);
          }
        } catch (e) {
          console.warn(`[LumenLocal] migrate sandbox videos failed: ${e}`);
        }
      }).catch((e: Object) => {
        console.warn(`[LumenLocal] prepare download root failed: ${e}`);
      });
    });
  }
}
