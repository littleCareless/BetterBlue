# 凯酷 DL3C 12V 验收记录

研究文件相对 07-docs/research。模型相对 BetterBlueKit/Sources/BetterBlueKit/Models。中国区接口在 KiaChinaAPIClient.swift 中读取 status.battery，允许仅有电池数据的快照。VehicleStatus.swift 持久化并兼容旧读数。

| battery 下的字段 | 样例与处理 | VEHICLE_FIELD_SEMANTICS.json 行 | KiaAuxiliaryBattery.swift 行 |
|---|---|---|---|
| batSoc | 48，原始字节 0–255，缺失或越界隐藏 | 2335–2346 | 15 |
| batState | 0，状态等级，展示原值 | 2349 | 16 |
| powerAutoCutMode | 2，自动断电模式，展示原值 | 2363 | 17 |
| sjbDeliveryMode | 1，SJB 供电模式，展示原值 | 2377 | 18 |
| batSignalReferenceValue.batWarning | 65，展示原值 | 2405 | 19 |
| batSignalReferenceValue.batAlert | 0，展示原值 | 2391 | 20 |

从「控车 → 12 V 蓄电池」或「车况 → 内部 → 12 V 蓄电池」打开同一详情页。中国区显示 SOC 原值、车辆上报时间、手机获取时间和其他可用原码。缺失时保留入口。0 和 127 都保留原值，未确认百分比换算或特殊含义。模拟车辆明确标注模拟电量，单独使用 0–100 的本地百分比。两种来源互不填补。

依据 CODEX_BATTERY_12V_SEMANTICS_AND_PROMPT.md:15–19、30–62、71–86。行程电压、车机电源状态码（`0x2140A018`）、点火和车机延时断电模式均不参与 SOC 换算。智能钥匙低电仅按 smartKeyBatteryWarning 为真显示，详见[告警表](StatusEvidence.md)。

CODEX_IOS_LOCALIZABLE_FULL.md:281 的 STATUS_BATTERY 为「电池状态」。483、1941 的 BATTERY_LOW 和 LOW_EV_BATTERY 为「低电量」，1798、2011 的 BATTERY_MANAGEMENT 和 BATTERY 为「电池管理」，72 的 DISCHARGE_LIMITS 为「%@放电限值」。燃油车不显示动力电池管理、放电限值或 EV 低电图标。CODEX_ALL_PROMPTS_AND_CRITERIA.md:39–45 的 Gen3 ≤10、其他 ≤20 只适用于 evStatus.batteryStatus。

## 车机与原厂信号

进入「12 V 蓄电池 → 本地车机报告 → 参数说明 → 电池信号释义」可查 20 项原厂定义。它们在 DL3C 230717 的接收信号表中均为空映射。参数说明列出名称、位宽和已知语义，车机报告不产生这些读数。

| 类型 | 可搜索的名称 | 解释范围 |
|---|---|---|
| 网关荷电状态与提醒 | `Batt_SoC`、`Batt_SoCWarningValue`、`Batt_SoCWarningAlertMsgReq` | 荷电状态、告警值和消息请求各自独立，无法确认它们是否与云端字段同源 |
| 供电模式 | `ICUPowerAutoCutMode`、`CF_Gway_SJBDeliveryMode` | 模式标志不能证明车辆已断电 |
| 蓄电池传感器 IBS | `BS2_SOC`、`BS1_VBAT`、`BS2_OCV`、`BS1_IBAT_Conversion`、`BS1_TBAT`、`BS2_CNOM` | 端电压、开路电压、电流、温度、标称容量和剩余电量分别定义，换算关系待核实 |
| 健康与功能 | `BAT_SOH`、`BAT_SOF` | 暂无可靠百分比和车辆维修判据 |
| 质量及标志 | `BS1_BSInvalidFlag`、`BS1_ErrorResp`、`BS2_FSOC`、`BS2_FSOH`、`BS2_FSOF`、`BS2_FQSTAT` | 各为 1 位，不作为量值或执行条件 |
| 遥控钥匙 | `C_FOBBatteryStatusInfo` | 与车辆 12 V 电池、云端智能钥匙低电告警分别处理 |

`Scripts/check-k5-inspector.py` 对照 781 行协议表和 318 行信号语义表，核对名称、帧、偏移、位宽和空映射。云端 `batSoc`、网关 `Batt_SoC` 与 IBS `BS2_SOC` 都能用一个字节表示，这一点不足以确认比例或特殊值。127 按原码显示。

## 控车拒绝

仅 HTTP 400 且响应顶层 resCode 为字符串 "4007" 时使用 FAIL_BATTERYWARNING「因电池放电保护功能已启用，无法使用远程控制服务 请启动车辆后再使用」。不从任何本地数值判断。见 CODEX_IOS_LOCALIZABLE_FULL.md:624、CODEX_ALL_PROMPTS_AND_CRITERIA.md:93–101、CODEX_PROMPT_TRIGGERS_DEEP.md:104、179–180。`KiaRemoteFeedback.rejection` 负责匹配，与[其余四种提示](China506Alignment.md)共用 `APIClientBase.validateHTTPResponse` 的事件入口。主应用由 `BetterBlueApp.swift` 中的 `showCommandRejection` 展示弹窗，独立扩展通过操作错误返回文案。

## 防亏电

详见[现行车况刷新策略](RefreshEvidence.md)。上次读取超过 600 秒也不会在回前台时自动读取。打开详情页和导入报告均不请求车辆数据。页面按分钟更新上报时间提示和本地保护标记。4007 标记按账号记录，最长保留 30 分钟，表示近期有过服务端提示，无法定位到同一账号下的某一辆车。

手动刷新取得并采纳新车况后，可清除请求开始前已有的保护标记。请求发出后才收到的 4007 不会被旧回包清除。APIClientBase.swift 和 KiaChina/KiaVehicleHTTP.swift 取消进入后台时在途的车辆读取。保留用户主动锁屏控车，仅允许命令，不放行后台车况读取。

## 离线验收

运行 `bash Scripts/test-k5-kit-offline.sh` 检查字段、异常值、旧缓存、后台拒绝与取消、控车回执、保护提示和报告解析。再运行 `bash Scripts/test-k5-offline.sh`，在内存车库中验证中国区原值、模拟电量、标记时限与旧车况合并。用 `bash Scripts/test-china-refresh.sh` 检查前台手动刷新与账号隔离。各脚本的覆盖范围见[离线说明](docs/K5OfflineReview.md)。这些测试不测量实际耗电量，也不触发真实车辆的放电保护。
