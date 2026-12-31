/**
 * 滚动弹幕（自绘 Canvas 版）
 *
 * 原来的三方库 @esky/barrage 用 Canvas 画字时只调 fillText，没有描边能力，
 * 在亮背景（番剧片头、白底画面）上白字完全看不清。
 * 这里换成自己画：先 strokeText 描一圈细黑边，再 fillText 填白，
 * 和置顶/置底弹幕的黑边视觉保持一致。
 */

/** 一条正在滚动的弹幕 */
class RollItem {
  key: number = 0;
  text: string = '';
  color: string = '#FFFFFF';
  /** 当前左边界（vp） */
  x: number = 0;
  /** 所在轨道 */
  lane: number = 0;
  /** 文字宽度（vp） */
  width: number = 0;
  /** 自己的滚动速度（vp/秒） */
  speed: number = 60;

  constructor(key: number, text: string, color: string, speed: number) {
    this.key = key;
    this.text = text;
    this.color = color;
    this.speed = speed;
  }
}

/**
 * 滚动弹幕控制器：页面只管往里塞文字，具体排队、分轨、绘制都在组件里。
 * 用回调而不是直接引用组件，避免 ArkTS 里 struct 不能被当成普通类型持有。
 */
export class DanmakuRollController {
  /** 组件挂载后注入 */
  onAdd: (text: string, color: string, speed: number) => void = () => { };
  onSetRunning: (running: boolean) => void = () => { };
  onClear: () => void = () => { };
  onSetSuppress: (suppress: boolean) => void = () => { };

  add(text: string, color: string, speed: number): void {
    this.onAdd(text, color, speed);
  }

  start(): void {
    this.onSetRunning(true);
  }

  pause(): void {
    this.onSetRunning(false);
  }

  clearInScreen(): void {
    this.onClear();
  }

  /**
   * 画面临时停手（拖动 / 缩放画面期间用）
   *
   * 手势过程中每帧都在重排整页，这时候还让 Canvas 抢占绘制，
   * 会出现「弹幕区域变成一块空白矩形」「弹幕突然都不见了」的观感。
   * 停手期间不移动也不重绘，松手后恢复，弹幕原地继续滚。
   */
  setSuppress(suppress: boolean): void {
    this.onSetSuppress(suppress);
  }
}

@Component
export struct RollingDanmaku {
  controller: DanmakuRollController = new DanmakuRollController();
  /** 点击某条弹幕时的回调（带文字） */
  onBarrageTap: (text: string) => void = () => { };

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private items: Array<RollItem> = [];
  /** 每条轨道上最后一颗弹幕的右边界，用来判断轨道是否还能塞新的 */
  private laneEnd: Array<number> = [];
  private canvasW: number = 0;
  private canvasH: number = 0;
  private running: boolean = false;
  private timerId: number = -1;
  private lastTickMs: number = 0;
  private seq: number = 0;
  /** 画面是否需要重绘：没有弹幕、也没清过场时不再空跑 clearRect */
  private dirty: boolean = true;
  /** 手势进行中：停手不画，避免和整页重排抢帧、也避免留下空白矩形 */
  private suppressed: boolean = false;
  /** 50ms 一档（20fps）：弹幕匀速横移，20fps 观感几乎看不出差别，但比 25fps 少两成绘制开销 */
  private readonly TICK_MS: number = 50;
  private readonly FONT_SIZE: number = 11;
  private readonly LANE_GAP: number = 10;
  private readonly MAX_LANES: number = 6;

  aboutToAppear(): void {
    this.controller.onAdd = (text: string, color: string, speed: number): void => {
      this.pushItem(text, color, speed);
    };
    this.controller.onSetRunning = (r: boolean): void => {
      // 已经在滚就别重复起一遍：上层的兜底会每档调一次 start()，
      // 每次重置时钟、置脏都会多画一帧
      if (r && this.running) {
        return;
      }
      this.running = r;
      this.lastTickMs = Date.now();
      this.dirty = true;
      this.ensureTimer();
    };
    this.controller.onClear = (): void => {
      this.items = [];
      this.laneEnd = [];
      this.dirty = true;
      this.draw();
      this.dirty = false;
    };
    this.controller.onSetSuppress = (suppress: boolean): void => {
      if (suppress === this.suppressed) {
        return;
      }
      this.suppressed = suppress;
      if (!suppress) {
        // 松手后时钟重新起步，并把这一帧补上，避免恢复瞬间弹幕原地停住
        this.lastTickMs = Date.now();
        this.dirty = true;
      }
    };
    this.startTimer();
  }

  aboutToDisappear(): void {
    this.stopTimer();
    this.controller.onAdd = (): void => { };
    this.controller.onSetRunning = (): void => { };
    this.controller.onClear = (): void => { };
    this.controller.onSetSuppress = (): void => { };
  }

  private startTimer(): void {
    this.stopTimer();
    this.lastTickMs = Date.now();
    this.timerId = setInterval(() => {
      this.tick();
    }, this.TICK_MS);
  }

