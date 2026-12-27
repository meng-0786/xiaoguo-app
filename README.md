<div align="center">

<img src="ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png" width="120" alt="小果影视图标">

# 小果影视

Flutter 多端独立影视应用，手机、平板、电脑和电视分别适配

[![License](https://img.shields.io/badge/license-GPL--3.0-3d4656?style=flat-square)](LICENSE)
![Flutter](https://img.shields.io/badge/Flutter-3.47.9-02569B?style=flat-square&logo=flutter&logoColor=white)
![Platforms](https://img.shields.io/badge/platform-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20macOS-8fa3bc?style=flat-square)

[下载](#下载)

</div>

---

本仓库是 `meng-0786/xiaoguo-app` 的私人定制源码，基于 Mnyyds 的 GPL-3.0 底子继续修改；
原始版权与 GPL 许可声明保留在 LICENSE 和上游说明中。

## 介绍视频

<a href="docs/xiaoguo-intro.mp4"><img src="docs/xiaoguo-intro.gif" alt="小果影视介绍视频" width="100%"></a>

点击动图看带背景音乐的完整视频。

## 限制级怎么打开

默认关闭，关闭时**只有红果**，看不到其他模块、动漫和漫画。

打开方法：**我的 → 用户 → 打开「限制级」开关**。

打开后才能看限制级模块、动漫和漫画；关掉立刻恢复只有红果。


小果影视 — 短剧、动漫、漫画、模块四合一影视应用，iOS 风格界面，原生 120Hz，流畅丝滑。
短剧全局搜索、继续观看秒开；动漫漫画封面缓存切页秒显；模块支持批量安装与导出备份；内置节点订阅代理（全协议、真实延迟、只代理 app 内、可选模块分流、不播放不耗流量）。双引擎播放、自动换线防卡、下一集预缓冲、弹幕、后台小窗。底栏悬浮/传统双样式、主题色、纯黑深色、自定义背景等个性化调节。无统计、无强制更新，支持无痕、封面模糊、WebDAV 同步。

## 界面与通用

- **开关样式**：默认经典昼夜（开=天亮、关=夜晚），设置 → 外观 → 界面与语言 → 开关样式，13 种自选，全部随主题色变
- **封面自动兼容**：加密封面自动解密并学习规则，适配所有来源模块
- **分区动态**：新装只带红果，漫画/动漫在模块「内置」下载后左上角分区选项才出现

- **自定义背景**：本地图片设为全应用背景，遮罩清晰度滑杆实时预览，白色蒙版保留
- **清透磨砂**：顶栏、底栏、卡片统一清透磨砂/流沙玻璃，滚动时模糊固定、不透明、不错位
- **眼睛模糊**：右上角眼睛开关，短剧 / 漫画 / 动漫同步模糊
- **模块**：已安装 / 在线仓库 / 内置 / GitHub / 手动 / 插件分区，三列等高，批量加入与批量删除一次上限 5 个，GitHub 手动登录、手动刷新
- **其他**：无管理员/用户登录限制、无内置账号、固定签名覆盖安装

## 短剧

- 横竖海报切换（竖 3 列 / 横 2 列）、全局搜索开关、深预加载、竖屏播放双击暂停、横屏直接退出
- **红果**：独立收藏开关、任意红果模块可用、删模块收藏归档加回恢复、同剧去重



## 漫画

禁漫天堂原版 Breeze 插件适配（插件不改、宿主适配）、云端收藏登录、章节/页阅读进度、镜像线路测速选最快。



## 动漫

Han1meViewer 排版、顶部随机轮播、最新里番播放量/时长/作者/好评率/更新天数、横竖切换只变下面卡片、hanime123.one 直连优先双线路播放。

顶部随机轮播、最新里番字段与更新天数、最新上市分区，眼睛模糊同步。

## 下载

在 [v3.4.0 Release](../../releases/tag/v3.4.0) 下载安装包；源模块 ZIP 已合并为同一个 Release 的 [`xiaoguo-app-modules-3.4.0.zip`](https://github.com/meng-0786/xiaoguo-app/releases/download/v3.4.0/xiaoguo-app-modules-3.4.0.zip)（不含 APK）。

在线仓库更新索引：

```
https://raw.githubusercontent.com/meng-0786/xiaoguo-app/main/index.json
```

| 平台 | 安装包 |
| --- | --- |
| Android 7.0+ | `guoapp-<版本号>.apk`（页面显示为 `小果影视-<版本号>.apk`；arm64-v8a，同签名可覆盖升级保留数据） |
