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

Garman 让 Mac 通过蓝牙直连 Garmin CIRQA 手环。工作时，抬眼就能看到心率和身体电量。想知道昨晚恢复得怎么样，或加班后睡得有没有变化，点开面板就能往回看。实时读数和本机历史无需手机中转，也无需登录 Garmin。

**想先试试？** 解压[离线演示](https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-Demo.zip)，用浏览器打开 `Garman.html`。拖动人物、切换面板、沿曲线查看读数。演示和下方截图都使用模拟数据，无需手环或账号。

## 从此刻的心跳到八周的变化

<p align="center">
  <img width="49%" src="Garmean-demo.png" alt="实时面板。心率、呼吸、心率变异、血氧、身体电量、压力和屏幕时间">
  <img width="49%" src="Garman-history.png" alt="历史面板。整晚睡眠阶段、恢复情况、昨日体征和活动时间线">
</p>

**现在**　胸口的光点跟着心跳闪动，人物随呼吸轻轻起伏。鼠标移到指标上看含义，移到曲线上看每分钟的读数。开启屏幕计时后，还能看到今天用了多久电脑、这次连续工作了多久。

**[计步时哪里会亮？](Garman-Motion.gif)**　开启屏幕使用时间后，亮屏、解锁且最近五分钟有操作，新增步数只点亮手。锁屏、熄屏、五分钟没操作或关闭这项来源后，新步数点亮脚。判断只用于显示，手环报出的步数保持原样。

**[跟着人物做一次呼吸训练](Garman-Breath.gif)**　点人物脚下的「呼吸训练」，或在对话里说「开始快速放松」。看着外圈扩大、停留、缩小，跟着倒数呼吸。四套练习都能离线使用，收起窗口会暂停。连接手环后还可以对比练习前后的心率、压力和呼吸频率。

**按错了运动键？** 在对话里说「忽略今天14:20的运动」。原始文件留在本机，说「恢复上次忽略的运动」即可撤销。

**最近一觉**　在人物旁横滑或按 `←`。从入睡到醒来，跨过午夜也画在同一条时间线上。夜里醒了多久、哪段没测到，可以分开看。睡眠总分还没传来时，打开这一页会自动向已连接的手环补读。

**过去八周**　往下看昨天的活动，再看[完整趋势图](Garman-trends.png)。每个点对应一天。按 `→` 回到主页，点右上角的箭头收起面板，蓝牙仍保持连接。

## 让一次对话留在健康档案里

点底部的小箭头，选「我现在怎么样？」就能和自己的日常状态做比较。比如看心率变异（HRV）时，Garman 会优先找过去同一时段、心率相近的记录。向上拖动箭头可拉长对话，换页后也能接着聊。

<p align="center">
  <img width="43.626%" src="Garman-chat.png" alt="模拟对话。Garman 对照前两次遛狗时的心率和步数，询问这次是否也在遛狗">
  <img width="54.374%" src="Garman-profile.png" alt="模拟健康档案。已确认两次遛狗，并对比加班和没加班之后的睡眠与恢复">
</p>

图中，用户已经确认过两次遛狗。下次心率和步数又出现相似变化时，Garman 会在对话里问「刚才也在遛狗吗？」你可以回答、更正或跳过。只有确认过的活动才会写进档案。

**加班后睡得怎么样？** 下班时说一句「今天加班了」或「今天没加班」。两种情况各有至少五天记录后，Garman 会比较第二天的睡眠总分、夜间 HRV 和静息心率，把反复出现的差别写进档案。

## 连接第一只手环

1. **安装**　[下载正式版](https://github.com/harrychen501-debug/Garman/releases/latest/download/Garmean-macOS-arm64.zip)，解压后把 `Garmean.app` 拖进「应用程序」。打开 Garman，允许蓝牙访问。
2. **连接**　点菜单栏图标，再点面板右上角的蓝牙图标。选择「搜索」，找到自己的 CIRQA 后连接。出现系统配对提示时，核对设备再确认。
3. **按需开启**　在人物脚下进入「健康档案 → 编辑档案 → 设置」，选择屏幕使用、天气或主动分析。想让它主动问你刚才在做什么，保持记忆开启，并打开「持续变化时分析」和「主动问我」。
4. **日常使用**　在蓝牙面板里可以设置单次、每天或工作日闹钟。右键点菜单栏图标可检查更新或退出。

> **从 2.2.6 或更早版本升级**　仓库已经更名。请手动下载一次，退出旧版并替换应用。安装文件沿用旧名 `Garmean`，原有配对、对话和健康档案会保留。之后可直接在菜单栏更新。

目前用 **Garmin CIRQA** 实机验证。其他型号的连接和指标支持情况可能不同。遇到问题可[提交反馈](https://github.com/harrychen501-debug/Garman/issues)，请附上机型、系统版本和复现步骤，公开截图前遮住个人资料与健康读数。

## 哪些信息会离开 Mac？

- **实时与历史**　记录默认按手环保存在本机。查看这些数据无需启用 AI。
- **屏幕与天气**　屏幕计时只看亮屏、解锁和操作间隔，连续五分钟没有操作就结束本次计时。它不读取摄像头或屏幕内容。天气由 [Open-Meteo](https://open-meteo.com/) 提供，可以手动选择城市或跟随位置。
- **手动提问**　在这台 Mac 上用自己的账号登录 [Codex CLI](https://developers.openai.com/codex/cli/)。问题、手环摘要和开启记忆后的相关摘录交给 OpenAI 云端处理，使用你的额度。部分回答会带上草稿再复核一次。
- **主动分析**　默认关闭。可以在心率或压力持续升高时分析，也可以早晚各检查一次。变化触发每天不限次数。自动分析可用手环摘要、通用活动标签和已开启的屏幕时长、移动状态。原始聊天、健康史、日历和坐标不会自动发送。

## 开发与文档

在装有 Xcode 的 Apple 芯片 Mac 上，从全新目录构建。建议使用 Xcode 16 或更新版本。

```bash
git clone --depth 1 https://github.com/harrychen501-debug/Garman.git
cd Garman
bash build-release.sh
```

本机构建产物为 `dist/Garmean.app`，使用临时签名。[正式版](https://github.com/harrychen501-debug/Garman/releases/latest)提供已公证的安装包和 SHA-256 校验文件。[分层源码包](https://github.com/harrychen501-debug/Garman/raw/refs/heads/main/Garman-2.2.9-source.zip) 内含测试、演示与构建说明。

[指标定义与计算依据](CAPABILITIES.md) · [分析规则](Analysis.zh-Hans.md) · [MIT 许可](LICENSE)

Garman 基于 [WristBeam](https://github.com/kongdayan/wristbeam) 开发。感谢 [PulseLibre](https://github.com/jochenkunkel/pulselibre) 社区分享协议研究。[Fusion Pixel 字体](https://github.com/TakWolf/fusion-pixel-font) 的许可随源码分发。扫描线人物使用 Mint 的 [Heroic Male Base Mesh](https://mint.gg/free-3d-models/heroic-male-base-mesh)（CC0）。Garman 是独立项目，与 Garmin 无隶属关系。
