# 指标和依据

面板只使用已识别手环的观测值及由这些观测值计算的变化。预览数据全部虚构。这里说明读数含义、取舍和验证条件，面板本身不显示算法说明。

## 实时读数

| 面板 | 数据来源与口径 |
| --- | --- |
| 心率、呼吸频率、血氧饱和度 | 直连服务 6、21、19。分别用 bpm、brpm、%。心率与呼吸仅用于驱动胸口节律和胸廓幅度。 |
| 心搏间期 | 毫秒 ms。服务 12 的单个间期是 RR。为兼容原日志，底层标识仍为 hrv。 |
| HRV | 只接受同一设备、同一连接、同一自然日连续到达的单个间期包。用最近完整的 60 秒计算相邻间期差的均方根 RMSSD，单位 ms。只有心率、固定快照、补录或整夜 HRV 时留空。 |
| 身体电量、压力指数 | 服务 20、13 返回的点数，单位 pts。运动可能导致压力暂停测量。分析会排除与明确运动记录重合的压力样本。 |
| 累计步数 | 服务 7 原报值，单位 steps。足部只在同设备的新鲜样本显示步数增加时发光。 |
| 消耗热量 | 沿用工程中服务 8 到 totalKilocalories 的定义，单位 kcal。它代表总消耗，不再叠加运动热量。CIRQA 该字段量纲尚待对表。 |
| 高强度活动 | 只接受单独的高强度分钟，单位 min。DEMO 提供独立值 8。原直连服务 10 只解出合并强度分钟，不能拆出高强度部分。当前解析器没有确认独立的直连来源，实机会显示 --。昨日可用同一手环 FIT 55.34 末次上报，分段字段不累加。 |
| 可选活动时间、推行次数、训练准备度 | 服务 26、29、25。仅在设备公告该能力或提供有效值时追加。 |
| 顶栏电量 | 这是手环剩余电量，和身体电量无关。断线时清除实时数字，曲线只保留仍在窗口内的历史。 |

