/**
 * 新手引导（可上手版）
 *
 * 入口：设置页最底部「新手引导」。
 * 形态：单页渲染 + 上/下页按钮（不用 Swiper，避免多页叠在同一屏上互相覆盖）。
 * 每页配一个「试一试」按钮：
 *   - 视频 / 弹幕 / 评论：直接打开指定的演示视频（0o0 社区宣传片，20 秒）
 *   - 番剧 / 推荐 / 缓存 / 菜单：直接跳到对应页面
 * 目的是让用户边看边动手，入口常驻，随时可以回来重学。
 */

import { bgImageByKey, BG_DEFAULT_KEY, fgOnBg, fgSubOnBg } from '../utils/BgUtil';
import { VideoCard } from '../model/ContentCard';

/** 演示视频：0o0 社区宣传片（20 秒，足够试完手势与弹幕） */
const DEMO_BVID: string = 'BV1R8CczXEzq';
const DEMO_AID: number = 117749749646279;
const DEMO_CID: number = 44276975074;
const DEMO_TITLE: string = '【鸿蒙/安卓】0o0社区，下一代独立智能穿戴社区';
const DEMO_UP: string = '0o0社区';
const DEMO_COVER: string = 'https://i2.hdslb.com/bfs/archive/a9a104b7e897c5a85d0eff6f4945da51a330658e.jpg';

interface GuideSlide {
  no: string;
  title: string;
  desc: string;
  points: string[];
  actionLabel: string;
  action: string;
  demo: boolean;
}

@Component
export struct GuidePage {
  @StorageProp('customBgKey') customBgKey: string = BG_DEFAULT_KEY;
  @Consume('pageStack') pageStack: NavPathStack;
  @State index: number = 0;
  @State doneList: string[] = [];

  private slides: GuideSlide[] = [
    {
      no: '01',
      title: '推荐流与搜索',
      desc: '打开应用就是这一页，上下滑动浏览',
      points: [
        '下拉刷新，滑到底自动加载更多',
        '搜索支持视频、用户、番剧三类结果',
        '点视频卡片进详情页，再点播放进播放页',
        '点页面顶部标题，随时打开侧边菜单'
      ],
      actionLabel: '去推荐页试试',
      action: 'rcmd',
      demo: false
    },
    {
      no: '02',
      title: '热门',
      desc: '不想刷推荐时，直接看全站热榜',
      points: [
        '菜单进「热门」，按综合热度排，不掺推荐算法',
        '滑到底自动加载下一页，下拉可刷新',
        '点卡片进详情页，和推荐页一样能播放、缓存',
        '不需要登录也能看'
      ],
      actionLabel: '打开热门页',
      action: 'popular',
      demo: false
    },
    {
      no: '03',
      title: '视频播放',
      desc: '用演示视频把手势一个个试出来',
      points: [
        '点画面暂停 / 继续，双击画面切换填充',
        '双指捏合缩放画面，滑动平移构图',
        '顶部清晰度可切 1080P / 720P / 480P',
        '底部可调音量与亮度，右上角「更多」打开面板'
      ],
      actionLabel: '播放演示视频',
      action: 'play',
      demo: true
    },
    {
      no: '04',
      title: '弹幕',
      desc: '弹幕分三层，不会互相压住',
      points: [
        '播放页右下角按钮开关弹幕',
        '点一条弹幕，会跳到它出现的时间点',
        '置顶弹幕只在上方黑边、置底只在下方黑边',
        '中间画面留给滚动弹幕，画面更干净'
      ],
      actionLabel: '看演示视频的弹幕',
      action: 'danmaku',
      demo: true
    },
    {
      no: '05',
      title: '视频缓存',
      desc: '普通视频和番剧都能缓存到手表',
      points: [
        '详情页「播放视频」下方就是「缓存到手表」',
        '按当前选的清晰度缓存，进度会显示百分比',
        '菜单进「缓存」查看清单，可取消或删除',
        '缓存条目点一下就用本地文件播放，断网也能看'
      ],
      actionLabel: '打开我的缓存',
      action: 'cache',
      demo: false
    },
    {
      no: '06',
      title: '番剧',
      desc: '不会点进去就直接开播，先看详情再决定',
      points: [
        '菜单进「番剧」，按时间表与热门浏览',
        '点番剧进详情，点某一集进单集详情页',
        '单集页可挑清晰度，再选择播放或缓存',
        '无大会员或单集权限时显示锁定，不绕限制'
      ],
      actionLabel: '打开番剧页',
      action: 'bangumi',
      demo: false
    },
    {
      no: '07',
      title: '评论与互动',
      desc: '用演示视频走一遍评论、三连',
      points: [
        '视频详情页左滑看评论，可回复楼主',
        '评论页右滑切到相关视频推荐，可接着看下一个',
        '点某条评论的「回复」就回复这一条',
        '输入框会提示正在回复谁，可一键取消',
        '点赞、投币、收藏都在视频操作区'
      ],
      actionLabel: '打开演示视频详情',
      action: 'comment',
      demo: true
    },
    {
      no: '08',
      title: '菜单与账号',
      desc: '所有一级页面都在侧边菜单里',
      points: [
        '点页面顶部标题打开菜单，左上角即可收起',
        '一级页：推荐、热门、番剧、动态、搜索、我的、缓存',
        '「我的」里可扫码或验证码登录、查看历史',
        '登录后同样在「我的」里可以退出登录'
      ],
      actionLabel: '打开侧边菜单',
      action: 'menu',
      demo: false
    },
    {
      no: '09',
      title: '设置与外观',
      desc: '按你的手表和网络情况调一遍',
      points: [
        '屏幕形状：自动 / 圆形 / 方形',
        '背景主题：多种颜色，默认原版深色',
        '始终 720P、始终开启弹幕、永不记录历史',
        '「关于」可看版本与分发说明，本页可随时回来'
      ],
      actionLabel: '回到设置页试试',
      action: 'settings',
      demo: false
    }
  ];

