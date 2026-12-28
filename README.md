# Garmean 2.0.1

[下载 Mac 版](https://github.com/harrychen501-debug/Garmean/releases/download/v2.0.1/Garmean-macOS-arm64.zip) · [版本说明](https://github.com/harrychen501-debug/Garmean/releases/tag/v2.0.1) · Apple Silicon · macOS 14 及以上

Garmean 通过蓝牙直连 CIRQA 手环，把当前体征、昨日变化和八周趋势放在 Mac 菜单栏里。实时查看与历史记录无需登录 Garmin。

此版本已使用 Developer ID 签名并通过 Apple 公证。从 2.0.0 正式版升级时，先退出应用，确保已将 Garmean.app 拖到「应用程序」。联网重新打开，在实时面板右上角点击「可用更新」，确认后自动下载并重启。手动安装时，下载后解压，退出旧版，将 Garmean.app 拖到「应用程序」并打开，按提示允许蓝牙访问。使用 1.0.0 预发布版的用户请手动安装本版。

<img width="528" src="Garmean-demo.png" alt="Garmean 菜单栏原生面板，演示数据">

## 使用

- 点击菜单栏读数打开面板。拖动人体可改变角度，松开后继续旋转。右上角蓝牙图标管理连接，电源图标退出。
- 点「昨日」或在人体以外横滑，可查看日内变化与八周趋势。指向数据点查看数值和来源。缺测处保留空白。
- 识别手环后，应用会尝试只读补录手环开放的历史记录。实际覆盖以设备提供的文件为准。热量按设备字段映射到 kcal，尚待实机对表。高强度活动需独立分钟计数。
- 点击「一键分析」时会调用这台 Mac 上已登录的 Codex CLI，提交同一手环的统计摘要。摘要可能由云端模型处理。原始 FIT 文件、路径和设备编号不随请求发送。演示模式只使用模拟数据。

[完整更新说明](RELEASE_NOTES.md) · [分析提示词](Analysis.zh-Hans.md)

## 构建与复测

[下载完整分层源码、测试与离线演示](Garmean-2.0.1-source.zip)。解压进入 Garmean 目录，在安装了 Xcode Command Line Tools 的 Apple Silicon Mac 上运行以下命令。

```bash
BUNDLE_ID=local.garmean.instrument bash build-release.sh
bash Tools/make-demo.sh
```

在 dist 中双击 Garmean DEMO.app 可预览模拟读数。自行构建默认使用本地临时签名。测试覆盖范围与复测方法见完整工程的 Tests/macOS.md 和 README.md。

仓库根目录沿用 1.0 的扁平布局，部分 Swift 文件按模块合并以便浏览。根目录也可运行 `bash build-release.sh`，使用当前目录的 Swift 源文件和完整工程里的字体等资源。正式包使用压缩包内的分层工程构建。Fusion Pixel 字体及相关许可位于工程的 Resources/Fusion。

## 致谢

基于 [WristBeam](https://github.com/kongdayan/wristbeam) 的 MIT 许可代码开发，保留[原作者的许可声明](LICENSE)。感谢 [PulseLibre](https://github.com/jochenkunkel/pulselibre) 等社区分享设备协议观察。Garmean 为独立项目，与 Garmin 无隶属关系。
