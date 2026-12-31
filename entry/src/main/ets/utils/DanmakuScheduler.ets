import { DanmakuData } from '../api/DanmakuApi';

/**
 * 一档弹幕的调度结果
 */
export class DanmakuTickResult {
  /** 本次是否发生了回拖（需要清屏重新对齐） */
  rewound: boolean = false;
  /** 本次要补发的弹幕，按时间升序 */
  items: Array<DanmakuData> = [];
}

/**
 * 弹幕时间轴调度
 *
 * 只负责「哪条弹幕该在什么时候出现」：采样、索引推进、落后丢弃、回拖重新对齐。
 * 不碰任何 UI 状态，渲染与固定弹幕的落位由播放页自己决定。
 */
export class DanmakuScheduler {
  private data: Array<DanmakuData> = [];
  private index: number = 0;
  private lastSec: number = 0;
  /** 置顶 / 置底弹幕里每句话一共被发了多少次（用全量数据统计，不受抽样影响） */
  private fixedRepeats: Map<string, number> = new Map<string, number>();
  /** 落后当前播放位置多少秒以上的弹幕直接丢弃，避免积压导致"慢半拍" */
  private readonly MAX_LAG_SEC: number = 2.0;
  /** 单档最多补发条数，防止卡顿后一次性倾泻 */
  private readonly MAX_PER_SYNC: number = 12;
  /** 超过这个量就抽样，控制内存与调度开销 */
  private readonly SAMPLE_LIMIT: number = 3000;

  /** 装入原始弹幕：超过上限做抽样，但置顶 / 置底固定弹幕一条不丢 */
  setData(all: Array<DanmakuData>): void {
    // 重复次数据先用全量统计：抽样之后条数会变少，算出来就不是真实重复数了
    this.fixedRepeats.clear();
    for (let i: number = 0; i < all.length; i++) {
      const d: DanmakuData = all[i];
      if (d.type !== 4 && d.type !== 5) {
        continue;
      }
      const c: number | undefined = this.fixedRepeats.get(d.text);
      this.fixedRepeats.set(d.text, c === undefined ? 1 : c + 1);
    }
    if (all.length > this.SAMPLE_LIMIT) {
      let step: number = Math.floor(all.length / this.SAMPLE_LIMIT);
      if (step < 1) {
        step = 1;
      }
      const sampled: Array<DanmakuData> = [];
      for (let i: number = 0; i < all.length; i += step) {
        sampled.push(all[i]);
      }
      for (let i: number = 0; i < all.length; i++) {
        const d: DanmakuData = all[i];
        if (d.type === 4 || d.type === 5) {
          sampled.push(d);
        }
      }
      sampled.sort((a: DanmakuData, b: DanmakuData) => a.time - b.time);
      this.data = sampled;
    } else {
      this.data = all;
    }
    this.index = 0;
    this.lastSec = 0;
  }

  size(): number {
    return this.data.length;
  }

  /** 这句话作为置顶 / 置底弹幕一共出现了多少次（没出现返回 0） */
  repeatCount(text: string): number {
    const c: number | undefined = this.fixedRepeats.get(text);
    return c === undefined ? 0 : c;
  }

  /**
   * 按文本回查最近的一条弹幕出现在第几秒（点击弹幕定位用）
   *
   * @param nearSec 当前播放位置（秒），用来挑离得最近的那一条
   * @param maxDiffSec 距离超过这个值就不认，返回 -1
   */
  findNearest(text: string, nearSec: number, maxDiffSec: number): number {
    let bestTime: number = -1;
    let bestDiff: number = Number.MAX_VALUE;
    for (let i: number = 0; i < this.data.length; i++) {
      const d: DanmakuData = this.data[i];
      if (d.text !== text) {
        continue;
      }
      const diff: number = Math.abs(d.time - nearSec);
      if (diff < bestDiff) {
        bestDiff = diff;
        bestTime = d.time;
      }
    }
    if (bestTime >= 0 && bestDiff <= maxDiffSec) {
      return bestTime;
    }
    return -1;
  }

  /** 从 0 开始重新走一遍 */
  reset(): void {
    this.index = 0;
    this.lastSec = 0;
  }

  /** 拖动进度后把索引二分对齐到该位置 */
  alignTo(posMs: number): void {
    if (posMs <= 0 || this.data.length === 0) {
      this.index = 0;
      this.lastSec = 0;
      return;
    }
    const targetSec: number = posMs / 1000;
    let low: number = 0;
    let high: number = this.data.length - 1;
    let found: number = this.data.length;
    while (low <= high) {
      const mid: number = Math.floor((low + high) / 2);
      if (this.data[mid].time >= targetSec) {
        found = mid;
        high = mid - 1;
      } else {
        low = mid + 1;
      }
    }
    this.index = found;
    this.lastSec = targetSec;
  }

  /** 每档取一次：返回该补发的弹幕，以及是否发生回拖 */
  tick(curMs: number): DanmakuTickResult {
    const result: DanmakuTickResult = new DanmakuTickResult();
    if (this.data.length === 0 || curMs <= 0) {
      return result;
    }
    const curSec: number = curMs / 1000;
    if (curSec < this.lastSec) {
      // 回退（重播 / 回拖）：索引重置，交给页面清屏
      result.rewound = true;
      this.index = 0;
    }
    this.lastSec = curSec;
    let added: number = 0;
    while (this.index < this.data.length && added < this.MAX_PER_SYNC) {
      const data: DanmakuData = this.data[this.index];
      if (data.time > curSec + 0.2) {
        break;
      }
      this.index++;
      if (data.time < curSec - this.MAX_LAG_SEC) {
        continue;
      }
      result.items.push(data);
      added++;
    }
    return result;
  }
}