  private currentSlide(): GuideSlide {
    const i: number = this.index >= 0 && this.index < this.slides.length ? this.index : 0;
    return this.slides[i];
  }

  private isLast(): boolean {
    return this.index >= this.slides.length - 1;
  }

  private hasDone(no: string): boolean {
    return this.doneList.indexOf(no) >= 0;
  }

  private markDone(no: string): void {
    if (!this.hasDone(no)) {
      this.doneList = this.doneList.concat(no);
    }
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2000 });
    } catch (e) {
      console.warn('[GuidePage] Toast 失败:', String(e));
    }
  }

  private slideScroller: Scroller = new Scroller();

  private goPrev(): void {
    if (this.index > 0) {
      this.index = this.index - 1;
      this.slideScroller.scrollEdge(Edge.Top);
    }
  }

  private goNext(): void {
    if (!this.isLast()) {
      this.index = this.index + 1;
      this.slideScroller.scrollEdge(Edge.Top);
      return;
    }
    this.toast('引导看完了，随时可在设置里重学');
    this.close();
  }

  private close(): void {
    if (this.pageStack.size() > 1) {
      this.pageStack.pop();
    }
  }

  /** 一级页切换：与侧边菜单同一套做法，避免把一级页压成二级页后没有返回入口 */
  private goFirstLevel(name: string): void {
    if (this.pageStack.size() <= 1) {
      return;
    }
    this.pageStack.popToIndex(0);
    const baseName: string = this.pageStack.getAllPathName()[0] || '';
    if (baseName === name) {
      return;
    }
    this.pageStack.replacePath({ name: name }, false);
  }

  private demoCard(): VideoCard {
    return new VideoCard(DEMO_TITLE, DEMO_UP, '', DEMO_COVER, DEMO_AID, DEMO_BVID);
  }

  private openDemoPlayer(hint: string): void {
    const param: Record<string, Object> = {
      'videoCard': this.demoCard(),
      'cid': DEMO_CID,
      'source': 'video',
      'qn': 64
    };
    this.toast(hint);
    this.pageStack.pushPath({ name: 'VideoPlayer', param: param });
  }

  private openDemoDetail(): void {
    this.toast('详情页左滑就是评论区，可以试试回复，也能试缓存');
    this.pageStack.pushPath({ name: 'VideoDetail', param: this.demoCard() });
  }

  private doAction(item: GuideSlide): void {
    this.markDone(item.no);
    if (item.action === 'play') {
      this.openDemoPlayer('演示视频 20 秒：点画面暂停、双击填充、双指缩放');
      return;
    }
    if (item.action === 'danmaku') {
      this.openDemoPlayer('演示视频 20 秒：点右下角开关弹幕，再点一条弹幕试试跳转');
      return;
    }
    if (item.action === 'comment') {
      this.openDemoDetail();
      return;
    }
    if (item.action === 'cache') {
      this.toast('之后从 设置 → 新手引导 可以继续学');
      this.goFirstLevel('CacheList');
      return;
    }
    if (item.action === 'menu') {
      this.pageStack.pushPath({ name: 'Menu' });
      return;
    }
    if (item.action === 'rcmd') {
      this.toast('之后从 设置 → 新手引导 可以继续学');
      this.goFirstLevel('Rcmd');
      return;
    }
    if (item.action === 'popular') {
      this.toast('之后从 设置 → 新手引导 可以继续学');
      this.goFirstLevel('Popular');
      return;
    }
    if (item.action === 'bangumi') {
      this.toast('之后从 设置 → 新手引导 可以继续学');
      this.goFirstLevel('BangumiIndex');
      return;
    }
    if (item.action === 'settings') {
      this.close();
    }
  }

  @Builder
  SlideCard() {
    Column() {
      Row() {
        Text(this.currentSlide().no)
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FB7299')
        Column() {
          Text(this.currentSlide().title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(fgOnBg(this.customBgKey))
            .width('100%')
          Text(this.currentSlide().desc)
            .fontSize(10)
            .fontColor(fgSubOnBg(this.customBgKey))
            .margin({ top: 2 })
            .width('100%')
        }
        .layoutWeight(1)
        .margin({ left: 10 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Divider()
        .color('#33FFFFFF')
        .strokeWidth(1)
        .margin({ top: 6, bottom: 6 })

      Column({ space: 4 }) {
        ForEach(this.currentSlide().points, (p: string) => {
          Row() {
            Circle()
              .width(4)
              .height(4)
              .fill('#FB7299')
              .margin({ right: 7, top: 1 })
            Text(p)
              .fontSize(11)
              .lineHeight(15)
              .fontColor(fgOnBg(this.customBgKey))
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }, (p: string) => p)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      if (this.currentSlide().demo) {
        Row() {
          Text('演示视频')
            .fontSize(9)
            .fontColor('#FB7299')
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .border({ width: 1, color: '#FB7299' })
          Text('0o0社区宣传片 · 20 秒')
            .fontSize(10)
            .fontColor(fgSubOnBg(this.customBgKey))
            .margin({ left: 5 })
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 8 })
        .alignItems(VerticalAlign.Center)
      }

      Row() {
        Text(this.hasDone(this.currentSlide().no) ? '已体验 · ' + this.currentSlide().actionLabel : this.currentSlide().actionLabel)
          .fontSize(11)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ top: 6, bottom: 6 })
      .margin({ top: 8 })
      .borderRadius(12)
      .backgroundColor('#FB7299')
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        this.doAction(this.currentSlide());
      })
    }
    .width('100%')
    .padding(12)
    .borderRadius(16)
    .backgroundColor('rgba(22,22,22,0.92)')
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // 头部：返回 + 标题 + 进度
          Row() {
            Row() {
              Text('<')
                .fontSize(16)
                .fontColor('#FB7299')
                .padding({ right: 4 })
              Text('新手引导')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(fgOnBg(this.customBgKey))
            }
            .alignItems(VerticalAlign.Center)
            .padding({ right: 8, top: 4, bottom: 4 })
            .onClick(() => {
              this.close();
            })

            Blank()
            Text((this.index + 1).toString() + '/' + this.slides.length.toString() +
              ' · 已试 ' + this.doneList.length.toString())
              .fontSize(10)
              .fontColor(fgSubOnBg(this.customBgKey))
          }
          .width('100%')
          .padding({ top: 6, bottom: 8 })
          .alignItems(VerticalAlign.Center)

          // 单页内容：一次只渲染当前这一页
          // 圆表可用高度有限，内容比一屏高时允许上下滚动，避免要点和按钮被裁掉看不全
          Scroll(this.slideScroller) {
            Column() {
              this.SlideCard()
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .align(Alignment.Top)

          // 底部操作条
          Row() {
            Row() {
              Text('上一页')
                .fontSize(12)
                .fontColor(this.index > 0 ? '#FB7299' : '#5A5A5A')
            }
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .onClick(() => {
              this.goPrev();
            })

            Blank()

            Row() {
              Text(this.isLast() ? '完成' : '下一页')
                .fontSize(12)
                .fontColor('#FFFFFF')
            }
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .borderRadius(14)
            .backgroundColor('#FB7299')
            .onClick(() => {
              this.goNext();
            })
          }
          .width('100%')
          .padding({ top: 8, bottom: 4 })
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 8 })
      }
      .width('100%')
      .height('100%')
    }
    .height('100%').width('100%')
    .backgroundImage(bgImageByKey(this.customBgKey)).backgroundImageSize(ImageSize.Cover)
    .hideBackButton(true).hideTitleBar(true)
  }
}
