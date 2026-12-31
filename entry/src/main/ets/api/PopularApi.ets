/**
 * Bilibili 热门 API
 *
 * 对应网页端「热门」页（https://www.bilibili.com/v/popular/all），
 * 按稿件综合热度排序，不带推荐算法，未登录也能看。
 */

import { VideoCard } from '../model/ContentCard';
import { ApiResponse, httpGet, formatCount, decodeHTML } from './CommonApi';

// 每页条数（接口默认 20）
const POPULAR_PAGE_SIZE: number = 20;

export interface PopularResult {
  items: VideoCard[];
  /** 后面还有没有更多 */
  hasMore: boolean;
}

function safeNum(val: Object | undefined | null, fallback: number): number {
  if (val === undefined || val === null) {
    return fallback;
  }
  if (typeof val === 'number') {
    return val;
  }
  let n: number = Number(val);
  return isNaN(n) ? fallback : n;
}

/**
 * 获取热门视频列表
 *
 * @param pn 页码，从 1 开始
 */
export async function getPopular(pn: number): Promise<PopularResult> {
  let result: PopularResult = {
    items: [],
    hasMore: false
  };

  let url: string = 'https://api.bilibili.com/x/web-interface/popular?pn=' + pn.toString() +
    '&ps=' + POPULAR_PAGE_SIZE.toString();

  let apiResp: ApiResponse = await httpGet(url);
  if (apiResp.code !== 0) {
    console.error('[PopularApi] 错误:', apiResp.code.toString(), apiResp.message);
    return result;
  }
  if (!apiResp.data) {
    return result;
  }

  let dataObj: Record<string, Object> = apiResp.data as Record<string, Object>;
  // no_more 为 true 表示已经到底
  let noMore: boolean = (dataObj['no_more'] as boolean) === true;
  let itemArr: Object[] | undefined = dataObj['list'] as Object[] | undefined;
  if (!itemArr || itemArr.length === 0) {
    return result;
  }

  for (let i: number = 0; i < itemArr.length; i++) {
    let card: Record<string, Object> = itemArr[i] as Record<string, Object>;
    let bvid: string = (card['bvid'] as string) || '';
    let aid: number = safeNum(card['aid'], 0);
    if (!bvid && aid <= 0) {
      continue;
    }

    let cover: string = (card['pic'] as string) || '';
    let title: string = decodeHTML((card['title'] as string) || '');

    let upName: string = '';
    let owner: Object | undefined = card['owner'];
    if (owner) {
      let ownerObj: Record<string, Object> = owner as Record<string, Object>;
      upName = (ownerObj['name'] as string) || '';
    }

    let viewStr: string = '';
    let stat: Object | undefined = card['stat'];
    if (stat) {
      let statObj: Record<string, Object> = stat as Record<string, Object>;
      viewStr = formatCount(safeNum(statObj['view'], 0)) + '观看';
    }

    result.items.push(new VideoCard(title, upName, viewStr, cover, aid, bvid));
  }

  // 条数不足一页，说明到底了
  result.hasMore = !noMore && itemArr.length >= POPULAR_PAGE_SIZE;
  console.info('[PopularApi] 第 ' + pn.toString() + ' 页取到 ' + result.items.length.toString() + ' 条');
  return result;
}
