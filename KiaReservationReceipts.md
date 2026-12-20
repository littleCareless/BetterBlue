# 中国区燃油车预约启动回执调查

2026-12-20，目标为 DL3C。原厂 Kia Connect iOS 5.06 中文资源、Android 5.06 可读实现与实际 HTTP 日志分别取证。时间线使用北京时间。没有下发指令、创建预约或主动读取车况。

## 证据能支持的结论

| 环节 | 原厂提示或数据 | 证据与边界 |
|---|---|---|
| 提交预约 | 预约成功 | iOS TOAST_ENGINESTART_SCHEDULE。Android 在提交回调检查业务成功后立即弹出并关闭页面。仅确认预约操作。 |
| 取消预约 | 取消成功 | iOS TOAST_ENGINESTART_SCHEDULE_CANCEL。Android 在取消回调判定，不是停机指令。 |
| 时段已满 | 所选择的时间段内已预约满，请重新选择启动时间 | Android 提交回调中 retCode=F、resCode=999。iOS 有同文案，未验证 iOS 的码值映射。 |
| 时间已过 | 预约时间已过，请重新选择启动时间 | iOS MSG_ENGINESTART_SCHEDULE_EXPIRE。未发现足以证明车端启动失败的关联。 |
| 到点执行 | 未取得预约专属成功、失败或超时回执样本 | 原厂没有在上述提交回调里等待车端结果。动态推送内容仍可能由服务端生成。 |
| 查询无记录 | 内层 retCode=00、retMsg=No Data Found | 只代表这次没有查到预约。不能据此宣布成功、失败、过期或取消。 |

依据为研究目录 CODEX_IOS_LOCALIZABLE_FULL.md:1053、1217、1542、1939、1963，IPA zh-Hans.lproj/Localizable.strings，以及 Android ui_new/EngineStartReservationActivity.java:308–344、360–372 和 res/values/strings.xml:2021–2022、2027–2028。Android 回调还允许 HTTP 204 进入读取响应体的分支，没有据此放宽 BetterBlue 的 HTTP 200、retCode=S、resCode=0000 判据。原厂温馨提醒描述所选时间段、24 小时内和次数约束，不是服务端必定准时执行的承诺。

## 实际响应复核

12 月 16 日导出的文本.txt 共 11 条 HTTP 日志。下表按时间排序，行号为原始导出，不附带账号、车辆或消息标识。

| 时间 | 操作 | 结果 | 原始行 |
|---|---|---|---|
| 15:45:02 | GET | No Data Found | 725–747 |
| 15:45:34 | POST | HTTP 200，S、0000，resMsg=SUCCESS。目标 15:57，时长 10 分钟 | 22–59 |
| 15:45:34 | GET | 回读目标日期、时间和时长一致 | 661–704 |
| 15:58:30 | GET | No Data Found | 462–484 |

四个响应各自包含一个不同的 36 字符 msgId。包括查询无数据的两次 GET。POST 的 msgId 值得作为候选关联键保留，但尚未证明它等于到点生成的 recordId、推送 msgId 或独立的执行任务编号。提交与计划时间相距 11 分 26 秒，从提交开始查 45 秒会过早结束。

15:58:23 获取的快照实际上报于 06:44:57，无法反映 15:57 的结果。后来 16:12:29 的发动机开启状态已晚于按计划计算的 16:07，缺乏启动来源，不能反推。证据见 out/betterblue-ios-20261218/README.md:9–14、29–30 和 CODEX_ASKS_FROM_RESEARCH_2026-12-17.md:58–59、112。

本机 12 月 20 日 00:52:32 UTC（手机时间）的通知历史缓存为 HTTP 200、S、0000、resMsg=[]。已核对空数组类型，未取得历史行。应用仅缓存每条路径最近的响应，且没有已证实的服务端保留期限、设备过滤或跨设备可见性规则。不能据此排除 12 月 16 日曾有推送、记录或短信。

## 通知渠道和关联字段

