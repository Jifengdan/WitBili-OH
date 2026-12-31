<div align="center">

## **WitBili-OH**

第三方哔哩哔哩 HarmonyOS NEXT 手表客户端

**@0o0社区 基枫丹 二次分发版 · v2.0.5（versionCode 2000500）**

[更新日志](CHANGELOG.md)

</div>

> 本仓库源代码基于上游 [LecAfyc/WitBili-OH](https://github.com/LecAfyc/WitBili-OH) 二次开发，针对圆表（466×466，华为 Watch 5 / 6、超新星 x1 pro 等）做了适配与功能扩充，并在上游基础上修复了一批播放、弹幕与界面问题。

### 介绍

一个运行在 HarmonyOS NEXT 手表上的第三方哔哩哔哩客户端，原生 ArkTS 开发，适配 API 20+（当前工程 `targetSdkVersion 6.1.1(24)`、`compatibleSdkVersion 6.0.2(22)`），包名 `com.Lecafyc.biliterm`。

界面参考了 [哔哩终端](https://github.com/PianoEthan/BiliTerminal) 的交互思路，**除此之外本项目与其它第三方 B 站客户端无任何关系，谢绝在无关评论区提及本项目。**

### 截图

| 推荐流 | 一级菜单 | 动态 |
| --- | --- | --- |
| ![推荐](screenshots/rcmd.png) | ![菜单](screenshots/nav_menu.png) | ![动态](screenshots/dynamic.png) |

### 功能

**一级页（左滑返回即退出，均可从菜单直达）**

| 页面 | 说明 |
| --- | --- |
| 推荐 | 首页推荐流，下拉刷新、上滑自动翻页，「不感兴趣」过滤 |
| 热门 | B 站综合热榜（`x/web-interface/popular`），交互与推荐页一致 |
| 番剧 | 番剧索引、详情、单集列表与播放 |
| 动态 | 关注用户动态流与详情 |
| 搜索 | 视频 / 番剧 / 用户搜索，搜索历史 |
| 我的 | 个人信息、投稿、收藏等 |
| 私信 | 会话列表与文本消息收发 |
| 设置 | 画质、弹幕、背景、屏幕形状、引导入口等 |
| 缓存 | 离线缓存列表（与首页同一套卡片样式） |

**播放与弹幕**

- 基于 ijkplayer 的播放内核，视频/番剧统一播放页，支持 0.5x–2.0x 倍速、分辨率切换与「低画质优先」全局开关
- 滚动、顶部、底部三类弹幕，统一黑色细描边；顶部只走上黑边、底部只走下黑边，不压画面
- 拖动进度条或缩放时暂停弹幕绘制，松手后恢复
- 置顶 / 置底弹幕重复超过 20 条时合并显示为「内容 ×N」
- 视频与番剧均可离线缓存，缓存页为一级菜单

**其它**

- 扫码登录 / 账号密码登录
- 评论浏览、发送与回复；点赞、投币、收藏
- 自定义背景配色（默认深色）
- 新手引导 9 章，覆盖全部功能，每章可当场跳转试一次，设置页底部可随时重看
- 圆表 / 方表布局自适应（设置内可手动切换屏幕形状）

### 安装与构建

**安装**：从 Releases 下载 `.hap`，或自行构建后安装。手表需开启开发者模式与无线调试，然后：

```bash
hdc install WitBili-OH.v2.0.5-signed.hap
```

**构建**：使用 DevEco Studio 6.0 及以上版本打开工程：

1. `File → Project Structure → Signing Configs` 勾选 **Automatically generate signature**（本仓库的 `build-profile.json5` 已把签名配置清空，不会带上任何人的证书和口令）
2. 执行 `Build → Build Hap(s)/APP(s) → Build Hap(s)`，或命令行：

```bash
hvigorw assembleHap --no-daemon --mode module -p product=default -p buildMode=debug
```

产物位于 `entry/build/default/outputs/default/`。

### 已知问题

- **部分 1080P 视频会卡顿**：与设备硬解能力有关，可在详情页手动降分辨率，或打开「低画质优先」
- **弹幕密集场景仍有掉帧**：已降低绘制与状态刷新开销，但手表算力有限，重弹幕视频建议关闭弹幕
- **引导页内容超长时需要上下滑动**：圆表可用高度有限，属于预期行为
- 番剧播放前会按 B 站用户协议校验会员/单集权限，没有权限时只显示锁定与大会员标识，**不做任何绕过**

### 声明

本项目为第三方社区作品，与哔哩哔哩官方无关，仅供学习交流使用，请勿用于商业用途。使用本客户端产生的一切账号风险由使用者自行承担，请遵守哔哩哔哩用户协议与社区规范。

本版本为 @0o0社区 基枫丹 的二次分发版本，问题反馈请走社区群，不要打扰上游作者。

**素材与参考**

- 应用图标中的二次元形象（22 娘 Q 版）**借鉴自「腕上哔哩」**，仅用于本二次分发版的图标标识，版权归原作者所有，如原作者认为不妥会立即更换
- 界面交互参考 [哔哩终端](https://github.com/PianoEthan/BiliTerminal)
- 代码基础来自 [LecAfyc/WitBili-OH](https://github.com/LecAfyc/WitBili-OH)

**开源软件声明**

本应用使用了由 Bilibili 开发的 ijkplayer 多媒体播放器鸿蒙版。

- **ijkplayer**
  - 版权所有 (c) 2003 Bilibili
  - 版权所有 (c) 2003 Fabrice Bellard
  - 版权所有 (c) 2013 Zhang Rui
  - 基于 LGPLv2.1 或更高版本协议发布
- **FFmpeg**
  - 版权所有 (c) 2000-2024 the FFmpeg developers
  - 基于 LGPLv2.1 或更高版本协议发布
