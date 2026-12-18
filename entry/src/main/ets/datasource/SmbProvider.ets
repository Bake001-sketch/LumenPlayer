import {
  ListOptions,
  MediaItem,
  MediaProvider,
  PlaybackResource,
  SourceConfig,
  SourceType
} from '../model/MediaModels';

/**
 * SMB 数据源占位实现。
 * 鸿蒙 NEXT 没有原生 SMB API，规划方案：
 * 基于 @ohos.net.socket 的 TCPSocket 实现纯 ArkTS 的 SMB2/3 客户端
 * （Negotiate / SessionSetup NTLMv2 / TreeConnect / Create / Read / QueryDirectory），
 * 播放时通过本地回环 HTTP 代理向播放器提供 Range 流。
 * 该 Provider 已注册到 SourceManager，实现后可直接替换此处逻辑。
 */
export class SmbProvider implements MediaProvider {
  readonly type: SourceType = SourceType.SMB;

  async list(source: SourceConfig, path: string, options?: ListOptions): Promise<MediaItem[]> {
    throw new Error('SMB 数据源将在下一阶段支持（纯 ArkTS SMB2/3 客户端开发中）');
  }

  async resolve(source: SourceConfig, item: MediaItem): Promise<PlaybackResource> {
    throw new Error('SMB 数据源将在下一阶段支持');
  }
}
