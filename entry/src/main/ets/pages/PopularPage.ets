/**
 * 热门
 *
 * 一级页，和「推荐 / 缓存 / 设置」同一套交互：顶栏点标题打开侧边菜单、
 * 列表上滑自动加载下一页、下拉刷新、左滑返回即退出应用。
 * 内容来自 B 站网页端「热门」接口，按综合热度排序，不需要登录。
 */

import { VideoCard } from '../model/ContentCard';
import { getPopular, PopularResult } from '../api/PopularApi';
import { VideoCardComponent } from '../components/VideoCardComponent';
import { LengthMetrics } from '@kit.ArkUI';
import { BasicDataSource } from '../utils/BasicDataSource';
import { bgImageByKey, BG_DEFAULT_KEY, fgOnBg, fgSubOnBg } from '../utils/BgUtil';
import { filterNotInterested } from '../utils/NotInterested';

/** 列表最多保留多少条，避免长时间刷下去内存膨胀 */
const MAX_KEEP: number = 60;

@Component
export struct PopularPage {
  @StorageProp('customBgKey') customBgKey: string = BG_DEFAULT_KEY;
  @Consume('pageStack') pageStack: NavPathStack;

  @State videoListCount: number = 0;
  private videoDS: BasicDataSource<VideoCard> = new BasicDataSource<VideoCard>();
  @State isLoading: boolean = false;
  @State isRefreshing: boolean = false;
  @State errorMessage: string = '';
  @State firstLoad: boolean = true;
  @State hasMore: boolean = true;
  /** 上一次取到第几页（1 起） */
  private loadedPage: number = 0;

  aboutToAppear(): void {
    this.loadPopular(true);
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          this.HeaderBar()
          this.MainContent()
        }
        .width('100%').height('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 16 })
      }
      .width('100%').height('100%')
    }
    .height('100%')
    .width('100%')
    .hideBackButton(true)
    .hideTitleBar(true)
    .onShown(() => {
      this.pruneNotInterested();
    })
    .backgroundImage(bgImageByKey(this.customBgKey)).backgroundImageSize(ImageSize.Cover)
  }

  // ==========================
  @Builder
  HeaderBar() {
    Row() {
      Row() {
        Circle().width(8).height(8).fill('#FB7299')
        Text('热门').fontSize(16).fontColor(fgOnBg(this.customBgKey))
          .fontWeight(FontWeight.Medium).margin({ left: 4 })
        Text(this.videoListCount > 0 ? '热榜' : '')
          .fontSize(9)
          .fontColor(fgSubOnBg(this.customBgKey))
          .margin({ left: 5 })
      }
      .onClick(() => {
        this.pageStack.pushPath({ name: 'Menu' });
      })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ top: 8, bottom: 4 })
    .justifyContent(FlexAlign.Center)
  }

  // ==========================
  @Builder
  MainContent() {
    if (this.firstLoad && this.isLoading && this.videoListCount === 0) {
      Column() {
        LoadingProgress().width(40).height(40).color('#FB7299')
        Text('加载中...').fontSize(15).fontColor('#666666').margin({ top: 12 })
      }
      .width('100%').height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    } else if (this.videoListCount === 0) {
      Column() {
        Text('TRACK LOST').fontSize(40).fontColor(fgOnBg(this.customBgKey))
        Text(this.errorMessage)
          .fontSize(14)
          .fontColor('#888888')
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
          .lineHeight(20)
        Text('点击刷新').fontSize(13).fontColor('#FB7299').margin({ top: 16 })
          .onClick(() => {
            this.handleRefresh();
          })
      }
      .width('100%').height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    } else {
      Refresh({ refreshing: this.isRefreshing }) {
        List({ space: 8 }) {
          LazyForEach(this.videoDS, (item: VideoCard) => {
            ListItem() {
              VideoCardComponent({ card: item })
            }
          }, (item: VideoCard) => item.bvid || item.aid.toString())
          ListItem() {
            Row() {
              if (this.isLoading) {
                LoadingProgress().width(18).height(18).color('#FB7299')
                Text('加载更多...').fontSize(13).fontColor('#777777').margin({ left: 6 })
              } else if (!this.hasMore) {
                Text('— 没有更多了 —').fontSize(13).fontColor('#555555')
              }
            }
            .width('100%').justifyContent(FlexAlign.Center)
            .padding({ top: 8, bottom: 16 })
          }
        }
        .width('100%')
        .height('100%')
        .onReachEnd(() => {
          this.handleLoadMore();
        })
        .edgeEffect(EdgeEffect.Spring)
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(20) })
        .focusable(true)
        .focusOnTouch(true)
        .defaultFocus(true)
        .cachedCount(1)
      }
      .onRefreshing(() => {
        this.handleRefresh();
      })
      .refreshOffset(60)
      .width('100%').height('100%')
    }
  }

  // ===== 数据方法 =====
  private async loadPopular(isFirstPage: boolean): Promise<void> {
    if (this.isLoading) {
      return;
    }
    this.isLoading = true;
    this.errorMessage = '';

    if (isFirstPage) {
      this.loadedPage = 0;
    }
    let nextPage: number = this.loadedPage + 1;

    try {
      let result: PopularResult = await getPopular(nextPage);
      let items: VideoCard[] = filterNotInterested(result.items);
      if (isFirstPage) {
        this.firstLoad = false;
        this.videoDS.resetData(items);
      } else if (items.length > 0) {
        this.videoDS.appendData(items);
        this.videoDS.trimTo(MAX_KEEP);
      }
      this.loadedPage = nextPage;
      this.videoListCount = this.videoDS.totalCount();
      this.hasMore = result.hasMore && items.length > 0;
      if (this.videoListCount === 0) {
        this.errorMessage = nextPage === 1 ? '热门加载失败，检查一下网络' : '没有更多热门内容了';
      }
    } catch (e) {
      console.error('[PopularPage] 加载失败:', JSON.stringify(e));
      if (this.videoListCount === 0) {
        this.errorMessage = '网络错误';
      }
    } finally {
      this.isLoading = false;
      this.isRefreshing = false;
    }
  }

  /** 从详情页回来时，把刚标记「不感兴趣」的稿件从当前列表里摘掉 */
  private pruneNotInterested(): void {
    let all: VideoCard[] = this.videoDS.getAllData();
    if (all === undefined || all.length === 0) {
      return;
    }
    let kept: VideoCard[] = filterNotInterested(all);
    if (kept.length !== all.length) {
      this.videoDS.resetData(kept);
      this.videoListCount = kept.length;
    }
  }

  private handleRefresh(): void {
    if (this.isLoading) {
      this.isRefreshing = false;
      return;
    }
    this.isRefreshing = true;
    this.hasMore = true;
    this.errorMessage = '';
    this.firstLoad = this.videoListCount === 0;
    this.loadPopular(true);
  }

  private handleLoadMore(): void {
    if (!this.isLoading && this.hasMore && this.videoListCount > 0) {
      this.loadPopular(false);
    }
  }
}
