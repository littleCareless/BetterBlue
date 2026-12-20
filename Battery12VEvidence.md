# 凯酷 DL3C 12V 验收记录

研究文件相对 07-docs/research。模型相对 BetterBlueKit/Sources/BetterBlueKit/Models。接口从 KiaChinaAPIClient.swift:1833–1840 读取 status.battery，允许仅有电池数据的快照。VehicleStatus.swift:181–188 持久化并兼容旧读数。

| battery 下的字段 | 样例与处理 | VEHICLE_FIELD_SEMANTICS.json 行 | KiaAuxiliaryBattery.swift 行 |
|---|---|---|---|
| batSoc | 48，原始字节 0–255，缺失或越界隐藏 | 2335–2346 | 15 |
| batState | 0，状态等级，展示原值 | 2349 | 16 |
| powerAutoCutMode | 2，自动断电模式，展示原值 | 2363 | 17 |
| sjbDeliveryMode | 1，SJB 供电模式，展示原值 | 2377 | 18 |
| batSignalReferenceValue.batWarning | 65，展示原值 | 2405 | 19 |
| batSignalReferenceValue.batAlert | 0，展示原值 | 2391 | 20 |

原厂未展示 12V SOC。BetterBlue 新增「蓄电池 SOC 48」，不加百分号或低电颜色。见 CODEX_BATTERY_12V_SEMANTICS_AND_PROMPT.md:15–19、30–62、71–86，KiaVehicleReadings.swift:153–180，BetterBlue/Views/VehicleStatusDetailView.swift:121–146、193（电池状态和时间），VehicleInfoView.swift:271–275，Components/PersistentVehicleSheet.swift:1562。行程电压不参与换算。智能钥匙低电仅按 smartKeyBatteryWarning 为真显示，详见[告警表](StatusEvidence.md)。

CODEX_IOS_LOCALIZABLE_FULL.md:281 的 STATUS_BATTERY 为「电池状态」。483、1941 的 BATTERY_LOW 和 LOW_EV_BATTERY 为「低电量」，1798、2011 的 BATTERY_MANAGEMENT 和 BATTERY 为「电池管理」，72 的 DISCHARGE_LIMITS 为「%@放电限值」。燃油车不显示动力电池管理、放电限值或 EV 低电图标。CODEX_ALL_PROMPTS_AND_CRITERIA.md:39–45 的 Gen3 ≤10、其他 ≤20 只适用于 evStatus.batteryStatus。

## 控车拒绝

仅 HTTP 400 且响应顶层 resCode 为字符串 "4007" 时使用 FAIL_BATTERYWARNING「因电池放电保护功能已启用，无法使用远程控制服务 请启动车辆后再使用」。不从任何本地数值判断。见 CODEX_IOS_LOCALIZABLE_FULL.md:624、CODEX_ALL_PROMPTS_AND_CRITERIA.md:93–101、CODEX_PROMPT_TRIGGERS_DEEP.md:104、179–180。BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaRemoteFeedback.swift:13–25 匹配，[其余四种提示](China506Alignment.md)共用 APIClientBase+ErrorHandling.swift:15–20 的事件入口。BetterBlue/BetterBlueApp.swift:509–550 展示弹窗，独立扩展通过操作错误返回文案。

## 防亏电

依据 CODEX_12V_BATTERY_DRAIN_OPERATIONS.md:36–45、78–101，CODEX_STATUS_REFRESH_LOGIC.md:306–310、333–339、366–371，CODEX_IOS_REFRESH_MECHANISM.md:78–100 的本车 CCS1 修正。无 MQTT、自动 prewakeup 或定时查车。冷启动、无缓存、切页、控车受理后均不自动读。下拉或点击刷新读取 status/latest。经历前台、后台、再回前台，缓存严格超过 600 秒才允许一次自动读取。见 BetterBlue/Models/VehicleRefreshCoordinator.swift:24–44、86–108、171–220 和 KiaChinaAPIClient.swift:1158–1189。地图手动刷新单查位置，见 BetterBlue/Views/VehicleMapSheet.swift:60–83。

APIClientBase.swift:135–149、KiaChina/KiaVehicleHTTP.swift:11–41 取消进入后台时在途的车辆请求，阻止后台读取。保留用户主动锁屏控车，仅允许命令，不放行后台车况读取。

## 离线验收

KiaChinaRefreshTests.swift:99–224 覆盖字段、异常值、旧缓存、后台拒绝与取消、六种控车路径和单次提示。五组相关测试共 41 项通过，Scripts/test-china-refresh.sh 通过，BetterBlue Debug 通用 iOS 无签名构建通过。未安装、未向车辆发送请求、未实测放电保护或耗电量。
