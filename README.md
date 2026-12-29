# Garman 2.1.0

[下载 Mac 版](https://github.com/harrychen501-debug/Garmean/releases/download/v2.1.0/Garmean-macOS-arm64.zip) · [版本说明](RELEASE_NOTES.md) · Apple Silicon · macOS 14 及以上

Garman 通过蓝牙直连 CIRQA 手环，在 Mac 菜单栏显示实时读数和历史趋势。首次安装时，解压后把 Garmean.app 拖到「应用程序」并允许蓝牙访问。已安装的正式版会在联网时检查更新，有新版时可在面板右上角确认安装。

<img width="528" src="Garmean-demo.png" alt="Garman 实时面板，演示数据">

- 点击「昨日」查看睡眠、全天变化和近 56 天趋势。悬停在指标名称上看说明，移到图上看读数。
- 在蓝牙面板读取手环闹钟，可修改单次闹钟。重复闹钟只读。
- 主页下方保留同一只手环的对话。点「我现在怎么样？」做一次分析。用 ＋ 记下活动与时间。记录保存在这台 Mac，支持搜索、更正和删除，可暂停记忆。
- 获得足够记录后，Garman 会对照同一时段和相近心率下的 HRV，也会比较你明确记下的习惯和次日的睡眠与恢复。报告和解释类回答在显示前复核。
- HRV 优先显示最近一分钟。间隔漏传时，满足条件会标明「近2分」或「近3分」。身体电量更新较慢时显示手环原始读数时间，超过一小时留空。
- 菜单栏的小号数字和图标使用相同大小的点，闪电表示身体电量。右键点菜单栏图标可检查更新。

只有主动发送或点快捷问题时，才通过本机已登录的 Codex CLI 将问题、手环摘要和启用记忆时的相关摘录交给 OpenAI 云端 GPT-6.3 Astra（ultra）。复核时还会带上草稿，可能多用一次调用。安装不会登录他人的账号。

[指标与依据](CAPABILITIES.md) · [分析提示词](Analysis.zh-Hans.md)

## 构建与复测

[完整分层源码、测试与演示](Garmean-2.1.0-source.zip)。解压后进入 Garmean 目录，按 README.md 操作。正式包使用分层源码构建。根目录的扁平源码也可在装有 Xcode 的 Apple Silicon Mac 上运行 `bash build-release.sh`，默认使用本地临时签名。字体和许可见源码包内 Resources/Fusion。

## 致谢

基于 [WristBeam](https://github.com/kongdayan/wristbeam) 的 MIT 许可代码开发，保留原作者及贡献者的[许可声明](LICENSE)。感谢 [PulseLibre](https://github.com/jochenkunkel/pulselibre) 等社区分享协议观察。Garman 为独立项目，与 Garmin 无隶属关系。
