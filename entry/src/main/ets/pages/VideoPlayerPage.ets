/**
 * 视频播放页面
 *
 * 支持 DASH（IJKPlayer 视频 + DashAudioRenderer 音频分离渲染）
 * 和 MP4（IJKPlayer 一体渲染）两种模式。
 *
 * 导航参数：{ videoCard, cid, qn }
 */

import {
  IjkMediaPlayer,
  OnPreparedListener,
  OnErrorListener,
  OnCompletionListener,
  OnVideoSizeChangedListener,
  OnBufferingUpdateListener,
  OnSeekCompleteListener,
  OnInfoListener
} from '@ohos/ijkplayer';
import { common } from '@kit.AbilityKit';
import { VideoCard } from '../model/ContentCard';
import { getDashPlayUrl, getPgDashPlayUrl, DashPlayUrlResult } from '../api/VideoStreamApi';
import { reportWatchProgress } from '../api/HistoryApi';
import { DashAudioRenderer, AudioRenderState } from '../utils/DashAudioRenderer';
import { BarrageItem } from '@esky/barrage';
import { RollingDanmaku, DanmakuRollController } from '../components/RollingDanmaku';
import { getDanmakuItems, DanmakuData, createBarrageItem } from '../api/DanmakuApi';
import { VideoQuality } from '../api/VideoDetailApi';
import batteryInfo from '@ohos.batteryInfo';
import vibrator from '@ohos.vibrator';
import { audio as harmoniousAudio } from '@kit.AudioKit';
import { LengthMetrics, window } from '@kit.ArkUI';
import { applyDefaultPlayerOptions, setupPlayerHeaders, getPreferredQn, formatTime, isPlayerDebugEnabled } from '../utils/VideoPlayerUtils';
import { VideoPlayerMoreSheetContent } from '../components/VideoPlayerMoreSheetContent';
import { DanmakuScheduler, DanmakuTickResult } from '../utils/DanmakuScheduler';
import { ProgressReporter } from '../utils/ProgressReporter';
import { PlaybackGuard } from '../utils/PlaybackGuard';

/** 固定在画面上的弹幕（顶部 / 底部弹幕），由页面自己渲染 */
interface FixedDanmaku {
  key: number;
  text: string;
  /** 这句话被重复发了多少次：>20 时合并成一行显示「内容 ×N」，普通弹幕固定为 1 */
  count: number;
  /** 过期时刻：视频时间轴上的毫秒位置（不是墙上时间，暂停时不会继续倒计时） */
  expireAt: number;
}

@Component
export struct VideoPlayerPage {
  @Consume('pageStack') pageStack: NavPathStack;
  // ===== 导航参数 =====
  @State videoCard: VideoCard | null = null;
  @State cid: number = 0;
  @State qn: number = 80;
  /** 播放来源：video=普通稿件，pgc=番剧 */
  @State source: string = 'video';
  /** 番剧单集 ep_id（source=pgc 时有效） */
  @State epId: number = 0;
  // ===== 播放器状态 =====
  @State videoUrl: string = '';
  @State audioUrl: string = '';
  @State isDashStream: boolean = false;
  @State isLoading: boolean = true;
  @State errorMsg: string = '';
  @State isPlaying: boolean = false;
  // ===== 音频 =====
  @State stateText: string = '';
  // ===== 手势缩放与拖拽 =====
  @State curScale: number = 1.0;
  @State curOffsetX: number = 0;
  @State curOffsetY: number = 0;
  @State containerWidth: number = 0;
  @State containerHeight: number = 0;
  @State private baseWidth: number = 0;
  @State private baseHeight: number = 0;
  // ===== 弹幕 =====
  private barrageController: DanmakuRollController = new DanmakuRollController();
  @State barrageReady: boolean = false;
  // ===== UI 控制 =====
  @State showControls: boolean = false;
  @State showMoreSheet: boolean = false;
  @State currentProgress: number = 0;
  /** 拖动中：只参与逻辑判定，不进 build，避免拖动时整页重建 */
  private isSeeking: boolean = false;
  @State isSeekLoading: boolean = false;
  /**
   * 缓冲中 / 是否已起播 / 是否正在拖动：只用于逻辑判定，build 里一处都没用到。
   * 故意不加 @State——网络抖动时 701/702 会成对高频出现，
   * 每来一次就换一个 @State 会触发整页重建，画面反而更顿。
   */
  private isBuffering: boolean = false;
  /** 真实缓冲状态（逻辑用）之外的「是否画遮罩」：短暂抖动不弹遮罩，避免看起来一直在加载 */
  @State showBufferOverlay: boolean = false;
  @State isReconnecting: boolean = false;
  @State retryCount: number = 0;
  private hasPlaybackStarted: boolean = false;
  private savedPositionOnError: number = 0;
  private readonly MAX_RETRY: number = 3;
  @State totalDuration: number = 0;
  @State wasPlayingBeforeSheet: boolean = false;
  @State danmakuEnabled: boolean = true;
  /** 设置页「始终开启弹幕」：开启后本页弹幕强制常开，弹幕按钮不再可关 */
  @StorageProp('alwaysDanmaku') @Watch('onAlwaysDanmakuChanged') alwaysDanmaku: boolean = false;
  /** 设置页「永不记录历史记录」：在线切换即刻生效，不用退出重进播放页 */
  @StorageProp('neverRecordHistory') @Watch('onNeverRecordChanged') neverRecordHistory: boolean = false;
  /** 固定在顶部的弹幕（B 站 type=5） */
  @State topDanmakuList: Array<FixedDanmaku> = [];
  /** 固定在底部的弹幕（B 站 type=4） */
  @State bottomDanmakuList: Array<FixedDanmaku> = [];
  // ===== 画面黑边：固定弹幕只落在黑边里，避免和滚动弹幕叠在一起 =====
  /** 画面可见顶部（容器坐标）：这条线以上是上方黑边 */
  @State private videoTopEdge: number = 0;
  /** 画面可见底部（容器坐标）：这条线以下是下方黑边 */
  @State private videoBottomEdge: number = 0;
  /** 滚动弹幕区域（= 画面可见矩形），滚动弹幕不再滚进黑边 */
  @State private barrageLeft: number = 0;
  @State private barrageTop: number = 0;
  @State private barrageAreaWidth: number = 0;
  @State private barrageAreaHeight: number = 0;
  /** 单行固定弹幕的高度（11px 字 + 描边留白） */
  private readonly FIXED_DANMAKU_LINE: number = 16;
  @State currentVolume: number = 0.8;
  @State currentBrightness: number = 0.5;
  @State batteryLevel: number = 100;
  @State availableQualities: VideoQuality[] = [];
  @State currentQnName: string = '';
  /** 离线缓存播放：非空时直接用沙箱里的本地文件，不再走网络解析 */
  private localVideoPath: string = '';
  private localAudioPath: string = '';
  // ===== 视频尺寸 =====
  @State private videoWidth: number = 16;
  @State private videoHeight: number = 9;
  private audioRenderer: DashAudioRenderer | null = null;
  private audioInitStarted: boolean = false;
  private syncTimerId: number | undefined = undefined;
  private lastAudioSeekMs: number = 0;
  // ===== 观看进度上报（历史记录）=====
  /** 节流 / 去重 / 定时器都交给它，页面只管提供当前进度 */
  private reporter: ProgressReporter = new ProgressReporter();
  /** 缓冲看门狗、遮罩延迟、重连计数复位：统一交给它 */
  private guard: PlaybackGuard = new PlaybackGuard();
  private readonly MIN_SCALE: number = 0.5;
  private readonly MAX_SCALE: number = 3.0;
  private maxOffsetX: number = 0;
  private minOffsetX: number = 0;
  private maxOffsetY: number = 0;
  private minOffsetY: number = 0;
  private saveScale: number = 1.0;
  private saveOffsetX: number = 0;
  private saveOffsetY: number = 0;
  /** 拖动中的最新位移（节流用，松手时补上最后一帧） */
  private pendingOffsetX: number = 0;
  private pendingOffsetY: number = 0;
  private lastPanApplyMs: number = 0;
  // ===== IJKPlayer =====
  private mIjkMediaPlayer = IjkMediaPlayer.getInstance();
  private mContext: object | undefined = undefined;
  private readonly XCOMPONENT_ID: string = 'xcomponentId';
  private xcController: XComponentController = new XComponentController();
  private danmakuScheduler: DanmakuScheduler = new DanmakuScheduler();
  private danmakuTimer: number | undefined = undefined;
  private fixedDanmakuSeq: number = 0;
  /** 单条固定弹幕在屏上停留时长（毫秒基准，长文本略加长） */
  private readonly FIXED_DANMAKU_BASE_MS: number = 4200;
  /** 同一句置顶 / 置底弹幕重复超过这个数，就合并成一行「内容 ×N」 */
  private readonly FIXED_REPEAT_COLLAPSE: number = 20;
  // ===== 历史记录上报 =====
  private controlsTimerId: number | undefined = undefined;
  private moreProgressTimerId: number | undefined = undefined;


