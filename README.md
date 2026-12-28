# Garmean

[下载 Mac 版](https://github.com/harrychen501-debug/Garmean/releases/latest) · Apple Silicon · macOS 14 及以上

Garmean 是一个只在 Mac 菜单栏展开的 CIRQA 体征监测工具。通过蓝牙直连，无需打开手机应用或登录 Garmin。实时监测始终可见，分析、连接、历史和更新在同一面板下方展开。

<img width="622" src="Garmean-demo.png" alt="Garmean 单面板，模拟体征和分析示例">

## 使用

1. 在 Releases 下载 `Garmean-macOS-arm64.zip`，解压后将 `Garmean.app` 放进可写的应用目录。首版为本地临时签名，未经 Apple 公证。macOS 可能阻止直接打开，也可从源码构建。
2. 允许蓝牙访问，选择附近的 CIRQA。若手机占用连接，可先在手机上断开。之后启动会尝试重连。
3. 点击菜单栏读数。人体模型默认 24 秒自转一圈，拖动后停留 3 秒。单击人体暂停或继续，双击回正。启用系统减弱动态效果后默认停止自转。
4. 各指标固定在原位。切换时间范围可同时查看最近 1 分钟、15 分钟或 1 小时。曲线每列只点亮一格，亮点标出最新值，悬停可查看采样时间和数值。点击指标可移动人体定位框。
5. 点击「连接手环」即可配对。通过右下角菜单查看本地记录或检查应用更新。「本地记录」可请求设备当前开放的文件，可能只覆盖部分历史。

人体用三维网格和深度缓冲生成。每帧将可见表面投影到 90 × 126 个固定灯点，逐点控制亮灭、颜色和发光范围。图形仅作示意，手环没有测量三维体型。心口闪烁表现读数频率，心率曲线显示采样趋势。RR 为相邻心搏间隔，不能代替夜间 HRV。CIRQA 热量字段的单位尚未独立核实，显示原值。

## 一键分析与隐私

普通监测和查看历史无需 Codex。可选的「一键分析」会自动查找本机已登录的 Codex CLI。只有点击分析才会提交当天的体征摘要，包含当前读数、最近 15 分钟与今天的已采样时段。默认提示词要求用中文概括「现在」「今天」「建议」，标明缺测和覆盖范围，不作医疗判断。

调用本地 CLI 仍可能由云端模型处理数据。Garmean 通过标准输入提供数值摘要，不附加原始 FIT、设备编号或账号凭证。应用不会定时自动分析。为兼容旧版，本地记录保存在 `~/Library/Application Support/WristBeamCirqaTest`。不要把该目录或个人健康记录发布到 GitHub。

## 构建和更新

在安装了 Xcode Command Line Tools 的 Mac 上，在源码根目录运行 `bash build-release.sh`，产物在 `dist/`。用 `VERSION=1.0.1 BUILD_NUMBER=2 bash build-release.sh` 指定其他版本。

应用从本仓库的正式 GitHub Releases 检查更新。用户确认后，更新器核对 SHA-256、包标识、架构、版本与签名，并在新版本完成启动前保留旧版用于恢复。临时签名版本依赖该仓库的发布权限安全。更新只适用于 Mac 应用，手环固件保持不变。

## 致谢

基于 [WristBeam](https://github.com/kongdayan/wristbeam) 的 MIT 许可代码开发，保留原作者及贡献者的[许可声明](LICENSE)。感谢 [PulseLibre](https://github.com/jochenkunkel/pulselibre) 等社区分享设备协议观察。Garmean 为独立项目，与 Garmin 无隶属关系。
