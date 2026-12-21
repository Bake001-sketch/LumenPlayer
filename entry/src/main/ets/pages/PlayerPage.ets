import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  MediaItem,
  MediaSegment,
  MediaVersion,
  PlaybackResource,
  SourceConfig,
  SourceType,
  SubtitleSource,
  TrickplayInfo,
  formatDuration
} from '../model/MediaModels';
import { NativePlayer, PlayerListener, TrackInfo } from '../player/NativePlayer';
import { SourceManager } from '../datasource/SourceManager';
import { SystemBrightness, MediaVolume, hapticTap } from '../player/DeviceControls';
import { PipController } from '../player/PipController';
import { PlayerProPrefs } from '../player/PlayerProPrefs';
import { Ui } from '../common/UiTheme';
import { ArtworkCache } from '../common/ArtworkCache';
import {
  PlaybackSession,
  SessionCallbacks,
  SessionMetadata,
  SessionStateInfo
} from '../player/PlaybackSession';
import { resolveNextEpisode, NextEpisodeResult } from '../player/NextEpisode';
import { PlayQueue, RepeatMode, repeatModeFromString, repeatModeText } from '../player/PlayQueue';
import {
  SettingsStore,
  ThumbLayout,
  ThumbHand,
  ThumbSettings,
  THUMB_LAYOUT_OPTIONS,
  THUMB_SKIP_CHOICES,
  THUMB_BAR_LENGTH_OPTIONS,
  THUMB_SENSITIVITY_OPTIONS,
  THUMB_HIDE_DELAY_CHOICES,
  ThumbLayoutOption,
  ThumbChoiceOption,
  layoutOptionName,
  coachMessage
} from '../common/SettingsStore';
import { ThumbControls } from '../player/ThumbControls';
import {
  ZERO_INSETS,
  ThumbMetrics,
  clampNum,
  formatClock,
  formatDelta,
  minutesPerScreen,
  computeThumbSeek,
  thumbBarWidthDp,
  hitThumbControl,
  ThumbHitContext,
  blackA,
  whiteA,
  accentA
} from '../player/ThumbMath';

interface PlayerParams {
  resource: PlaybackResource;
  queue?: MediaItem[];
  playlist?: MediaItem[];
  playlistIndex?: number;
  playlistTitle?: string;
  poster?: string;
  shuffle?: boolean;
  shuffleOrder?: number[];
  shufflePos?: number;
  repeatMode?: string;
  history?: QueueHistoryEntry[];
}

/** 旧剧集 queue 语义下的上一首历史（随路由参数传递） */
interface QueueHistoryEntry {
  item: MediaItem;
  upcoming: MediaItem[];
  poster: string;
}

const SPEED_OPTIONS: number[] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3];

@Entry
@Component
struct PlayerPage {
  @State title: string = '正在播放';
  @State subTitle: string = '';
  @State status: string = 'idle';
  @State buffering: boolean = false;
  @State errorMsg: string = '';
  @State controlsVisible: boolean = true;
  @State currentMs: number = 0;
  @State durationMs: number = 0;
  @State sliderValue: number = 0;
  @State speed: number = 1;
  @State tracks: TrackInfo[] = [];
  @State panel: number = 0; // 0 无 / 1 倍速 / 2 音轨 / 3 字幕 / 5 更多
  // 字幕状态
  @State externalSubtitles: SubtitleSource[] = [];
  @State selectedExternalIndex: number = -1;
  @State subtitleText: string = '';
  @State subtitleError: string = '';
  // 横屏拇指控制
  @State rootW: number = 0;
  @State rootH: number = 0;
  @State thumbSettings: ThumbSettings = new ThumbSettings();
  @State settingsOpen: boolean = false;
  @State locked: boolean = false;
  @State simBrightness: number = 1;
  @State volume: number = 1;
  @State previewActive: boolean = false;
  @State previewTargetMs: number = 0;
  @State previewDeltaMs: number = 0;
  @State previewPrecision: boolean = false;
  @State previewAtStart: boolean = false;
  @State previewAtEnd: boolean = false;
  @State scrubPreviewMs: number = -1;
  @State seekPreviewMs: number = -1;
  @State trickplayInfo: TrickplayInfo | undefined = undefined;
  @State trickplayTileReady: number = 0;
  @State coachPending: boolean = false;
  @State hudKind: string = ''; // brightness / volume / speed / skip
  @State hudValue: number = 0;
  @State hudLabel: string = '';
  // 音频流播放态
  @State audioMode: boolean = false;
  // 音乐队列状态
  @State poster: string = '';
  @State playlistTitle: string = '';
  @State shuffleOn: boolean = false;
  @State repeatMode: string = 'off';
  @State queueIndex: number = -1;
  @State queueTotal: number = 0;
  @State canPrev: boolean = false;
  @State canNext: boolean = false;
  @State queueBusy: boolean = false;
  // 系统亮度失败时回退模拟遮罩
  @State brightnessFallback: boolean = false;
  // 播放结束卡片 / 自动下一集
  @State nextBusy: boolean = false;
  @State hasNextEpisode: boolean = false;
  @State nextCountdown: number = -1;
  // 媒体分段跳过（片头/片尾等）
  @State segments: MediaSegment[] = [];
  @State activeSegmentIndex: number = -1;
  @State autoSkipSegments: boolean = false;
  // 多版本
  @State versions: MediaVersion[] = [];
  @State currentVersionId: string = '';
  @State versionBusy: boolean = false;
  // 画中画
  @State pipActive: boolean = false;
  // 画面缩放模式：fit（适应）/ fill（铺满裁剪）/ stretch（拉伸）
  @State videoScaleMode: string = 'fit';
  @State videoWidth: number = 0;
  @State videoHeight: number = 0;

  private xController: XComponentController = new XComponentController();
  private pip: PipController = new PipController();
  /** 与 segments 等长的跳过关闭标记（切换媒体时整体重置） */
  private segmentDismissed: boolean[] = [];
  /** 静音前的音量（取消静音时恢复） */
  private volumeBeforeMute: number = 1;
  private player: NativePlayer = new NativePlayer();
  private resource: PlaybackResource | undefined = undefined;
  private playQueue: PlayQueue | undefined = undefined;
  private upcomingQueue: PlayQueue | undefined = undefined;
  private legacyHistory: QueueHistoryEntry[] = [];
  private originalPlaylist: MediaItem[] | undefined = undefined;
  private switchedAway: boolean = false;
  private nextTargetPoster: string = '';
  private uiContext: common.UIAbilityContext | undefined = undefined;
  private brightnessController: SystemBrightness = new SystemBrightness();
  private mediaVolume: MediaVolume = new MediaVolume();
  private playbackSession: PlaybackSession = new PlaybackSession();
  private sessionStarted: boolean = false;
  private started: boolean = false;
  private leaving: boolean = false;
  private switching: boolean = false;
  private completedHandled: boolean = false;
  private nextTimer: number = -1;
  private nextTarget: NextEpisodeResult | undefined = undefined;
  private nextToken: number = 0;
  private interruptedBySystem: boolean = false;
  private intendedPlaying: boolean = false;
  private audioManager: audio.AudioManager | undefined = undefined;
  private deviceChangeCallback: ((action: audio.DeviceChangeAction) => void) | undefined = undefined;
  private routingRegistered: boolean = false;
  private lastDragStep: number = -1;
  private dragging: boolean = false;
  private hideTimer: number = -1;
  private previewFlashTimer: number = -1;
  private trickplaySource: SourceConfig | undefined = undefined;
  private trickplayTileUris: Map<string, string> = new Map<string, string>();
  private trickplayLoading: Set<string> = new Set<string>();
  private lastReportMs: number = 0;
  private surfaceAttached: boolean = false;
  // 拇指手势状态
  private touchState: string = 'idle'; // idle | pending | dragH | dragV | longPress | ignored
  private downX: number = 0;
  private downY: number = 0;
  private lastTapTime: number = 0;
  private lastTapX: number = 0;
  private lastTapY: number = 0;
  private singleTapTimer: number = -1;
  private longPressTimer: number = -1;
  private hudTimer: number = -1;
  private coachTimer: number = -1;
  private vDragSide: string = '';
  private vDragStartValue: number = 0;
  private dragOriginMs: number = 0;
  private dragArmed: boolean = false;
  private dragPrecision: boolean = false;
  private dragWasPlaying: boolean = false;
  private dragPaused: boolean = false;
  private dragMinutesPerScreen: number = 5;
  private speedBoostActive: boolean = false;
  private scrubWasPlaying: boolean = false;

  private listener: PlayerListener = {
    onStateChange: (state: string): void => {
      this.status = state;
      if (state === 'playing') {
        this.errorMsg = '';
        this.buffering = false;
        this.completedHandled = false;
        this.intendedPlaying = true;
        this.scheduleHide();
        this.ensurePlaybackSession();
      } else if (state === 'prepared') {
        this.buffering = false;
        this.ensurePlaybackSession();
      } else if (state === 'completed') {
        this.buffering = false;
        this.intendedPlaying = false;
      } else if (state === 'paused') {
        this.showControls();
      }
      this.pip.syncPlayState(state === 'playing');
      this.pushSessionState();
    },
    onTimeUpdate: (currentMs: number, durationMs: number): void => {
      this.currentMs = currentMs;
      if (durationMs > 0 && durationMs !== this.durationMs) {
        this.durationMs = durationMs;
        this.playbackSession.updateMetadata(this.buildSessionMeta());
      }
      if (!this.dragging) {
        this.sliderValue = currentMs;
      }
      if (this.status === 'playing' && currentMs - this.lastReportMs >= 5000) {
        this.lastReportMs = currentMs;
        this.reportProgress(currentMs, false);
      }
      this.evaluateSegmentSkip(currentMs);
      this.pushSessionState();
    },
    onBufferingChange: (buffering: boolean): void => {
      this.buffering = buffering;
      this.pushSessionState();
    },
    onError: (code: number, message: string): void => {
      this.buffering = false;
      this.errorMsg = message;
      this.showControls();
      this.pushSessionState(true);
    },
    onCompleted: (): void => {
      if (this.completedHandled) {
        return;
      }
      this.completedHandled = true;
      this.status = 'completed';
      this.buffering = false;
      this.reportProgress(this.durationMs > 0 ? this.durationMs - 1000 : this.currentMs, true);
      this.showControls();
      this.pushSessionState(true);
      this.handlePlaybackCompleted();
    },
    onTracksChange: (tracks: TrackInfo[]): void => {
      this.tracks = tracks;
    },
    onVideoSizeChange: (width: number, height: number): void => {
      this.videoWidth = width;
      this.videoHeight = height;
    },
    onSubtitleText: (text: string): void => {
      this.subtitleText = text;
    },
    onExternalSubtitlesChange: (subtitles: SubtitleSource[], selectedIndex: number): void => {
      this.externalSubtitles = subtitles;
      this.selectedExternalIndex = selectedIndex;
    },
    onSubtitleError: (message: string): void => {
      this.subtitleError = message;
      promptAction.showToast({ message: message, duration: 2500 });
    },
    onAudioInterrupt: (event: audio.InterruptEvent): void => {
      this.handleAudioInterrupt(event);
    }
  };

  aboutToAppear(): void {
    this.thumbSettings = SettingsStore.load();
    this.refreshCoachPending();
    this.autoSkipSegments = PlayerProPrefs.loadAutoSkipSegments();
    this.videoScaleMode = PlayerProPrefs.loadVideoScaleMode();
    this.player.setScaleMode(this.videoScaleMode);
    this.pip.onActiveChange = (active: boolean): void => {
      if (!this.leaving) {
        this.pipActive = active;
      }
    };
    this.pip.onTogglePlay = (): void => {
      if (!this.leaving) {
        this.togglePlay();
      }
    };
    this.uiContext = getContext(this) as common.UIAbilityContext;
    this.brightnessController.onFallback = (fallback: boolean): void => {
      this.brightnessFallback = fallback;
    };
    this.brightnessFallback = this.brightnessController.isFallback();
    const params = router.getParams() as PlayerParams;
    if (params && params.resource) {
      this.resource = params.resource;
      this.trickplayInfo = params.resource.trickplay;
      this.initTrickplay();
      this.audioMode = params.resource.isAudio === true;
      this.poster = params.poster ? params.poster : '';
      if (params.playlist && params.playlist.length > 0) {
        const pIdx = params.playlistIndex !== undefined ? params.playlistIndex : 0;
        this.originalPlaylist = params.playlist.slice();
        this.playlistTitle = params.playlistTitle ? params.playlistTitle : '';
        this.playQueue = PlayQueue.fromPlaylist(params.playlist, pIdx,
          params.shuffle === true, repeatModeFromString(params.repeatMode),
          params.shuffleOrder, params.shufflePos);
        const curItem = this.playQueue.current();
        if (this.poster.length === 0 && curItem && curItem.poster !== undefined) {
          this.poster = curItem.poster;
        }
      } else {
        this.upcomingQueue = PlayQueue.fromUpcoming(params.queue ? params.queue : []);
        this.legacyHistory = params.history ? params.history.slice() : [];
      }
      this.syncQueueState();
      this.title = params.resource.title;
      this.subTitle = params.resource.subTitle ? params.resource.subTitle : '';
      this.externalSubtitles = params.resource.subtitleSources ? params.resource.subtitleSources : [];
      this.selectedExternalIndex = -1;
      this.subtitleText = '';
      this.subtitleError = '';
      this.resetSegmentState(params.resource.segments ? params.resource.segments : []);
      this.versions = params.resource.versions ? params.resource.versions.slice() : [];
      if (params.resource.currentVersionId !== undefined && params.resource.currentVersionId.length > 0) {
        this.currentVersionId = params.resource.currentVersionId;
      } else if (this.versions.length > 0) {
        this.currentVersionId = this.versions[0].id;
      } else {
        this.currentVersionId = '';
      }
      SourceManager.load().then(() => {
        // 确保数据源已加载，供进度回传使用
      });
    }
    this.player.setListener(this.listener);
    const vol = this.mediaVolume.queryNormalized();
    if (vol >= 0) {
      this.volume = vol;
    }
    this.registerAudioDeviceListener();
    if (this.audioMode) {
      this.startPlayer();
      this.ensurePlaybackSession();
    }
  }

  aboutToDisappear(): void {
    this.leaving = true;
    this.nextToken++;
    this.switching = true;
    this.cancelAutoNext();
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
    if (this.previewFlashTimer >= 0) {
      clearTimeout(this.previewFlashTimer);
      this.previewFlashTimer = -1;
    }
    this.trickplayTileUris.clear();
    this.trickplayLoading.clear();
    if (this.singleTapTimer >= 0) {
      clearTimeout(this.singleTapTimer);
      this.singleTapTimer = -1;
    }
    if (this.longPressTimer >= 0) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
    if (this.hudTimer >= 0) {
      clearTimeout(this.hudTimer);
      this.hudTimer = -1;
    }
    if (this.coachTimer >= 0) {
      clearTimeout(this.coachTimer);
      this.coachTimer = -1;
    }
    const ctx = this.uiContext;
    if (ctx) {
      this.brightnessController.restore(ctx);
    }
    this.pip.dispose().catch(() => {
    });
    this.unregisterAudioDeviceListener();
    this.playbackSession.destroy();
    this.sessionStarted = false;
    if (!this.switchedAway) {
      this.reportProgress(this.player.getCurrentMs(), true);
    }
    this.player.release();
  }

  onBackPress(): boolean {
    this.reportProgress(this.player.getCurrentMs(), true);
    return false;
  }

  private async reportProgress(positionMs: number, paused: boolean): Promise<void> {
    const res = this.resource;
    if (!res || !res.sourceId || !res.itemId) {
      return;
    }
    const list = await SourceManager.load();
    let src: SourceConfig | undefined = undefined;
    for (const s of list) {
      if (s.id === res.sourceId) {
        src = s;
      }
    }
    if (!src) {
      return;
    }
    const provider = SourceManager.provider(src.type);
    if (provider.reportProgress) {
      await provider.reportProgress(src, res.itemId, positionMs, this.durationMs, paused);
      await SourceManager.persist();
    }
  }

  // ==================== 播放队列（音乐 / 剧集队列） ====================

  private syncQueueState(): void {
    const q = this.playQueue;
    if (q) {
      this.queueIndex = q.currentIndex();
      this.queueTotal = q.total();
      this.shuffleOn = q.isShuffle();
      this.repeatMode = q.getRepeat();
      this.canPrev = q.hasPrevious();
      this.canNext = q.hasNext();
      return;
    }
    this.queueIndex = -1;
    const up = this.upcomingQueue;
    const hasUpcoming = up !== undefined && up.hasNext();
    const res = this.resource;
    const hasSeries = res !== undefined && res.seriesId !== undefined && res.seriesId.length > 0;
    this.queueTotal = up ? up.total() : 0;
    this.canPrev = this.legacyHistory.length > 0;
    this.canNext = hasUpcoming || hasSeries;
  }