  pause(): void {
    // 暂停前补一次进度上报（受「永不记录历史记录」开关约束）
    this.doReportProgress(true);
    try {
      this.mIjkMediaPlayer.pause();
    } catch (_e) { /* ignore */
    }
    if (this.isDashStream && this.audioRenderer) {
      this.audioRenderer.pause();
    }
    this.isPlaying = false;
    this.barrageController.pause()
  }

  resume(seekMs?: number): void {
    try {
      if (seekMs !== undefined) {
        this.mIjkMediaPlayer.seekTo(String(Math.round(seekMs)));
      }
      this.mIjkMediaPlayer.start();
    } catch (_e) { /* ignore */
    }
    if (this.isDashStream && this.audioRenderer && !this.isBuffering) {
      if (seekMs !== undefined) {
        this.audioRenderer.seekTo(seekMs);
      }
      this.audioRenderer.play();
    }
    this.isPlaying = true;
    if (seekMs !== undefined) {
      this.danmakuScheduler.reset();
    }
    if (this.danmakuEnabled) {
      this.barrageController.start();
    }
    if (this.danmakuTimer === undefined) {
      this.startDanmakuTimer();
    }
  }

  togglePlayPause(): void {
    if (this.isPlaying) {
      this.pause();
    } else {
      this.resume();
    }
  }

  seekTo(positionMs: number): void {
    let pos: number = Math.round(Math.max(0, positionMs));
    // 拖动时先收掉上一轮的缓冲状态，避免旧遮罩一直挂着不消失
    this.clearBufferWatchdog();
    this.clearBufferOverlayTimer();
    this.showBufferOverlay = false;
    this.isBuffering = false;
    this.isSeekLoading = true;
    setTimeout(() => {
      this.isSeekLoading = false;
    }, 3000);
    try {
      this.mIjkMediaPlayer.seekTo(String(pos));
    } catch (_e) {
      this.isSeekLoading = false;
    }
    if (this.isDashStream && this.audioRenderer) {
      this.audioRenderer.seekTo(pos);
    }
    this.danmakuScheduler.alignTo(pos);
  }

  // ===================================================================
  //  生命周期
  // ===================================================================

  aboutToDisappear(): void {
    this.clearBufferWatchdog();
    this.clearBufferOverlayTimer();
    this.stopReportTimer();
    this.releasePlayer();
    this.releaseAudio();
    this.stopDanmakuTimer();
    this.stopSyncTimer();
    this.clearRetryReset();
    this.clearControlsTimer();
    this.clearMoreProgressTimer();
  }