  private stopTimer(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private ensureTimer(): void {
    if (this.timerId === -1) {
      this.startTimer();
    }
  }

  private laneHeight(): number {
    return this.FONT_SIZE + 6;
  }

  private laneCount(): number {
    if (this.canvasH <= 0) {
      return 1;
    }
    let n: number = Math.floor(this.canvasH / this.laneHeight());
    if (n < 1) {
      n = 1;
    }
    if (n > this.MAX_LANES) {
      n = this.MAX_LANES;
    }
    return n;
  }

  private pushItem(text: string, color: string, speedFactor: number): void {
    if (text === '' || this.canvasW <= 0) {
      return;
    }
    // 暂停 / 手势停手期间不入队：这些弹幕停在右边界外面看不见，
    // 却会把轨道占满，恢复后新弹幕全被挡掉，看起来就是「弹幕没了」
    if (!this.running || this.suppressed) {
      return;
    }
    if (this.laneEnd.length !== this.laneCount()) {
      this.laneEnd = new Array<number>();
      for (let i: number = 0; i < this.laneCount(); i++) {
        this.laneEnd.push(0);
      }
    }
    this.seq++;
    const item: RollItem = new RollItem(this.seq, text, color, 0);
    this.applyFont();
    let w: number = 0;
    try {
      w = this.ctx.measureText(text).width;
    } catch (_e) {
      w = text.length * this.FONT_SIZE;
    }
    item.width = w;
    // 速度：长句略慢一点，短句略快，基数来自弹幕自带的 speed 字段
    const base: number = 46 + speedFactor * 10;
    item.speed = base;

    // 找一条「尾巴已经离开右边界」的轨道
    let lane: number = -1;
    for (let i: number = 0; i < this.laneCount(); i++) {
      if (this.laneEnd[i] <= this.canvasW - this.LANE_GAP) {
        lane = i;
        break;
      }
    }
    if (lane === -1) {
      // 没位置就丢掉，宁可少一条也不要糊成一团
      return;
    }
    item.lane = lane;
    item.x = this.canvasW;
    this.laneEnd[lane] = this.canvasW + w;
    this.items.push(item);
    this.dirty = true;
    if (this.items.length > 40) {
      this.items.splice(0, this.items.length - 40);
    }
  }

  private applyFont(): void {
    try {
      this.ctx.font = this.FONT_SIZE.toString() + 'vp sans-serif';
    } catch (_e) { /* ignore */ }
  }

  private tick(): void {
    // 手势期间彻底停手：不移动、不重绘
    if (this.suppressed) {
      return;
    }
    const now: number = Date.now();
    let dt: number = (now - this.lastTickMs) / 1000;
    this.lastTickMs = now;
    if (dt <= 0 || dt > 1) {
      dt = this.TICK_MS / 1000;
    }
    if (this.running && this.items.length > 0) {
      if (this.laneEnd.length !== this.laneCount()) {
        this.laneEnd = new Array<number>();
        for (let i: number = 0; i < this.laneCount(); i++) {
          this.laneEnd.push(0);
        }
      }
      for (let i: number = 0; i < this.items.length; i++) {
        this.items[i].x = this.items[i].x - this.items[i].speed * dt;
        this.laneEnd[this.items[i].lane] = this.items[i].x + this.items[i].width;
      }
      let idx: number = 0;
      while (idx < this.items.length) {
        if (this.items[idx].x + this.items[idx].width < -8) {
          this.items.splice(idx, 1);
          continue;
        }
        idx++;
      }
      this.dirty = true;
    }
    // 屏幕上没弹幕就什么都不画：空转的 clearRect 也会占 GPU/CPU
    if (this.dirty && this.canvasW > 0 && this.canvasH > 0) {
      this.draw();
      this.dirty = false;
    }
  }

  private draw(): void {
    if (this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    try {
      this.ctx.clearRect(0, 0, this.canvasW, this.canvasH);
      if (this.items.length === 0) {
        return;
      }
      this.applyFont();
      this.ctx.textBaseline = 'top';
      this.ctx.lineJoin = 'round';
      // 描边样式所有弹幕都一样，整帧设一次就够，不要在循环里重复赋值
      this.ctx.lineWidth = 2;
      this.ctx.strokeStyle = '#000000';
      let lastColor: string = '';
      for (let i: number = 0; i < this.items.length; i++) {
        const it: RollItem = this.items[i];
        const y: number = it.lane * this.laneHeight() + 3;
        // 描边：细黑边（线宽 2，可见边约 1px），圆角连接，避免细横竖笔画出现毛刺
        this.ctx.strokeText(it.text, it.x, y);
        if (it.color !== lastColor) {
          this.ctx.fillStyle = it.color;
          lastColor = it.color;
        }
        this.ctx.fillText(it.text, it.x, y);
      }
    } catch (_e) { /* ignore */ }
  }

  private hitTest(x: number, y: number): string {
    const lane: number = Math.floor((y - 3) / this.laneHeight());
    for (let i: number = 0; i < this.items.length; i++) {
      const it: RollItem = this.items[i];
      if (it.lane !== lane) {
        continue;
      }
      if (x >= it.x && x <= it.x + it.width) {
        return it.text;
      }
    }
    return '';
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
      .onReady(() => {
        this.canvasW = this.ctx.width;
        this.canvasH = this.ctx.height;
        this.draw();
        this.dirty = false;
      })
      .onAreaChange(() => {
        this.canvasW = this.ctx.width;
        this.canvasH = this.ctx.height;
        this.dirty = true;
      })
      .onTouch((event: TouchEvent) => {
        if (event.touches.length === 0) {
          return;
        }
        const t: TouchObject = event.touches[0];
        if (event.type === TouchType.Down) {
          const text: string = this.hitTest(t.x, t.y);
          if (text !== '') {
            this.onBarrageTap(text);
          }
        }
      })
  }
}
