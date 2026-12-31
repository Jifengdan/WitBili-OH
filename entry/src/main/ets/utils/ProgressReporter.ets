/**
 * 播放进度上报（历史记录）
 *
 * 只负责节流、去重与定时器，不关心业务怎么取视频信息：
 * 该不该发、发多少秒、怎么发，都由页面通过回调注入。
 */
export class ProgressReporter {
  private timerId: number | undefined = undefined;
  private lastAt: number = 0;
  private inFlight: boolean = false;
  /** 两次上报的最小间隔：60s，网络差时频繁上报会和播放流抢带宽 */
  private readonly intervalMs: number = 60000;

  private shouldSend: (() => boolean) | null = null;
  private positionMs: (() => number) | null = null;
  private sender: ((progressSec: number) => Promise<void>) | null = null;

  configure(
    shouldSend: () => boolean,
    positionMs: () => number,
    sender: (progressSec: number) => Promise<void>
  ): void {
    this.shouldSend = shouldSend;
    this.positionMs = positionMs;
    this.sender = sender;
  }

  /** 启动定时上报（页面已确认「永不记录历史」未开启时再调） */
  start(): void {
    this.stop();
    this.timerId = setInterval(() => this.report(false), this.intervalMs);
  }

  stop(): void {
    if (this.timerId !== undefined) {
      clearInterval(this.timerId);
      this.timerId = undefined;
    }
  }

  /** 设置页切换开关时用：清掉在途标记，避免开关来回切后一直不发 */
  resetInFlight(): void {
    this.inFlight = false;
  }

  /**
   * 执行一次上报（fire-and-forget）
   *
   * @param force 忽略节流间隔（例如暂停时补一次）
   */
  report(force: boolean): void {
    if (this.shouldSend === null || this.positionMs === null || this.sender === null) {
      return;
    }
    if (!this.shouldSend()) {
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastAt < this.intervalMs) {
      return;
    }
    if (this.inFlight) {
      return;
    }
    const ms: number = this.positionMs();
    if (ms <= 0) {
      return;
    }
    this.lastAt = now;
    this.inFlight = true;
    this.sender(Math.floor(ms / 1000)).then(() => {
      this.inFlight = false;
    }).catch(() => {
      this.inFlight = false;
    });
  }
}