  build() {
    NavDestination() {
      Stack() {
        // ── 内层：视频内容 + 弹幕 + 原有手势 ──
        Stack() {
          if (this.isLoading) {
            LoadingProgress().width(40).height(40).align(Alignment.Center)
          } else if (this.errorMsg) {
            Column() {
              Text(this.errorMsg).fontSize(16).fontColor(Color.Red).textAlign(TextAlign.Center)
              Text('点击重试')
                .fontSize(13)
                .fontColor('#FB7299')
                .margin({ top: 10 })
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor('#2A2A2A')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              this.manualRetry();
            })
          } else {
            XComponent({
              id: this.XCOMPONENT_ID,
              type: XComponentType.SURFACE,
              controller: this.xcController,
              libraryname: 'ijkplayer_napi'
            })
              .onLoad((context: object) => {
                this.mContext = context;
                this.startPlay();
              })
              .onDestroy(() => {
                this.releasePlayer();
              })
              .width(this.baseWidth * this.curScale)
              .height(this.baseHeight * this.curScale)
              .translate({ x: this.curOffsetX, y: this.curOffsetY })

            if (this.isReconnecting) {
              Column() {
                LoadingProgress().width(40).height(40).color(Color.White)
                Text('正在重连 (' + this.retryCount + '/' + this.MAX_RETRY + ')')
                  .fontSize(12)
                  .fontColor(Color.White)
                  .margin({ top: 8 })
              }
              .justifyContent(FlexAlign.Center)
              .backgroundColor('rgba(0,0,0,0.3)')
              .borderRadius(12)
              .padding(16)
            } else if (this.showBufferOverlay) {
              Column() {
                LoadingProgress().width(40).height(40).color(Color.White)
                Text('加载中')
                  .fontSize(12)
                  .fontColor(Color.White)
                  .margin({ top: 8 })
              }
              .justifyContent(FlexAlign.Center)
              .backgroundColor('rgba(0,0,0,0.3)')
              .borderRadius(12)
              .padding(16)
            }

            if (this.stateText) {
              Row() {
                Text(this.stateText)
                  .fontSize(12)
                  .fontColor('#AAAAAA')
                  .padding({
                    left: 8,
                    right: 8,
                    top: 4,
                    bottom: 4
                  })
                  .backgroundColor('rgba(0,0,0,0.5)')
                  .borderRadius(8)
              }
              .position({ x: 0, y: 8 })
              .justifyContent(FlexAlign.Center)
              .width('100%')
            }

            if (this.barrageReady && this.danmakuEnabled) {
              RollingDanmaku({
                controller: this.barrageController,
                onBarrageTap: (text: string) => {
                  this.handleDanmakuTap(text);
                }
              }).width(this.barrageWidthValue()).height(this.barrageHeightValue())
                .position({ x: this.barrageLeft, y: this.barrageTop })
            }

            // 置顶弹幕（B 站 type=5）：只允许显示在画面上方的黑边里，贴黑边下沿
            if (this.danmakuEnabled && this.topDanmakuList.length > 0) {
              Column({ space: 2 }) {
                ForEach(this.visibleTopDanmaku(), (d: FixedDanmaku) => {
                  Text(this.fixedDanmakuLabel(d))
                    .fontSize(11)
                    .fontColor('#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textShadow([
                      { radius: 0, color: '#000000', offsetX: 1, offsetY: 0 },
                      { radius: 0, color: '#000000', offsetX: -1, offsetY: 0 },
                      { radius: 0, color: '#000000', offsetX: 0, offsetY: 1 },
                      { radius: 0, color: '#000000', offsetX: 0, offsetY: -1 },
                      { radius: 0, color: '#000000', offsetX: 0.8, offsetY: 0.8 },
                      { radius: 0, color: '#000000', offsetX: -0.8, offsetY: 0.8 },
                      { radius: 0, color: '#000000', offsetX: 0.8, offsetY: -0.8 },
                      { radius: 0, color: '#000000', offsetX: -0.8, offsetY: -0.8 }
                    ])
                }, (d: FixedDanmaku) => d.key.toString())
              }
              .width('100%')
              .height(this.topDanmakuAreaHeight())
              .position({ x: 0, y: this.topDanmakuOffsetY() })
              .justifyContent(FlexAlign.End)
              .alignItems(HorizontalAlign.Center)
              .clip(true)
              .hitTestBehavior(HitTestMode.None)
            }

            // 置底弹幕（B 站 type=4）：只允许显示在画面下方的黑边里，贴黑边上沿
            if (this.danmakuEnabled && this.bottomDanmakuList.length > 0) {
              Column({ space: 2 }) {
                ForEach(this.visibleBottomDanmaku(), (d: FixedDanmaku) => {
                  Text(this.fixedDanmakuLabel(d))
                    .fontSize(11)
                    .fontColor('#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textShadow([
                      { radius: 0, color: '#000000', offsetX: 1, offsetY: 0 },
                      { radius: 0, color: '#000000', offsetX: -1, offsetY: 0 },
                      { radius: 0, color: '#000000', offsetX: 0, offsetY: 1 },
                      { radius: 0, color: '#000000', offsetX: 0, offsetY: -1 },
                      { radius: 0, color: '#000000', offsetX: 0.8, offsetY: 0.8 },
                      { radius: 0, color: '#000000', offsetX: -0.8, offsetY: 0.8 },
                      { radius: 0, color: '#000000', offsetX: 0.8, offsetY: -0.8 },
                      { radius: 0, color: '#000000', offsetX: -0.8, offsetY: -0.8 }
                    ])
                }, (d: FixedDanmaku) => d.key.toString())
              }
              .width('100%')
              .height(this.bottomDanmakuAreaHeight())
              .position({ x: 0, y: this.bottomDanmakuOffsetY() })
              .justifyContent(FlexAlign.Start)
              .alignItems(HorizontalAlign.Center)
              .clip(true)
              .hitTestBehavior(HitTestMode.None)
            }
          }
        }
        .width('100%').height('100%')
        .clip(true)
        .align(Alignment.Center)
        .onAreaChange((_: Area, newValue: Area) => {
          this.containerWidth = newValue.width as number;
          this.containerHeight = newValue.height as number;
          this.calcBaseSize();
          this.calcBoundary();
        })
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 2 }).onAction(() => {
              this.onDoubleTap();
            }),
            PinchGesture()
              .onActionStart(() => {
                this.onPinchStart();
              })
              .onActionUpdate((e) => {
                this.onPinchUpdate(e);
              })
              .onActionEnd(() => {
                this.onPinchEnd();
              }),
            PanGesture({ fingers: 1, distance: 3 })
              .onActionStart(() => {
                this.onPanStart();
              })
              .onActionUpdate((e) => {
                this.onPanUpdate(e);
              })
              .onActionEnd(() => {
                this.onPanEnd();
              })
          )
        )
        .focusable(true)
        .focusOnTouch(true)
        .defaultFocus(!this.showMoreSheet)
        .onDigitalCrown((event: CrownEvent) => {
          event.stopPropagation();
          this.onDigitalCrownAction(event);
        })

        // ── Controls 覆盖层 ──
        Column() {
          this.ControlsOverlay()
        }
        .visibility(this.showControls ? Visibility.Visible : Visibility.Hidden)
        .animation({ duration: 100, curve: Curve.EaseOut })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Black)
      .gesture(
        TapGesture({ count: 1 }).onAction(() => {
          this.onSingleTap();
        })
      )
      .bindSheet($$this.showMoreSheet, this.MoreSheet(), {
        detents: [SheetSize.MEDIUM,SheetSize.LARGE],
        backgroundColor: 'rgba(28,28,30,0.45)',
        blurStyle: BlurStyle.BACKGROUND_THIN,
        onDisappear: () => {
          this.clearMoreProgressTimer();
          if (this.wasPlayingBeforeSheet) {
            this.resume();
          }
        }
      })
    }
    .hideBackButton(true).hideTitleBar(true)
    .onReady((context: NavDestinationContext) => {
      let param = context.pathInfo.param as Record<string, Object>;
      if (param) {
        this.videoCard = param['videoCard'] as VideoCard;
        this.cid = param['cid'] as number;
        if (param['source'] !== undefined) {
          this.source = param['source'] as string;
        }
        if (param['epId'] !== undefined) {
          this.epId = param['epId'] as number;
        }
        if (param['qn'] !== undefined) {
          this.qn = param['qn'] as number;
        }
        if (param['localVideo'] !== undefined && param['localVideo'] !== null) {
          this.localVideoPath = param['localVideo'] as string;
        }
        if (param['localAudio'] !== undefined && param['localAudio'] !== null) {
          this.localAudioPath = param['localAudio'] as string;
        }
      }
      // 弹幕初始状态跟随设置：设置关闭时弹幕自动关，开启时始终开
      this.danmakuEnabled = this.alwaysDanmaku;
      this.bindPlaybackHelpers();
      // 没有带清晰度参数时按设置里的低分辨率偏好取默认值
      if (!(this.qn > 0)) {
        this.qn = getPreferredQn();
      }
      let paramOk: boolean = this.cid > 0;
      if (this.localVideoPath !== '') {
        // 离线缓存播放：不需要在线解析，cid 只用于拉弹幕
        paramOk = true;
      } else if (this.source === 'pgc') {
        paramOk = paramOk && this.epId > 0;
      } else {
        paramOk = paramOk && this.videoCard !== null;
      }
      if (paramOk) {
        this.fetchPlayUrl();
      } else {
        this.errorMsg = '参数错误';
        this.isLoading = false;
      }
    })
  }

  // ===================================================================
  //  播放地址获取
  // ===================================================================

  /** 把三个独立模块接上页面：它们只做判定，动作仍由页面执行 */
  private bindPlaybackHelpers(): void {
    this.reporter.configure(
      (): boolean => this.canReportProgress(),
      (): number => this.getVideoPosition(),
      async (progressSec: number): Promise<void> => {
        const card: VideoCard | null = this.videoCard;
        if (card === null) {
          return;
        }
        const result = await reportWatchProgress(card.aid, this.cid, progressSec);
        if (!result.success && result.code !== -101) {
          console.warn('[VideoPlayer] 历史记录上报失败: ' + result.message);
        }
      }
    );
    this.guard.configure(
      (): number => this.getVideoPosition(),
      (): boolean => this.isPlaying,
      (): boolean => this.isSeeking,
      (): boolean => this.isBuffering,
      (show: boolean): void => {
        // 拖动进度造成的那次加载不弹遮罩：进度条上已经有反馈，
        // 再压一个方块在画面中间只会像卡住了
        if (show && (this.isSeeking || this.isSeekLoading)) {
          return;
        }
        this.showBufferOverlay = show;
      },
      (): void => {
        this.handleBufferingEnd();
      },
      (): void => {
        this.retryCount = 0;
      }
    );
  }

  /** 进度上报的前置条件：暂停 / 缓冲 / 拖动 / 番剧 / 无 aid 都不发 */
  private canReportProgress(): boolean {
    if (!this.isPlaying || this.isBuffering || this.isSeeking) {
      return false;
    }
    if (AppStorage.get<boolean>('neverRecordHistory') === true) {
      return false;
    }
    const card: VideoCard | null = this.videoCard;
    if (this.source === 'pgc' || card === null || card.aid <= 0 || this.cid <= 0) {
      return false;
    }
    return true;
  }

  getVideoPosition(): number {
    try {
      return this.mIjkMediaPlayer.getCurrentPosition();
    } catch (_e) {
      return -1;
    }
  }

  // ===================================================================
  //  DASH 音频渲染
  // ===================================================================

  getCurrentPosition(): number {
    if (this.isDashStream && this.audioRenderer) {
      let audioPos = this.audioRenderer.getCurrentPositionMs();
      if (audioPos > 0) {
        return audioPos;
      }
    }
    return this.getVideoPosition();
  }

  getDuration(): number {
    try {
      return this.mIjkMediaPlayer.getDuration();
    } catch (_e) {
      return -1;
    }
  }

  // ===================================================================
  //  音画同步
  // ===================================================================

  toggleDanmaku(): void {
    // 「始终开启弹幕」只决定进入播放页时的初始状态：
    // 进页后用户仍然可以在本页手动关闭/打开，否则等于被设置锁死
    this.danmakuEnabled = !this.danmakuEnabled;
    if (!this.danmakuEnabled && this.alwaysDanmaku) {
      this.playerToast('已关闭弹幕（设置里仍是「始终开启」）');
    }
    if (this.danmakuEnabled) {
      this.danmakuScheduler.alignTo(this.getCurrentPosition());
      this.clearFixedDanmaku();
      try {
        this.barrageController.clearInScreen();
      } catch (_e) { /* ignore */
      }
      if (this.isPlaying) {
        this.startDanmakuTimer();
      }
    } else {
      this.stopDanmakuTimer();
      this.clearFixedDanmaku();
    }
  }

  /** 设置里切换「始终开启弹幕」：开启补开弹幕，关闭则自动关掉弹幕 */
  onAlwaysDanmakuChanged(): void {
    if (this.alwaysDanmaku) {
      if (this.danmakuEnabled) {
        return;
      }
      this.danmakuEnabled = true;
      this.danmakuScheduler.alignTo(this.getCurrentPosition());
      this.clearFixedDanmaku();
      try {
        this.barrageController.clearInScreen();
      } catch (_e) { /* ignore */
      }
      if (this.isPlaying) {
        this.startDanmakuTimer();
      }
      this.playerToast('已按设置开启弹幕');
    } else {
      if (!this.danmakuEnabled) {
        return;
      }
      this.danmakuEnabled = false;
      this.stopDanmakuTimer();
      this.clearFixedDanmaku();
      try {
        this.barrageController.clearInScreen();
      } catch (_e) { /* ignore */
      }
      this.playerToast('已按设置关闭弹幕');
    }
  }

  /**
   * 点击画面上的滚动弹幕：定位到这条弹幕出现的时间点。
   *
   * BarrageItem 上携带的是发送时间戳（sendTimestamp），不是视频内时间，
   * 所以按文本回查弹幕池，取离当前进度最近的那一条作为跳转目标。
   */
  private handleDanmakuTap(rawText: string): void {
    const text: string = (rawText === undefined || rawText === null) ? '' : rawText.trim();
    if (text === '') {
      return;
    }
    const curSec: number = this.getCurrentPosition() / 1000;
    // 只认「正在屏幕上滚动」的那些：同一句话在别处出现得太远就不跳
    const bestTime: number = this.danmakuScheduler.findNearest(text, curSec, 8);
    if (bestTime >= 0) {
      if (Math.abs(bestTime - curSec) >= 1.5) {
        this.seekTo(bestTime * 1000 + 120);
      }
      this.playerToast('已定位到 ' + formatTime(bestTime * 1000) + ' 的这条弹幕');
      console.info('[VideoPlayerPage] 点击弹幕定位: ' + text + ' -> ' + bestTime);
      return;
    }
    this.playerToast('弹幕：' + text);
    console.info('[VideoPlayerPage] 点击弹幕: ' + text);
  }

  private playerToast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1200 });
    } catch (_e) { /* ignore */
    }
  }

  showControlsWithTimer(): void {
    // 交互不再触发上报：点屏幕、开面板都属于本地操作，
    // 历史记录只由 60s 定时器 + 暂停补发负责，避免网络差时每点一下都排队发请求
    this.showControls = true;
    this.clearControlsTimer();
    this.controlsTimerId = setTimeout(() => {
      this.showControls = false;
    }, 5000);
  }

  clearControlsTimer(): void {
    if (this.controlsTimerId !== undefined) {
      clearTimeout(this.controlsTimerId);
      this.controlsTimerId = undefined;
    }
  }

  hideControls(): void {
    this.showControls = false;
    this.clearControlsTimer();
  }

  // ===================================================================
  //  工具方法
  // ===================================================================

  openMoreSheet(): void {
    this.wasPlayingBeforeSheet = this.isPlaying;
    this.pause();
    this.currentProgress = this.getCurrentPosition();
    this.totalDuration = this.getDuration();
    this.showMoreSheet = true;
    this.clearMoreProgressTimer();
    this.moreProgressTimerId = setInterval(() => {
      if (!this.isSeeking) {
        this.currentProgress = this.getCurrentPosition();
      }
    }, 500);
    this.initMoreSheetState();
  }

  clearMoreProgressTimer(): void {
    if (this.moreProgressTimerId !== undefined) {
      clearInterval(this.moreProgressTimerId);
      this.moreProgressTimerId = undefined;
    }
  }

  // ===== 历史记录上报 =====

  onSingleTap(): void {
    if (this.showControls) {
      this.hideControls();
    } else {
      this.showControlsWithTimer();
    }
  }

  @Builder
  ControlsOverlay() {
    Column() {
      Row() {
        Button() {
          Text('←').fontSize(22).fontColor(Color.White)
        }
        .width(44)
        .height(44)
        .backgroundColor('rgba(0,0,0,0.45)')
        .borderRadius(22)
        .onClick(() => {
          this.clearControlsTimer();
          this.pageStack.pop();
        })

        Blank()
      }
      .width('100%')
      .padding({ left: 16, top: 56 })

      Blank()

      Row() {
        Button() {
          Column() {
            Text("∷")
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
            Text("更多")
              .fontSize(7)
              .fontColor(Color.White)
              .margin({ top: 8 })
          }
        }
        .width(56)
        .height(56)
        .backgroundColor('rgba(0,0,0,0.45)')
        .borderRadius(28)
        .onClick(() => {
          this.clearControlsTimer();
          this.openMoreSheet();
        })

        Blank()

        Button() {
          Column() {
            SymbolGlyph($r("sys.symbol.sort"))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor([this.danmakuEnabled ? '#FF69B4' : Color.White])
            Text(this.danmakuEnabled ? '弹幕开' : '弹幕关')
              .fontSize(7)
              .fontColor(this.danmakuEnabled ? '#FF69B4' : Color.White)
              .margin({ top: 8 })
          }
        }
        .width(56)
        .height(56)
        .backgroundColor(
          this.danmakuEnabled ? 'rgba(255,105,180,0.30)' : 'rgba(0,0,0,0.45)'
        )
        .borderRadius(28)
        .onClick(() => {
          this.toggleDanmaku();
        })
      }
      .width('100%')
      .padding({ left: 24, right: 24 })

      Blank()

      Row() {
        Blank()
        Button() {
          SymbolGlyph(
            this.isPlaying ? $r("sys.symbol.pause_round_triangle_fill") : $r("sys.symbol.play_circle_fill"))
            .fontSize(20).fontColor([Color.White])
        }
        .width(64)
        .height(64)
        .backgroundColor('rgba(0,0,0,0.45)')
        .borderRadius(32)
        .onClick(() => {
          this.togglePlayPause();
          this.clearControlsTimer();
          this.showControlsWithTimer();
        })
        Blank()
      }
      .width('100%')
      .padding({ bottom: 56 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('rgba(0,0,0,0.30)')
    .onClick(() => {
      this.hideControls();
    })
  }

  @Builder
  MoreSheet() {
    VideoPlayerMoreSheetContent({
      currentProgress: this.currentProgress,
      totalDuration: this.totalDuration,
      isSeekLoading: this.isSeekLoading,
      currentVolume: this.currentVolume,
      currentBrightness: this.currentBrightness,
      availableQualities: this.availableQualities,
      currentQn: this.qn,
      batteryLevel: this.batteryLevel,
      onSeekStart: (): void => {
        this.isSeeking = true;
      },
      onSeek: (value: number): void => {
        this.isSeeking = false;
        this.isSeekLoading = true;
        this.seekTo(value);
      },
      onVolumeChange: (value: number): void => {
        this.currentVolume = value;
        try {
          let audioManager = harmoniousAudio.getAudioManager();
          audioManager.setVolume(
            harmoniousAudio.AudioVolumeType.MEDIA,
            Math.round(value * 15),
            (_err: Error) => {
            }
          );
        } catch (_e) { /* ignore */
        }
      },
      onBrightnessChange: (value: number): void => {
        this.currentBrightness = value;
        try {
          let uiContext = AppStorage.get<common.UIAbilityContext>('UiAbilityContext');
          if (uiContext) {
            window.getLastWindow(uiContext).then((win: window.Window) => {
              win.setWindowBrightness(value);
            });
          }
        } catch (_e) { /* ignore */
        }
      },
      onQualitySwitch: (qn: number): void => {
        this.switchQuality(qn);
      }
    })
  }

  private async fetchStream(qn: number): Promise<DashPlayUrlResult> {
    if (this.source === 'pgc') {
      return await getPgDashPlayUrl(this.epId, this.cid, qn);
    }
    return await getDashPlayUrl(this.videoCard!.bvid, this.cid, qn);
  }

  private async fetchPlayUrl(): Promise<void> {
    // 离线缓存：直接用沙箱里的文件，音画仍然是 ijk 双实例，逻辑与在线完全一致
    if (this.localVideoPath !== '') {
      this.videoUrl = this.localVideoPath;
      this.audioUrl = this.localAudioPath;
      this.isDashStream = this.localAudioPath !== '';
      let localQuality: VideoQuality = { name: '本地缓存', qn: this.qn };
      this.availableQualities = [localQuality];
      this.currentQnName = '本地缓存';
      if (this.isDashStream && this.audioUrl !== '') {
        this.startAudioRendering();
      }
      this.loadDanmaku();
      this.isLoading = false;
      return;
    }
    try {
      let result: DashPlayUrlResult = await this.fetchStream(this.qn);
      if (!result.videoUrl) {
        throw new Error('videoUrl 为空');
      }
      this.videoUrl = result.videoUrl;
      this.audioUrl = result.audioUrl;
      this.isDashStream = result.isDash;

      let qualities: VideoQuality[] = [];
      for (let i = 0; i < result.acceptDescription.length; i++) {
        qualities.push({
          name: result.acceptDescription[i],
          qn: result.acceptQuality[i] || 0
        });
      }
      this.availableQualities = qualities;
      this.currentQnName = '';
      for (let i = 0; i < qualities.length; i++) {
        if (qualities[i].qn === this.qn) {
          this.currentQnName = qualities[i].name;
          break;
        }
      }

      if (this.isDashStream && this.audioUrl) {
        this.startAudioRendering();
      }
      this.loadDanmaku();
      this.isLoading = false;
    } catch (e) {
      this.errorMsg = '获取播放地址失败: ' + (e instanceof Error ? e.message : String(e));
      this.isLoading = false;
    }
  }

  private async switchQuality(newQn: number): Promise<void> {
    if (newQn === this.qn) {
      return;
    }
    let posMs: number = this.getCurrentPosition();
    this.qn = newQn;
    for (let i = 0; i < this.availableQualities.length; i++) {
      if (this.availableQualities[i].qn === newQn) {
        this.currentQnName = this.availableQualities[i].name;
        break;
      }
    }
    this.resetPlayer();
    this.releaseAudio();
    this.stopDanmakuTimer();
    this.stopSyncTimer();
    this.isLoading = true;
    this.errorMsg = '';
    try {
      let result: DashPlayUrlResult = await this.fetchStream(this.qn);
      if (!result.videoUrl) {
        throw new Error('videoUrl 为空');
      }
      this.videoUrl = result.videoUrl;
      this.audioUrl = result.audioUrl;
      this.isDashStream = result.isDash;
      this.isLoading = false;
      if (this.isDashStream && this.audioUrl) {
        this.startAudioRendering();
      }
      if (this.mContext) {
        this.startPlay();
      }
      if (posMs > 0) {
        setTimeout(() => {
          this.seekTo(posMs);
        }, 1500);
      }
    } catch (e) {
      this.errorMsg = '切换清晰度失败: ' + (e instanceof Error ? e.message : String(e));
      this.isLoading = false;
    }
  }

  private async startAudioRendering(): Promise<void> {
    if (this.audioInitStarted) {
      return;
    }
    this.audioInitStarted = true;

    // 原仓库实现：DASH 音频统一交给系统 AVPlayer 渲染（音画分离流的标准做法）
    try {
      this.audioRenderer = new DashAudioRenderer();
      // 起播时的音频状态属于内部流程，不再往画面上弹「音频加载中 / 已同步」那种提示条，
      // 只有真出错才提示，否则每次拖动重连都会在画面顶端闪一个方块
      await this.audioRenderer.init(this.audioUrl);

      // 先把音频对齐到画面当前位置，再决定是否起播
      let videoPosMs: number = this.getVideoPosition();
      if (videoPosMs > 300) {
        this.audioRenderer.seekTo(videoPosMs);
      }
      if (this.isPlaying && this.hasPlaybackStarted) {
        this.audioRenderer.play();
      }

      this.startSyncTimer();
    } catch (e) {
      console.error('[VideoPlayerPage] 音频初始化失败: ' + String(e));
      this.setStateText('音频不可用');
    }
  }

  private setStateText(content: string): void {
    this.stateText = content;
    setTimeout(() => {
      this.stateText = '';
    }, 3000);
  }

  private startSyncTimer(): void {
    this.stopSyncTimer();
    // 同倍率之后不需要高频校正，500ms 足够抓到起播错位和网络抖动
    this.syncTimerId = setInterval(() => this.syncAudioWithVideo(), 500);
  }

  // ===================================================================
  //  IJKPlayer 播放初始化
  // ===================================================================

  private stopSyncTimer(): void {
    if (this.syncTimerId !== undefined) {
      clearInterval(this.syncTimerId);
      this.syncTimerId = undefined;
    }
  }

  // ===================================================================
  //  UI 控制按钮
  // ===================================================================

  private handleBufferingStart(): void {
    this.isBuffering = true;
    this.barrageController.pause();
    // 遮罩延迟 500ms 与 8s 看门狗都在 guard 里，短抖动不弹「加载中」
    this.guard.beginBuffering();
    if (this.isDashStream && this.audioRenderer) {
      let audioState: AudioRenderState = this.audioRenderer.getState();
      if (audioState === AudioRenderState.PLAYING) {
        this.audioRenderer.pause();
      }
    }
  }

  private handleBufferingEnd(): void {
    this.guard.endBuffering();
    this.showBufferOverlay = false;
    this.isBuffering = false;
    if (this.danmakuEnabled && this.isPlaying) {
      this.barrageController.start();
    }
    if (this.isDashStream && this.audioRenderer && this.isPlaying) {
      let audioState: AudioRenderState = this.audioRenderer.getState();
      if (audioState === AudioRenderState.PAUSED) {
        let videoPosMs: number = this.getVideoPosition();
        if (videoPosMs > 0) {
          this.audioRenderer.seekTo(videoPosMs);
          setTimeout(() => {
            if (this.isPlaying && !this.isBuffering && this.audioRenderer) {
              this.audioRenderer.play();
            }
          }, 200);
        } else {
          this.audioRenderer.play();
        }
      }
    }
  }

  private clearBufferWatchdog(): void {
    this.guard.clearBuffering();
  }

  private clearBufferOverlayTimer(): void {
    // 遮罩延迟与看门狗同属一个守卫，统一由它收口
    this.guard.clearBuffering();
  }

  private syncAudioWithVideo(): void {
    if (!this.audioRenderer) {
      return;
    }
    let audioState: AudioRenderState = this.audioRenderer.getState();
    if (audioState === AudioRenderState.ERROR || audioState === AudioRenderState.RELEASED) {
      return;
    }
    if (this.isBuffering) {
      return;
    }

    try {
      let videoPosMs: number = this.getVideoPosition();

      if (this.isPlaying && audioState === AudioRenderState.PAUSED) {
        this.audioRenderer.play();
      } else if (!this.isPlaying && audioState === AudioRenderState.PLAYING) {
        this.audioRenderer.pause();
      }

      if (this.isPlaying && videoPosMs >= 0) {
        let elapsedSinceSeek: number = Date.now() - this.lastAudioSeekMs;
        // 两边倍率已经一致，只需要处理起播错位、seek 后错位和网络抖动
        if (elapsedSinceSeek > 800) {
          this.audioRenderer.syncPosition(videoPosMs);
        }
      }
    } catch (_e) { /* ignore */
    }
  }

  private onAudioSeek(): void {
    this.lastAudioSeekMs = Date.now();
  }

  /**
   * 执行单次进度上报（非异步，HTTP 请求做 fire-and-forget）
   *
   * @param force 忽略节流间隔（例如暂停时补一次），但仍受「永不记录历史记录」开关约束
   */
  private startReportTimer(): void {
    // 开了「永不记录历史记录」就一个定时器都不挂
    if (this.neverRecordHistory || AppStorage.get<boolean>('neverRecordHistory') === true) {
      this.reporter.stop();
      return;
    }
    this.reporter.start();
  }

  /** 设置页切换「永不记录历史记录」：正在播放时立刻生效 */
  private onNeverRecordChanged(): void {
    this.reporter.resetInFlight();
    if (this.neverRecordHistory) {
      this.reporter.stop();
      this.playerToast('已停止记录历史记录');
    } else {
      this.startReportTimer();
      this.playerToast('已恢复记录历史记录');
    }
  }

  private stopReportTimer(): void {
    this.reporter.stop();
  }

  private doReportProgress(force?: boolean): void {
    this.reporter.report(force === true);
  }

  private async loadDanmaku(): Promise<void> {
    try {
      const all: Array<DanmakuData> = await getDanmakuItems(this.cid);
      // 采样、固定弹幕保留、时间轴排序都在调度器里做
      this.danmakuScheduler.setData(all);
    } catch (_e) {
      this.danmakuScheduler.setData([]);
    }
  }

  private startDanmakuTimer(): void {
    this.stopDanmakuTimer();
    this.danmakuScheduler.reset();
    this.clearFixedDanmaku();
    // 200ms 一档，配合追赶式补发，避免弹幕比画面慢半拍
    this.danmakuTimer = setInterval(() => this.syncDanmaku(), 200);
  }

  /** 该滚的时候确认弹幕层在滚（缓冲 702 丢失、拖动后残留的暂停都在这里兜住） */
  private ensureBarrageRunning(): void {
    if (!this.danmakuEnabled || !this.isPlaying || this.isBuffering || this.isSeeking) {
      return;
    }
    this.barrageController.start();
  }

  private stopDanmakuTimer(): void {
    if (this.danmakuTimer !== undefined) {
      clearInterval(this.danmakuTimer);
      this.danmakuTimer = undefined;
    }
  }

  /** 清空顶部 / 底部固定弹幕 */
  private clearFixedDanmaku(): void {
    if (this.topDanmakuList.length > 0) {
      this.topDanmakuList = [];
    }
    if (this.bottomDanmakuList.length > 0) {
      this.bottomDanmakuList = [];
    }
  }

  /** 把一条弹幕放进顶部或底部的固定槽（时间轴以视频位置为基准） */
  private pushFixedDanmaku(text: string, top: boolean, posMs: number): void {
    const time: number = this.FIXED_DANMAKU_BASE_MS + Math.min(text.length, 20) * 60;
    const repeat: number = this.danmakuScheduler.repeatCount(text);
    // 同一句固定弹幕被刷了太多次（>20）时不再一条条往上堆，
    // 只留一行「内容 ×N」，后面同款的到来只负责续时长
    const collapse: boolean = repeat > this.FIXED_REPEAT_COLLAPSE;
    const cur: Array<FixedDanmaku> = top ? this.topDanmakuList : this.bottomDanmakuList;

    if (collapse) {
      for (let i: number = 0; i < cur.length; i++) {
        if (cur[i].text === text && cur[i].count === repeat) {
          const refreshed: Array<FixedDanmaku> = cur.slice();
          refreshed[i] = {
            key: cur[i].key,
            text: text,
            count: repeat,
            expireAt: posMs + time
          };
          this.assignFixedDanmaku(top, refreshed);
          return;
        }
      }
    }

    this.fixedDanmakuSeq++;
    const item: FixedDanmaku = {
      key: this.fixedDanmakuSeq,
      text: text,
      count: collapse ? repeat : 1,
      expireAt: posMs + time
    };
    const next: Array<FixedDanmaku> = cur.slice();
    next.push(item);
    // 顶部最多同屏 3 条、底部 2 条，超出淘汰最早的
    const cap: number = top ? 3 : 2;
    while (next.length > cap) {
      next.shift();
    }
    this.assignFixedDanmaku(top, next);
  }

  private assignFixedDanmaku(top: boolean, list: Array<FixedDanmaku>): void {
    if (top) {
      this.topDanmakuList = list;
    } else {
      this.bottomDanmakuList = list;
    }
  }

  /** 固定弹幕的显示文案：重复的合并成「内容 ×N」 */
  private fixedDanmakuLabel(d: FixedDanmaku): string {
    return d.count > 1 ? d.text + ' ×' + d.count : d.text;
  }

  /** 移除已经到时间的固定弹幕（posMs 为当前视频位置，暂停时不调用） */
  private pruneFixedDanmaku(posMs: number): void {
    if (this.topDanmakuList.length > 0) {
      const keptTop: Array<FixedDanmaku> = this.topDanmakuList.filter((d: FixedDanmaku) => d.expireAt > posMs);
      if (keptTop.length !== this.topDanmakuList.length) {
        this.topDanmakuList = keptTop;
      }
    }
    if (this.bottomDanmakuList.length > 0) {
      const keptBottom: Array<FixedDanmaku> =
        this.bottomDanmakuList.filter((d: FixedDanmaku) => d.expireAt > posMs);
      if (keptBottom.length !== this.bottomDanmakuList.length) {
        this.bottomDanmakuList = keptBottom;
      }
    }
  }

  /** 把弹幕索引对齐到指定播放位置（拖动进度后调用） */
  private alignDanmakuToPosition(posMs: number): void {
    this.clearFixedDanmaku();
    try {
      this.barrageController.clearInScreen();
    } catch (_e) { /* ignore */ }
    this.danmakuScheduler.alignTo(posMs);
  }

  private syncDanmaku(): void {
    if (!this.danmakuEnabled || this.danmakuScheduler.size() === 0) {
      return;
    }
    // 暂停 / 拖动进度时既不清理固定弹幕也不补发：
    // 固定弹幕的过期时刻挂在视频时间轴上，暂停期间会原样停在画面上
    if (!this.isPlaying || this.isSeeking) {
      return;
    }
    try {
      // 弹幕层可能因为缓冲 701 / 拖动被停掉，而 702 偶发丢失后就再也不关了。
      // 每档顺手确认一次「该滚的时候在滚」，避免弹幕从此定格 / 消失。
      this.ensureBarrageRunning();
      // 用视频时间轴对齐弹幕：既跟着画面走，又省掉每 200ms 一次读 AVPlayer 进度的 IPC
      let curMs: number = this.getVideoPosition();
      if (curMs <= 0) {
        curMs = this.getCurrentPosition();
      }
      if (curMs <= 0) {
        return;
      }
      this.pruneFixedDanmaku(curMs);
      const tick: DanmakuTickResult = this.danmakuScheduler.tick(curMs);
      if (tick.rewound) {
        // 回退（重播/回拖）：清屏后从 0 重新走
        this.clearFixedDanmaku();
        this.barrageController.clearInScreen();
      }
      for (let i: number = 0; i < tick.items.length; i++) {
        const data: DanmakuData = tick.items[i];
        if (data.type === 5) {
          this.pushFixedDanmaku(data.text, true, curMs);
        } else if (data.type === 4) {
          this.pushFixedDanmaku(data.text, false, curMs);
        } else {
          const bi: BarrageItem = createBarrageItem(data);
          this.barrageController.add(bi.text, bi.textColor[0], bi.speed);
        }
      }
    } catch (_e) { /* ignore */ }
  }

  private startPlay(): void {
    if (!this.videoUrl || !this.mContext) {
      this.errorMsg = '播放器初始化失败';
      return;
    }

    try {
      this.mIjkMediaPlayer.setDebug(isPlayerDebugEnabled());
      this.mIjkMediaPlayer.setContext(this.mContext, this.XCOMPONENT_ID);
      this.mIjkMediaPlayer.native_setup();

      applyDefaultPlayerOptions(this.mIjkMediaPlayer);

      this.mIjkMediaPlayer.setOnPreparedListener({
        onPrepared: () => {
          this.isBuffering = false;
          this.isReconnecting = false;
          this.hasPlaybackStarted = true;
          this.scheduleRetryReset();
          this.totalDuration = this.getDuration();
          if (this.savedPositionOnError > 0) {
            let pos: number = this.savedPositionOnError;
            this.savedPositionOnError = 0;
            this.resume(pos);
            if (this.isDashStream && this.audioUrl) {
              this.releaseAudio();
              this.audioInitStarted = false;
              this.startAudioRendering();
            }
          } else {
            this.resume();
          }
          this.barrageReady = true;
          this.startDanmakuTimer();
          this.startReportTimer();
        }
      } as OnPreparedListener);

      this.mIjkMediaPlayer.setOnErrorListener({
        onError: (what: number, extra: number) => {
          if (this.hasPlaybackStarted && this.retryCount < this.MAX_RETRY) {
            this.savedPositionOnError = this.getVideoPosition();
            this.retryCount++;
            this.isReconnecting = true;
            this.isBuffering = false;
            this.isPlaying = false;
            this.stopDanmakuTimer();
            this.clearRetryReset();
            this.releasePlayer();
            this.releaseAudio();
            let delay: number = 1500 + this.retryCount * 1000;
            setTimeout(() => {
              if (this.mContext !== undefined) {
                this.retryPlayWithFreshStream();
              }
            }, delay);
          } else {
            try {
              let pos: number = this.getVideoPosition();
              if (pos > 0) {
                this.savedPositionOnError = pos;
              }
            } catch (_e) { /* ignore */
            }
            this.errorMsg = '播放失败 (' + what + ',' + extra + ')';
            this.isPlaying = false;
            this.isReconnecting = false;
            this.stopDanmakuTimer();
            this.clearRetryReset();
            this.releaseAudio();
          }
        }
      } as OnErrorListener);

      this.mIjkMediaPlayer.setOnCompletionListener({
        onCompletion: () => {
          this.isPlaying = false;
          this.stopDanmakuTimer();
          this.pause();
        }
      } as OnCompletionListener);

      this.mIjkMediaPlayer.setOnVideoSizeChangedListener({
        onVideoSizeChanged: (width: number, height: number) => {
          if (width > 0 && height > 0) {
            this.videoWidth = width;
            this.videoHeight = height;
            this.calcBaseSize();
            this.calcBoundary();
          }
        }
      } as OnVideoSizeChangedListener);

      this.mIjkMediaPlayer.setOnSeekCompleteListener({
        onSeekComplete: () => {
          this.isSeekLoading = false;
          this.onAudioSeek();
          let pos = this.getVideoPosition();
          if (pos > 0 && this.isDashStream && this.audioRenderer) {
            this.audioRenderer.syncPosition(pos);
          }
          // 拖动后立刻把弹幕索引重新对齐到当前位置，避免从旧位置逐条追赶
          this.alignDanmakuToPosition(pos);
        }
      } as OnSeekCompleteListener);

      this.mIjkMediaPlayer.setOnBufferingUpdateListener({
        onBufferingUpdate: (_percent: number) => {
        }
      } as OnBufferingUpdateListener);

      this.mIjkMediaPlayer.setOnInfoListener({
        onInfo: (what: number, _extra: number) => {
          if (what === 701) {
            this.handleBufferingStart();
          } else if (what === 702) {
            this.handleBufferingEnd();
          }
        }
      } as OnInfoListener);

      this.mIjkMediaPlayer.setMessageListener(); //不加这行就会SIGSEGV！！！！别问我怎么知道的，Debug了一整天😇

      setupPlayerHeaders(this.mIjkMediaPlayer);
      this.mIjkMediaPlayer.setDataSource(this.videoUrl);

      this.isBuffering = true;
      this.mIjkMediaPlayer.prepareAsync();
    } catch (e) {
      this.errorMsg = '播放器初始化失败';
    }
  }

  // ===================================================================
  //  清理
  // ===================================================================

  private initMoreSheetState(): void {
    // 电池
    try {
      this.batteryLevel = batteryInfo.batterySOC;
    } catch (_e) {
      this.batteryLevel = -1;
    }
    // 亮度
    try {
      let uiContext = AppStorage.get<common.UIAbilityContext>('UiAbilityContext');
      if (uiContext) {
        window.getLastWindow(uiContext).then((win: window.Window) => {
          let val: number = win.getWindowProperties().brightness;
          if (val >= 0) {
            this.currentBrightness = val;
          }
        });
      }
    } catch (_e) {
      this.currentBrightness = 0.5;
    }
    // 音量
    try {
      let audioManager = harmoniousAudio.getAudioManager();
      audioManager.getVolume(harmoniousAudio.AudioVolumeType.MEDIA, (_err: Error, vol: number) => {
        this.currentVolume = vol / 15;
      });
    } catch (_e) {
      this.currentVolume = 0.8;
    }
  }

  // ===================================================================
  //  手势
  // ===================================================================

  private releaseAudio(): void {
    this.stopSyncTimer();
    this.audioRenderer?.release();
    this.audioRenderer = null;
    this.audioInitStarted = false;
  }

  private releasePlayer(): void {
    try {
      this.mIjkMediaPlayer?.stop();
      this.mIjkMediaPlayer?.release();
    } catch (_e) { /* ignore */
    }
  }

  private retryPlay(): void {
    this.resetPlayer();
    this.startPlay();
  }

  /**
   * 重连前刷新一次播放地址再重开。
   * B 站播放地址带有效期（deadline），CDN 节点也会抖动；沿用出错那次的旧地址重连
   * 大多仍然失败，表现就是一直卡在「正在重连」。这里先取一条新地址再重开。
   */
  private async retryPlayWithFreshStream(): Promise<void> {
    if (this.mContext === undefined) {
      return;
    }
    try {
      let result: DashPlayUrlResult = await this.fetchStream(this.qn);
      if (result.videoUrl) {
        this.videoUrl = result.videoUrl;
        this.audioUrl = result.audioUrl;
        this.isDashStream = result.isDash;
      }
    } catch (e) {
      console.warn('[Player] 重连时刷新播放地址失败，沿用旧地址: ' + String(e));
    }
    if (this.mContext === undefined) {
      return;
    }
    this.retryPlay();
  }

  /** 稳定播放 30s 后才清零重连计数，网络持续抖动时不会无限重连 */
  private scheduleRetryReset(): void {
    this.guard.scheduleStableReset();
  }

  private clearRetryReset(): void {
    this.guard.clearStable();
  }

  /** 重连次数用尽后的手动重试：重新取地址、重建播放器，并接着上次的进度播 */
  private async manualRetry(): Promise<void> {
    if (this.isLoading) {
      return;
    }
    this.retryCount = 0;
    this.errorMsg = '';
    this.isLoading = true;
    try {
      await this.fetchPlayUrl();
    } catch (e) {
      this.errorMsg = '重试失败: ' + String(e);
      this.isLoading = false;
    }
  }

  private resetPlayer(): void {
    this.releasePlayer();
    this.mIjkMediaPlayer = IjkMediaPlayer.getInstance();
  }

  private calcBaseSize(): void {
    if (this.containerWidth <= 0 || this.containerHeight <= 0) {
      return;
    }
    let videoRatio: number = this.videoWidth / this.videoHeight;
    let containerRatio: number = this.containerWidth / this.containerHeight;
    if (videoRatio > containerRatio) {
      this.baseWidth = this.containerWidth;
      this.baseHeight = this.containerWidth / videoRatio;
    } else {
      this.baseHeight = this.containerHeight;
      this.baseWidth = this.containerHeight * videoRatio;
    }
  }

  private calcBoundary(): void {
    let scaledW: number = this.baseWidth * this.curScale;
    let scaledH: number = this.baseHeight * this.curScale;
    this.maxOffsetX = scaledW > this.containerWidth ? (scaledW - this.containerWidth) / 2 : 0;
    this.minOffsetX = -this.maxOffsetX;
    this.maxOffsetY = scaledH > this.containerHeight ? (scaledH - this.containerHeight) / 2 : 0;
    this.minOffsetY = -this.maxOffsetY;
    this.updateVideoEdges();
  }

  /**
   * 重新计算「画面可见矩形」和上下黑边的位置。
   *
   * 画面始终居中并按 curScale 缩放、curOffset 平移，所以上下黑边的高度会随
   * 视频宽高比、缩放、拖动变化。固定弹幕（顶部/底部）只允许落在这两条黑边里，
   * 滚动弹幕则只允许在画面可见矩形内滚动，两者天然不会叠在一起。
   */
  private updateVideoEdges(): void {
    if (this.containerWidth <= 0 || this.containerHeight <= 0
      || this.baseWidth <= 0 || this.baseHeight <= 0) {
      return;
    }
    let scaledW: number = this.baseWidth * this.curScale;
    let scaledH: number = this.baseHeight * this.curScale;
    let rawLeft: number = (this.containerWidth - scaledW) / 2 + this.curOffsetX;
    let rawTop: number = (this.containerHeight - scaledH) / 2 + this.curOffsetY;
    let leftVis: number = Math.max(0, rawLeft);
    let topVis: number = Math.max(0, rawTop);
    let rightVis: number = Math.min(this.containerWidth, rawLeft + scaledW);
    let bottomVis: number = Math.min(this.containerHeight, rawTop + scaledH);
    this.videoTopEdge = topVis;
    this.videoBottomEdge = bottomVis;
    this.barrageLeft = leftVis;
    this.barrageTop = topVis;
    this.barrageAreaWidth = Math.max(0, rightVis - leftVis);
    this.barrageAreaHeight = Math.max(0, bottomVis - topVis);
  }

  /** 上方黑边高度 */
  private topBandHeight(): number {
    return Math.max(0, this.videoTopEdge);
  }

  /** 下方黑边高度 */
  private bottomBandHeight(): number {
    return Math.max(0, this.containerHeight - this.videoBottomEdge);
  }

  /** 顶部固定弹幕的 y：有黑边就贴黑边下沿（紧贴画面），没黑边就贴画面内侧 */
  private topDanmakuOffsetY(): number {
    if (this.topBandHeight() >= this.FIXED_DANMAKU_LINE) {
      return 0;
    }
    return this.videoTopEdge + 2;
  }

  /** 顶部固定弹幕容器高度 */
  private topDanmakuAreaHeight(): number {
    const band: number = this.topBandHeight();
    return band >= this.FIXED_DANMAKU_LINE ? band : this.FIXED_DANMAKU_LINE;
  }

  /** 底部固定弹幕的 y */
  private bottomDanmakuOffsetY(): number {
    const band: number = this.bottomBandHeight();
    if (band >= this.FIXED_DANMAKU_LINE) {
      return this.videoBottomEdge;
    }
    return Math.max(0, this.videoBottomEdge - this.FIXED_DANMAKU_LINE - 2);
  }

  /** 底部固定弹幕容器高度 */
  private bottomDanmakuAreaHeight(): number {
    const band: number = this.bottomBandHeight();
    return band >= this.FIXED_DANMAKU_LINE ? band : this.FIXED_DANMAKU_LINE;
  }

  /** 黑边里最多能并排几行固定弹幕 */
  private fixedDanmakuMaxLines(band: number): number {
    if (band < this.FIXED_DANMAKU_LINE) {
      return 1;
    }
    return Math.max(1, Math.floor(band / (this.FIXED_DANMAKU_LINE + 2)));
  }

  /** 真正参与显示的顶部弹幕：超出黑边容量的只保留最新的几条 */
  private visibleTopDanmaku(): Array<FixedDanmaku> {
    const max: number = this.fixedDanmakuMaxLines(this.topBandHeight());
    if (this.topDanmakuList.length <= max) {
      return this.topDanmakuList;
    }
    return this.topDanmakuList.slice(this.topDanmakuList.length - max);
  }

  /** 真正参与显示的底部弹幕 */
  private visibleBottomDanmaku(): Array<FixedDanmaku> {
    const max: number = this.fixedDanmakuMaxLines(this.bottomBandHeight());
    if (this.bottomDanmakuList.length <= max) {
      return this.bottomDanmakuList;
    }
    return this.bottomDanmakuList.slice(this.bottomDanmakuList.length - max);
  }

  /** 滚动弹幕层宽度（未测量时铺满，避免首帧 0 尺寸导致画布不初始化） */
  private barrageWidthValue(): string {
    if (this.barrageAreaWidth <= 0) {
      return '100%';
    }
    return this.barrageAreaWidth.toString() + 'vp';
  }

  private barrageHeightValue(): string {
    if (this.barrageAreaHeight <= 0) {
      return '100%';
    }
    return this.barrageAreaHeight.toString() + 'vp';
  }

  private restrictBoundary(): void {
    this.calcBoundary();
    this.curOffsetX = Math.max(this.minOffsetX, Math.min(this.maxOffsetX, this.curOffsetX));
    this.curOffsetY = Math.max(this.minOffsetY, Math.min(this.maxOffsetY, this.curOffsetY));
  }

  private onPinchStart(): void {
    this.saveScale = this.curScale;
    // 缩放过程中先让弹幕画布停手，别和整页重排抢帧
    this.barrageController.setSuppress(true);
  }

  private onPinchUpdate(event: GestureEvent): void {
    this.curScale = Math.max(this.MIN_SCALE, Math.min(this.MAX_SCALE, this.saveScale * event.scale));
  }

  private onPinchEnd(): void {
    // 缩放结束后黑边位置会变，重新算一次固定弹幕的落脚区域
    this.restrictBoundary();
    this.updateVideoEdges();
    this.barrageController.setSuppress(false);
  }

  private onDigitalCrownAction(event: CrownEvent): void {
    let delta: number = event.degree * 0.005;
    let newScale: number = Math.max(this.MIN_SCALE, Math.min(this.MAX_SCALE, this.curScale + delta));
    if (newScale === this.curScale) {
      return;
    }
    this.curScale = newScale;
    this.restrictBoundary();
    this.updateVideoEdges();
    try {
      vibrator.startVibration({
        type: 'time',
        duration: 15
      }, {
        id: 0,
        usage: 'touch'
      });
    } catch (_e) { /* ignore */
    }
  }

  private onPanStart(): void {
    this.saveOffsetX = this.curOffsetX;
    this.saveOffsetY = this.curOffsetY;
    this.pendingOffsetX = this.curOffsetX;
    this.pendingOffsetY = this.curOffsetY;
    this.barrageController.setSuppress(true);
  }

  private onPanUpdate(event: GestureEvent): void {
    // 手指事件比屏幕刷新快得多，每个事件都写一次 @State 会触发整页重建，
    // 拖动时反而卡顿、弹幕层还会被刷成一块空白。这里按 30ms 节流，松手时再补最后一帧。
    this.pendingOffsetX = this.saveOffsetX + event.offsetX;
    this.pendingOffsetY = this.saveOffsetY + event.offsetY;
    const now: number = Date.now();
    if (now - this.lastPanApplyMs < 30) {
      return;
    }
    this.lastPanApplyMs = now;
    this.curOffsetX = this.pendingOffsetX;
    this.curOffsetY = this.pendingOffsetY;
  }

  private onPanEnd(): void {
    this.curOffsetX = this.pendingOffsetX;
    this.curOffsetY = this.pendingOffsetY;
    this.restrictBoundary();
    this.barrageController.setSuppress(false);
  }

  private onDoubleTap(): void {
    if (this.curScale > 1.1) {
      // 缩放状态 → 回到原大小
      this.curScale = 1.0;
      this.curOffsetX = 0;
      this.curOffsetY = 0;
      this.calcBoundary();
      this.updateVideoEdges();
    } else {
      // 未缩放状态 → 暂停/继续
      this.togglePlayPause();
    }
  }

  // ===================================================================
  //  更多面板（半模态）
  // ===================================================================

}
