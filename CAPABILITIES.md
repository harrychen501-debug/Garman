# 指标和依据

以下说明适用于 Garman 2.0.6。菜单栏的图标和数字与面板共用点阵图形。演示版使用连续 56 天的模拟记录，在「昨日」里同时展示活动时间和训练准备度。连接手环时，这两项按设备支持情况和实际记录显示。

## 实时读数

| 面板 | 数据来源与口径 |
| --- | --- |
| 心率、呼吸频率、血氧饱和度 | 直连服务 6、21、19。分别用 bpm、brpm、%。心率与呼吸也驱动人体动画的胸口节律和胸廓幅度。 |
| 心跳间隔 | 毫秒 ms。服务 12 的单个间期是 RR。为兼容原日志，底层标识仍为 hrv。 |
| HRV | 同一设备、连接、自然日和时区内，用最近 60 秒有效相邻心跳间隔差计算均方根 RMSSD，单位 ms。心率、补录和夜间 HRV 均不能代替逐搏数据。 |
| 身体电量、压力指数 | 服务 20、13 返回的百分制数值，按 % 显示。运动可能导致压力暂停测量。分析会排除与明确运动记录重合的压力样本。 |
| 累计步数 | 服务 7 原报值，单位 steps。足部只在同设备的新鲜样本显示步数增加时发光。 |
| 消耗热量 | 沿用工程中服务 8 到 totalKilocalories 的定义，单位 kcal。它代表总消耗，不再叠加运动热量。CIRQA 该字段量纲尚待对表。 |
| 高强度活动 | 只接受单独的高强度分钟，单位 min。DEMO 提供独立值 8。原直连服务 10 只解出合并强度分钟，不能拆出高强度部分。没有单独值时显示 --。按照 [Garmin 强度分钟规则](https://www8.garmin.com/manuals/webhelp/GUID-2492EDA1-1182-400B-8F43-D8B3211E4F3C/EN-US/GUID-63522E07-AD5E-4D2D-B680-3129A2300238.html)，中等强度每分钟计 1，高强度每分钟计 2。总计 20 可能是中等强度 20 分钟，也可能是高强度 10 分钟。昨日可用同一手环 FIT 55.34 末次上报，分段字段不累加。 |
| 可选活动时间、训练准备度 | 服务 26、25。仅在设备公告该能力或提供有效值时追加。 |
| 顶栏电量 | 这是手环剩余电量，和身体电量无关。断线时清除实时数字，曲线只保留仍在窗口内的历史。 |

[实时 HRV](LiveHRV.swift) 接受 300 至 2000 ms 的 RR。MultiLink 和 GATT 独立计算，不混用两路间期。切换包格式会重新累计。间期始终相同或结果超过 2.5 秒时不显示当前值。[HRV 指标综述](https://pmc.ncbi.nlm.nih.gov/articles/PMC5624990/) 介绍了 RMSSD 的含义。

- 两字节包只含 RR。需连续累计满 60 秒，至少 31 个有效间期。相邻变化超过 25%、到达间隔与 RR 偏差超过 240 ms 或 RR 的 35%、累计漂移超过 350 ms 时重新累计。接收时间只用于检查连续性，近乎定时的快照也可能被排除。
- CIRQA 实测的六字节 MultiLink 包前两字节是 RR，后四字节是小端计数器，按每秒 4096 次计时。计时差与本次 RR 相差不超过 2 ms，且相邻 RR 变化不超过 25%，才算有效相邻对。缺口占用窗口时间，不跨缺口求差。完整 60 秒内有效时长至少覆盖 80%，有至少 30 对且最新一对有效才计算。设备计时与接收时长不符时会等待核对或重新累计。

HRV 旁显示收集进度、覆盖率不足或等待状态。悬停可查进度、有效对数、覆盖率或中断原因。运行状态 liveHRVStatus 只提供分路统计，不含逐搏值。

## 趋势图与缺测

- 今日的小图用 82 列显示刚结束的 900 秒，每列约 10.98 秒。所有列对齐固定时间，未完成的列不画点。直连优先，同一来源取较新一笔。HRV 只画完成计算的结果。空列不做插值。心率图固定在 40–180 次/分，呼吸 4–32 次/分，HRV 0–140 毫秒，血氧 86–100%，身体电量和压力各 0–100%。超出绘图范围的点贴边，数字和记录保留原值。这些仅为绘图刻度。
- 实时数字只用本次连接的当前有效值，不拿旧读数或补录填空。当天累计指标跨日后等新读数。呼吸频率超过 120 秒、身体电量超过 900 秒未刷新时显示双横线。15 分钟图中仍可能有历史点。
- 在 Mac 蓝牙面板点「同步记录」可读取手环已保存的近期文件。部分 FIT 类型 4 的第 18 号会话消息会把时间戳写成开始时刻，此时用字段 7 的有效经过毫秒数还原结束时间。字段 8 只负责计时，不填补缺少的经过时长。按计时过滤不足 30 秒的活动，没有计时则按经过时长。此筛选只影响历史和分析中的运动记录，保留原始文件和手环累计的强度分钟。

## 手环闹钟

- 在 Mac 右上角蓝牙面板的「手环闹钟」点「读取」。Mac 直连手环，读取列表不会进入新增页。只允许编辑已识别的单次闹钟，重复项只读。
- 点「添加单次闹钟」或「修改」，选定时间和智能唤醒后点「保存」。开关切换立即写入，删除需确认。新建时手环可能先生成默认项。写入未获确认也可能已经生效，程序不会自动重试，请先重新读取核对。
- CIRQA 真机已回读确认新增单次闹钟并开启智能唤醒、从 14 时 37 分改到 14 时 38 分、关闭、重新启用和删除。[官方手册](https://www8.garmin.com/manuals-apac/webhelp/cirqasmartband/ZH-CN/GUID-B4FABD0F-6543-4188-AF47-A1744ED393E1-6254.html)说明智能唤醒可在预设时间前 30 分钟内根据睡眠状态择时振动。本次只核对了设置，未测试提前唤醒或到点实际振动。

## 昨日与历史

- 昨日取 Mac 当前时区的上一个完整自然日。按设备、指标、时间归档。每个有记录的分钟优先取直连末笔，缺少直连时才用带原时间的补录。全天图的六项体征按有效分钟等权计算昨日均值，其中「心跳间隔」取 RR，和实时 HRV、夜间 HRV 分开。计数器取末次观测。缺测留空，全天图和长期趋势图均不插值。末点表示最近可用记录。
- 在「昨日」面板上，悬停在指标名称或数值上可看简短说明。日内体征图每列最多一个点，悬停显示时间、来源或缺测。高强度活动图用短柱标出累计分钟数增加的时刻。两列长期趋势图各自标出起止日期，覆盖截至昨日的 56 个自然日，每天一格。悬停在图上可查日期和数值。不同口径不拼接。夏令时切换日按真实日长绘制，跳过同钟点比较。
- 睡眠总分综合时长与质量，睡眠质量看各阶段、心跳间隔变化和夜里醒来的情况，睡眠恢复看睡着时的压力和恢复。三项均取手环当天最后一个有效分数。
- 睡眠分期来自 FIT 275，图中分开标出清醒、浅睡、深睡和快速眼动睡眠。小睡另取 FIT 412，更新和删除记录优先于过期副本。睡眠心率和睡眠呼吸只取浅睡、深睡和快速眼动睡眠期间的实测值，排除小睡，各自至少有 30 个有效分钟才显示中位数。
- 身体电量的 ↑ 表示上升，↓ 表示下降，持平显示 0%。电量从 80% 降至 68% 时显示 ↓12%。悬停在电量趋势图上可查看起止值和变化方向。「电量消耗」用当天 9 时的读数减去 18 时的读数，两端各取前后 10 分钟内最近一笔。净降为负时显示上升。
- 「睡眠电量」按睡眠结束日归档。前一天 18 时至当天中午，只取与睡眠分期重合且排除小睡的读数。末 15 分钟中位数减首 15 分钟中位数，两端各至少 5 点，总计至少 30 点，首末相隔至少 1 小时，中间无超过 30 分钟的缺口。小睡另比较前后各 10 分钟，每侧至少 3 点，排除活动或其他小睡重叠。
- 步行缓和只比较明确记录为步行、与参照场次时长相差不超过 25% 的记录。取末 5 分钟的心率减去结束后第 5 至 10 分钟的心率。不会假设跑速、推演同速跑心率或套用标准一分钟恢复测试。
- FIT 229.0 的更新时间和 229.2 的数值除以 10 给出 VO₂max。区分运动、活动类别、校准及来源。没有此记录就不从普通心率反推。体能年龄只使用符合条件的步行来源，按 [FRIEND 表 3](https://pmc.ncbi.nlm.nih.gov/articles/PMC4919021/) 的男性跑台中位数做固定线性插值。25、35、45、55、65、75 岁分别对应 48.0、42.4、37.8、32.6、28.2、24.4 mL/kg/min，超界留空。这只是心肺体能参照，和佳明专有体能年龄、生物年龄含义不同。该参照不参与模型对身体状况的独立推断。
- 对于血压、ECG 波形、衰老速度和生物年龄，现有直连数据没有可验证的计算依据，面板不生成这些数值。

### 静息心率、夜间 HRV 与皮温

- [FIT 211](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py#L23213-L23229) 的字段 1 是当日静息心率，字段 0 是截至当天的 7 日滚动平均静息心率。两项直接取手环给出的读数，分别保留。睡眠心率另按有睡眠分期的实测记录计算。
- [FIT 370 和 371](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py#L25599-L25733) 用 RMSSD 表示心跳间隔的变化，单位为毫秒。370.0 是近七天夜间平均值，370.1 是当晚平均值，370.2 是当晚最高的五分钟值。371.0 则记录各个五分钟时段的值。
- 「HRV 下限」和「HRV 上限」取 370.4、370.5，表示个人三周基线中平衡范围的下界和上界。370.3 是低水平区间的上界。面板直接使用 370.6 的[手环状态](https://www8.garmin.com/manuals/webhelp/GUID-4462687B-8DF5-4719-872E-E16754F9D4B0/EN-US/GUID-5247CEC7-AF06-44FB-B6AD-87C53D4F7941.html)，其中「平衡」表示近期七天均值落在个人基线范围内。
- [FIT 398](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py#L27113-L27136) 的字段 1 和 2 分别表示当晚和近七天夜间皮温相对个人基线的平均偏差，单位为摄氏度。

### 手环的睡眠评估

[Garmin FIT 346 的字段定义](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py#L26195-L26402)列出 12 项评分、醒来次数和睡眠平均压力。Garman 只显示手环实际提供的读数。分数越高，手环对该项的评价越好。分项不相加，也不互相代替。没有独立时间的读数仅在原文件详情里显示，不进入每日看板和分析。

| 字段 | 指标 | 怎么看 |
| --- | --- | --- |
| 6 | 睡眠总分 | 整晚的综合得分，睡了多久也算。 |
| 7 | 睡眠质量 | 睡眠阶段、心率变异性和夜间醒来情况。 |
| 8 | 睡眠恢复 | 睡着时的压力和恢复情况。 |
| 4 | 睡眠时长分 | 字段名为 `sleep_duration_score`。官方注释与质量分相同，保留原始评分，不据此推算睡了多久。 |
| 3、5、9 | 深睡评分、浅睡评分、快速眼动分 | 各个睡眠阶段的时长得分。 |
| 0 | 清醒综合分 | 手环给出的清醒时长分和醒来次数分的平均分。 |
| 1、2 | 清醒时长分、醒来次数分 | 分别评价夜里醒着的总时间和醒来次数。分数越高，评价越好。实际次数另看字段 11。 |
| 10 | 睡眠躁动分 | 睡着时翻动不安的情况。 |
| 14 | 睡眠中断分 | 睡眠被打断的情况。另有 FIT 471 的中断等级，两个字段分别显示。 |
| 11 | 醒来次数 | 夜里醒了几次，单位为次。 |
| 15 | 睡眠压力 | 睡着时的平均压力，排除清醒时段。原值除以 100 后显示。 |

## 一键分析

[提示词](Analysis.zh-Hans.md) 要求直接说明这次变化对你的实际意义，优先找同等条件下的差别，省略例行提醒和流水账。把线索明确的推测写成条件句，没依据的内容省去。按实际情况给出一个日常选择，不要求额外测量，不因字数重发。

- 最近半小时按五分钟分段。每分钟仅在内存里保留同一连接和通道末次有效的短时 HRV。只向摘要提供各段的中位数和记录分钟数。断开或跨日后不延用旧数据。
- 最近八个完整时钟小时与本小时的压力记录按分钟查找连续休息区，缺测和已知运动打断计数。相邻完整小时各至少 30 个心率与压力配对分钟才比较。按每 5 bpm 分组，取两边共有样本较多、各至少 10 分钟的一组。相同心率并不代表相同活动量。
- 昨天有明确的运动结束记录时，按最后一段运动是否在 19 点前结束分组，回看此前 56 天的次日睡眠总分、静息心率、夜间 HRV。每组每项至少有 5 对才列出中位数，不包括本次结果。缺少运动记录的日期不纳入对照。关联不能确定原因。

[PersonalAnalysis.swift](PersonalAnalysis.swift) 在本地比较当前读数、最近两个 15 分钟、今天、昨日、7 天、28 天和同一设备全库可比时段。本人同一时间段逐日等权，排除今天。至少 14 个有效日期且中位绝对偏差非零时使用 [MAD 稳健偏离](https://www.itl.nist.gov/div898/handbook/eda/section3/eda35h.htm)。过去 56 日用 [Theil–Sen 斜率](https://doi.org/10.1080/01621459.1968.10480934) 描述方向，排除小于 7 天的点对，跨度至少 21 天。另对过去 90 天中有明确运动和次日夜间 HRV 的成对记录，比较晚间与更早结束的运动，每组至少 5 对。

一键分析与询问的摘要均含今天和过去七天有记录的逐日汇总。只有历史数据时仍可提问。每次问题限 200 字，独立回答。仅在点击「一键分析」或发送本次问题时交给本机已登录的 Codex CLI，使用 OpenAI 云端 GPT-6.3 Astra 和 ultra 推理强度，使用临时会话、只读沙箱和标准输入。设备或连接变化、本地记录被重置、无可用信息时停止旧请求。网页不会启动 CLI。

## 已核对的资料

核对了 [Garmin 健康科技](https://www.garmin.cn/zh-CN/garmin-technology/health-science/) 入口及 21 个相关页面。功能清单和手环实际开放的数据是两个问题。

| 资料 | 在 Garman 中的取舍 |
| --- | --- |
| [光学心率](https://www.garmin.cn/zh-CN/garmin-technology/health-science/heart-rate-monitoring/)、[HRV 状态](https://www.garmin.cn/zh-CN/garmin-technology/health-science/hrv-status/)、[血氧](https://www.garmin.cn/zh-CN/garmin-technology/health-science/pulse-ox/)、[呼吸频率](https://www.garmin.cn/zh-CN/garmin-technology/health-science/respiration-rate/) | 当前间期、短时 HRV、夜间 HRV 和设备周状态分开。HRV 过高与过低都结合本人水平判断。 |
| [压力](https://www.garmin.cn/zh-CN/garmin-technology/health-science/stress-tracking/)、[身体电量](https://www.garmin.cn/zh-CN/garmin-technology/health-science/body-battery/)、[睡眠监测](https://www.garmin.cn/zh-CN/garmin-technology/health-science/sleep-tracking/)、[睡眠教练](https://www.garmin.cn/zh-CN/garmin-technology/health-science/sleep-coach/)、[小睡](https://www.garmin.cn/zh-CN/garmin-technology/health-science/nap-detection/) | 只解释已记录时段的恢复变化。小睡和睡眠需求分开。 |
| [活动追踪](https://www.garmin.cn/zh-CN/garmin-technology/health-science/fitness-tracking/)、[强度分钟](https://www.garmin.cn/zh-CN/garmin-technology/health-science/intensity-minutes/)、[消耗热量](https://www.garmin.cn/zh-CN/garmin-technology/health-science/calories-burned/)、[体能年龄](https://www.garmin.cn/zh-CN/garmin-technology/health-science/fitness-age/) | 区分高强度活动与加权分钟、消耗热量与运动热量。隐藏楼层。 |
| [ECG](https://www.garmin.cn/zh-CN/garmin-technology/health-science/ecg/)、[使用](https://www.garmin.cn/zh-CN/garmin-technology/health-science/ecg/use/)、[结果](https://www.garmin.cn/zh-CN/garmin-technology/health-science/ecg/results/)、[呼吸练习](https://www.garmin.cn/zh-CN/garmin-technology/health-science/breathwork/)、[饮水](https://www.garmin.cn/zh-CN/garmin-technology/health-science/hydration/)、[时差](https://www.garmin.cn/zh-CN/garmin-technology/health-science/jet-lag-adviser/) 及其他专项内容 | 没有传感器、主动记录或对应上下文时不推断，不增加设置项。 |
| [CIRQA](https://www.garmin.com/en-US/p/1989182/)、[Garmin Connect](https://apps.apple.com/us/app/garmin-connect/id583446403)、[Garmin FIT Profile](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py) 21.223 | FIT 211 静息心率、269 佩戴状态、346 睡眠评估、370/371 夜间 HRV、398 皮温偏差、470/471 中断记录等需有可归属时间。410 的睡眠需求沿用社区字段解释，待真机核对。 |
| [WHOOP Recovery](https://www.whoop.com/us/en/recovery/)、[Sleep](https://www.whoop.com/us/en/sleep/)、[Strain](https://www.whoop.com/us/en/thelocker/how-does-whoop-strain-work-101/)、[Journal](https://www.whoop.com/us/en/thelocker/the-whoop-journal/) | 借鉴个人基线、活动后恢复和跨日观察，只用有证据的条件作比较。未复制专有评分。 |


## 报告参考

短时静息 HRV 的群体均值仅用于解释量级，个人变化按相近条件下的记录比较。参见 [Nunan 等的短时 HRV 研究汇总](https://www.frontiersin.org/journals/public-health/articles/10.3389/fpubh.2017.00258/full#T6) 和 [Garmin HRV](https://support.garmin.com/en-US/?faq=04pnPSBTYSAYL9FylZoUl5)。血氧低值按分钟归并，描述手环显示和前后变化。参见 [Garmin 血氧测量](https://support.garmin.com/en-GB/?faq=o5GCOBW7RQ5JNSaLLDi6FA&tab=topics)、[MedlinePlus 血氧说明](https://medlineplus.gov/lab-tests/pulse-oximetry/) 和 [NHLBI 睡眠与呼吸](https://www.nhlbi.nih.gov/health/sleep-apnea)。


## 看懂手环数据

**先认清单位。** 血氧的 % 是血红蛋白携氧的比例。身体电量、压力和睡眠评分在 Garman 里也带 %，它们是分数。佳明公开了参与计算的因素，部分评分的权重和换算曲线保留在设备算法里。Garman 直接读取这些分数。下文单独标明了本地计算和待核实的字段。

### 心率和 HRV

**心率、心跳间隔。** 佳明用光学传感器追踪每次脉搏引起的血流变化。心率按每分钟跳多少次计，单位 bpm。心跳间隔是相邻两跳之间的毫秒数。节律稳定时，平均间隔约等于 60000 除以心率。心跳越快，间隔越短。

**实时 HRV。** 看心跳间隔一长一短的变化幅度。Garman 取最近 60 秒内确认相邻的间隔，两两相减，差值平方后取平均，再开平方，得到 RMSSD，单位 ms。CIRQA 带计时的消息至少要有 30 对有效间隔，覆盖这分钟的 80%。新心跳加入，旧心跳移出，读数随之变化。同样安静时，处在自己常见范围内偏高通常更接近放松。活动中下降很常见，呼吸节奏也会改变它。

**静息心率、7 天静息。** 佳明在 24 小时里找平均心率最低的连续 30 分钟，得到当天静息心率。7 天静息取截至当天的七日平均。静息心率反映安静时心脏跳得多快，HRV 反映每一跳之间怎样调整。

**夜间 HRV、最高 HRV、7 日 HRV。** 分别看整晚平均、当晚最高的五分钟值、近七晚平均。佳明通常用约三周夜间数据建立个人基准，此后持续更新。HRV 下限、上限是个人平衡范围，HRV 状态主要看七日平均和这个范围的关系。单晚变化反映短期起伏，多晚同向更值得关注。

[佳明静息心率算法](https://support.garmin.com/en-US/?faq=F8YKCB4CJd5PG0DR9ICV3A) · [HRV 原理](https://support.garmin.com/en-US/?faq=04pnPSBTYSAYL9FylZoUl5) · [HRV 状态](https://www.garmin.com/en-US/blog/fitness/understanding-the-hrv-status-on-your-garmin-smartwatch/) · [短时 HRV 研究](https://pubmed.ncbi.nlm.nih.gov/33142181/)

### 呼吸、血氧和皮温

**呼吸频率。** 一吸一呼算一次，按每分钟次数计，单位 brpm。呼吸会使心跳间隔有规律地伸缩，佳明利用这种变化估算呼吸节奏。活动增加时，身体需要更多氧气，呼吸通常会加快。分析安静时的变化要先看活动是否已经结束。

**血氧。** 红光和红外光穿过皮肤，设备根据两种光被吸收的差异估算血红蛋白携氧的比例。低海拔多数健康成人常见于 95% 至 100%。真实降低时，血液携带的氧减少，活动可能更费力。海拔、手腕动作、佩戴松紧和局部血流都可能影响读数。呼吸频率只反映快慢，血氧还受每次吸入的空气量和气体交换影响。

**皮温偏差、7 日皮温。** 前者是睡眠期间手腕平均皮温与本人基准相差多少摄氏度，后者是近七晚平均偏差。正值表示比平常暖，负值表示比平常凉。室温和保暖条件也会影响皮肤温度。

作为量级参照，健康成人安静时每分钟通常呼吸 12 到 18 次，心跳 60 到 100 次。训练程度、睡眠和活动都会影响两者。判断个人变化优先看相似状态下的长期记录。[成人静息参考](https://medlineplus.gov/ency/article/002341.htm)

[呼吸频率](https://support.garmin.com/en-GB/?faq=2yEgS0Pax53UDqUH7q4WC6) · [血氧测量](https://support.garmin.com/en-US/?faq=SK2Y9a9aBp5D6n4sXmPBG7) · [血氧读数影响因素](https://support.garmin.com/en-GB/?faq=o5GCOBW7RQ5JNSaLLDi6FA&tab=topics) · [夜间皮温](https://support.garmin.com/lt-LT/?faq=RDXq6E5Iaq9rD1l1kTObf6) · [血氧参考范围](https://medlineplus.gov/lab-tests/pulse-oximetry/)

### 压力和身体电量

**压力指数、睡眠压力。** 佳明用安静时的心跳间隔变化估算身体承受的压力。0 到 25 表示很低，26 到 50 较低，51 到 75 中等，76 到 100 较高。运动时手环可能暂停估算。睡眠压力取睡着时的平均值，排除清醒时间。压力、呼吸频率、HRV 共用部分心跳信号，三项同向时仍要核对活动或睡眠记录。

**身体电量。** 佳明综合 HRV、压力、睡眠和活动量，连续估算精力储备。活动消耗和休息恢复会累积。压力反映这会儿身体有多忙，电量还受之前消耗的影响。把电量当前水平和它正在上升还是下降分开看。

**睡眠电量、电量消耗。** Garman 取主睡眠末 15 分钟的电量中位数减去首 15 分钟的中位数，得到睡这一觉净补回多少。白天用 9 点电量减去 18 点电量，各取前后 10 分钟内最近的记录。结果是这段时间的净变化，已经包含其间休息补回的部分。

[佳明压力算法](https://support.garmin.com/en-US/?faq=WT9BmhjacO4ZpxbCc0EKn9) · [身体电量算法](https://support.garmin.com/en-US/aviation/faq/VOFJAsiXut9K19k1qEn5W5/)

### 睡眠与恢复

**睡眠时长、分期、小睡。** 佳明综合动作和心跳变化识别清醒、浅睡、深睡、快速眼动睡眠。实睡时长合计睡着的阶段，清醒时长单列。Garman 把当天互不重叠的小睡单独累计。睡眠心率、睡眠呼吸分别取主睡眠中有记录的每分钟读数的中位数，每项至少需要 30 个有效分钟。

**睡眠总分、睡眠质量、睡眠恢复。** 总分综合时长、质量和恢复。质量参考睡眠阶段、HRV 和夜间醒来情况。恢复侧重睡着时身体的放松程度，参考心跳间隔变化和夜间压力。睡眠电量另看实际补了多少。各项有重叠，直接读取手环结果。

**睡眠需求、睡眠时长分。** 睡眠需求是接下来建议睡多久，佳明以年龄为起点，参考近期睡眠、活动量、HRV 状态和小睡调整。Garman 读取这个字段的方式仍待设备核对。睡眠时长分评价已经睡了多久，参考年龄所需时长。

**深睡评分、浅睡评分、快速眼动分。** 对应各阶段时长的评价。分数越高，表示手环对该项评价越好。实际时长和占比要看睡眠分期。

**醒来次数、醒来次数分、清醒时长分、清醒综合分。** 次数是事件数。次数分评价夜里醒了几次，时长分评价总共醒了多久，综合分取两项评分的平均。次数分越高，表示这一项表现越好。

**睡眠躁动分、睡眠中断分、睡眠中断。** 躁动分评价睡着时翻动的情况。中断分评价睡眠受打断的情况。中断等级另按无、低、中、高表示受影响程度。分数越高评价越好，等级越高说明中断越明显。

[睡眠追踪与评分](https://www.garmin.com/zh-CN/garmin-technology/health-science/sleep-tracking/) · [评分原理](https://www.garmin.com/en-GB/blog/garmin-sleep-score-and-sleep-insights/) · [睡眠需求](https://support.garmin.com/en-IN/?faq=mBRMf4ks7XAQ03qtsbI8J6) · [睡眠字段定义](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py#L26195-L26402)

### 活动和长期体能

**累计步数、活动时间、运动。** 手环用加速度计识别步行动作，从当天零点累计。活动时间是手环报告的日常活动分钟。运动按单独保存的活动记录统计，Garman 忽略不足 30 秒的短记录，优先使用扣除暂停后的计时。

**高强度活动、强度分钟。** 手环自动比较活动时心率和平均静息心率等信息来判断强度。中等强度每分钟计 1，高强度每分钟计 2。面板上的高强度活动只显示单独记录的实际高强度分钟，合并值无法拆分时留空。

**消耗热量。** 佳明总热量由静息消耗和活动消耗组成，单位 kcal。CIRQA 直连热量字段的换算仍待核实，暂不据此计算能量收支。

**训练准备度。** 支持此功能的设备综合昨夜睡眠评分、近期睡眠、HRV 状态、短期训练负荷、恢复时间和近期压力来评估今天做训练的准备程度。身体电量更侧重眼下的精力。

**步行缓和。** Garman 用步行最后五分钟平均心率减去停止后第 5 至 10 分钟平均心率。差值越大，表示这两个时段之间降得越多。解读时还要看结束时心率，以及相近时长步行后的变化。

**VO₂max、体能年龄。** VO₂max 表示最大运动强度下每公斤体重每分钟能利用的氧气量。佳明用活动速度与心率等估算。CIRQA 需要有心率数据的 15 分钟计时快走或跑步记录。佳明体能年龄综合年龄、静息心率、高强度活动和体重指数或体脂率。Garman 目前按步行 VO₂max 在 FRIEND 男性跑台参考表中换算年龄，仅作心肺体能参照。

[步数](https://support.garmin.com/en-US/?faq=z1TfJCqajl8ZEZey72gg98) · [强度分钟](https://support.garmin.com/en-US/?faq=pNU9nnDzzGAHmEavp9rpY8) · [热量](https://support.garmin.com/en-CA/?faq=lkl4cwCLlK7ox362uGQEV7) · [训练准备度](https://www8.garmin.com/manuals/webhelp/GUID-F41EAFB3-6CC9-42DE-9C6C-9E358DBB0671/EN-GB/GUID-C21BE0C8-A08E-4DA1-B6C6-2E0E2DDDB372.html) · [CIRQA 体能年龄](https://www8.garmin.com/manuals/webhelp/GUID-D3BE589F-1A6C-4B6F-9ABC-07DB9AA6C739/EN-GB/GUID-33E5BD92-FD31-4EDA-ADD1-73BA64AC0AA6.html) · [CIRQA 摄氧量](https://www8.garmin.com/manuals/webhelp/GUID-D3BE589F-1A6C-4B6F-9ABC-07DB9AA6C739/EN-GB/GUID-F8F174D8-448B-4744-BD7D-FD1F00A3F400.html) · [FRIEND 参考表](https://pmc.ncbi.nlm.nih.gov/articles/PMC4919021/)

## 佳明技术文档与数据来源

[官方 FIT 协议](https://developer.garmin.com/fit/protocol/)说明手环文件如何记录消息、时间和字段。[佳明 FIT SDK 字段表](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py)给出字段名、单位和缩放系数。核对时按消息编号查找。

- 活动与体能使用 18 运动记录、55 日常活动、211 静息心率、229 摄氧量。Garman 对 229 号消息的字段 2 按原值除以 10 读取。
- 睡眠与体温使用 275 睡眠分期、346 睡眠评估、398 皮温、412 小睡、470 和 471 睡眠中断。346 的字段 11 是实际醒来次数，字段 15 的睡眠平均压力取原值除以 100。410 的睡眠需求映射仍待核实。
- 夜间 HRV 使用 370 汇总和 371 分段。370 的字段 0、1、2 对应七日平均、单晚平均和最高五分钟值，原值除以 128 得到毫秒。字段 4、5 是个人平衡范围两端，6 是手环给出的状态。
- Garman 昨日体征按每分钟的末次有效值统计，各分钟等权。优先使用手环直连记录，用带原始时间的历史记录补缺。累计指标取末次有效值。缺测与真实的零分开。