  private legacyQueueItems(): MediaItem[] {
    const up = this.upcomingQueue;
    return up ? up.remainingQueue() : [];
  }

  private currentAsMediaItem(): MediaItem {
    const res = this.resource;
    const item: MediaItem = {
      id: res && res.itemId !== undefined ? res.itemId : '',
      name: this.title,
      path: '',
      isDir: false,
      size: 0,
      mimeType: this.audioMode ? 'Audio' : '',
      modified: 0
    };
    if (this.poster.length > 0) {
      item.poster = this.poster;
    }
    if (res) {
      if (res.itemType !== undefined) {
        item.itemType = res.itemType;
      }
      if (res.isAudio === true && item.itemType === undefined) {
        item.itemType = 'audio';
      }
      if (res.subTitle !== undefined) {
        item.subTitle = res.subTitle;
      }
      if (res.seriesId !== undefined) {
        item.seriesId = res.seriesId;
      }
      if (res.seriesName !== undefined) {
        item.seriesName = res.seriesName;
      }
    }
    return item;
  }

  private async findSourceForResource(): Promise<SourceConfig | undefined> {
    const res = this.resource;
    if (!res || res.sourceId === undefined || res.sourceId.length === 0) {
      return undefined;
    }
    const list = await SourceManager.load();
    for (const s of list) {
      if (s.id === res.sourceId) {
        return s;
      }
    }
    return undefined;
  }

  private fillResourceMeta(target: PlaybackResource, item: MediaItem): void {
    if (target.itemType === undefined && item.itemType !== undefined) {
      target.itemType = item.itemType;
    }
    if (target.seriesId === undefined && item.seriesId !== undefined) {
      target.seriesId = item.seriesId;
    }
    if (target.seriesName === undefined && item.seriesName !== undefined) {
      target.seriesName = item.seriesName;
    }
    if (target.seasonNumber === undefined && item.seasonNumber !== undefined) {
      target.seasonNumber = item.seasonNumber;
    }
    if (target.episodeNumber === undefined && item.episodeNumber !== undefined) {
      target.episodeNumber = item.episodeNumber;
    }
    if (target.isAudio === undefined && (item.itemType === 'audio' || item.mimeType === 'Audio')) {
      target.isAudio = true;
    }
    if (target.startPositionMs === undefined && item.resumeMs !== undefined) {
      target.startPositionMs = item.resumeMs;
    }
    if ((target.subTitle === undefined || target.subTitle.length === 0) && item.subTitle !== undefined) {
      target.subTitle = item.subTitle;
    }
    if (target.itemId === undefined || target.itemId.length === 0) {
      target.itemId = item.id;
    }
    if (target.title.length === 0) {
      target.title = item.name;
    }
    if (target.sourceId === undefined || target.sourceId.length === 0) {
      const cur = this.resource;
      if (cur && cur.sourceId !== undefined) {
        target.sourceId = cur.sourceId;
      }
    }
  }

  private async resolveQueueItem(item: MediaItem): Promise<PlaybackResource | undefined> {
    try {
      const src = await this.findSourceForResource();
      if (!src) {
        return undefined;
      }
      const provider = SourceManager.provider(src.type);
      const resolved = await provider.resolve(src, item);
      this.fillResourceMeta(resolved, item);
      return resolved;
    } catch (e) {
      const err = e as Error;
      console.warn(`[LumenPlayer] resolve queue item failed: ${err.message ? err.message : e}`);
      return undefined;
    }
  }

  private async commitSwitch(params: PlayerParams): Promise<void> {
    this.switching = true;
    try {
      await this.reportProgress(this.player.getCurrentMs(), true);
    } catch (e) {
      // 进度回传失败不阻塞切歌
    }
    if (this.leaving) {
      return;
    }
    this.switchedAway = true;
    this.leaving = true;
    this.cancelCompletionPlanning();
    hapticTap(this.thumbSettings.haptics, 15);
    this.stopSessionForSwitch();
    router.replaceUrl({ url: 'pages/PlayerPage', params: params }).catch(() => {
    });
  }

  private async switchToPlaylistItem(target: MediaItem): Promise<void> {
    const q = this.playQueue;
    if (!q || this.switching || this.leaving || this.queueBusy) {
      return;
    }
    const targetIdx = q.indexOfItem(target);
    if (targetIdx < 0) {
      return;
    }
    const cur = q.current();
    if (cur !== undefined && cur.id === target.id && cur.path === target.path) {
      // 列表循环仅一首歌：回到当前项即重播
      this.replay();
      return;
    }
    this.queueBusy = true;
    const res = await this.resolveQueueItem(target);
    if (!res) {
      this.queueBusy = false;
      if (!this.leaving) {
        promptAction.showToast({ message: `无法播放「${target.name}」`, duration: 2000 });
      }
      return;
    }
    this.queueBusy = false;
    if (this.leaving || this.switching || !this.playQueue) {
      return;
    }
    const playlist = this.originalPlaylist ? this.originalPlaylist.slice() : this.playQueue.items();
    const order = this.playQueue.getOrder();
    let pos = this.playQueue.getPos();
    const orderPos = order.indexOf(targetIdx);
    if (orderPos >= 0) {
      pos = orderPos;
    }
    const params: PlayerParams = {
      resource: res,
      playlist: playlist,
      playlistIndex: targetIdx,
      playlistTitle: this.playlistTitle,
      poster: target.poster !== undefined ? target.poster : '',
      shuffle: this.playQueue.isShuffle(),
      shuffleOrder: order,
      shufflePos: pos,
      repeatMode: this.playQueue.getRepeat()
    };
    await this.commitSwitch(params);
  }

  private async switchToLegacyItem(target: MediaItem, queueAfter: MediaItem[], history: QueueHistoryEntry[],
    poster: string): Promise<void> {
    if (this.switching || this.leaving || this.queueBusy) {
      return;
    }
    this.queueBusy = true;
    const res = await this.resolveQueueItem(target);
    if (!res) {
      this.queueBusy = false;
      if (!this.leaving) {
        promptAction.showToast({ message: `无法播放「${target.name}」`, duration: 2000 });
      }
      return;
    }
    this.queueBusy = false;
    if (this.leaving || this.switching) {
      return;
    }
    const params: PlayerParams = {
      resource: res,
      queue: queueAfter,
      history: history,
      poster: poster
    };
    await this.commitSwitch(params);
  }

  private goNext(): void {
    if (this.switching || this.leaving || this.queueBusy) {
      return;
    }
    const q = this.playQueue;
    if (q) {
      const nextItem = q.peekNext();
      if (!nextItem) {
        promptAction.showToast({ message: '已是最后一首', duration: 1500 });
        return;
      }
      this.switchToPlaylistItem(nextItem);
      return;
    }
    const up = this.upcomingQueue;
    if (up !== undefined && up.hasNext()) {
      const nextItem = up.peekNext();
      if (nextItem) {
        const hist = this.legacyHistory.slice();
        hist.push({ item: this.currentAsMediaItem(), upcoming: this.legacyQueueItems(), poster: this.poster });
        const rest = this.legacyQueueItems();
        const after: MediaItem[] = [];
        for (let i = 1; i < rest.length; i++) {
          after.push(rest[i]);
        }
        this.switchToLegacyItem(nextItem, after, hist,
          nextItem.poster !== undefined ? nextItem.poster : '');
        return;
      }
    }
    this.requestNextEpisode();
  }

  private goPrevious(): void {
    if (this.switching || this.leaving || this.queueBusy) {
      return;
    }
    const q = this.playQueue;
    if (q) {
      const prevItem = q.peekPrevious();
      if (!prevItem) {
        promptAction.showToast({ message: '已是第一首', duration: 1500 });
        return;
      }
      this.switchToPlaylistItem(prevItem);
      return;
    }
    if (this.legacyHistory.length > 0) {
      const hist = this.legacyHistory.slice();
      const entry = hist.pop();
      if (entry) {
        this.switchToLegacyItem(entry.item, entry.upcoming, hist, entry.poster);
        return;
      }
    }
    this.cancelAutoNext();
    this.player.seekTo(0);
    this.showControls();
  }

  private buildCurrentParams(): PlayerParams {
    const q = this.playQueue;
    if (q) {
      return {
        resource: this.resource,
        playlist: this.originalPlaylist ? this.originalPlaylist.slice() : q.items(),
        playlistIndex: q.currentIndex() >= 0 ? q.currentIndex() : 0,
        playlistTitle: this.playlistTitle,
        poster: this.poster,
        shuffle: q.isShuffle(),
        shuffleOrder: q.getOrder(),
        shufflePos: q.getPos(),
        repeatMode: q.getRepeat()
      } as PlayerParams;
    }
    return {
      resource: this.resource,
      queue: this.legacyQueueItems(),
      history: this.legacyHistory.slice(),
      poster: this.poster
    } as PlayerParams;
  }

  // ==================== 音频设备监听 / 音频焦点 ====================

