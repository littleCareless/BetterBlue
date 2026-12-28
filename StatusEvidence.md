# 燃油凯酷车况判据

资料按交付副本编号引用。6 为 CODEX_ALL_PROMPTS_AND_CRITERIA.md，8 为 CODEX_PROMPT_TRIGGER_ROOTS.md，9 为 VEHICLE_FIELD_SEMANTICS.json，10 为 CODEX_BATTERY_12V_SEMANTICS_AND_PROMPT.md。以下模型行号对应 BetterBlueKit/Sources/BetterBlueKit/Models/KiaVehicleReadings.swift。字段相对于 status。

| 字段与判据 | 显示 | 资料行 | 模型行 |
|---|---|---|---|
| battery.batSoc 为 0…255 的整数 | 蓄电池 SOC 原值，无百分号 | 9:2335、10:82–86 | 178–180 |
| evStatus.batteryStatus，Gen3 ≤10，其他 ≤20 | 仅动力电池适用，燃油版跳过。12V 不预测 4007 | 6:39–45、10:36–52 | 178–180 |
| engine、doorLock | 运行中或已熄火，已上锁或已解锁 | 9:2815–2848 | 181–182 |
| fuelLevel、dte.value 与 unit | 剩余油量百分数、剩余续航及单位 | 6:82–84、9:2487–2516、2866 | 183–190 |
| doorOpen、windowOpen 的 frontLeft、frontRight、backLeft、backRight | 仅接受布尔或 0/1 数值。任一确认为开即可提示，四处都确认关闭才显示全部关闭 | 6:62–66、9:2419–2486、2662–2729 | KiaBodyStatus.swift |
| windowOpen2 | 存在时整组优先。0 为关闭，1–3 为未关，未知位置不从旧组或上次记录填补 | KiaCabinTests、KiaVehicleReadingTests | KiaBodyStatus.swift |
| hoodOpen、trunkOpen、sunroofOpen 为真 | 引擎盖、后备箱、天窗已打开 | 6:62–66、9:2880、3029、2996 | 209–214 |
| airCtrlOn、defrost、deicer、steerWheelHeat、sideRearMirrorHeating、sideBackWindowHeat | 开启显示状态图标，关闭不亮 | 6:85、9:2747、2781、2798、2980、2930 | 215–223 |
| sleepModeCheck、transCond、drivingModeState | 休眠模式检查、变速箱条件为推断语义，驾驶模式只在技术信息中显示原值 | 6:86–87、9:2947、3013 | 224–228 |
| airTemp.value、unit | 空调设定温度。缺失或无效温标不显示度数，保留独立的空调开关 | 9:2303–2334 | KiaBodyStatus.swift |
| seatHeaterVentInfo 四座 drv、ast、rl、rr SeatHeatState | 0 关闭，沿用已有 3–5 通风、6–8 加热映射 | 6:85、9:2517–2580 | 144–151、234–241 |
| lowFuelLight 为真 | 低油量 | 6:56–59、9:2914 | 242–244 |
| breakOilStatus、engineOilStatus、washerFluidStatus 为假 | 请检查制动油、请检查发动机机油、请检查玻璃水。按用户最新指令及 6、8 的触发条件，优先于 9 中矛盾的样例 | 6:69–74、8:52、9:2764、2849、3046 | 245–251 |
| smartKeyBatteryWarning 为真 | 智能钥匙电池电量低，否则正常 | 6:76–80、9:2963 | 252–254 |
| tirePressureLamp.tirePressureLampFL、FR、RL、RR、All 各自等于 1 | 左前、右前、左后、右后、全车独立显示胎压告警，0 无报警，缺失和其他值不推断 | 6:48–54、9:2581–2661 | 255–260 |
| lampWireStatus 下 headLamp、stopLamp、turnSignalLamp 各线路为真 | 对应灯线路有报警 | 9:3062–3300 | 166–171、261–272 |

数据入口为 BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaChinaAPIClient.swift:1784，模型转换见 KiaVehicleReadings.swift:153，随报告保存见 BetterBlueKit/Sources/BetterBlueKit/Models/VehicleStatus.swift:181。车辆信息见 BetterBlue/Views/VehicleInfoView.swift:271、305、404，车况提示和胎压见 BetterBlue/Views/VehicleStatusDetailView.swift:121–155、181、464，钥匙管理已有 REST 车况见 BetterBlue/Views/DigitalKeyView.swift:39。测试见 BetterBlueKit/Tests/BetterBlueKitTests/KiaVehicleReadingTests.swift:28、59、67、89、104。未测试实车触发。
