/**
 * 滚动弹幕（自绘 Canvas 版）
 *
 * 原来的三方库 @esky/barrage 用 Canvas 画字时只调 fillText，没有描边能力，
 * 在亮背景（番剧片头、白底画面）上白字完全看不清。
 * 这里换成自己画：先 strokeText 描一圈黑边，再 fillText 填白，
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
  private readonly FONT_SIZE: number = 11;
  private readonly LANE_GAP: number = 10;
  private readonly MAX_LANES: number = 6;

  aboutToAppear(): void {
    this.controller.onAdd = (text: string, color: string, speed: number): void => {
      this.pushItem(text, color, speed);
    };
    this.controller.onSetRunning = (r: boolean): void => {
      this.running = r;
      this.lastTickMs = Date.now();
      this.ensureTimer();
    };
    this.controller.onClear = (): void => {
      this.items = [];
      this.laneEnd = [];
      this.draw();
    };
    this.startTimer();
  }

  aboutToDisappear(): void {
    this.stopTimer();
    this.controller.onAdd = (): void => { };
    this.controller.onSetRunning = (): void => { };
    this.controller.onClear = (): void => { };
  }

  private startTimer(): void {
    this.stopTimer();
    this.lastTickMs = Date.now();
    this.timerId = setInterval(() => {
      this.tick();
    }, 40);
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
    // 速度：长句略慢一点，短句略快，基数来自页面（倍速影响时也在页面里算）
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
    const now: number = Date.now();
    let dt: number = (now - this.lastTickMs) / 1000;
    this.lastTickMs = now;
    if (dt <= 0 || dt > 1) {
      dt = 0.04;
    }
    if (this.running) {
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
    }
    this.draw();
  }

  private draw(): void {
    if (this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    try {
      this.ctx.clearRect(0, 0, this.canvasW, this.canvasH);
      this.applyFont();
      this.ctx.textBaseline = 'top';
      this.ctx.lineJoin = 'round';
      for (let i: number = 0; i < this.items.length; i++) {
        const it: RollItem = this.items[i];
        const y: number = it.lane * this.laneHeight() + 3;
        // 描边：宽度 3 的黑边，圆角连接，避免细横竖笔画出现毛刺
        this.ctx.lineWidth = 3;
        this.ctx.strokeStyle = '#000000';
        this.ctx.strokeText(it.text, it.x, y);
        this.ctx.fillStyle = it.color;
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
      })
      .onAreaChange(() => {
        this.canvasW = this.ctx.width;
        this.canvasH = this.ctx.height;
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
