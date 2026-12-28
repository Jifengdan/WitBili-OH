/**
 * 「不感兴趣」名单
 *
 * 在视频详情页 → 更多 → 不感兴趣，把这个稿件记进本地名单，
 * 之后推荐流再拉到同一个 bvid 时就自动跳过，不再推给用户。
 *
 * 用 PersistentStorage 持久化（Index.ets 里 persistProp 了 NOT_INTERESTED_KEY），
 * 卸载应用前一直有效；上限 200 条，老的自动淘汰。
 */

import { VideoCard } from '../model/ContentCard';

export const NOT_INTERESTED_KEY: string = 'notInterestedBvids';
const MAX_COUNT: number = 200;

/** 读出整个白名单外的名单（bvid 数组） */
export function getNotInterestedList(): string[] {
  try {
    let raw: string | undefined = AppStorage.get<string>(NOT_INTERESTED_KEY);
    if (raw === undefined || raw === '' || raw === '[]') {
      return [];
    }
    let arr: string[] = JSON.parse(raw) as string[];
    if (!Array.isArray(arr)) {
      return [];
    }
    return arr;
  } catch (e) {
    console.warn('[NotInterested] 读取失败: ' + String(e));
    return [];
  }
}

function saveList(list: string[]): void {
  let trimmed: string[] = list.length > MAX_COUNT ? list.slice(list.length - MAX_COUNT) : list;
  try {
    AppStorage.setOrCreate<string>(NOT_INTERESTED_KEY, JSON.stringify(trimmed));
  } catch (e) {
    console.warn('[NotInterested] 保存失败: ' + String(e));
  }
}

/** 这个稿件是否已被标记不感兴趣 */
export function isNotInterested(bvid: string): boolean {
  if (!bvid || bvid === '') {
    return false;
  }
  return getNotInterestedList().indexOf(bvid) >= 0;
}

/** 标记不感兴趣（重复标记不会产生重复项），返回 true 表示是新增 */
export function markNotInterested(bvid: string): boolean {
  if (!bvid || bvid === '') {
    return false;
  }
  let list: string[] = getNotInterestedList();
  if (list.indexOf(bvid) >= 0) {
    return false;
  }
  list.push(bvid);
  saveList(list);
  return true;
}

/** 撤销标记 */
export function unmarkNotInterested(bvid: string): void {
  let list: string[] = getNotInterestedList();
  let idx: number = list.indexOf(bvid);
  if (idx >= 0) {
    list.splice(idx, 1);
    saveList(list);
  }
}

/** 过滤推荐流里被标记过的稿件 */
export function filterNotInterested(items: VideoCard[]): VideoCard[] {
  if (items === undefined || items === null || items.length === 0) {
    return [];
  }
  let list: string[] = getNotInterestedList();
  if (list.length === 0) {
    return items;
  }
  let out: VideoCard[] = [];
  for (let i: number = 0; i < items.length; i++) {
    let it: VideoCard = items[i];
    if (it !== undefined && it !== null && list.indexOf(it.bvid) < 0) {
      out.push(it);
    }
  }
  return out;
}

/** 已标记的数量（设置页 / 反馈用） */
export function countNotInterested(): number {
  return getNotInterestedList().length;
}

/** 清空名单（恢复默认推荐） */
export function clearNotInterested(): void {
  saveList([]);
}
