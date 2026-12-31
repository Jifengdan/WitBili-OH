/**
 * 播放兜底守卫：缓冲看门狗 + 遮罩延迟 + 重连计数复位
 *
 * 只管理定时器与判定，不持有任何 UI 状态：
 * 遮罩显隐、是否已恢复、是否清零重连计数，都通过回调交还页面。
 */
export class PlaybackGuard {
  private watchdogId: number | undefined = undefined;
  private overlayId: number | undefined = undefined;
  private stableId: number | undefined = undefined;
  private bufferStartPos: number = 0;

  /** 遮罩延迟显示：轻抖 500ms 内不弹「加载中」 */
  private readonly overlayDelayMs: number = 500;
  /** 看门狗首查间隔：够久才判定是真缓冲 */
  private readonly watchdogMs: number = 8000;
  /** 稳定播放多久后清零重连计数 */
  private readonly stableMs: number = 30000;

  private getPosition: (() => number) | null = null;
  private isPlayingFn: (() => boolean) | null = null;
  private isSeekingFn: (() => boolean) | null = null;
  private isBufferingFn: (() => boolean) | null = null;
  private onOverlay: ((show: boolean) => void) | null = null;
  private onRecovered: (() => void) | null = null;
  private onStable: (() => void) | null = null;

  configure(
    getPosition: () => number,
    isPlaying: () => boolean,
    isSeeking: () => boolean,
    isBuffering: () => boolean,
    onOverlay: (show: boolean) => void,
    onRecovered: () => void,
    onStable: () => void
  ): void {
    this.getPosition = getPosition;
    this.isPlayingFn = isPlaying;
    this.isSeekingFn = isSeeking;
    this.isBufferingFn = isBuffering;
    this.onOverlay = onOverlay;
    this.onRecovered = onRecovered;
    this.onStable = onStable;
  }

  /** 701 进入缓冲：记录起点，挂遮罩延迟与看门狗 */
  beginBuffering(): void {
    if (this.getPosition !== null) {
      this.bufferStartPos = this.getPosition();
    }
    this.clearOverlayTimer();
    this.overlayId = setTimeout(() => {
      this.overlayId = undefined;
      if (this.isBufferingFn !== null && this.isBufferingFn() && this.onOverlay !== null) {
        this.onOverlay(true);
      }
    }, this.overlayDelayMs);
    this.startWatchdog();
  }

  /** 702 或判定恢复：只收定时器与遮罩，业务动作由页面做 */
  endBuffering(): void {
    this.clearWatchdog();
    this.clearOverlayTimer();
    if (this.onOverlay !== null) {
      this.onOverlay(false);
    }
  }

  clearAll(): void {
    this.clearBuffering();
    this.clearStable();
  }

  /** 只收缓冲相关的两个定时器（拖动进度时用，不影响重连计数复位） */
  clearBuffering(): void {
    this.clearWatchdog();
    this.clearOverlayTimer();
  }

  /** 稳定播放一段时间后才清零重连计数，网络持续抖动时不会无限重连 */
  scheduleStableReset(): void {
    this.clearStable();
    this.stableId = setTimeout(() => {
      this.stableId = undefined;
      if (this.onStable !== null) {
        this.onStable();
      }
    }, this.stableMs);
  }

  clearStable(): void {
    if (this.stableId !== undefined) {
      clearTimeout(this.stableId);
      this.stableId = undefined;
    }
  }

  /**
   * 缓冲看门狗：ijk 的 702（缓冲结束）在网络抖动 / 拖动后会偶发丢失，
   * 一旦丢失「加载中」遮罩就一直挂着。这里用视频时间轴兜底：
   * 只要画面位置还在往前走，就说明早就恢复了。
   */
  private startWatchdog(): void {
    this.clearWatchdog();
    this.watchdogId = setTimeout(() => {
      this.watchdogId = undefined;
      if (this.isBufferingFn === null || !this.isBufferingFn()) {
        return;
      }
      if (this.isSeekingFn !== null && this.isSeekingFn()) {
        return;
      }
      if (this.isPlayingFn === null || !this.isPlayingFn()) {
        return;
      }
      const pos: number = this.getPosition === null ? 0 : this.getPosition();
      if (pos > this.bufferStartPos + 300) {
        console.info('[PlaybackGuard] 702 丢失，看门狗判定已恢复 pos=' + pos);
        if (this.onRecovered !== null) {
          this.onRecovered();
        }
        return;
      }
      // 位置确实没动，判定是真缓冲，保留遮罩（但再给一次复查机会）
      this.bufferStartPos = pos;
      this.startWatchdog();
    }, this.watchdogMs);
  }

  private clearWatchdog(): void {
    if (this.watchdogId !== undefined) {
      clearTimeout(this.watchdogId);
      this.watchdogId = undefined;
    }
  }

  private clearOverlayTimer(): void {
    if (this.overlayId !== undefined) {
      clearTimeout(this.overlayId);
      this.overlayId = undefined;
    }
  }
}
