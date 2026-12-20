# Siri 与 Widget 对照

CODEX_IOS_SIRI_WIDGET_INTENT_DEFS.md:11–25 为原厂 7 项定义。采用 App Intents，message 选择车辆，subMessage 对空调为预设，其他为可选确认备注。原厂未公开对象内部字段，备注不进入网络请求。每项先要求本机认证，再通过 requestConfirmation(actionName: .run) 确认。返回对话表示传送受理，抛错表示失败或取消。未复制原厂 SiriKit 定义。

| 原厂动作 | 原文行 | 确认动作 | Widget/VehicleAppIntents.swift |
|---|---|---|---|
| EngineStart | 11 | 启动引擎，关闭空调选项 | 1110–1124 |
| ClimateStart | 12 | 开启空调，核对所选车辆的预设 | 1125–1139 |
| DoorLock | 13 | 车门上锁 | 1140–1154 |
| DoorUnLock | 14 | 车门解锁 | 1155–1169 |
| LightAndHorn | 15 | 闪灯鸣笛 | 1170–1184 |
| Light | 16 | 闪灯 | 1185–1199 |
| LightAndHornLowBeam | 17 | 近光灯鸣笛 | 1200–1214 |
| Configuration | 34 | 选择常用功能 | Widget/VehicleWidgetIntent.swift:14–95 |
| Lock Screen Configuration | 35 | 选择常用功能 | Widget/K5LockScreenWidget.swift:6–33 |

Widget/BetterBlueShortcuts.swift:3–99 注册快捷指令，保留停止、状态与刷新。Widget/VehicleAppIntents.swift:1023–1079 依据车辆 ID、VIN、可见性、燃油类型和中国起亚账户确认目标。近光灯鸣笛依据 Android network/model/TmuInfo.java:261–265、network/CCSPProtocolManager.java:1966–1969、network/CCSPServerApi.java:451–456 实现。BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaChinaAPIClient.swift:635–651 仅 remoteLightControlOption 明确为 0 时发送，CCS2 发送 lowbeam，普通协议走 horn。独立闪灯走 light，参见 CCSPProtocolManager.java:2023。

原文 39–50 行为锁屏图标清单。Widget/K5LockScreenWidget.swift:35–92 和 Widget/VehicleAppIntents.swift:998–1104 使用系统图标，支持圆形及矩形锁屏组件。13 种配置含锁车、解锁、启动、空调、熄火、两种鸣笛、闪灯、快速制冷制热、打开和关闭车窗及解锁后备箱。车窗、后备箱和近光灯鸣笛提交前查配置，配置器仍可列出未开通动作。未凭图标推断天窗、充电等接口。系统可能要求解锁。

Widget/VehicleTimelineProvider.swift:42–65 与锁屏时间线只读本地数据。Widget/VehicleWidgetView.swift:59–66、662–688 默认沿用首页，允许自选。原有控制中心动作继续保留。编译产物元数据通过 Scripts/check-china-alignment.py，尚未通过真实 Siri 或锁屏触发。