  private registerAudioDeviceListener(): void {
    if (this.routingRegistered) {
      return;
    }
    try {
      const mgr = audio.getAudioManager();
      this.audioManager = mgr;
      const cb = (action: audio.DeviceChangeAction): void => {
        this.handleDeviceChange(action);
      };
      this.deviceChangeCallback = cb;
      mgr.getRoutingManager().on('deviceChange', audio.DeviceFlag.OUTPUT_DEVICES_FLAG, cb);
      this.routingRegistered = true;
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] register deviceChange failed code=${err.code} msg=${err.message}`);
    }
  }

  private unregisterAudioDeviceListener(): void {
    if (!this.routingRegistered) {
      return;
    }
    this.routingRegistered = false;
    const cb = this.deviceChangeCallback;
    this.deviceChangeCallback = undefined;
    const mgr = this.audioManager;
    this.audioManager = undefined;
    if (!mgr) {
      return;
    }
    try {
      if (cb) {
        mgr.getRoutingManager().off('deviceChange', cb);
      } else {
        mgr.getRoutingManager().off('deviceChange');
      }
    } catch (e) {
      const err = e as BusinessError;
      console.warn(`[LumenPlayer] unregister deviceChange failed code=${err.code} msg=${err.message}`);
    }
  }

  private handleDeviceChange(action: audio.DeviceChangeAction): void {
    if (action.type !== audio.DeviceChangeType.DISCONNECT) {
      return;
    }
    let headsetUnplugged = false;
    for (const d of action.deviceDescriptors) {
      const t = d.deviceType;
      if (t === audio.DeviceType.WIRED_HEADSET || t === audio.DeviceType.WIRED_HEADPHONES
        || t === audio.DeviceType.USB_HEADSET || t === audio.DeviceType.BLUETOOTH_A2DP
        || t === audio.DeviceType.BLUETOOTH_SCO) {
        headsetUnplugged = true;
      }
    }
    if (headsetUnplugged && this.status === 'playing') {
      console.info('[LumenPlayer] headset disconnected, pause playback');
      this.interruptedBySystem = false;
      this.intendedPlaying = false;
      this.player.pause();
      this.reportProgress(this.currentMs, true);
      this.showControls();
    }
  }

  private handleAudioInterrupt(event: audio.InterruptEvent): void {
    const hint = event.hintType;
    if (hint === audio.InterruptHint.INTERRUPT_HINT_RESUME) {
      if (this.interruptedBySystem
        && (this.status === 'paused' || this.status === 'prepared')) {
        this.interruptedBySystem = false;
        this.intendedPlaying = true;
        this.player.play();
      } else {
        this.interruptedBySystem = false;
      }
      return;
    }
    if (event.eventType !== audio.InterruptType.INTERRUPT_TYPE_BEGIN) {
      if (hint === audio.InterruptHint.INTERRUPT_HINT_STOP) {
        this.interruptedBySystem = false;
      }
      return;
    }
    if (hint === audio.InterruptHint.INTERRUPT_HINT_PAUSE) {
      // 强制中断时系统可能已先暂停 AVPlayer，因此同时参考 intendedPlaying
      if (this.status === 'playing' || this.intendedPlaying) {
        this.interruptedBySystem = true;
        if (this.status === 'playing') {
          this.player.pause();
          this.reportProgress(this.currentMs, true);
        }
      }
    } else if (hint === audio.InterruptHint.INTERRUPT_HINT_STOP) {
      this.intendedPlaying = false;
      if (this.status === 'playing') {
        this.interruptedBySystem = false;
        this.player.pause();
        this.reportProgress(this.currentMs, true);
      }
    }
  }

  // ==================== 后台播放 / AVSession ====================

  private buildSessionMeta(): SessionMetadata {
    const res = this.resource;
    let assetId = '';
    let artist = '';
    if (res) {
      assetId = res.itemId !== undefined && res.itemId.length > 0 ? res.itemId : res.url;
      if (res.subTitle !== undefined && res.subTitle.length > 0) {
        artist = res.subTitle;
      } else if (res.seriesName !== undefined && res.seriesName.length > 0) {
        artist = res.seriesName;
      }
    }
    return {
      assetId: assetId,
      title: this.title,
      artist: artist,
      durationMs: this.durationMs
    };
  }

  private currentSessionState(): SessionStateInfo {
    return {
      playing: this.status === 'playing',
      completed: this.status === 'completed',
      buffering: this.buffering,
      positionMs: this.currentMs,
      durationMs: this.durationMs,
      speed: this.speed
    };
  }

  private pushSessionState(force: boolean = false): void {
    this.playbackSession.updateState(this.currentSessionState(), force);
  }

  private ensurePlaybackSession(): void {
    if (this.sessionStarted || this.leaving) {
      return;
    }
    const ctx = this.uiContext;
    if (!ctx) {
      return;
    }
    this.sessionStarted = true;
    const callbacks: SessionCallbacks = {
      onPlay: (): void => {
        this.onRemotePlay();
      },
      onPause: (): void => {
        this.onRemotePause();
      },
      onStop: (): void => {
        this.onRemoteStop();
      },
      onSeek: (ms: number): void => {
        this.onRemoteSeek(ms);
      },
      onNext: (): void => {
        this.onRemoteNext();
      },
      onPrevious: (): void => {
        this.onRemotePrevious();
      }
    };
    this.playbackSession.start(ctx, this.buildSessionMeta(), callbacks).catch(() => {
    });
    this.pushSessionState(true);
  }

  private onRemotePlay(): void {
    this.interruptedBySystem = false;
    if (this.status === 'completed') {
      this.replay();
    } else if (this.status === 'paused' || this.status === 'prepared') {
      this.intendedPlaying = true;
      this.player.play();
    }
    this.showControls();
  }

  private onRemotePause(): void {
    this.interruptedBySystem = false;
    this.intendedPlaying = false;
    if (this.status === 'playing') {
      this.player.pause();
      this.reportProgress(this.currentMs, true);
    }
  }

  private onRemoteStop(): void {
    this.interruptedBySystem = false;
    this.intendedPlaying = false;
    if (this.status === 'playing') {
      this.player.pause();
      this.reportProgress(this.currentMs, true);
    }
  }

  private onRemoteSeek(ms: number): void {
    this.cancelCompletionPlanning();
    this.player.seekTo(ms);
    this.showControls();
  }

  private onRemoteNext(): void {
    this.goNext();
  }

  private onRemotePrevious(): void {
    this.goPrevious();
  }

  // ==================== 播放结束 / 自动下一集 ====================

  private cancelAutoNext(): void {
    if (this.nextTimer >= 0) {
      clearTimeout(this.nextTimer);
      this.nextTimer = -1;
    }
    this.nextCountdown = -1;
  }

  /** 用户主动操作（seek/skip/replay 等）时清理结束卡片与自动下一集规划 */
  private cancelCompletionPlanning(): void {
    this.cancelAutoNext();
    this.nextToken++;
    this.nextTarget = undefined;
    this.nextTargetPoster = '';
    this.hasNextEpisode = false;
    this.nextBusy = false;
    this.completedHandled = false;
  }

  private handlePlaybackCompleted(): void {
    if (this.leaving) {
      return;
    }
    this.intendedPlaying = false;
    this.cancelAutoNext();
    this.nextTarget = undefined;
    this.nextTargetPoster = '';
    this.hasNextEpisode = false;
    if (this.repeatMode === 'one') {
      this.nextBusy = false;
      this.replay();
      return;
    }
    this.nextBusy = true;
    const token = ++this.nextToken;
    const res = this.resource;
    if (!res) {
      this.nextBusy = false;
      return;
    }
    const q = this.playQueue;
    if (q) {
      const nextItem = q.peekNext();
      if (!nextItem) {
        this.nextBusy = false;
        return;
      }
      this.resolveQueueItem(nextItem).then((resolved: PlaybackResource | undefined) => {
        if (this.leaving || token !== this.nextToken || this.status !== 'completed') {
          return;
        }
        this.nextBusy = false;
        if (!resolved) {
          this.nextTarget = undefined;
          this.hasNextEpisode = false;
          this.nextCountdown = -1;
          return;
        }
        this.nextTarget = { resource: resolved, queue: [] };
        this.nextTargetPoster = nextItem.poster !== undefined ? nextItem.poster : '';
        this.hasNextEpisode = true;
        this.startAutoNextCountdown();
      }).catch((e: Error) => {
        console.warn(`[LumenPlayer] next track resolve error: ${e.message ? e.message : e}`);
        if (!this.leaving && token === this.nextToken) {
          this.nextBusy = false;
          this.hasNextEpisode = false;
          this.nextTarget = undefined;
        }
      });
      return;
    }
    const legacyItems = this.legacyQueueItems();
    resolveNextEpisode(res, legacyItems).then((result: NextEpisodeResult | undefined) => {
      if (this.leaving || token !== this.nextToken || this.status !== 'completed') {
        return;
      }
      this.nextBusy = false;
      if (!result) {
        this.nextTarget = undefined;
        this.hasNextEpisode = false;
        this.nextCountdown = -1;
        return;
      }
      this.nextTarget = result;
      this.nextTargetPoster = legacyItems.length > 0 && legacyItems[0].poster !== undefined
        ? legacyItems[0].poster : '';
      this.hasNextEpisode = true;
      this.startAutoNextCountdown();
    }).catch((e: Error) => {
      console.warn(`[LumenPlayer] next episode resolve error: ${e.message ? e.message : e}`);
      if (!this.leaving && token === this.nextToken) {
        this.nextBusy = false;
        this.hasNextEpisode = false;
        this.nextTarget = undefined;
      }
    });
  }

  private startAutoNextCountdown(): void {
    this.cancelAutoNext();
    this.nextCountdown = 5;
    this.nextTimer = setTimeout(() => {
      this.nextTimer = -1;
      this.tickAutoNext();
    }, 1000);
  }

  private tickAutoNext(): void {
    if (this.leaving || this.status !== 'completed' || !this.nextTarget) {
      this.cancelAutoNext();
      return;
    }
    if (this.nextCountdown <= 1) {
      this.nextCountdown = 0;
      this.playNextEpisode();
      return;
    }
    this.nextCountdown = this.nextCountdown - 1;
    this.nextTimer = setTimeout(() => {
      this.nextTimer = -1;
      this.tickAutoNext();
    }, 1000);
  }

  private requestNextEpisode(): void {
    if (this.switching || this.leaving) {
      return;
    }
    if (this.nextTarget) {
      this.playNextEpisode();
      return;
    }
    const res = this.resource;
    if (!res) {
      return;
    }
    const token = ++this.nextToken;
    const legacyItems = this.legacyQueueItems();
    resolveNextEpisode(res, legacyItems).then((result: NextEpisodeResult | undefined) => {
      if (this.leaving || token !== this.nextToken) {
        return;
      }
      if (!result) {
        this.hasNextEpisode = false;
        this.nextBusy = false;
        return;
      }
      this.nextTarget = result;
      this.nextTargetPoster = legacyItems.length > 0 && legacyItems[0].poster !== undefined
        ? legacyItems[0].poster : '';
      this.hasNextEpisode = true;
      this.playNextEpisode();
    }).catch((e: Error) => {
      console.warn(`[LumenPlayer] request next episode error: ${e.message ? e.message : e}`);
    });
  }

  private replay(): void {
    if (this.switching || this.leaving) {
      return;
    }
    this.cancelCompletionPlanning();
    this.interruptedBySystem = false;
    this.intendedPlaying = true;
    this.status = 'prepared';
    this.currentMs = 0;
    this.sliderValue = 0;
    this.player.seekTo(0);
    this.player.play();
    this.showControls();
    this.pushSessionState(true);
    hapticTap(this.thumbSettings.haptics, 15);
  }

  private stopSessionForSwitch(): void {
    this.playbackSession.destroy();
    this.sessionStarted = false;
  }

  private async playNextEpisode(): Promise<void> {
    if (this.switching || this.leaving) {
      return;
    }
    const q = this.playQueue;
    if (q) {
      const nextItem = q.peekNext();
      if (nextItem) {
        await this.switchToPlaylistItem(nextItem);
      }
      return;
    }
    const target = this.nextTarget;
    if (!target) {
      return;
    }
    this.switching = true;
    this.cancelCompletionPlanning();
    hapticTap(this.thumbSettings.haptics, 15);
    try {
      await this.reportProgress(this.player.getCurrentMs(), true);
    } catch (e) {
      // 进度回传失败不阻塞切集
    }
    if (this.leaving) {
      return;
    }
    this.switchedAway = true;
    this.leaving = true;
    this.stopSessionForSwitch();
    const hist = this.legacyHistory.slice();
    hist.push({ item: this.currentAsMediaItem(), upcoming: this.legacyQueueItems(), poster: this.poster });
    const params: PlayerParams = {
      resource: target.resource,
      queue: target.queue,
      history: hist,
      poster: this.nextTargetPoster
    };
    router.replaceUrl({ url: 'pages/PlayerPage', params: params }).catch(() => {
    });
  }

  private startPlayer(): void {
    if (!this.resource || this.started) {
      return;
    }
    if (!this.audioMode && !this.surfaceAttached) {
      return;
    }
    this.started = true;
    this.player.start(this.resource);
  }

  private togglePlay(): void {
    if (this.errorMsg.length > 0) {
      router.replaceUrl({
        url: 'pages/PlayerPage',
        params: this.buildCurrentParams()
      });
      return;
    }
    this.interruptedBySystem = false;
    if (this.status !== 'completed') {
      hapticTap(this.thumbSettings.haptics, 15);
    }
    if (this.status === 'playing') {
      this.intendedPlaying = false;
      this.player.pause();
      this.reportProgress(this.currentMs, true);
    } else if (this.status === 'completed') {
      this.replay();
    } else if (this.status === 'paused' || this.status === 'prepared') {
      this.intendedPlaying = true;
      this.player.play();
    }
    this.pushSessionState(true);
  }

  private skip(ms: number): void {
    if (this.status === 'completed') {
      // 结束后快退：从结尾前 10s 继续播放；快进：从 0 起算并继续播放
      this.cancelCompletionPlanning();
      this.interruptedBySystem = false;
      this.intendedPlaying = true;
      this.status = 'prepared';
      const base = ms < 0 ? this.durationMs : 0;
      let target = base + ms;
      if (target < 0) {
        target = 0;
      }
      if (this.durationMs > 0 && target > this.durationMs) {
        target = this.durationMs;
      }
      this.player.seekTo(target);
      this.player.play();
      this.flashSeekPreview(target);
      hapticTap(this.thumbSettings.haptics, 12);
      this.showControls();
      this.pushSessionState(true);
      return;
    }
    const skipTarget = clampNum(this.currentMs + ms, 0, this.durationMs > 0 ? this.durationMs : this.currentMs + ms);
    this.player.seekBy(ms);
    this.flashSeekPreview(skipTarget);
    hapticTap(this.thumbSettings.haptics, 12);
    this.showControls();
  }

  // ==================== 媒体分段跳过（片头/片尾等） ====================

  private resetSegmentState(segments: MediaSegment[]): void {
    this.segments = segments;
    this.segmentDismissed = [];
    for (let i = 0; i < segments.length; i++) {
      this.segmentDismissed.push(false);
    }
    this.activeSegmentIndex = -1;
  }

  private segmentLabel(seg: MediaSegment): string {
    if (seg.label !== undefined && seg.label.length > 0) {
      return seg.label;
    }
    if (seg.type === 'Intro') {
      return '片头';
    }
    if (seg.type === 'Outro') {
      return '片尾';
    }
    if (seg.type === 'Recap') {
      return '前情提要';
    }
    if (seg.type === 'Preview') {
      return '预告';
    }
    if (seg.type === 'Commercial') {
      return '广告';
    }
    return '片段';
  }

  private activeSegment(): MediaSegment | undefined {
    const idx = this.activeSegmentIndex;
    if (idx >= 0 && idx < this.segments.length) {
      return this.segments[idx];
    }
    return undefined;
  }

  private skipButtonVisible(): boolean {
    return this.activeSegmentIndex >= 0 && !this.audioMode && !this.locked && !this.settingsOpen
      && this.panel === 0 && this.errorMsg.length === 0 && this.status !== 'completed' && !this.previewActive;
  }

  private segmentButtonText(): string {
    const seg = this.activeSegment();
    if (!seg) {
      return '';
    }
    return `跳过${this.segmentLabel(seg)}`;
  }

  /**
   * 根据播放位置计算当前可跳过分段：
   * - 进入未关闭的分段：显示跳过按钮；开启自动跳过时直接跳到分段结尾并关闭
   * - 回退到某分段起点之前：重新启用该分段（重看时可再次跳过）；回退到已关闭分段内部保持关闭避免循环
   */
  private evaluateSegmentSkip(posMs: number): void {
    const segs = this.segments;
    if (this.audioMode || segs.length === 0) {
      if (this.activeSegmentIndex !== -1) {
        this.activeSegmentIndex = -1;
      }
      return;
    }
    while (this.segmentDismissed.length < segs.length) {
      this.segmentDismissed.push(false);
    }
    let found = -1;
    for (let i = 0; i < segs.length; i++) {
      const seg = segs[i];
      if (posMs < seg.startMs - 500) {
        this.segmentDismissed[i] = false;
      }
      if (found < 0 && posMs >= seg.startMs && posMs < seg.endMs) {
        found = i;
      }
    }
    if (found < 0) {
      if (this.activeSegmentIndex !== -1) {
        this.activeSegmentIndex = -1;
      }
      return;
    }
    if (this.segmentDismissed[found]) {
      if (this.activeSegmentIndex === found) {
        this.activeSegmentIndex = -1;
      }
      return;
    }
    const seg = segs[found];
    if (this.autoSkipSegments) {
      this.segmentDismissed[found] = true;
      if (this.activeSegmentIndex === found) {
        this.activeSegmentIndex = -1;
      }
      const target = this.durationMs > 0 ? Math.min(seg.endMs, this.durationMs) : seg.endMs;
      if (target > posMs) {
        if (this.status === 'completed') {
          this.cancelCompletionPlanning();
        }
        this.player.seekTo(target);
        this.currentMs = target;
        this.sliderValue = target;
        this.showTransientHud('skip', `已自动跳过${this.segmentLabel(seg)}`, 0);
        this.pushSessionState(true);
      }
      return;
    }
    this.activeSegmentIndex = found;
  }

  private skipActiveSegment(): void {
    const seg = this.activeSegment();
    if (!seg) {
      return;
    }
    const idx = this.activeSegmentIndex;
    if (idx >= 0 && idx < this.segmentDismissed.length) {
      this.segmentDismissed[idx] = true;
    }
    this.activeSegmentIndex = -1;
    if (this.status === 'completed') {
      this.cancelCompletionPlanning();
    }
    const target = this.durationMs > 0 ? Math.min(seg.endMs, this.durationMs) : seg.endMs;
    this.player.seekTo(target);
    this.currentMs = target;
    this.sliderValue = target;
    hapticTap(this.thumbSettings.haptics, 12);
    this.showTransientHud('skip', `已跳过${this.segmentLabel(seg)}`, 0);
    this.pushSessionState(true);
    this.resetHideIfVisible();
  }

  private setAutoSkip(enabled: boolean): void {
    if (enabled === this.autoSkipSegments) {
      return;
    }
    this.autoSkipSegments = enabled;
    PlayerProPrefs.saveAutoSkipSegments(enabled);
    hapticTap(this.thumbSettings.haptics, 12);
    if (enabled) {
      this.evaluateSegmentSkip(this.currentMs);
    }
  }

  // ==================== 画中画 ====================

  private async enterPip(): Promise<void> {
    if (this.audioMode) {
      promptAction.showToast({ message: '音频播放不支持画中画', duration: 2000 });
      return;
    }
    if (this.errorMsg.length > 0) {
      return;
    }
    if (!this.surfaceAttached) {
      promptAction.showToast({ message: '视频尚未准备好，请稍后再试', duration: 2000 });
      return;
    }
    if (this.pip.isActive()) {
      promptAction.showToast({ message: '已处于画中画模式', duration: 1500 });
      return;
    }
    const ctx = this.uiContext;
    if (!ctx) {
      promptAction.showToast({ message: '无法获取窗口上下文，暂不能进入画中画', duration: 2000 });
      return;
    }
    const result = await this.pip.start(ctx, this.xController, this.status === 'playing');
    if (this.leaving) {
      return;
    }
    if (!result.ok) {
      promptAction.showToast({ message: result.message, duration: 2500 });
      return;
    }
    this.pipActive = true;
    this.panel = 0;
    promptAction.showToast({ message: '已进入画中画', duration: 1500 });
  }

  // ==================== 多版本切换 ====================

  private versionName(id: string): string {
    for (const v of this.versions) {
      if (v.id === id) {
        return v.name;
      }
    }
    return '';
  }

  private isLiveResource(res: PlaybackResource): boolean {
    const t = res.itemType !== undefined ? res.itemType.toLowerCase() : '';
    return t === 'livetv' || t === 'tvchannel' || t === 'live' || t === 'program';
  }

  private openVersionsPanel(): void {
    if (this.status === 'completed') {
      this.cancelAutoNext();
    }
    this.panel = 6;
    this.showControls();
  }

  private async switchVersion(version: MediaVersion): Promise<void> {
    if (this.switching || this.leaving || this.versionBusy) {
      return;
    }
    if (version.id === this.currentVersionId) {
      this.panel = 0;
      this.showControls();
      return;
    }
    const res = this.resource;
    if (!res || res.sourceId === undefined || res.sourceId.length === 0
      || res.itemId === undefined || res.itemId.length === 0) {
      promptAction.showToast({ message: '当前媒体不支持切换版本', duration: 2200 });
      return;
    }
    const src = await this.findSourceForResource();
    if (!src) {
      if (!this.leaving) {
        promptAction.showToast({ message: '未找到对应的数据源', duration: 2200 });
      }
      return;
    }
    if (src.type !== SourceType.JELLYFIN) {
      promptAction.showToast({ message: '当前数据源不支持切换版本', duration: 2200 });
      return;
    }
    if (this.leaving || this.switching) {
      return;
    }
    this.versionBusy = true;
    const currentMs = this.player.getCurrentMs();
    const live = this.isLiveResource(res);
    try {
      const item: MediaItem = {
        id: res.itemId,
        name: res.title.length > 0 ? res.title : this.title,
        path: '',
        isDir: false,
        size: 0,
        mimeType: (res.isAudio === true || this.audioMode) ? 'Audio' : '',
        modified: 0,
        selectedVersionId: version.id
      };
      if (!live && currentMs > 0) {
        item.resumeMs = currentMs;
      }
      if (res.itemType !== undefined) {
        item.itemType = res.itemType;
      }
      if (res.subTitle !== undefined && res.subTitle.length > 0) {
        item.subTitle = res.subTitle;
      }
      if (res.seriesId !== undefined) {
        item.seriesId = res.seriesId;
      }
      if (res.seriesName !== undefined) {
        item.seriesName = res.seriesName;
      }
      if (res.seasonNumber !== undefined) {
        item.seasonNumber = res.seasonNumber;
      }
      if (res.episodeNumber !== undefined) {
        item.episodeNumber = res.episodeNumber;
      }
      const provider = SourceManager.provider(SourceType.JELLYFIN);
      const nextRes = await provider.resolve(src, item);
      if (this.leaving) {
        return;
      }
      this.fillResourceMeta(nextRes, item);
      if (live) {
        nextRes.startPositionMs = 0;
      } else {
        nextRes.startPositionMs = currentMs > 0 ? currentMs : 0;
      }
      this.versionBusy = false;
      // 复用现有切媒流程（进度回传/停止会话/路由替换），保留播放列表与自动下一集参数
      const params = this.buildCurrentParams();
      params.resource = nextRes;
      await this.commitSwitch(params);
    } catch (e) {
      const err = e as Error;
      this.versionBusy = false;
      if (!this.leaving) {
        promptAction.showToast({
          message: err.message ? err.message : '切换版本失败，请稍后重试',
          duration: 2500
        });
      }
    }
  }

  // ==================== 音量面板 ====================

  private openVolumePanel(): void {
    if (this.status === 'completed') {
      this.cancelAutoNext();
    }
    this.panel = 4;
    this.showControls();
  }

  private onVolumeSlider(value: number, mode: SliderChangeMode): void {
    const next = clampNum(value / 100, 0, 1);
    this.volume = next;
    if (next > 0.001) {
      this.volumeBeforeMute = next;
    }
    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
      this.mediaVolume.flush(next);
      this.hudValue = next;
    } else {
      this.mediaVolume.apply(next);
      this.showTransientHud('volume', '音量', next);
    }
    this.cancelHide();
  }

  private toggleMute(): void {
    if (this.volume > 0.001) {
      this.volumeBeforeMute = this.volume;
      this.volume = 0;
      this.mediaVolume.flush(0);
      this.showTransientHud('volume', '音量', 0);
    } else {
      const restore = this.volumeBeforeMute > 0.001 ? this.volumeBeforeMute : 1;
      this.volume = restore;
      this.mediaVolume.flush(restore);
      this.showTransientHud('volume', '音量', restore);
    }
    hapticTap(this.thumbSettings.haptics, 12);
    this.cancelHide();
  }

  private showControls(): void {
    this.controlsVisible = true;
    this.scheduleHide();
  }

  private cancelHide(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
  }

  private resetHideIfVisible(): void {
    if (this.controlsVisible && !this.locked) {
      this.scheduleHide();
    }
  }

  private scheduleHide(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
    if (this.locked || this.settingsOpen || this.panel !== 0) {
      return;
    }
    let delay = 4000;
    if (this.isThumbMode()) {
      const d = this.thumbSettings.hideDelayMs;
      delay = d > 0 ? d : 4000;
    }
    this.hideTimer = setTimeout(() => {
      this.hideTimer = -1;
      // 拖动进度条期间不自动隐藏控制栏，避免 Slider 被卸载导致拖动结束事件丢失
      if (!this.dragging && this.status === 'playing' && this.panel === 0 && !this.settingsOpen && !this.locked) {
        this.controlsVisible = false;
      }
    }, delay);
  }

  private onSurfaceTap(): void {
    if (this.locked || this.settingsOpen) {
      return;
    }
    if (this.controlsVisible) {
      this.controlsVisible = false;
      this.panel = 0;
    } else {
      this.showControls();
    }
  }

  // ==================== 横屏拇指控制辅助 ====================

  private isThumbMode(): boolean {
    return this.thumbSettings.layout !== ThumbLayout.OFF && this.rootW > 0 && this.rootW > this.rootH;
  }

  /** 拇指控件统一的半透明底色 / 描边 / 前景色（跟随透明度设置） */
  private thumbChromeBg(base: number): string {
    return blackA(ThumbMetrics.alpha(this.thumbSettings.chromeOpacity, base));
  }

  private thumbChromeBorder(base: number): string {
    return whiteA(ThumbMetrics.alpha(this.thumbSettings.chromeOpacity, base));
  }

  private thumbChromeFg(base: number): string {
    return whiteA(ThumbMetrics.iconAlpha(this.thumbSettings.chromeOpacity, base));
  }

  private rightHand(): boolean {
    return this.thumbSettings.hand === ThumbHand.RIGHT;
  }

  private effectiveSkipSeconds(): number {
    const s = this.thumbSettings.skipSeconds;
    return s > 0 ? s : 10;
  }

  private thumbBarWidth(): number {
    const available = Math.max(180, this.rootW - 24 - 24);
    return Math.min(thumbBarWidthDp(this.thumbSettings.barLength), available);
  }

  private shownPositionMs(): number {
    if (this.scrubPreviewMs >= 0) {
      return this.scrubPreviewMs;
    }
    if (this.previewActive) {
      return this.previewTargetMs;
    }
    return this.currentMs;
  }

  private applyThumbSettings(next: ThumbSettings, persist: boolean = true): void {
    const layoutChanged = next.layout !== this.thumbSettings.layout;
    this.thumbSettings = next;
    if (persist) {
      SettingsStore.save(next);
    }
    if (layoutChanged) {
      this.previewActive = false;
      this.scrubPreviewMs = -1;
      this.douyinReset();
      this.showControls();
      hapticTap(next.haptics, 15);
    }
    this.refreshCoachPending();
    if (next.layout === ThumbLayout.OFF) {
      this.locked = false;
    }
  }

  private douyinReset(): void {
    this.scrubPreviewMs = -1;
    this.previewActive = false;
  }

  private refreshCoachPending(): void {
    const pending = this.thumbSettings.isCoachPending();
    this.coachPending = pending;
    if (this.coachTimer >= 0) {
      clearTimeout(this.coachTimer);
      this.coachTimer = -1;
    }
    if (pending) {
      this.coachTimer = setTimeout(() => {
        this.coachTimer = -1;
        this.dismissCoach();
      }, 4000);
    }
  }

  private dismissCoach(): void {
    if (!this.coachPending) {
      return;
    }
    this.coachPending = false;
    const layout = this.thumbSettings.layout;
    if (this.thumbSettings.coachSeen.indexOf(layout) < 0) {
      const s = this.thumbSettings.clone();
      s.coachSeen.push(layout);
      this.thumbSettings = s;
      SettingsStore.save(s);
    }
  }

  private lockControls(): void {
    this.locked = true;
    this.controlsVisible = false;
    this.panel = 0;
    this.settingsOpen = false;
    this.previewActive = false;
    this.hudKind = '';
    this.cancelHide();
    hapticTap(this.thumbSettings.haptics, 15);
  }

  private unlockControls(): void {
    this.locked = false;
    this.showControls();
    hapticTap(this.thumbSettings.haptics, 15);
  }

  private unlockButtonX(): number {
    return this.rightHand() ? this.rootW - 24 - 52 : 24;
  }

  private setBoolSetting(key: string, value: boolean): void {
    const s = this.thumbSettings.clone();
    if (key === 'followThemeColor') {
      s.followThemeColor = value;
    } else if (key === 'precisionMode') {
      s.precisionMode = value;
    } else if (key === 'doubleTapSkip') {
      s.doubleTapSkip = value;
    } else if (key === 'dragSeek') {
      s.dragSeek = value;
    } else if (key === 'gesturesEnabled') {
      s.gesturesEnabled = value;
    } else if (key === 'haptics') {
      s.haptics = value;
    }
    this.applyThumbSettings(s);
  }

  private onOpacitySlider(v: number, mode: SliderChangeMode): void {
    const s = this.thumbSettings.clone();
    s.chromeOpacity = clampNum(v, 0.1, 1.0);
    const persist = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
    this.applyThumbSettings(s, persist);
  }

  private onScaleSlider(v: number, mode: SliderChangeMode): void {
    const s = this.thumbSettings.clone();
    s.buttonScale = clampNum(v, 0.7, 1.4);
    const persist = mode === SliderChangeMode.End || mode === SliderChangeMode.Click;
    this.applyThumbSettings(s, persist);
  }

  // ==================== 拇指手势引擎 ====================

  private clearSingleTapTimer(): void {
    if (this.singleTapTimer >= 0) {
      clearTimeout(this.singleTapTimer);
      this.singleTapTimer = -1;
    }
  }

  private clearLongPressTimer(): void {
    if (this.longPressTimer >= 0) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
  }

  private clearHudTimer(): void {
    if (this.hudTimer >= 0) {
      clearTimeout(this.hudTimer);
      this.hudTimer = -1;
    }
  }

  private showTransientHud(kind: string, label: string, value: number): void {
    this.hudKind = kind;
    this.hudLabel = label;
    this.hudValue = value;
    this.clearHudTimer();
    this.hudTimer = setTimeout(() => {
      this.hudTimer = -1;
      if (this.hudKind === kind) {
        this.hudKind = '';
      }
    }, 900);
  }

  private hideDragHudDelayed(): void {
    this.clearHudTimer();
    this.hudTimer = setTimeout(() => {
      this.hudTimer = -1;
      if (this.hudKind === 'brightness' || this.hudKind === 'volume') {
        this.hudKind = '';
      }
    }, 700);
  }

  private handleRootTouch(event: TouchEvent): void {
    if (!this.isThumbMode() || this.errorMsg.length > 0) {
      return;
    }
    if (this.settingsOpen || this.panel !== 0) {
      return;
    }
    if (this.locked) {
      return;
    }
    let t: TouchObject | undefined = undefined;
    if (event.changedTouches && event.changedTouches.length > 0) {
      t = event.changedTouches[0];
    } else if (event.touches && event.touches.length > 0) {
      t = event.touches[0];
    }
    if (!t) {
      return;
    }
    if (event.type === TouchType.Down) {
      this.onTouchDown(t.x, t.y);
    } else if (event.type === TouchType.Move) {
      this.onTouchMove(t.x, t.y);
    } else if (event.type === TouchType.Up) {
      this.onTouchUp(t.x, t.y, false);
    } else if (event.type === TouchType.Cancel) {
      this.onTouchUp(t.x, t.y, true);
    }
  }

  private onTouchDown(x: number, y: number): void {
    this.clearLongPressTimer();
    const ctx: ThumbHitContext = {
      layout: this.thumbSettings.layout,
      right: this.rightHand(),
      w: this.rootW,
      h: this.rootH,
      x: x,
      y: y,
      barWidth: this.thumbBarWidth(),
      controlsVisible: this.controlsVisible,
      locked: this.locked,
      topBarHeight: 56,
      floatingLeft: this.thumbSettings.floatingLeft,
      floatingTop: this.thumbSettings.floatingTop,
      safe: ZERO_INSETS
    };
    if (hitThumbControl(ctx)) {
      this.touchState = 'ignored';
      return;
    }
    this.touchState = 'pending';
    this.downX = x;
    this.downY = y;
    this.dragArmed = false;
    this.dragPrecision = false;
    this.dragPaused = false;
    this.dragWasPlaying = false;
    this.startLongPressTimer();
  }

  private startLongPressTimer(): void {
    this.clearLongPressTimer();
    this.longPressTimer = setTimeout(() => {
      this.longPressTimer = -1;
      if (this.touchState === 'pending' && this.isPlaying() && this.thumbSettings.gesturesEnabled) {
        this.touchState = 'longPress';
        this.speedBoostActive = true;
        this.player.setSpeed(2);
        hapticTap(this.thumbSettings.haptics, 15);
        this.hudKind = 'speed';
        this.hudLabel = '2.0x 倍速';
        this.hudValue = 2;
        this.cancelHide();
      }
    }, 500);
  }

  private onTouchMove(x: number, y: number): void {
    if (this.touchState === 'ignored' || this.touchState === 'idle' || this.touchState === 'longPress') {
      return;
    }
    if (this.touchState === 'pending') {
      const dx = x - this.downX;
      const dy = y - this.downY;
      if (Math.sqrt(dx * dx + dy * dy) < 10) {
        return;
      }
      this.clearLongPressTimer();
      if (Math.abs(dx) >= Math.abs(dy)) {
        if (!this.thumbSettings.dragSeek || !this.thumbSettings.gesturesEnabled || this.durationMs <= 0) {
          this.touchState = 'ignored';
          return;
        }
        this.touchState = 'dragH';
        this.dragOriginMs = this.currentMs;
        this.dragWasPlaying = this.isPlaying();
        this.dragPaused = false;
        this.dragArmed = false;
        this.dragPrecision = false;
        this.dragMinutesPerScreen = minutesPerScreen(this.thumbSettings.sensitivity, this.durationMs);
      } else {
        if (!this.thumbSettings.gesturesEnabled || this.rootH <= 0) {
          this.touchState = 'ignored';
          return;
        }
        // 顶部/底部 10% 留给系统手势
        if (this.downY < this.rootH * 0.1 || this.downY > this.rootH * 0.9) {
          this.touchState = 'ignored';
          return;
        }
        this.touchState = 'dragV';
        this.vDragSide = this.downX < this.rootW / 2 ? 'brightness' : 'volume';
        if (this.vDragSide === 'brightness') {
          this.vDragStartValue = this.simBrightness;
        } else {
          const curVol = this.mediaVolume.queryNormalized();
          if (curVol >= 0) {
            this.volume = curVol;
          }
          this.vDragStartValue = this.volume;
        }
        this.lastDragStep = -1;
        this.hudKind = this.vDragSide;
        this.hudValue = this.vDragStartValue;
        this.hudLabel = this.vDragSide === 'brightness' ? '亮度' : '音量';
        this.cancelHide();
      }
    }
    if (this.touchState === 'dragH') {
      this.updateDragH(x, y);
    } else if (this.touchState === 'dragV') {
      this.updateDragV(y);
    }
  }

  private updateDragH(x: number, y: number): void {
    const dx = x - this.downX;
    if (!this.dragArmed) {
      if (Math.abs(dx) < 8) {
        return;
      }
      this.dragArmed = true;
      hapticTap(this.thumbSettings.haptics, 12);
    }
    const upward = this.downY - y;
    if (!this.dragPrecision && this.thumbSettings.precisionMode && upward >= 40) {
      this.dragPrecision = true;
      hapticTap(this.thumbSettings.haptics, 12);
    }
    const comp = computeThumbSeek(this.dragOriginMs, this.durationMs, dx, this.rootW,
      this.dragMinutesPerScreen, this.dragPrecision);
    this.previewActive = true;
    this.previewTargetMs = comp.targetMs;
    this.ensureTrickplayTile(comp.targetMs);
    this.previewDeltaMs = comp.deltaMs;
    this.previewPrecision = comp.precision;
    this.previewAtStart = comp.atStart;
    this.previewAtEnd = comp.atEnd;
    if (!this.dragPaused) {
      this.dragPaused = true;
      if (this.dragWasPlaying) {
        this.player.pause();
      }
    }
    this.cancelHide();
  }

  private updateDragV(y: number): void {
    const delta = -(y - this.downY) / (Math.max(1, this.rootH) * 0.7);
    const v = clampNum(this.vDragStartValue + delta, 0, 1);
    if (this.vDragSide === 'brightness') {
      this.simBrightness = v;
      const ctx = this.uiContext;
      if (ctx) {
        this.brightnessController.apply(ctx, v);
      }
    } else {
      this.volume = v;
      this.mediaVolume.apply(v);
    }
    const step = Math.round(v * 20);
    if (step !== this.lastDragStep) {
      if (this.lastDragStep >= 0) {
        hapticTap(this.thumbSettings.haptics, 10);
      }
      this.lastDragStep = step;
    }
    this.hudValue = v;
    this.cancelHide();
  }

  private onTouchUp(x: number, y: number, cancel: boolean): void {
    this.clearLongPressTimer();
    const state = this.touchState;
    this.touchState = 'idle';
    if (state === 'longPress') {
      if (this.speedBoostActive) {
        this.speedBoostActive = false;
        this.player.setSpeed(this.speed);
        this.pushSessionState(true);
      }
      this.hudKind = '';
      this.cancelHide();
      this.clearHudTimer();
      this.resetHideIfVisible();
      return;
    }
    if (state === 'dragH') {
      const target = this.previewTargetMs;
      const wasPlaying = this.dragWasPlaying;
      const paused = this.dragPaused;
      const armed = this.dragArmed;
      this.previewActive = false;
      this.dragArmed = false;
      this.dragPaused = false;
      this.dragWasPlaying = false;
      if (!cancel && armed) {
        this.player.seekTo(target);
        this.currentMs = target;
        this.sliderValue = target;
        this.flashSeekPreview(target);
        this.pushSessionState(true);
        if (paused && wasPlaying) {
          this.player.play();
        }
      } else if (!cancel && paused && wasPlaying) {
        this.player.play();
      }
      this.resetHideIfVisible();
      return;
    }
    if (state === 'dragV') {
      if (!cancel) {
        if (this.vDragSide === 'brightness') {
          const ctx = this.uiContext;
          if (ctx) {
            this.brightnessController.flush(ctx, this.simBrightness);
          }
        } else {
          this.mediaVolume.flush(this.volume);
        }
      }
      this.hideDragHudDelayed();
      this.resetHideIfVisible();
      return;
    }
    if (state === 'pending' && !cancel) {
      const now = Date.now();
      const isDouble = this.thumbSettings.doubleTapSkip && this.thumbSettings.gesturesEnabled
        && this.lastTapTime > 0 && (now - this.lastTapTime) <= 300
        && Math.abs(x - this.lastTapX) < 80 && Math.abs(y - this.lastTapY) < 80;
      if (isDouble) {
        this.lastTapTime = 0;
        this.clearSingleTapTimer();
        const forward = x >= this.rootW / 2;
        const secs = this.effectiveSkipSeconds();
        const delta = forward ? secs * 1000 : -secs * 1000;
        const skipTarget = clampNum(this.currentMs + delta, 0, this.durationMs > 0 ? this.durationMs : this.currentMs + delta);
        this.player.seekBy(delta);
        this.flashSeekPreview(skipTarget);
        hapticTap(this.thumbSettings.haptics, 12);
        if (!this.hasTrickplay()) {
          this.showTransientHud('skip', forward ? `+${secs} 秒` : `-${secs} 秒`, 0);
        }
        this.resetHideIfVisible();
      } else {
        this.lastTapTime = now;
        this.lastTapX = x;
        this.lastTapY = y;
        this.clearSingleTapTimer();
        this.singleTapTimer = setTimeout(() => {
          this.singleTapTimer = -1;
          this.onSurfaceTap();
        }, 330);
      }
    }
  }

  // 进度条拖动（ThumbBar / ArcTrack / Douyin 共用）
  private onThumbScrubStart(): void {
    if (this.status === 'completed') {
      this.cancelCompletionPlanning();
    }
    this.clearPreviewFlash();
    this.seekPreviewMs = -1;
    this.scrubWasPlaying = this.isPlaying();
    if (this.scrubWasPlaying) {
      this.player.pause();
    }
    this.scrubPreviewMs = this.currentMs;
    this.ensureTrickplayTile(this.currentMs);
    this.cancelHide();
  }

  private onThumbScrub(ms: number): void {
    this.scrubPreviewMs = ms;
    this.ensureTrickplayTile(ms);
  }

  private onThumbScrubEnd(ms: number): void {
    const target = clampNum(ms, 0, this.durationMs > 0 ? this.durationMs : ms);
    this.player.seekTo(target);
    this.currentMs = target;
    this.sliderValue = target;
    this.scrubPreviewMs = -1;
    this.flashSeekPreview(target);
    if (this.scrubWasPlaying) {
      this.scrubWasPlaying = false;
      this.player.play();
    }
    this.showControls();
  }

  private onFloatingMoved(left: number, top: number): void {
    const s = this.thumbSettings.clone();
    s.floatingLeft = clampNum(left, 0, 1);
    s.floatingTop = clampNum(top, 0, 1);
    this.applyThumbSettings(s);
  }

  private openMorePanel(): void {
    if (this.status === 'completed') {
      this.cancelAutoNext();
    }
    this.panel = 5;
    this.showControls();
  }

  private panelTitle(): string {
    if (this.panel === 1) {
      return '播放速度';
    }
    if (this.panel === 2) {
      return '音轨';
    }
    if (this.panel === 3) {
      return '字幕';
    }
    if (this.panel === 4) {
      return '音量';
    }
    if (this.panel === 6) {
      return '播放版本';
    }
    if (this.panel === 7) {
      return '画面比例';
    }
    return '更多';
  }

  private openSettingsPanel(): void {
    if (this.status === 'completed') {
      this.cancelAutoNext();
    }
    this.panel = 0;
    this.settingsOpen = true;
    this.cancelHide();
  }

  private videoScaleLabel(): string {
    if (this.videoScaleMode === 'fill') {
      return '铺满';
    }
    if (this.videoScaleMode === 'stretch') {
      return '拉伸';
    }
    return '适应';
  }

  private setVideoScale(mode: string): void {
    const next = mode === 'fill' || mode === 'stretch' ? mode : 'fit';
    this.videoScaleMode = next;
    this.player.setScaleMode(next);
    PlayerProPrefs.saveVideoScaleMode(next);
    promptAction.showToast({ message: `画面比例：${this.videoScaleLabel()}`, duration: 1200 });
    this.showControls();
  }

  private cycleVideoScale(): void {
    let next = 'fit';
    if (this.videoScaleMode === 'fit') {
      next = 'fill';
    } else if (this.videoScaleMode === 'fill') {
      next = 'stretch';
    }
    this.setVideoScale(next);
  }

  private audioTracks(): TrackInfo[] {
    const list: TrackInfo[] = [];
    for (const t of this.tracks) {
      if (t.kind === 'audio') {
        list.push(t);
      }
    }
    return list;
  }

  private subtitleTracks(): TrackInfo[] {
    const list: TrackInfo[] = [];
    for (const t of this.tracks) {
      if (t.kind === 'subtitle') {
        list.push(t);
      }
    }
    return list;
  }

  private trackLabel(t: TrackInfo, idx: number): string {
    const parts: string[] = [];
    if (t.name && t.name.length > 0) {
      parts.push(t.name);
    }
    if (t.language && t.language.length > 0) {
      parts.push(t.language.toUpperCase());
    }
    if (parts.length === 0) {
      parts.push(t.mime && t.mime.length > 0 ? t.mime : `轨道 ${idx + 1}`);
    }
    return parts.join(' · ');
  }

  private selectedSubtitleIndex(): number {
    for (const t of this.tracks) {
      if (t.kind === 'subtitle' && t.selected) {
        return t.index;
      }
    }
    return -1;
  }

  private subtitleCount(): number {
    return this.externalSubtitles.length + this.subtitleTracks().length;
  }

  private isPlaying(): boolean {
    return this.status === 'playing';
  }

  private statusText(): string {
    if (this.status === 'completed') {
      return '';
    }
    if (this.status === 'paused') {
      return '已暂停';
    }
    if (this.status === 'prepared' || this.status === 'initialized') {
      return '准备中…';
    }
    return '';
  }

  @Builder
  ScaleOption(mode: string, label: string, desc: string) {
    Row() {
      Column() {
        Text(label)
          .fontSize(14)
          .fontWeight(this.videoScaleMode === mode ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.videoScaleMode === mode ? Ui.ACCENT : Ui.TEXT)
        Text(desc)
          .fontSize(11)
          .fontColor(Ui.TEXT_MUTED)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.videoScaleMode === mode) {
        Text('●')
          .fontSize(12)
          .fontColor(Ui.ACCENT)
      }
    }
    .width('100%')
    .padding({ top: 9, bottom: 9 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.setVideoScale(mode);
    })
  }

  @Builder
  TrackPanel() {
    Column() {
      if (this.panel === 1) {
        Text('播放速度').fontSize(14).fontColor('#8B949E').margin({ bottom: 8 })
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(SPEED_OPTIONS, (s: number) => {
            Text(`${s}x`)
              .fontSize(14)
              .fontColor(s === this.speed ? '#0F1115' : '#E6EDF3')
              .backgroundColor(s === this.speed ? '#4CC4FF' : '#1C2128')
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(16)
              .margin({ right: 8, bottom: 8 })
              .onClick(() => {
                this.speed = s;
                this.player.setSpeed(s);
                this.pushSessionState(true);
                this.panel = 0;
                this.showControls();
              })
          }, (s: number) => `${s}`)
        }
        .width('100%')
      } else if (this.panel === 2) {
        Text('音轨').fontSize(14).fontColor('#8B949E').margin({ bottom: 8 })
        if (this.audioTracks().length === 0) {
          Text('该视频只有一条音轨').fontSize(14).fontColor('#8B949E')
        }
        ForEach(this.audioTracks(), (t: TrackInfo, i: number) => {
          Text((t.selected ? '✓ ' : '') + this.trackLabel(t, i))
            .fontSize(14)
            .fontColor(t.selected ? '#4CC4FF' : '#E6EDF3')
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .onClick(() => {
              this.player.selectTrack(t.index);
              this.panel = 0;
              this.showControls();
            })
        }, (t: TrackInfo) => `a_${t.index}_${t.selected ? '1' : '0'}`)
      } else if (this.panel === 3) {
        Text('字幕').fontSize(14).fontColor('#8B949E').margin({ bottom: 8 })
        if (this.subtitleError.length > 0) {
          Text(this.subtitleError)
            .fontSize(12)
            .fontColor('#FF6B6B')
            .width('100%')
            .padding({ top: 2, bottom: 6 })
        }
        Text((this.selectedExternalIndex < 0 && this.selectedSubtitleIndex() < 0 ? '✓ ' : '') + '关闭字幕')
          .fontSize(14)
          .fontColor(this.selectedExternalIndex < 0 && this.selectedSubtitleIndex() < 0 ? '#4CC4FF' : '#E6EDF3')
          .width('100%')
          .padding({ top: 8, bottom: 8 })
          .onClick(() => {
            this.player.disableSubtitles();
            this.selectedExternalIndex = -1;
            this.subtitleText = '';
            this.subtitleError = '';
            this.panel = 0;
            this.showControls();
          })
        if (this.externalSubtitles.length === 0 && this.subtitleTracks().length === 0) {
          Text('该视频没有可用字幕').fontSize(13).fontColor('#8B949E').padding({ top: 6 })
        }
        if (this.externalSubtitles.length > 0) {
          Text(`外挂字幕 (${this.externalSubtitles.length})`)
            .fontSize(12)
            .fontColor('#8B949E')
            .width('100%')
            .padding({ top: 4, bottom: 2 })
          ForEach(this.externalSubtitles, (s: SubtitleSource, i: number) => {
            Text((this.selectedExternalIndex === i ? '✓ ' : '') +
              (s.label.length > 0 ? s.label : `外挂字幕 ${i + 1}`))
              .fontSize(14)
              .fontColor(this.selectedExternalIndex === i ? '#4CC4FF' : '#E6EDF3')
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                this.selectedExternalIndex = i;
                this.subtitleText = '';
                this.subtitleError = '';
                this.player.selectExternalSubtitle(i);
                this.panel = 0;
                this.showControls();
              })
          }, (s: SubtitleSource, i: number) =>
            `x_${i}_${s.label}_${this.selectedExternalIndex === i ? '1' : '0'}`)
        }
        if (this.subtitleTracks().length > 0) {
          Text(`内嵌字幕 (${this.subtitleTracks().length})`)
            .fontSize(12)
            .fontColor('#8B949E')
            .width('100%')
            .padding({ top: 4, bottom: 2 })
          ForEach(this.subtitleTracks(), (t: TrackInfo, i: number) => {
            Text((t.selected ? '✓ ' : '') + this.trackLabel(t, i))
              .fontSize(14)
              .fontColor(t.selected ? '#4CC4FF' : '#E6EDF3')
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                this.selectedExternalIndex = -1;
                this.subtitleText = '';
                this.subtitleError = '';
                this.player.selectTrack(t.index);
                this.panel = 0;
                this.showControls();
              })
          }, (t: TrackInfo) => `s_${t.index}_${t.selected ? '1' : '0'}`)
        }
      } else if (this.panel === 4) {
        Row() {
          Text('音量').fontSize(14).fontColor(Ui.TEXT_MUTED)
          Blank()
          Text(`${Math.round(clampNum(this.volume, 0, 1) * 100)}%`)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.ACCENT)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ bottom: 6 })
        Slider({
          value: clampNum(this.volume, 0, 1) * 100,
          min: 0,
          max: 100,
          step: 1,
          style: SliderStyle.OutSet
        })
          .width('100%')
          .blockColor('#FFFFFF')
          .trackColor('#55FFFFFF')
          .selectedColor(Ui.ACCENT)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onVolumeSlider(value, mode);
          })
        Row() {
          Text(this.volume <= 0.001 ? '🔇 取消静音' : '🔊 静音')
            .fontSize(13)
            .fontColor(this.volume <= 0.001 ? Ui.ACCENT : Ui.TEXT)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor(Ui.CHIP_BG)
            .borderRadius(14)
            .onClick(() => {
              this.toggleMute();
            })
          Blank()
          Text('跟随系统媒体音量')
            .fontSize(11)
            .fontColor(Ui.TEXT_FAINT)
        }
        .width('100%')
        .margin({ top: 6 })
        .alignItems(VerticalAlign.Center)
      } else if (this.panel === 7) {
        Row() {
          Text('画面比例').fontSize(14).fontColor(Ui.TEXT_MUTED)
          Blank()
          if (this.videoWidth > 0 && this.videoHeight > 0) {
            Text(`${this.videoWidth} × ${this.videoHeight}`)
              .fontSize(12)
              .fontColor(Ui.TEXT_FAINT)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ bottom: 4 })
        this.ScaleOption('fit', '适应屏幕', '保持原始比例，完整显示画面（推荐）')
        this.ScaleOption('fill', '铺满屏幕', '保持比例，裁剪超出屏幕的边缘')
        this.ScaleOption('stretch', '拉伸铺满', '强制填满屏幕，画面可能变形')
      } else if (this.panel === 6) {
        Row() {
          Text(`版本（共 ${this.versions.length} 个）`).fontSize(14).fontColor(Ui.TEXT_MUTED)
          Blank()
          if (this.versionBusy) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(Ui.ACCENT)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ bottom: 8 })
        if (this.versions.length === 0) {
          Text('该媒体没有其他可用版本').fontSize(13).fontColor(Ui.TEXT_MUTED)
        }
        ForEach(this.versions, (v: MediaVersion) => {
          Row() {
            Text(v.name)
              .fontSize(14)
              .fontColor(v.id === this.currentVersionId ? Ui.ACCENT : Ui.TEXT)
              .layoutWeight(1)
            if (v.id === this.currentVersionId) {
              Text('当前').fontSize(11).fontColor(Ui.ON_ACCENT)
                .backgroundColor(Ui.ACCENT)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(9)
            }
          }
          .width('100%')
          .padding({ top: 9, bottom: 9 })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.switchVersion(v);
          })
        }, (v: MediaVersion) => `${v.id}_${v.id === this.currentVersionId ? 1 : 0}`)
      } else if (this.panel === 5) {
        Text('更多').fontSize(14).fontColor('#8B949E').margin({ bottom: 8 })
        Text(`播放速度（当前 ${this.speed}x）`)
          .fontSize(14)
          .fontColor('#E6EDF3')
          .width('100%')
          .padding({ top: 9, bottom: 9 })
          .onClick(() => {
            this.panel = 1;
            this.showControls();
          })
        Text(`音轨${this.audioTracks().length > 0 ? ` (${this.audioTracks().length})` : ''}`)
          .fontSize(14)
          .fontColor('#E6EDF3')
          .width('100%')
          .padding({ top: 9, bottom: 9 })
          .onClick(() => {
            this.panel = 2;
            this.showControls();
          })
        Text(`字幕${this.subtitleCount() > 0 ? ` (${this.subtitleCount()})` : ''}`)
          .fontSize(14)
          .fontColor('#E6EDF3')
          .width('100%')
          .padding({ top: 9, bottom: 9 })
          .onClick(() => {
            this.panel = 3;
            this.showControls();
          })
        if (!this.audioMode) {
          Text(`画面比例（当前 ${this.videoScaleLabel()}）`)
            .fontSize(14)
            .fontColor(Ui.TEXT)
            .width('100%')
            .padding({ top: 9, bottom: 9 })
            .onClick(() => {
              this.panel = 7;
              this.showControls();
            })
        }
        Text(`横屏布局：${layoutOptionName(this.thumbSettings.layout)}`)
          .fontSize(14)
          .fontColor('#4CC4FF')
          .width('100%')
          .padding({ top: 9, bottom: 9 })
          .onClick(() => {
            this.openSettingsPanel();
          })
        Text(`音量（当前 ${Math.round(clampNum(this.volume, 0, 1) * 100)}%）`)
          .fontSize(14)
          .fontColor(Ui.TEXT)
          .width('100%')
          .padding({ top: 9, bottom: 9 })
          .onClick(() => {
            this.openVolumePanel();
          })
        if (!this.audioMode) {
          Text(this.pipActive ? '画中画（进行中）' : '画中画')
            .fontSize(14)
            .fontColor(this.pipActive ? Ui.ACCENT : Ui.TEXT)
            .width('100%')
            .padding({ top: 9, bottom: 9 })
            .onClick(() => {
              this.panel = 0;
              this.enterPip();
            })
        }
        Row() {
          Text('自动跳过片头/片尾')
            .fontSize(14)
            .fontColor(Ui.TEXT)
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.autoSkipSegments })
            .selectedColor(Ui.ACCENT)
            .onChange((isOn: boolean) => {
              this.setAutoSkip(isOn);
            })
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })
        .alignItems(VerticalAlign.Center)
        if (this.versions.length > 1) {
          Text(`版本（当前 ${this.versionName(this.currentVersionId)}）`)
            .fontSize(14)
            .fontColor(Ui.TEXT)
            .width('100%')
            .padding({ top: 9, bottom: 9 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => {
              this.openVersionsPanel();
            })
        }
        Text('关闭')
          .fontSize(13)
          .fontColor('#8B949E')
          .width('100%')
          .padding({ top: 9, bottom: 4 })
          .onClick(() => {
            this.panel = 0;
            this.showControls();
          })
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor('#E6161B22')
    .borderRadius(14)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  SettingsPanel() {
    Column() {
      Row() {
        Text('横屏拇指控制').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
        Blank()
        Text('完成')
          .fontSize(14)
          .fontColor('#4CC4FF')
          .padding({ left: 12, right: 4, top: 8, bottom: 8 })
          .onClick(() => {
            this.settingsOpen = false;
            this.showControls();
          })
      }
      .width('100%')
      .padding({ bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          Text('控件').fontSize(13).fontColor('#8B949E').width('100%').margin({ top: 2, bottom: 4 })
          ForEach(THUMB_LAYOUT_OPTIONS, (opt: ThumbLayoutOption) => {
            Row() {
              Column() {
                Text(opt.name)
                  .fontSize(14)
                  .fontColor(this.thumbSettings.layout === opt.id ? '#4CC4FF' : '#E6EDF3')
                Text(opt.blurb)
                  .fontSize(11)
                  .fontColor('#8B949E')
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              if (this.thumbSettings.layout === opt.id) {
                Text('✓').fontSize(15).fontColor('#4CC4FF').margin({ left: 8 })
              }
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .onClick(() => {
              const s = this.thumbSettings.clone();
              s.layout = opt.id;
              this.applyThumbSettings(s);
            })
          }, (opt: ThumbLayoutOption) => opt.id)

          Divider().color('#22FFFFFF').margin({ top: 6, bottom: 10 })

          Text('持机手').fontSize(13).fontColor('#8B949E').width('100%').margin({ bottom: 6 })
          Row() {
            Text('右手')
              .fontSize(12)
              .fontColor(this.thumbSettings.hand === ThumbHand.RIGHT ? '#0F1115' : '#E6EDF3')
              .backgroundColor(this.thumbSettings.hand === ThumbHand.RIGHT ? '#4CC4FF' : '#1C2128')
              .padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .borderRadius(15)
              .margin({ right: 8 })
              .onClick(() => {
                const s = this.thumbSettings.clone();
                s.hand = ThumbHand.RIGHT;
                this.applyThumbSettings(s);
              })
            Text('左手')
              .fontSize(12)
              .fontColor(this.thumbSettings.hand === ThumbHand.LEFT ? '#0F1115' : '#E6EDF3')
              .backgroundColor(this.thumbSettings.hand === ThumbHand.LEFT ? '#4CC4FF' : '#1C2128')
              .padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .borderRadius(15)
              .onClick(() => {
                const s = this.thumbSettings.clone();
                s.hand = ThumbHand.LEFT;
                this.applyThumbSettings(s);
              })
          }
          .width('100%')

          Text('跳过秒数').fontSize(13).fontColor('#8B949E').width('100%').margin({ top: 12, bottom: 6 })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(THUMB_SKIP_CHOICES, (sec: number) => {
              Text(`${sec} 秒`)
                .fontSize(12)
                .fontColor(this.thumbSettings.skipSeconds === sec ? '#0F1115' : '#E6EDF3')
                .backgroundColor(this.thumbSettings.skipSeconds === sec ? '#4CC4FF' : '#1C2128')
                .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                .borderRadius(14)
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  const s = this.thumbSettings.clone();
                  s.skipSeconds = sec;
                  this.applyThumbSettings(s);
                })
            }, (sec: number) => `${sec}`)
          }
          .width('100%')

          Text('进度条长度').fontSize(13).fontColor('#8B949E').width('100%').margin({ top: 4, bottom: 6 })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(THUMB_BAR_LENGTH_OPTIONS, (opt: ThumbChoiceOption) => {
              Text(opt.name)
                .fontSize(12)
                .fontColor(this.thumbSettings.barLength === opt.id ? '#0F1115' : '#E6EDF3')
                .backgroundColor(this.thumbSettings.barLength === opt.id ? '#4CC4FF' : '#1C2128')
                .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                .borderRadius(14)
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  const s = this.thumbSettings.clone();
                  s.barLength = opt.id;
                  this.applyThumbSettings(s);
                })
            }, (opt: ThumbChoiceOption) => opt.id)
          }
          .width('100%')

          Text('拖动灵敏度').fontSize(13).fontColor('#8B949E').width('100%').margin({ top: 4, bottom: 6 })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(THUMB_SENSITIVITY_OPTIONS, (opt: ThumbChoiceOption) => {
              Text(opt.name)
                .fontSize(12)
                .fontColor(this.thumbSettings.sensitivity === opt.id ? '#0F1115' : '#E6EDF3')
                .backgroundColor(this.thumbSettings.sensitivity === opt.id ? '#4CC4FF' : '#1C2128')
                .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                .borderRadius(14)
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  const s = this.thumbSettings.clone();
                  s.sensitivity = opt.id;
                  this.applyThumbSettings(s);
                })
            }, (opt: ThumbChoiceOption) => opt.id)
          }
          .width('100%')

          Text('自动隐藏延迟').fontSize(13).fontColor('#8B949E').width('100%').margin({ top: 4, bottom: 6 })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(THUMB_HIDE_DELAY_CHOICES, (ms: number) => {
              Text(`${ms / 1000} 秒`)
                .fontSize(12)
                .fontColor(this.thumbSettings.hideDelayMs === ms ? '#0F1115' : '#E6EDF3')
                .backgroundColor(this.thumbSettings.hideDelayMs === ms ? '#4CC4FF' : '#1C2128')
                .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                .borderRadius(14)
                .margin({ right: 6, bottom: 6 })
                .onClick(() => {
                  const s = this.thumbSettings.clone();
                  s.hideDelayMs = ms;
                  this.applyThumbSettings(s);
                })
            }, (ms: number) => `${ms}`)
          }
          .width('100%')

          Text(`透明度 ${Math.round(this.thumbSettings.chromeOpacity * 100)}%`)
            .fontSize(13)
            .fontColor('#E6EDF3')
            .width('100%')
            .margin({ top: 6 })
          Slider({
            value: this.thumbSettings.chromeOpacity,
            min: 0.1,
            max: 1,
            step: 0.05,
            style: SliderStyle.OutSet
          })
            .width('100%')
            .blockColor('#FFFFFF')
            .trackColor('#55FFFFFF')
            .selectedColor('#4CC4FF')
            .onChange((value: number, mode: SliderChangeMode) => {
              this.onOpacitySlider(value, mode);
            })

          Text(`按钮缩放 ${Math.round(this.thumbSettings.buttonScale * 100)}%`)
            .fontSize(13)
            .fontColor('#E6EDF3')
            .width('100%')
            .margin({ top: 4 })
          Slider({
            value: this.thumbSettings.buttonScale,
            min: 0.7,
            max: 1.4,
            step: 0.05,
            style: SliderStyle.OutSet
          })
            .width('100%')
            .blockColor('#FFFFFF')
            .trackColor('#55FFFFFF')
            .selectedColor('#4CC4FF')
            .onChange((value: number, mode: SliderChangeMode) => {
              this.onScaleSlider(value, mode);
            })

          Row() {
            Text('跟随主题色').fontSize(13).fontColor('#E6EDF3').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.thumbSettings.followThemeColor })
              .selectedColor('#4CC4FF')
              .onChange((isOn: boolean) => {
                this.setBoolSetting('followThemeColor', isOn);
              })
          }
          .width('100%')
          .margin({ top: 8 })
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('启用手势（拖动/双击/长按）').fontSize(13).fontColor('#E6EDF3').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.thumbSettings.gesturesEnabled })
              .selectedColor('#4CC4FF')
              .onChange((isOn: boolean) => {
                this.setBoolSetting('gesturesEnabled', isOn);
              })
          }
          .width('100%')
          .margin({ top: 4 })
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('任意位置横滑调进度').fontSize(13).fontColor('#E6EDF3').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.thumbSettings.dragSeek })
              .selectedColor('#4CC4FF')
              .onChange((isOn: boolean) => {
                this.setBoolSetting('dragSeek', isOn);
              })
          }
          .width('100%')
          .margin({ top: 4 })
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('精密模式（上移进入 1/10 增益）').fontSize(13).fontColor('#E6EDF3').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.thumbSettings.precisionMode })
              .selectedColor('#4CC4FF')
              .onChange((isOn: boolean) => {
                this.setBoolSetting('precisionMode', isOn);
              })
          }
          .width('100%')
          .margin({ top: 4 })
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('双击半屏跳转').fontSize(13).fontColor('#E6EDF3').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.thumbSettings.doubleTapSkip })
              .selectedColor('#4CC4FF')
              .onChange((isOn: boolean) => {
                this.setBoolSetting('doubleTapSkip', isOn);
              })
          }
          .width('100%')
          .margin({ top: 4 })
          .alignItems(VerticalAlign.Center)

          Text('重置悬浮条位置')
            .fontSize(13)
            .fontColor('#4CC4FF')
            .width('100%')
            .padding({ top: 12, bottom: 6 })
            .onClick(() => {
              const s = this.thumbSettings.clone();
              s.floatingLeft = -1;
              s.floatingTop = -1;
              this.applyThumbSettings(s);
            })

          Text('竖屏和关闭布局时保持原播放控件；以上设置即时生效并自动保存。')
            .fontSize(11)
            .fontColor('#8B949E')
            .width('100%')
            .margin({ top: 4, bottom: 12 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.TopStart)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ThumbTopBar() {
    Row() {
      Text('‹ 返回')
        .fontColor(this.thumbChromeFg(0.92))
        .fontSize(15)
        .padding({ right: 12, top: 10, bottom: 10 })
        .onClick(() => {
          router.back();
        })
      Text(this.title)
        .fontColor(this.thumbChromeFg(0.92))
        .fontSize(15)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (!this.audioMode) {
        Text('画中画')
          .fontSize(13)
          .fontColor(this.pipActive
            ? (this.thumbSettings.followThemeColor ? accentA(ThumbMetrics.iconAlpha(this.thumbSettings.chromeOpacity, 0.92)) : '#FFFFFF')
            : this.thumbChromeFg(0.86))
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .backgroundColor(this.pipActive
            ? (this.thumbSettings.followThemeColor ? accentA(ThumbMetrics.alpha(this.thumbSettings.chromeOpacity, 0.22)) : whiteA(0.16))
            : this.thumbChromeBg(0.34))
          .border({
            width: 1,
            color: this.pipActive
              ? (this.thumbSettings.followThemeColor ? accentA(ThumbMetrics.alpha(this.thumbSettings.chromeOpacity, 0.48)) : whiteA(0.34))
              : this.thumbChromeBorder(0.18)
          })
          .borderRadius(16)
          .margin({ right: 8 })
          .onClick(() => {
            this.enterPip();
          })
      }
      Text('控件')
        .fontSize(13)
        .fontColor(this.thumbChromeFg(0.86))
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.thumbChromeBg(0.34))
        .border({ width: 1, color: this.thumbChromeBorder(0.18) })
        .borderRadius(16)
        .onClick(() => {
          this.openSettingsPanel();
        })
      Text('锁')
        .fontSize(12)
        .fontColor(this.thumbChromeFg(0.86))
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.thumbChromeBg(0.34))
        .border({ width: 1, color: this.thumbChromeBorder(0.18) })
        .borderRadius(16)
        .margin({ left: 8 })
        .onClick(() => {
          this.lockControls();
        })
    }
    .width('100%')
    .height(88)
    .padding({ left: 16, right: 16, top: 34, bottom: 4 })
    .alignItems(VerticalAlign.Center)
    .position({ x: 0, y: 0 })
    .linearGradient({
      direction: GradientDirection.Bottom,
      colors: [['#CC000000', 0], ['#00000000', 1]]
    })
  }

  @Builder
  HudOverlay() {
    Column() {
      if (this.hudKind === 'brightness' || this.hudKind === 'volume') {
        Row() {
          Text(this.hudKind === 'brightness' ? '☀' : '🔊')
            .fontSize(16)
            .fontColor('#FFFFFF')
            .margin({ right: 10 })
          Stack() {
            Column()
              .width(160)
              .height(6)
              .borderRadius(3)
              .backgroundColor('#55FFFFFF')
              .position({ x: 0, y: 0 })
            Column()
              .width(Math.max(0, 160 * clampNum(this.hudValue, 0, 1)))
              .height(6)
              .borderRadius(3)
              .backgroundColor('#4CC4FF')
              .position({ x: 0, y: 0 })
          }
          .width(160)
          .height(6)
          Text(`${Math.round(clampNum(this.hudValue, 0, 1) * 100)}%`)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .width(44)
            .textAlign(TextAlign.End)
        }
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .backgroundColor('rgba(0,0,0,0.72)')
        .borderRadius(24)
        .alignItems(VerticalAlign.Center)
      } else if (this.hudLabel.length > 0) {
        Text(this.hudLabel)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .padding({ left: 18, right: 18, top: 10, bottom: 10 })
          .backgroundColor('rgba(0,0,0,0.72)')
          .borderRadius(20)
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  private hasTrickplay(): boolean {
    const tp = this.trickplayInfo;
    return tp !== undefined && tp.thumbnailCount > 0 && tp.intervalMs > 0 &&
      tp.tileWidth > 0 && tp.tileHeight > 0 && tp.width > 0 && tp.height > 0 &&
      tp.tileUrlPrefix.length > 0;
  }

  /** 初始化 Trickplay 数据源并预加载全部雪碧图（Jellyfin 12 需带 Authorization 头下载） */
  private initTrickplay(): void {
    this.trickplayTileUris.clear();
    this.trickplayLoading.clear();
    this.trickplaySource = undefined;
    this.trickplayTileReady = 0;
    if (!this.hasTrickplay()) {
      return;
    }
    const sid = this.resource && this.resource.sourceId ? this.resource.sourceId : '';
    if (sid.length === 0) {
      return;
    }
    SourceManager.load().then((list: SourceConfig[]) => {
      if (this.leaving || !this.hasTrickplay()) {
        return;
      }
      let found: SourceConfig | undefined = undefined;
      for (const s of list) {
        if (s.id === sid) {
          found = s;
        }
      }
      this.trickplaySource = found;
      if (found !== undefined) {
        this.preloadTrickplayTiles(found);
      }
    });
  }

  private trickplayTileCount(): number {
    const tp = this.trickplayInfo;
    if (!tp || tp.thumbnailCount <= 0) {
      return 0;
    }
    const perTile = Math.max(1, tp.tileWidth) * Math.max(1, tp.tileHeight);
    return Math.ceil(tp.thumbnailCount / perTile);
  }

  private async preloadTrickplayTiles(src: SourceConfig): Promise<void> {
    const total = this.trickplayTileCount();
    for (let i = 0; i < total; i++) {
      if (this.leaving || !this.hasTrickplay()) {
        return;
      }
      const tp = this.trickplayInfo;
      if (!tp) {
        return;
      }
      const url = `${tp.tileUrlPrefix}${i}.jpg${tp.tileQuery}`;
      if (this.trickplayTileUris.has(url)) {
        continue;
      }
      if (this.trickplayLoading.has(url)) {
        continue;
      }
      this.trickplayLoading.add(url);
      const uri = await ArtworkCache.resolve(src, url);
      this.trickplayLoading.delete(url);
      if (this.leaving) {
        return;
      }
      if (uri.length > 0) {
        this.trickplayTileUris.set(url, uri);
        this.trickplayTileReady++;
      }
    }
  }

  /** 按需加载当前时间对应的雪碧图（预加载未完成时立即触发） */
  private ensureTrickplayTile(ms: number): void {
    if (!this.hasTrickplay()) {
      return;
    }
    const src = this.trickplaySource;
    if (src === undefined) {
      return;
    }
    const url = this.trickplayUrlAt(ms);
    if (url.length === 0 || this.trickplayTileUris.has(url) || this.trickplayLoading.has(url)) {
      return;
    }
    this.trickplayLoading.add(url);
    ArtworkCache.resolve(src, url).then((uri: string) => {
      this.trickplayLoading.delete(url);
      if (this.leaving) {
        return;
      }
      if (uri.length > 0) {
        this.trickplayTileUris.set(url, uri);
        this.trickplayTileReady++;
      }
    });
  }

  private trickplayUriAt(ms: number): string {
    // 读取 tileReady 以建立状态依赖，雪碧图加载完成后刷新预览
    const ready = this.trickplayTileReady;
    if (ready < 0 || !this.hasTrickplay()) {
      return '';
    }
    const url = this.trickplayUrlAt(ms);
    const uri = this.trickplayTileUris.get(url);
    return uri !== undefined ? uri : '';
  }

  private trickplayCellIndex(ms: number): number {
    const tp = this.trickplayInfo;
    if (!tp || tp.thumbnailCount <= 0 || tp.intervalMs <= 0) {
      return 0;
    }
    const raw = Math.floor(Math.max(0, ms) / tp.intervalMs);
    return Math.min(tp.thumbnailCount - 1, Math.max(0, raw));
  }

  private trickplayCol(ms: number): number {
    const tp = this.trickplayInfo;
    if (!tp || tp.tileWidth <= 0) {
      return 0;
    }
    const perTile = tp.tileWidth * Math.max(1, tp.tileHeight);
    return this.trickplayCellIndex(ms) % perTile % tp.tileWidth;
  }

  private trickplayRow(ms: number): number {
    const tp = this.trickplayInfo;
    if (!tp || tp.tileWidth <= 0) {
      return 0;
    }
    const perTile = tp.tileWidth * Math.max(1, tp.tileHeight);
    const cell = this.trickplayCellIndex(ms) % perTile;
    return Math.floor(cell / tp.tileWidth);
  }

  private trickplayUrlAt(ms: number): string {
    const tp = this.trickplayInfo;
    if (!tp) {
      return '';
    }
    const perTile = Math.max(1, tp.tileWidth) * Math.max(1, tp.tileHeight);
    const tileIndex = Math.floor(this.trickplayCellIndex(ms) / perTile);
    return `${tp.tileUrlPrefix}${tileIndex}.jpg${tp.tileQuery}`;
  }

  private tpMaxWidth(): number {
    if (this.rootW <= 0) {
      return 240;
    }
    if (this.isThumbMode()) {
      // 横屏拇指模式：保持清晰但不抢占画面，最大 240vp
      return Math.max(200, Math.min(240, this.rootW * 0.28));
    }
    // 竖屏约 66% 屏宽
    return Math.max(220, Math.min(300, this.rootW * 0.66));
  }

  private tpDisplayW(): number {
    const tp = this.trickplayInfo;
    if (!tp || tp.width <= 0 || tp.height <= 0) {
      return 240;
    }
    const ratio = tp.width / tp.height;
    let w = this.tpMaxWidth();
    let h = Math.round(w / ratio);
    if (h > 180) {
      h = 180;
      w = Math.round(h * ratio);
    }
    return w;
  }

  private tpDisplayH(): number {
    const tp = this.trickplayInfo;
    if (!tp || tp.width <= 0 || tp.height <= 0) {
      return 135;
    }
    const ratio = tp.width / tp.height;
    let w = this.tpMaxWidth();
    let h = Math.round(w / ratio);
    if (h > 180) {
      h = 180;
      w = Math.round(h * ratio);
    }
    return h;
  }

  private tpSheetW(): number {
    const tp = this.trickplayInfo;
    return tp ? Math.max(1, tp.tileWidth) * this.tpDisplayW() : 0;
  }

  private tpSheetH(): number {
    const tp = this.trickplayInfo;
    return tp ? Math.max(1, tp.tileHeight) * this.tpDisplayH() : 0;
  }

  private tpOffsetX(ms: number): number {
    return -this.trickplayCol(ms) * this.tpDisplayW();
  }

  private tpOffsetY(ms: number): number {
    return -this.trickplayRow(ms) * this.tpDisplayH();
  }

  private previewBubbleW(): number {
    return this.hasTrickplay() ? this.tpDisplayW() + 12 : 72;
  }

  private previewBubbleH(): number {
    return this.hasTrickplay() ? this.tpDisplayH() + 36 : 36;
  }

  private previewBubbleX(ms: number): number {
    const bw = this.previewBubbleW();
    if (this.isThumbMode()) {
      return Math.max(8, (this.rootW - bw) / 2);
    }
    const trackLeft = 79;
    const trackRight = this.rootW - 79;
    const ratio = this.durationMs > 0 ? clampNum(ms / this.durationMs, 0, 1) : 0;
    const cx = trackLeft + ratio * Math.max(1, trackRight - trackLeft);
    return clampNum(cx - bw / 2, 8, Math.max(8, this.rootW - bw - 8));
  }

  private previewBubbleY(): number {
    const bh = this.previewBubbleH();
    if (this.isThumbMode()) {
      // 横屏：贴在底部拇指控件上方，同时不遮挡顶部栏
      const anchored = this.rootH - 110 - bh;
      return Math.max(64, Math.min(this.rootH - 246, anchored));
    }
    // 竖屏：贴在进度条/快进按钮区域上方
    const anchored = this.rootH - 180 - bh;
    return Math.max(72, Math.min(this.rootH - 268, anchored));
  }

  /** 当前预览气泡应显示的时间点（@Builder 内直接读取状态，保证拖动过程中实时刷新） */
  private previewDisplayMs(): number {
    if (this.previewActive) {
      return this.previewTargetMs;
    }
    if (this.seekPreviewMs >= 0) {
      return this.seekPreviewMs;
    }
    if (this.scrubPreviewMs >= 0) {
      return this.scrubPreviewMs;
    }
    return this.currentMs;
  }

  private clearPreviewFlash(): void {
    if (this.previewFlashTimer >= 0) {
      clearTimeout(this.previewFlashTimer);
      this.previewFlashTimer = -1;
    }
  }

  private flashSeekPreview(ms: number): void {
    if (!this.hasTrickplay()) {
      return;
    }
    this.seekPreviewMs = clampNum(ms, 0, this.durationMs > 0 ? this.durationMs : ms);
    this.ensureTrickplayTile(this.seekPreviewMs);
    this.clearPreviewFlash();
    this.previewFlashTimer = setTimeout(() => {
      this.previewFlashTimer = -1;
      this.seekPreviewMs = -1;
    }, 1500);
  }

  /** 完成一次竖屏进度条拖动/点击（幂等：避免 End 与兜底触摸事件重复执行） */
  private commitSliderSeek(value: number): void {
    this.dragging = false;
    this.seekPreviewMs = -1;
    if (this.status === 'completed') {
      this.cancelCompletionPlanning();
    }
    this.player.seekTo(value);
    this.currentMs = value;
    this.sliderValue = value;
    this.flashSeekPreview(value);
    this.pushSessionState(true);
    this.showControls();
  }

  @Builder
  TrickplayThumb() {
    Stack() {
      if (this.trickplayUriAt(this.previewDisplayMs()).length > 0) {
        Image(this.trickplayUriAt(this.previewDisplayMs()))
          .width(this.tpSheetW())
          .height(this.tpSheetH())
          .objectFit(ImageFit.Fill)
          .position({
            x: this.tpOffsetX(this.previewDisplayMs()),
            y: this.tpOffsetY(this.previewDisplayMs())
          })
          .interpolation(ImageInterpolation.High)
      }
    }
    .width(this.tpDisplayW())
    .height(this.tpDisplayH())
    .clip(true)
    .backgroundColor('#22000000')
    .borderRadius(8)
  }

  @Builder
  SeekPreviewBubble() {
    Column() {
      if (this.hasTrickplay()) {
        this.TrickplayThumb()
      }
      Text(formatClock(this.previewDisplayMs()))
        .fontSize(this.isThumbMode() ? 13 : 14)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.isThumbMode() ? this.thumbChromeFg(0.92) : '#FFFFFF')
        .margin({ top: this.hasTrickplay() ? 5 : 0 })
    }
    .width(this.previewBubbleW())
    .padding({ left: 6, right: 6, top: 6, bottom: 6 })
    .backgroundColor(this.isThumbMode() ? this.thumbChromeBg(0.46) : '#E6141A22')
    .borderRadius(12)
    .border({ width: 1, color: this.isThumbMode() ? this.thumbChromeBorder(0.18) : 'rgba(255,255,255,0.25)' })
    .shadow({
      radius: this.isThumbMode() ? 6 : 12,
      color: this.isThumbMode() ? '#33000000' : '#77000000',
      offsetX: 0,
      offsetY: this.isThumbMode() ? 2 : 4
    })
    .alignItems(HorizontalAlign.Center)
    .position({ x: this.previewBubbleX(this.previewDisplayMs()), y: this.previewBubbleY() })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  SeekBubbleOverlay() {
    Row() {
      if (this.hasTrickplay()) {
        this.TrickplayThumb()
      }
      Column() {
        Text(formatClock(this.previewTargetMs))
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.thumbChromeFg(0.94))
        Text(`变化 ${formatDelta(this.previewDeltaMs)}    总长 ${formatClock(this.durationMs)}`)
          .fontSize(12)
          .fontColor(this.thumbChromeFg(0.78))
          .margin({ top: 2 })
        if (this.previewPrecision) {
          Text('精密 1/10')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor('#8BE9A8')
            .margin({ top: 2 })
        }
        if (this.previewAtStart || this.previewAtEnd) {
          Text('已到边界')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFC857')
            .margin({ top: 2 })
        }
      }
      .margin({ left: this.hasTrickplay() ? 16 : 0 })
      .alignItems(this.hasTrickplay() ? HorizontalAlign.Start : HorizontalAlign.Center)
    }
    .width(this.rootW - 48)
    .position({ x: 24, y: 28 })
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(this.thumbChromeBg(0.46))
    .borderRadius(12)
    .border({ width: 1, color: this.thumbChromeBorder(0.18) })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .hitTestBehavior(HitTestMode.None)
  }

  private audioCoverSize(): number {
    if (this.isThumbMode()) {
      if (this.rootH > 0) {
        return Math.max(88, Math.min(148, this.rootH - 170));
      }
      return 120;
    }
    if (this.rootH > 0 && this.rootH < 620) {
      return 160;
    }
    return 240;
  }

  private queueInfoText(): string {
    const base = `第 ${this.queueIndex + 1} / ${this.queueTotal} 首`;
    if (this.playlistTitle.length > 0) {
      return `${base} · ${this.playlistTitle}`;
    }
    return base;
  }

  private nextActionLabel(): string {
    return this.audioMode ? '下一首' : '下一集';
  }

  private onToggleShuffle(): void {
    const q = this.playQueue;
    if (q) {
      q.toggleShuffle();
      this.syncQueueState();
    } else {
      this.shuffleOn = !this.shuffleOn;
    }
    hapticTap(this.thumbSettings.haptics, 12);
    this.showControls();
  }

  private onToggleRepeat(): void {
    const q = this.playQueue;
    if (q) {
      q.toggleRepeat();
      this.syncQueueState();
    } else if (this.repeatMode === 'off') {
      this.repeatMode = 'all';
    } else if (this.repeatMode === 'all') {
      this.repeatMode = 'one';
    } else {
      this.repeatMode = 'off';
    }
    hapticTap(this.thumbSettings.haptics, 12);
    this.showControls();
  }

  @Builder
  AudioStage() {
    Column() {
      if (this.poster.length > 0) {
        Image(this.poster)
          .width(this.audioCoverSize())
          .height(this.audioCoverSize())
          .objectFit(ImageFit.Cover)
          .borderRadius(18)
          .backgroundColor('#1C2128')
          .border({ width: 1, color: '#22FFFFFF' })
          .shadow({ radius: 30, color: '#66000000', offsetX: 0, offsetY: 12 })
      } else {
        Stack() {
          Text('♪')
            .fontSize(this.isThumbMode() ? 44 : 72)
            .fontColor('#4CC4FF')
        }
        .width(this.audioCoverSize())
        .height(this.audioCoverSize())
        .borderRadius(18)
        .backgroundColor('#1C2128')
        .border({ width: 1, color: '#334CC4FF' })
        .shadow({ radius: 28, color: '#334CC4FF', offsetX: 0, offsetY: 8 })
        .alignContent(Alignment.Center)
      }

      Text(this.title.length > 0 ? this.title : '未知音频')
        .fontSize(this.isThumbMode() ? 17 : 22)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: this.isThumbMode() ? 10 : 18, left: 28, right: 28 })

      if (this.subTitle.length > 0) {
        Text(this.subTitle)
          .fontSize(13)
          .fontColor('#B3BAC5')
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 8, left: 28, right: 28 })
      }

      if (this.queueTotal > 0 && this.queueIndex >= 0) {
        Text(this.queueInfoText())
          .fontSize(12)
          .fontColor('#8B949E')
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 8, left: 28, right: 28 })
      }

      Text(this.resource && this.resource.kind === 'local' ? '本地音频' : '音频播放')
        .fontSize(12)
        .fontColor('#8B949E')
        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
        .backgroundColor('#1C2128')
        .borderRadius(12)
        .margin({ top: 14 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: this.isThumbMode() ? 44 : 64, bottom: this.isThumbMode() ? 110 : 190 })
    .justifyContent(this.isThumbMode() ? FlexAlign.Center : FlexAlign.Start)
    .alignItems(HorizontalAlign.Center)
    .linearGradient({
      angle: 180,
      colors: [['#0F1115', 0], ['#141B24', 0.55], ['#0F1115', 1]]
    })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  AudioControlsRow() {
    Column() {
      Row() {
        Text('⏮')
          .fontSize(22)
          .fontColor(this.canPrev ? '#FFFFFF' : '#55FFFFFF')
          .width(56)
          .height(56)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.canPrev ? '#66000000' : '#22000000')
          .borderRadius(28)
          .onClick(() => {
            if (this.canPrev) {
              this.goPrevious();
            }
          })
        Text(this.isPlaying() ? '⏸' : '▶')
          .fontSize(30)
          .fontColor('#FFFFFF')
          .width(72)
          .height(72)
          .textAlign(TextAlign.Center)
          .backgroundColor('#88000000')
          .borderRadius(36)
          .margin({ left: 26, right: 26 })
          .onClick(() => {
            this.togglePlay();
            this.showControls();
          })
        Text('⏭')
          .fontSize(22)
          .fontColor(this.canNext ? '#FFFFFF' : '#55FFFFFF')
          .width(56)
          .height(56)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.canNext ? '#66000000' : '#22000000')
          .borderRadius(28)
          .onClick(() => {
            if (this.canNext) {
              this.goNext();
            }
          })
      }
      .alignItems(VerticalAlign.Center)

      Row() {
        Text(this.shuffleOn ? '随机: 开' : '随机: 关')
          .fontSize(12)
          .fontColor(this.shuffleOn ? '#4CC4FF' : '#C9D1D9')
          .backgroundColor(this.shuffleOn ? '#334CC4FF' : '#66000000')
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .onClick(() => {
            this.onToggleShuffle();
          })
        Text(`循环: ${repeatModeText(this.repeatMode)}`)
          .fontSize(12)
          .fontColor(this.repeatMode !== 'off' ? '#4CC4FF' : '#C9D1D9')
          .backgroundColor(this.repeatMode !== 'off' ? '#334CC4FF' : '#66000000')
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .margin({ left: 12 })
          .onClick(() => {
            this.onToggleRepeat();
          })
      }
      .margin({ top: 16 })
      .alignItems(VerticalAlign.Center)
    }
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  CompletionCard() {
    Column() {
      Text('播放结束')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
      if (this.title.length > 0) {
        Text(this.title)
          .fontSize(13)
          .fontColor('#B3BAC5')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
          .margin({ top: 6 })
      }
      if (this.nextBusy) {
        Row() {
          LoadingProgress()
            .width(16)
            .height(16)
            .color('#4CC4FF')
          Text(this.audioMode ? '正在准备下一首…' : '正在查找下一集…')
            .fontSize(12)
            .fontColor('#8B949E')
            .margin({ left: 8 })
        }
        .alignItems(VerticalAlign.Center)
        .margin({ top: 12 })
      } else if (this.hasNextEpisode && this.nextCountdown >= 0) {
        Text(`${this.nextCountdown} 秒后自动播放${this.nextActionLabel()}`)
          .fontSize(12)
          .fontColor('#8B949E')
          .margin({ top: 12 })
      } else if (this.hasNextEpisode) {
        Text(`已就绪${this.nextActionLabel()}`)
          .fontSize(12)
          .fontColor('#8B949E')
          .margin({ top: 12 })
      }
      if (this.hasNextEpisode && this.nextCountdown >= 0) {
        Text('取消自动播放')
          .fontSize(12)
          .fontColor('#8B949E')
          .padding({ left: 10, right: 10, top: 8, bottom: 2 })
          .onClick(() => {
            this.cancelAutoNext();
          })
      }
      Row() {
        Button('重播')
          .fontSize(13)
          .height(36)
          .backgroundColor('#1C2128')
          .fontColor('#E6EDF3')
          .onClick(() => {
            this.replay();
          })
          .margin({ right: 10 })
        if (this.hasNextEpisode) {
          Button(this.nextActionLabel())
            .fontSize(13)
            .height(36)
            .backgroundColor('#4CC4FF')
            .fontColor('#0F1115')
            .onClick(() => {
              this.playNextEpisode();
            })
            .margin({ right: 10 })
        }
        Button('返回')
          .fontSize(13)
          .height(36)
          .backgroundColor('#1C2128')
          .fontColor('#E6EDF3')
          .onClick(() => {
            this.cancelAutoNext();
            router.back();
          })
      }
      .margin({ top: 16 })
      .justifyContent(FlexAlign.Center)
    }
    .padding({ left: 22, right: 22, top: 18, bottom: 18 })
    .backgroundColor('#E6161B22')
    .borderRadius(16)
    .border({ width: 1, color: '#22FFFFFF' })
    .alignItems(HorizontalAlign.Center)
    .constraintSize({ maxWidth: this.rootW > 0 ? Math.min(360, this.rootW - 64) : 320 })
  }

  build() {
    Stack() {
      if (!this.audioMode) {
        XComponent({
          id: 'lumen_video_surface',
          type: XComponentType.SURFACE,
          controller: this.xController
        })
          .width('100%')
          .height('100%')
          .onLoad(() => {
            if (!this.surfaceAttached) {
              this.surfaceAttached = true;
              const surfaceId = this.xController.getXComponentSurfaceId();
              this.player.attachSurface(surfaceId);
              this.startPlayer();
            }
          })
      } else {
        this.AudioStage()
      }

      // 系统亮度不可用时的模拟亮度回退：拇指模式竖直拖动左半屏调整遮罩浓度
      if (this.isThumbMode() && this.brightnessFallback && this.simBrightness < 0.999) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#000000')
          .opacity((1 - this.simBrightness) * 0.8)
          .hitTestBehavior(HitTestMode.None)
      }

      // 点击区域：默认模式切换控件显示；拇指模式作为触摸目标（手势由根节点统一识别）
      if (this.isThumbMode()) {
        Column()
          .width('100%')
          .height('100%')
      } else {
        Column()
          .width('100%')
          .height('100%')
          .onClick(() => {
            this.onSurfaceTap();
          })
      }

      // 字幕文本叠加层：位于视频画面之上、控制层之下，不拦截触摸
      if (this.subtitleText.length > 0 && this.errorMsg.length === 0) {
        Column() {
          Text(this.subtitleText)
            .fontSize(this.isThumbMode() ? 22 : 20)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textShadow({ radius: 4, color: '#FF000000', offsetX: 1, offsetY: 1 })
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .backgroundColor('rgba(0,0,0,0.55)')
            .borderRadius(8)
            .constraintSize({ maxWidth: '90%' })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ left: 24, right: 24, bottom: this.isThumbMode() ? 140 : 120 })
        .hitTestBehavior(HitTestMode.None)
        .enabled(false)
      }

      if (this.buffering && this.errorMsg.length === 0) {
        Column() {
          LoadingProgress()
            .width(52)
            .height(52)
            .color('#FFFFFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }

      if (!this.isPlaying() && this.status !== 'paused' && this.errorMsg.length === 0 && this.statusText().length > 0) {
        Text(this.statusText())
          .fontSize(14)
          .fontColor('#C9D1D9')
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor('#88000000')
          .borderRadius(12)
          .hitTestBehavior(HitTestMode.None)
      }

      if (this.errorMsg.length > 0) {
        Column() {
          Text('播放失败')
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FF6B6B')
          Text(this.errorMsg)
            .fontSize(14)
            .fontColor('#C9D1D9')
            .textAlign(TextAlign.Center)
            .margin({ top: 10, bottom: 16 })
            .padding({ left: 24, right: 24 })
          Row() {
            Button('重试')
              .fontSize(14)
              .height(36)
              .backgroundColor('#4CC4FF')
              .fontColor('#0F1115')
              .onClick(() => {
                this.togglePlay();
              })
              .margin({ right: 12 })
            Button('返回')
              .fontSize(14)
              .height(36)
              .backgroundColor('#1C2128')
              .fontColor('#E6EDF3')
              .onClick(() => {
                router.back();
              })
          }
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#CC0F1115')
      }

      if (!this.isThumbMode() && this.controlsVisible && this.errorMsg.length === 0) {
        Column() {
          // 顶部栏
          Row() {
            Text('‹ 返回')
              .fontColor('#FFFFFF')
              .fontSize(16)
              .padding({ right: 14, top: 10, bottom: 10 })
              .onClick(() => {
                router.back();
              })
            Column() {
              Text(this.title)
                .fontColor('#FFFFFF')
                .fontSize(16)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.subTitle.length > 0) {
                Text(this.subTitle)
                  .fontColor('#B3BAC5')
                  .fontSize(12)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (!this.audioMode) {
              Text('画中画')
                .fontColor(this.pipActive ? Ui.ON_ACCENT : '#FFFFFF')
                .fontSize(13)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor(this.pipActive ? Ui.ACCENT : '#33FFFFFF')
                .borderRadius(14)
                .margin({ right: 8 })
                .onClick(() => {
                  this.enterPip();
                })
            }
            Text('控件')
              .fontColor('#FFFFFF')
              .fontSize(13)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor('#33FFFFFF')
              .borderRadius(14)
              .onClick(() => {
                this.openSettingsPanel();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 42, bottom: 8 })
          .alignItems(VerticalAlign.Center)
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [['#CC000000', 0], ['#00000000', 1]]
          })

          if (this.panel !== 0) {
            this.TrackPanel()
          }

          Blank()

          // 中央控制区（播放结束时由结束卡片接管，避免重叠）
          if (this.status !== 'completed') {
            if (this.audioMode) {
              this.AudioControlsRow()
            } else {
              Row() {
                Stack() {
                  Text('−10s')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                }
                .height(44)
                .padding({ left: 16, right: 16 })
                .backgroundColor('#66000000')
                .borderRadius(22)
                .onClick(() => {
                  this.skip(-10000);
                })
                Stack() {
                  if (this.isPlaying()) {
                    Row({ space: 6 }) {
                      Column()
                        .width(5)
                        .height(24)
                        .backgroundColor('#FFFFFF')
                        .borderRadius(2)
                      Column()
                        .width(5)
                        .height(24)
                        .backgroundColor('#FFFFFF')
                        .borderRadius(2)
                    }
                  } else {
                    Text('▸')
                      .fontSize(30)
                      .fontColor('#FFFFFF')
                      .margin({ left: 4 })
                  }
                }
                .width(72)
                .height(72)
                .borderRadius(36)
                .backgroundColor('#88000000')
                .margin({ left: 22, right: 22 })
                .onClick(() => {
                  this.togglePlay();
                  this.showControls();
                })
                Stack() {
                  Text('+10s')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#FFFFFF')
                }
                .height(44)
                .padding({ left: 16, right: 16 })
                .backgroundColor('#66000000')
                .borderRadius(22)
                .onClick(() => {
                  this.skip(10000);
                })
              }
              .justifyContent(FlexAlign.Center)
            }
          }

          // 底部进度与控制
          Column() {
            Row() {
              Text(formatDuration(this.sliderValue))
                .fontSize(12)
                .fontColor('#E6EDF3')
                .width(52)
              Slider({
                value: this.sliderValue,
                min: 0,
                max: this.durationMs > 0 ? this.durationMs : 1,
                step: 500,
                style: SliderStyle.OutSet
              })
                .blockColor('#FFFFFF')
                .trackColor('#55FFFFFF')
                .selectedColor('#4CC4FF')
                .trackThickness(3)
                .layoutWeight(1)
                .onChange((value: number, mode: SliderChangeMode) => {
                  this.sliderValue = value;
                  if (mode === SliderChangeMode.Begin) {
                    this.dragging = true;
                    this.cancelHide();
                    this.clearPreviewFlash();
                    this.seekPreviewMs = value;
                    this.ensureTrickplayTile(value);
                    if (this.status === 'completed') {
                      this.cancelCompletionPlanning();
                    }
                  } else if (mode === SliderChangeMode.Moving) {
                    if (this.dragging) {
                      this.seekPreviewMs = value;
                      this.ensureTrickplayTile(value);
                    }
                  } else if (mode === SliderChangeMode.End) {
                    if (this.dragging) {
                      this.commitSliderSeek(value);
                    }
                  } else if (mode === SliderChangeMode.Click) {
                    this.commitSliderSeek(value);
                  }
                })
                .onTouch((event: TouchEvent) => {
                  // 兜底：若拖动结束事件因手势取消等原因未送达，抬手/取消时也完成 seek 并收起预览
                  if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                    if (this.dragging) {
                      this.commitSliderSeek(this.sliderValue);
                    }
                  }
                })
              Text(formatDuration(this.durationMs))
                .fontSize(12)
                .fontColor('#E6EDF3')
                .width(52)
                .textAlign(TextAlign.End)
            }
            .width('100%')
            .padding({ left: 16, right: 16 })

            Row({ space: 6 }) {
              Text(`倍速 ${this.speed}x`)
                .fontSize(12)
                .fontColor(this.panel === 1 ? Ui.ON_ACCENT : '#E6EDF3')
                .backgroundColor(this.panel === 1 ? Ui.ACCENT : '#26FFFFFF')
                .borderRadius(14)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => {
                  this.panel = this.panel === 1 ? 0 : 1;
                  this.showControls();
                })
              if (!this.audioMode) {
                Text(`画面·${this.videoScaleLabel()}`)
                  .fontSize(12)
                  .fontColor(this.panel === 7 ? Ui.ON_ACCENT : '#E6EDF3')
                  .backgroundColor(this.panel === 7 ? Ui.ACCENT : '#26FFFFFF')
                  .borderRadius(14)
                  .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                  .onClick(() => {
                    this.cycleVideoScale();
                  })
              }
              Text(`音轨${this.audioTracks().length > 1 ? ` ${this.audioTracks().length}` : ''}`)
                .fontSize(12)
                .fontColor(this.panel === 2 ? Ui.ON_ACCENT : '#E6EDF3')
                .backgroundColor(this.panel === 2 ? Ui.ACCENT : '#26FFFFFF')
                .borderRadius(14)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => {
                  this.panel = this.panel === 2 ? 0 : 2;
                  this.showControls();
                })
              Text(`字幕${this.subtitleCount() > 0 ? ` ${this.subtitleCount()}` : ''}`)
                .fontSize(12)
                .fontColor(this.panel === 3 ? Ui.ON_ACCENT : '#E6EDF3')
                .backgroundColor(this.panel === 3 ? Ui.ACCENT : '#26FFFFFF')
                .borderRadius(14)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => {
                  this.panel = this.panel === 3 ? 0 : 3;
                  this.showControls();
                })
              Text('音量')
                .fontSize(12)
                .fontColor(this.panel === 4 ? Ui.ON_ACCENT : '#E6EDF3')
                .backgroundColor(this.panel === 4 ? Ui.ACCENT : '#26FFFFFF')
                .borderRadius(14)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => {
                  if (this.panel === 4) {
                    this.panel = 0;
                    this.showControls();
                  } else {
                    this.openVolumePanel();
                  }
                })
              Text('更多')
                .fontSize(12)
                .fontColor(this.panel === 5 || this.panel === 6 ? Ui.ON_ACCENT : '#E6EDF3')
                .backgroundColor(this.panel === 5 || this.panel === 6 ? Ui.ACCENT : '#26FFFFFF')
                .borderRadius(14)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => {
                  if (this.panel === 5 || this.panel === 6) {
                    this.panel = 0;
                    this.showControls();
                  } else {
                    this.openMorePanel();
                  }
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 14 })
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .linearGradient({
            direction: GradientDirection.Top,
            colors: [['#00000000', 0], ['#CC000000', 1]]
          })
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // ==================== 横屏拇指控制 ====================
      if (this.isThumbMode() && this.controlsVisible && !this.locked && this.errorMsg.length === 0) {
        ThumbControls({
          layout: this.thumbSettings.layout,
          hand: this.thumbSettings.hand,
          skipSeconds: this.effectiveSkipSeconds(),
          barWidthDp: thumbBarWidthDp(this.thumbSettings.barLength),
          chromeOpacity: this.thumbSettings.chromeOpacity,
          followThemeColor: this.thumbSettings.followThemeColor,
          precisionMode: this.thumbSettings.precisionMode,
          buttonScale: this.thumbSettings.buttonScale,
          hideScrubPreview: this.hasTrickplay(),
          floatingLeft: this.thumbSettings.floatingLeft,
          floatingTop: this.thumbSettings.floatingTop,
          playing: this.isPlaying(),
          positionMs: this.shownPositionMs(),
          durationMs: this.durationMs,
          onPlayPause: () => {
            this.togglePlay();
            this.showControls();
          },
          onSkipBack: () => {
            this.skip(-this.effectiveSkipSeconds() * 1000);
          },
          onSkipForward: () => {
            this.skip(this.effectiveSkipSeconds() * 1000);
          },
          onMore: () => {
            this.openMorePanel();
          },
          onScrubStart: () => {
            this.onThumbScrubStart();
          },
          onScrub: (ms: number) => {
            this.onThumbScrub(ms);
          },
          onScrubEnd: (ms: number) => {
            this.onThumbScrubEnd(ms);
          },
          onFloatingMoved: (left: number, top: number) => {
            this.onFloatingMoved(left, top);
          }
        })
          .width('100%')
          .height('100%')
      }

      // 顶部栏放在拇指控件之上，确保「返回 / 布局 / 锁定」可点击
      if (this.isThumbMode() && this.controlsVisible && !this.locked && this.errorMsg.length === 0) {
        this.ThumbTopBar()
      }

      // 锁屏后只保留解锁按钮
      if (this.isThumbMode() && this.locked && this.errorMsg.length === 0) {
        Stack() {
          Text('🔓')
            .fontSize(18)
            .fontColor('#FFFFFF')
        }
        .width(52)
        .height(52)
        .borderRadius(26)
        .backgroundColor('#88000000')
        .border({ width: 1, color: '#55FFFFFF' })
        .alignContent(Alignment.Center)
        .position({ x: this.unlockButtonX(), y: 16 })
        .onClick(() => {
          this.unlockControls();
        })
      }

      // 手势引导（gestures / zones 首次提示）
      if (this.isThumbMode() && this.controlsVisible && this.coachPending && !this.locked
        && this.errorMsg.length === 0 && this.rootW > 56) {
        Text(coachMessage(this.thumbSettings.layout, this.effectiveSkipSeconds()))
          .fontSize(14)
          .fontColor('#FFFFFF')
          .textAlign(TextAlign.Center)
          .width(this.rootW - 56)
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .backgroundColor('#F0141414')
          .borderRadius(14)
          .position({ x: 28, y: 72 })
          .onClick(() => {
            this.dismissCoach();
          })
      }

      // 播放结束卡片（居中，不铺满全屏，不遮挡底部字幕）
      if (this.status === 'completed' && this.errorMsg.length === 0
        && !this.settingsOpen && this.panel === 0) {
        this.CompletionCard()
      }

      // 横滑 seek 预览气泡
      if (this.previewActive && this.rootW > 48) {
        this.SeekBubbleOverlay()
      }

      // 进度条拖动 / 快进快退 / 拇指进度条拖动预览
      if (this.rootW > 48 && !this.previewActive) {
        if (this.seekPreviewMs >= 0) {
          this.SeekPreviewBubble()
        } else if (this.scrubPreviewMs >= 0 && this.hasTrickplay()) {
          this.SeekPreviewBubble()
        }
      }

      // 媒体分段跳过按钮：控件隐藏时也保留，右下方悬浮；面板/设置/锁定时隐藏
      if (this.skipButtonVisible()) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          Text(`${this.segmentButtonText()} ›`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(Ui.ACCENT)
            .padding({ left: 18, right: 18, top: 11, bottom: 11 })
            .backgroundColor(Ui.OVERLAY)
            .borderRadius(24)
            .border({ width: 1.5, color: Ui.ACCENT })
            .shadow({ radius: 14, color: '#88000000', offsetX: 0, offsetY: 4 })
            .margin({ right: 20, bottom: this.isThumbMode() ? 132 : 118 })
            .onClick(() => {
              this.skipActiveSegment();
            })
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
      }

      // 亮度 / 音量 / 倍速 / 双击跳转 HUD
      if (this.hudKind.length > 0) {
        this.HudOverlay()
      }

      // 拇指模式下的面板（更多 / 倍速 / 音轨 / 字幕）
      if (this.isThumbMode() && this.panel !== 0 && this.errorMsg.length === 0) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#66000000')
            .onClick(() => {
              this.panel = 0;
              this.showControls();
            })
          Column() {
            Row() {
              Text(this.panelTitle())
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
              Blank()
              Text('关闭')
                .fontSize(13)
                .fontColor('#4CC4FF')
                .padding({ left: 12, top: 4, bottom: 4 })
                .onClick(() => {
                  this.panel = 0;
                  this.showControls();
                })
            }
            .width('100%')
            .margin({ bottom: 6 })
            this.TrackPanel()
          }
          .width(this.rootW > this.rootH ? 420 : '92%')
          .padding(12)
          .backgroundColor('#F2161B22')
          .borderRadius(16)
        }
        .width('100%')
        .height('100%')
        .alignContent(Alignment.Center)
      }

      // 拇指控制设置面板
      if (this.settingsOpen) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#99000000')
            .onClick(() => {
              this.settingsOpen = false;
              this.showControls();
            })
          Column() {
            this.SettingsPanel()
          }
          .width(this.rootW > this.rootH ? 400 : '94%')
          .height(this.rootW > this.rootH ? '100%' : '82%')
          .backgroundColor('#F2161B22')
          .borderRadius(16)
        }
        .width('100%')
        .height('100%')
        .alignContent(this.rootW > this.rootH ? Alignment.End : Alignment.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .onAreaChange((oldValue: Area, newValue: Area) => {
      const ww = Number(newValue.width);
      const hh = Number(newValue.height);
      if (!isNaN(ww) && !isNaN(hh) && ww > 0 && hh > 0) {
        this.rootW = ww;
        this.rootH = hh;
      }
    })
    .onTouch((event: TouchEvent) => {
      this.handleRootTouch(event);
    })
  }
}

