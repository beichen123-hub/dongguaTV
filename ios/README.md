# 冬瓜 TV · 原生 iPhone 预览版

SwiftUI + AVKit，最低 iOS 17。

## v0.1.2 · 分类和长片单

分类选项固定在首页上方，选择电影／剧集／动画后只显示对应类别。推荐保留可横滑长片单；「查看全部」打开纵向网格。首包内置与 Android 同源的 TMDB 榜单快照，包含华语和日韩分区，不会因热门接口为空而只显示三张。快照不等于实时榜单，也不保证每部都有可播源；点击元数据卡片后向现有后端查询同名来源。

## v0.1.1 · 发现首页

推荐大海报、电影／剧集／动画分类、可横滑的片单，以及有记录时的「继续观看」。后端热门接口没有结果时保留精选片单；无法识别的精选项打开对应搜索。页面跟随 iOS 浅色或深色外观。原生界面包含发现、搜索、片源列表、播放、本机收藏、播放历史和继续播放。使用既有生产后端的只读媒体接口，不会改动后端。预览版不包含跨设备账号同步或弹幕。片源须提供 iOS 可播的 HTTPS HLS/MP4 直链；不放开系统传输安全限制。

## GitHub 构建

将 `ci-build-ios.yml` 放到仓库根目录的 `.github/workflows/build-ios.yml`，在 `ios-native-preview` 分支推送即可触发 macOS runner。在 Actions 的 `iOS native preview` 运行结果中下载 `DongguaTV-iPhone-unsigned-preview`。其中的 IPA **未签名，不能直接安装**。构建、签名和真机测试是三个独立步骤。

## 签名或安装

- Mac：用 Xcode 打开 `DongguaTV.xcodeproj`，在 Signing & Capabilities 选择自己的 Team 和唯一 Bundle ID，连接 iPhone 后 Run。
- TestFlight：需要 Apple Developer Program 账号，为应用设置分发签名，再上传 App Store Connect；本仓库不会上传你的凭据，也不会自动发布。
- 只有 Windows 和 iPhone：GitHub 足以编译；真机安装仍要用你本人控制的 Apple 签名和配置。不要在聊天或仓库粘贴密码、证书私钥或验证代码。
