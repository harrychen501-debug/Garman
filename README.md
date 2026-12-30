<p align="center">
  <img src="Garman.gif" width="100%" alt="Garman · Garmin CIRQA 的 Mac 菜单栏应用。点阵心跳与旋转的扫描线人物">
</p>

<p align="center"><strong>在 Mac 菜单栏看此刻的心跳、昨晚的睡眠和过去八周的变化。</strong></p>

<p align="center">
  <a href="https://github.com/harrychen501-debug/Garman/releases/latest/download/Garmean-macOS-arm64.zip"><strong>↓ 下载 Mac 版</strong></a>　·　
  <a href="https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-Demo.zip">离线体验</a>　·　
  <a href="https://github.com/harrychen501-debug/Garman/releases">更新记录</a>　·　
  <a href="README.en.md">English</a>
</p>

<p align="center"><sub>Apple 芯片　·　macOS 14 及以上　·　正式版已通过 Apple 公证　·　MIT</sub></p>

Garman 通过蓝牙把 Garmin CIRQA 手环直接连到 Mac。工作时，菜单栏里的心率和身体电量一眼就能看见。想知道昨晚恢复得怎么样，或最近加班后睡得有没有变化，点开面板就能往回看。实时读数和本机历史都无需手机中转或登录 Garmin。

**想先试试？** 解压[离线演示](https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-Demo.zip)，用浏览器打开 `Garman.html`。拖动人物、切换面板、沿曲线查看读数。演示和下方截图都使用模拟数据，无需手环或账号。

## 刚才发生了什么，昨晚又睡得怎么样？

<p align="center">
  <img width="49%" src="Garmean-demo.png" alt="实时面板。心率、呼吸、心率变异、血氧、身体电量、压力和屏幕时间">
  <img width="49%" src="Garman-history.png" alt="历史面板。整晚睡眠阶段、恢复情况、昨日体征和活动时间线">
</p>

**现在**　人物的胸口跟着心跳和呼吸起伏，走动时脚下会亮起。把鼠标移到指标名称上看含义，移到曲线上看那一分钟的读数。打开屏幕计时，还能看到今天用了多久电脑、这次连续工作了多久。

**最近一觉**　在人物旁横滑或按 `←`。从入睡到醒来，跨过午夜仍画在同一条时间线上。对着睡眠阶段看夜间心率、呼吸和身体电量，能分清睡了多久、中途醒了多久，以及哪些时段缺少记录。

**过去八周**　往下看昨天的活动，再看[完整趋势图](Garman-trends.png)。每个点对应一天。按 `→` 回到主页，点右上角的箭头收起面板，蓝牙仍保持连接。

## 让一次对话留在健康档案里

点底部的小箭头，问一句「我现在怎么样？」。Garman 会找出与你平时不同的地方。比如看 HRV 时，它会优先找过去同一时段、心率相近的记录来比较。按住箭头向上拖可以拉长对话，换页后仍能接着聊。

<p align="center">
  <img width="44%" src="Garman-chat.png" alt="模拟对话。Garman 对照前两次遛狗时的心率和步数，询问这次是否也在遛狗">
  <img width="53%" src="Garman-profile.png" alt="模拟健康档案。已确认两次遛狗，并对比加班和没加班之后的睡眠与恢复">
</p>

图里的两次「遛狗」都由用户确认。下次心率和步数出现相似变化，Garman 会先在对话里问「刚才也是吗？」。你可以直接回答、更正或跳过。只有你确认过的活动才会写进档案。

想看一个习惯和第二天的状态有什么关系？告诉它哪天加了班、哪天准时下班。两种日子各积累至少五天，比较结果也足够稳定时，档案里才会列出次日睡眠总分、夜间 HRV 和静息心率的差别。

## 连接第一只手环

1. **安装**　[下载正式版](https://github.com/harrychen501-debug/Garman/releases/latest/download/Garmean-macOS-arm64.zip)，解压后把 `Garmean.app` 拖进「应用程序」。打开 Garman，允许蓝牙访问。
2. **连接**　点菜单栏图标，再点面板右上角的蓝牙图标。选择「搜索」，找到自己的 CIRQA 后连接。出现系统配对提示时，核对设备再确认。
3. **按需开启**　在人物脚下进入「健康档案 → 编辑档案 → 设置」，选择屏幕使用、天气或主动分析。想让它主动问你刚才在做什么，保持记忆开启，并打开「持续变化时分析」和「主动问我」。
4. **日常使用**　在蓝牙面板里可以设置单次、每天或工作日闹钟。右键点菜单栏图标可检查更新或退出。

> **从 2.2.6 或更早版本升级**　仓库已经更名。请手动下载一次，退出旧版并替换应用。安装文件沿用旧名 `Garmean`，原有配对、对话和健康档案会保留。之后可直接在菜单栏更新。

目前用 **Garmin CIRQA** 实机验证。其他型号的连接和指标支持情况可能不同。遇到问题可[提交反馈](https://github.com/harrychen501-debug/Garman/issues)，请附上机型、系统版本和复现步骤，公开截图前遮住个人资料与健康读数。

## 哪些信息会离开 Mac？

| 功能 | 数据怎么用 |
| --- | --- |
| 实时与历史 | 默认按手环保存在本机。查看数据无需启用 AI。 |
| 屏幕与天气 | 屏幕计时依据亮屏、解锁和操作间隔，连续五分钟没有操作就结束本次计时。摄像头和屏幕内容都不会被读取。天气由 [Open-Meteo](https://open-meteo.com/) 提供，可选城市或跟随位置。 |
| 手动提问 | 需要自己在 Mac 上登录 Codex CLI。问题、手环摘要和开启记忆后的相关摘录由 OpenAI 云端处理，使用自己的额度。部分回答会带上草稿再复核一次。 |
| 主动分析 | 默认关闭。可选择在心率或压力持续升高时分析，也可以让它早晚各检查一次。变化触发每天不限次数。自动分析可用手环摘要、通用活动标签和已开启的屏幕时长、移动状态。原始聊天、健康史、日历和坐标不会自动发送。 |

## 开发与文档

在装有 Xcode 的 Apple 芯片 Mac 上，从全新目录构建。建议使用 Xcode 16 或更新版本。

```bash
git clone --depth 1 https://github.com/harrychen501-debug/Garman.git
cd Garman
bash build-release.sh
```

本机构建产物为 `dist/Garmean.app`，使用临时签名。[正式版](https://github.com/harrychen501-debug/Garman/releases/latest)提供已公证的安装包和 SHA-256 校验文件。[分层源码包](Garman-2.2.7-source.zip) 内含测试、演示与构建说明。

[指标定义与计算依据](CAPABILITIES.md) · [分析规则](Analysis.zh-Hans.md) · [MIT 许可](LICENSE)

Garman 基于 [WristBeam](https://github.com/kongdayan/wristbeam) 开发。感谢 [PulseLibre](https://github.com/jochenkunkel/pulselibre) 社区分享协议研究。[Fusion Pixel 字体](https://github.com/TakWolf/fusion-pixel-font) 的许可随源码分发。扫描线人物使用 Mint 的 [Heroic Male Base Mesh](https://mint.gg/free-3d-models/heroic-male-base-mesh)（CC0）。Garman 是独立项目，与 Garmin 无隶属关系。