RR 允许 300 至 2000 ms。相邻间期变化超过 25%、包间隔与 RR 偏差超过 240 ms 或该 RR 的 35%、总时间漂移超过 350 ms 都会中断计算。要求至少 31 个有效间期，连续时长达到 60 秒，最后一次有效结果不超过 2.5 秒。到达时间只用于排除明显不连续的序列。极规律的定时推送无法证明逐搏覆盖。CIRQA 的实际节奏和间期语义仍需真机核对。算法见 [LiveHRV.swift](LiveHRV.swift) 和 [HRV 指标综述](https://pmc.ncbi.nlm.nih.gov/articles/PMC5624990/)。

## 昨日与历史

- 昨日取 Mac 当前时区的上一个完整自然日。按设备、指标、时间归档。每个有记录的分钟优先取直连末笔，缺少直连时才用带原时间的补录。上方六个体征的昨日读数按有效分钟等权，计数器取末次观测。缺测留空，小时图与 8 周图互不插值。末点表示最近可用记录。
- 日内图按时间分列，每列最多一个点。历史图是截至昨日的 56 个自然日，每天有独立位置。不同记录口径不会拼成一条曲线。夏令时切换日按真实日长绘制，跳过同钟点比较。
- 睡眠分期来自 FIT 275。仅用明确的浅睡、深睡、快速眼动标记，排除小睡。睡眠心率、睡眠呼吸取同分钟实测值的中位数，每夜至少 30 个有效分钟。活动时间取不重叠且计时完整的运动记录。FIT 412 更新和删除记录优先于过期副本。
- 日间电量净降取 09 时与 18 时最近读数之差，每端允许偏离 10 分钟。睡眠期间的电量变化另取首尾各 15 分钟中位数，要求各有至少 5 点、共至少 30 点、首末相隔至少 1 小时且中间无超过 30 分钟缺口。小睡前后各取 10 分钟，每侧至少 3 点，排除活动或其他小睡重叠。
- 步行回落只比较明确记录为步行、与参照场次时长相差不超过 25% 的记录。取末 5 分钟的心率减去结束后第 5 至 10 分钟的心率。不会假设跑速、推演同速跑心率或套用标准一分钟恢复测试。
- FIT 229.0 的更新时间和 229.2 的数值除以 10 给出 VO₂max。区分运动、活动类别、校准及来源。没有此记录就不从普通心率反推。体能年龄只使用符合条件的步行来源，按 [FRIEND 表 3](https://pmc.ncbi.nlm.nih.gov/articles/PMC4919021/) 的男性跑台中位数做固定线性插值。25、35、45、55、65、75 岁分别对应 48.0、42.4、37.8、32.6、28.2、24.4 mL/kg/min，超界留空。这只是心肺体能参照，和佳明专有体能年龄、生物年龄含义不同。该参照不参与模型对身体状况的独立推断。
- 对于血压、ECG 波形、衰老速度和生物年龄，现有直连数据没有可验证的计算依据，面板不生成这些数值。

## 一键分析

[提示词](Analysis.zh-Hans.md) 要求直接对你说话，选最重要的变化，结合运动、睡眠、身体电量、压力和夜间 HRV 提出可能解释，给出一个可执行动作和复查条件。没有活动记录不等于静息，相关性不确立原因。页面不展示额外的依据列表。

[PersonalAnalysis.swift](PersonalAnalysis.swift) 在本地比较当前读数、最近两个 15 分钟、今天、昨日、7 天、28 天和同一设备全库可比时段。本人同一时间段逐日等权，排除今天。至少 14 个有效日期且中位绝对偏差非零时使用 [MAD 稳健偏离](https://www.itl.nist.gov/div898/handbook/eda/section3/eda35h.htm)。过去 56 日用 [Theil–Sen 斜率](https://doi.org/10.1080/01621459.1968.10480934) 描述方向，排除小于 7 天的点对，跨度至少 21 天。另对过去 90 天中有明确运动和次日夜间 HRV 的成对记录，比较晚间与更早结束的运动，每组至少 5 对。

模型接收有界的中文统计摘要。仅在主动发起分析时交给本机已登录的 Codex CLI，使用临时会话、只读沙箱和标准输入。设备或连接变化、本地记录被重置、无可用信息时停止旧请求。网页不会启动 CLI。

## 已核对的资料

核对了 [Garmin 健康科技](https://www.garmin.cn/zh-CN/garmin-technology/health-science/) 入口及 21 个相关页面。功能清单和手环实际开放的数据是两个问题。

| 资料 | 在 Garmean 中的取舍 |
| --- | --- |
| [光学心率](https://www.garmin.cn/zh-CN/garmin-technology/health-science/heart-rate-monitoring/)、[HRV 状态](https://www.garmin.cn/zh-CN/garmin-technology/health-science/hrv-status/)、[血氧](https://www.garmin.cn/zh-CN/garmin-technology/health-science/pulse-ox/)、[呼吸频率](https://www.garmin.cn/zh-CN/garmin-technology/health-science/respiration-rate/) | 当前间期、短时 HRV、夜间 HRV 和设备周状态分开。HRV 过高与过低都结合本人水平判断。 |
| [压力](https://www.garmin.cn/zh-CN/garmin-technology/health-science/stress-tracking/)、[身体电量](https://www.garmin.cn/zh-CN/garmin-technology/health-science/body-battery/)、[睡眠监测](https://www.garmin.cn/zh-CN/garmin-technology/health-science/sleep-tracking/)、[睡眠教练](https://www.garmin.cn/zh-CN/garmin-technology/health-science/sleep-coach/)、[小睡](https://www.garmin.cn/zh-CN/garmin-technology/health-science/nap-detection/) | 只解释已记录时段的恢复变化。小睡和睡眠需求分开。 |
| [活动追踪](https://www.garmin.cn/zh-CN/garmin-technology/health-science/fitness-tracking/)、[强度分钟](https://www.garmin.cn/zh-CN/garmin-technology/health-science/intensity-minutes/)、[消耗热量](https://www.garmin.cn/zh-CN/garmin-technology/health-science/calories-burned/)、[体能年龄](https://www.garmin.cn/zh-CN/garmin-technology/health-science/fitness-age/)、[轮椅活动](https://www.garmin.cn/zh-CN/garmin-technology/health-science/wheelchair-physiology/) | 区分高强度活动与加权分钟、消耗热量与运动热量、步数与推行次数。隐藏楼层。 |
| [ECG](https://www.garmin.cn/zh-CN/garmin-technology/health-science/ecg/)、[使用](https://www.garmin.cn/zh-CN/garmin-technology/health-science/ecg/use/)、[结果](https://www.garmin.cn/zh-CN/garmin-technology/health-science/ecg/results/)、[呼吸练习](https://www.garmin.cn/zh-CN/garmin-technology/health-science/breathwork/)、[饮水](https://www.garmin.cn/zh-CN/garmin-technology/health-science/hydration/)、[时差](https://www.garmin.cn/zh-CN/garmin-technology/health-science/jet-lag-adviser/) 及其他专项内容 | 没有传感器、主动记录或对应上下文时不推断，不增加设置项。 |
| [CIRQA](https://www.garmin.com/en-US/p/1989182/)、[Garmin Connect](https://apps.apple.com/us/app/garmin-connect/id583446403)、[Garmin FIT Profile](https://github.com/garmin/fit-python-sdk/blob/main/garmin_fit_sdk/profile.py) 21.223 | FIT 211 静息心率、269 佩戴状态、346.6 睡眠评分、370/371 夜间 HRV、398 皮温偏差、470/471 中断记录等需有可归属时间。410 的睡眠需求沿用社区字段解释，待真机核对。 |
| [WHOOP Recovery](https://www.whoop.com/us/en/recovery/)、[Sleep](https://www.whoop.com/us/en/sleep/)、[Strain](https://www.whoop.com/us/en/thelocker/how-does-whoop-strain-work-101/)、[Journal](https://www.whoop.com/us/en/thelocker/the-whoop-journal/) | 借鉴个人基线、活动后恢复和跨日观察，只用有证据的条件作比较。未复制专有评分。 |
