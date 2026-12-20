# BetterBlue 中国区 Kia Connect 5.06 核对记录

范围为燃油凯酷。资料相对 kia-connect-replica/07-docs/research，Swift 文件相对本仓库。源码、测试、构建产物分开核对。未在实车执行命令或更改授权。

## 控车反馈

中国区 HTTP 400 且顶层 resCode 严格为字符串时匹配。数字、空值和其他 HTTP 码不触发这些提示。CODEX_IOS_PROMPT_CROSSREF.md:9–13 和 CODEX_ALL_PROMPTS_AND_CRITERIA.md:93–101 给出共同判据。下表原文行号来自 CODEX_IOS_LOCALIZABLE_FULL.md，代码为 BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaRemoteFeedback.swift。

| resCode | iOS key | 用户文案 | 原文行 | 代码行 |
|---|---|---|---|---|
| 4004 | duplicate_request_msg | 上一指令还在执行中，请稍后再试 | 875 | 13 |
| 4006 | FAIL_LONGTIMEREST | 因车辆长时间没有运行，无法使用远程控制服务 请启动车辆后再使用 | 1667 | 14 |
| 4007 | FAIL_BATTERYWARNING | 因电池放电保护功能已启用，无法使用远程控制服务 请启动车辆后再使用 | 624 | 15 |
| 4008 | network_error_remote_control_resCode_4008 | 车辆系统(CCU)正在更新中,无法进行远程控制，请在更新完成后重试 | 218 | 16 |
| 4009 | network_error_remote_control_resCode_4009 | 车辆系统(HU)正在更新中,无法进行远程控制，请在更新完成后重试 | 445 | 17 |

- BetterBlueKit/Sources/BetterBlueKit/API/APIClientBase+ErrorHandling.swift:15–29 在通用 CCSP 处理前判定。控车路径 /control/ 和 /sbs-control/ 仅 HTTP 200、204 受理。登录、PIN 交换、预约等仍解析各自协议。KiaChinaAPIClient.swift:1205–1231 不自动查记录，原查询入口保留单次读取。
- CODEX_REMOTE_CONTROL_FEEDBACK.md:14、82–91 对应 KiaRemoteFeedback.swift:8–10。有推送登记为「传送成功 远程控制结果将以通知方式传达」，否则为「传送成功 远程控制结果将以短信方式传达」。用当前账号实例本次 APNs 注册成功作为推送可用的近似条件，新进程或独立上下文可能走短信文案。文案不证明通知或短信实际送达。
- BetterBlue/Models/Account.swift:1245、1261 发出受理反馈，APIClientBase+ErrorHandling.swift:19 发出拒绝事件，BetterBlue/BetterBlueApp.swift:509–550 显示提示和短时横幅，BetterBlue/Views/Components/PersistentVehicleSheet.swift:1459、1758、1802、1918 保留服务端文案并跳过二次查车。执行结果由原有推送路径另行显示。
- 通用错误根据 CODEX_ALL_PROMPTS_AND_CRITERIA.md:110–128、CODEX_REMOTE_CONTROL_FEEDBACK.md:110–127 和 iOS 资源表。KiaRemoteFeedback.swift:28–46 的 408 请求超时、455 请求超时请重新登录、458/461 请开通服务后使用、462 请开通增值服务包、464 登陆错误次数过多请稍后再试、465 服务口令错误分别见原文 1309、980、1940、1424、535、612 行。服务器错误走通用提示。450 只给认证引导，不自动提交短信或重发控车。Android 与简表存在分歧，超时分组采用简表并单列 554 和 556。
- BetterBlueKit/Tests/BetterBlueKitTests/KiaChinaRefreshTests.swift:99–328 覆盖 200/204、其他 HTTP 状态、五种代码的字符串与数字对照、msgId 不触发查询、近光灯协议及部分告警保存。

## 分项证据

[12V 蓄电池](Battery12VEvidence.md) · [车况字段](StatusEvidence.md) · [刷新策略](RefreshEvidence.md) · [Siri 和组件](SiriWidgetEvidence.md) · [证书和品牌](PinningBrandEvidence.md) · [钥匙 REST](RESTKeyEvidence.md)

## 验证

- BetterBlue scheme，Debug，generic/platform=iOS，CODE_SIGNING_ALLOWED=NO 构建通过。Scripts/check-china-alignment.py 接收产物目录及可选 --source-pins，核对编译产物的 7 个快捷指令、参数、认证、两种组件配置、锁屏动作、Viewer 和四个目标的 ATS。确认交互通过源码顺序检查，未在设备操作。
- 在嵌套 BetterBlueKit 运行 KiaChinaRefreshTests、KiaVehicleReadingTests、KiaBLEKeysTests、CCSPResponseErrorTests、KiaInstantClimateTests，共 41 项通过。Scripts/test-china-refresh.sh 独立通过。
- 未验证签名安装、真实 Siri 识别、锁屏认证、APNs 或短信投递、真实 TLS 的 iOS 系统选链及车辆执行。未接入 Keystone、BLE 控车、CarKey 或电动车功能。