- Android network/CCSPServerApi.java:130、247、619–620 定义预约增删查。303–304 将 notifications/{vehicleId}/records 命名为远程服务历史。CCSPProtocolManager.java:1346–1356 使用 CCSP 车辆注册 ID。network/model2/BaseCCSPResponse.java:6–15 和 EngineStartReservationResponse.java:28–36 都有 msgId。EngineStartReservation.java:11–22 没有独立执行状态字段。
- network/model2/RemoteServiceHisGen2.java:6–17 与 RemoteSvcInfoGen2.java:6–27 区分外层 msgId 和每条记录的 recordId、action、record、result、createdAt、updatedAt、confirmedYn、deviceId、vehicleId。confirmedYn 不能替代 result。Python KiaUvoApiCN.py:739–793 按 recordId 查询普通命令，不能证明预约复用同一 ID。
- network/model2/PushMessageSubData.java:4–14 包含 appLink、msgId。ui_new/alibaba_push/AliPushUrlDataProcess.java:101–109 将 roa 的日期、标题、正文写入 roa_body，未声明它专门表示预约。CODEX_PUSH_NOTIFICATION_HANDOFF.md:303–305 对 roa 语义标记为推断。Android 收件逻辑部分为 native，不能推断 iOS 实际投递规则。
- CODEX_IOS_LOCALIZABLE_FULL.md:782、1324、1331 有远程控制结果通知及短信、推送提示。383、460、897、1067、1301、1693 有预约空调开始、结束和异常通知。network/model2/PushNotificationSettingCCSP.java:5–16、34–39、54–55 及 PushNotificationSettingCCS.java:5–16 区分 rcNotiYn 和 evhvacStartNotiYn、evhvacEndNotiYn。没有找到明确的燃油预约执行专用开关。不能要求燃油车用户打开 EV 开关来解决此问题。
- [起亚中国官网](https://www.kia.cn/owners/KiaConnect)、[中国区 Kia Connect 5.06](https://apps.apple.com/cn/app/id543516417)、[中国区 Bluelink 5.11](https://apps.apple.com/cn/app/id537941685) 公开说明支持远程启动，未找到预约结果渠道和编号匹配契约。CODEX_IOS_PINNING_AND_BRANDING.md:30–38 说明 Kia 包含两套品牌配置。本次未取得独立现代账号或实车回执，不能把起亚样本作为现代实测。
- KiaComparison/upstream 中四个项目的业务源码未找到中国燃油 reservation/engine 与到点执行事件绑定的实现。海外 EV 空调、充电预约的结果不能外推。

## BetterBlue 的处理建议

BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaChinaAPIClient.swift:966–1018 已在保存、取消后回读。BetterBlue/Views/EngineReservationView.swift:201、890–914 已区分保存、取消和未知。BetterBlue/BetterBlueApp.swift:920 起解析推送标题和正文，但没有为预约建立持久关联。现有短时后台查询只覆盖立即启动。

1. 保存预约时保留单车标识、预约版本、服务端时区、时间段、时长和 POST msgId。改约或取消后作废对应提醒，避免旧回执覆盖新预约。
2. 到点提示仅使用「已到预约时段，车辆启动结果待确认」。iOS 可以预排本地提醒，不能据此保证执行网络请求。不要在预约提交后持续轮询数小时。
3. 下次由车主正常预约时，在到点前后分别留存通知历史的脱敏差异，并对照原厂推送或短信、实际车况与时间。只查询通知记录，不主动刷新车辆。检查同车、操作类型、消息编号、时间及重约冲突。先排除「设置预约成功」记录，再判断是否有独立执行记录。
4. 有明确执行语义和可靠关联才显示「预约启动成功」或具体失败原因。只有时间接近、历史空白或预约消失时保持「暂未取得执行回执」。先积累成功及自然失败样本，不人为制造失败。

## 2026-12-20 实现及本轮验收

- BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaChinaAPIClient.swift:986–1002 在 POST 成功且 GET 回读匹配后交付原提交编号。1348–1374 复用同车通知历史，核查一次仅请求一次 GET。BetterBlueKit/Sources/BetterBlueKit/Models/KiaReservationReceipt.swift:4–72 区分空历史、未匹配、语义不清、明确结果和无响应。按记录编号、车辆范围、时间、正文及 result 交叉检查。采用计划时间起一小时内的 ISO 8601 记录作为候选，中文执行措辞与时间窗为保守的本地识别规则，尚无原厂实样验证。不同编号、纯预约保存成功、不明时间格式或缺少正文均不能认定执行成功。
- BetterBlue/Views/EngineReservationView.swift:129–215、928、985–1014 按账户和车辆保存最近一份凭据，查空时保留。到点前查空标注异常并撤销旧提醒。手动核查不会发送控车指令。BetterBlue/Models/Account.swift:2066 起生成北京时间的五分钟前和到点提醒，时间不足五分钟只排到点提醒。BetterBlue/BetterBlueApp.swift:692–698 和 BetterBlue/Views/MainView.swift:401–412 按本机预约版本处理提醒点击，进入页面后需手动核查。改约、取消须在本机获确认，其他客户端的变更需要重新获取才能同步。
- 独立构建输入覆盖 122 个 App、88 个内嵌包 Swift 文件。签名、Unity 依赖、ATS、刷新策略、认证门禁及 swift test 545 项通过。模拟响应覆盖 POST 与 GET 编号不同、错车、错号、过早记录、冲突语义、空数组、失败业务码等。
- iPhone 16 Pro Max 覆盖安装，普通重启后已核实进程目录。BetterBlue.debug.dylib SHA-256 为 1d017e06c26b0be11073966ae9e57d6d494090577430fca82d28feafd802f93a。手机自检报告 2026-12-20T01:23:30Z，scheduled=2，removed=true，delivered=true，reservation=NO_DATA，records=empty。自检使用独立测试编号排入、移除提醒，并单独投递五秒测试提醒。只读查询通过，不证明实际到点执行。未验证真实改约、点击跳转、发动机启动或预约执行专属推送。

## 2026-12-20 自动核查更新（待新版本真机验证）

本节替代上文的手动核查流程说明。仅本机持有提交编号、未取消且未提前消失的预约参与。BetterBlueKit/Sources/BetterBlueKit/Models/KiaReservationReceipt.swift 的 nextCheck 设定预约后 5、15、35 秒三个机会。BetterBlue/BetterBlueApp.swift 的 ReservationAutoCheck 仅查云端通知历史，延迟运行跳过错过的时点，一小时后停止。系统后台刷新不保证运行，锁屏时数据保护也可能阻止查询。终态或最后一次查询后尝试本地通知，需系统授权。该逻辑不证明 APNs 已开通，也不能保证原厂记录使用相同编号。手动核查继续保留。

Scripts/test-reservation-checks.sh 已通过调度、晚到、终止及持久化检查。未向车辆发令，未进行新版本安装或真实预约执行测试。上述旧版安装记录不适用于本节。
