# 中国版 5.06 功能核对记录

本轮仅验证本地代码、模拟响应和无签名构建。研究目录为 kia-connect-replica/07-docs/research，只读。下文 API 文件位于 BetterBlueKit/Sources/BetterBlueKit/API/KiaChina，模型位于同包 Models。Java 路径以 02-decompiled/jadx-full/sources/com/ubivelox/bluelink_c 为根。行号按当前工作树。

## 成功判据

CODEX_WITH_TOKEN_SUCCESS_CHECKLIST.md:15–29、44–50，CODEX_API_CALL_MANUEL_FULL.md:61–78。新增 CCSP 查询要求 HTTP 200、字符串 retCode=S、resCode=0000，字典型数据还要求 resMsg。KiaServiceQuery.swift:17–44、100–114。无可识别字段显示「未返回可识别的项目」，不推断正常。没有修改历史控车指令的受理语义，受理不能证明车辆执行。CPW 需 HTTP 200 和 resultType=S。OAuth 按令牌协议解析。旧接口未做全量审计。

## 八个方向

1. 故障。CODEX_DTC_DIAGNOSTICS_FULL.md:10–31 的 17 个键与中文逐行对应 KiaDiagnostic.swift:4–20、25–41。35–57 的整数 1 判据对应 45–50。燃油车 dtcMOTOR 对应发动机。缺失、布尔、字符串不触发，非 1 不计入故障。KiaChinaAPIClient.swift:1833–1840 保存快照。BetterBlue/Views/Components/PersistentVehicleSheet.swift:1102–1112 显示首项和多项计数，AutoCareView.swift:63–73 展开详情，独立保留 NCCW 来源。文档 59–69 还列有非 DTC 项和 EV 分支，未把这些项目虚构成 24 个 DTC 字段。月报 POST setRptMonth 与 breakdown 见 88–92、CODEX_8_DIRECTIONS_UI_FULL.md:14。KiaServiceQuery.swift:23–27、60–69 展示 systemName 系统、title 标题、message 说明、ecuID 控制器编号、failureStatus 故障状态码、createDate 记录时间。缺失列表报错，空数组显示「本月故障列表为空」。
2. 预约。CODEX_RESERVATION_START_HANDOFF.md:3–13、37–46、142–150。KiaEngineReservation.swift:164–209 生成 prctIgniTime、igniOnDuration、airCtrl 和支持的选项。EngineReservationView.swift:53–54、425 起保留本车 heating1 加热能力。KiaChinaAPIClient.swift:931–982 三种方法均检查 HTTP 和业务码，创建和删除后回读。实车记录来自交接文档，本轮只测模拟响应。
3. 找车。CODEX_LOCATION_FINDMYCAR_FULL.md:10–31、45–48。VehicleMapSheet.swift:63–71、100–122 复用现有控车，用户确认后才发闪灯或鸣笛并闪灯。位置仍为 KiaChinaAPIClient.swift:1079 的既有 location 路径。未发 Gen1 svm 或 poll。network/CCSPProtocolManager.java:753–777 使用加密参数 29820 和事务头，不能只靠 PIN 拼装。未新增定时查询。
4. 代客。CODEX_8_DIRECTIONS_4TO8_FULL.md:12–28。VEHICLE_FIELD_SEMANTICS.json:2019–2025 样车 valetModeOption=0。BetterBlue/Models/Account.swift:534–545 仅明确为 1 才查 v2 status/valet。KiaServiceQuery.swift:82–84 的 valetMode、startDate、endDate、areaCheck 来自请求模型，响应同名字段仅作候选展示，未验证响应结构。未接入启停、围栏和限值写入。
5. OTA。同文档 42–48。ui_new/notice_upgrade/FragmentNoticeUpgrade.java:141–147 只设置 pageIndex。NoticeUpgradeItem.java:22–25 对应 contents、regdt、status。network/model2/HuversionResponse.java:5–13 对应车机型号、车机和地图版本、源和目标版本、更新及支持标记。KiaServiceQuery.swift:29–32、70–81、106–114。原厂 NoticeUpgradeResponse 可能仅含 resultInfo，缺少成功码时拒绝确认。紧急公告沿用 KiaChinaAPIClient.swift:1107。不执行升级。
6. 会话。同文档 54–68，CODEX_BINDING_H5_SOLVED.md:340–365。KiaChinaAPIClient.swift:36–48、324–401、1151。保留短信、账号、微信入口和 OAuth。当前客户端有匹配的登录 UUID、UARS JWT 和原 access token 才尝试 UARS 续期，禁重定向。只在内存保留配对，不跨客户端恢复。响应 data 中读取 accessToken、refreshToken、tokenType、expiresIn。成功码结构待实测。未确认时保留原静默登录回退。
7. 设置。同文档 74–95，CODEX_CPW_FINAL_HANDOFF.md:390–407、475，network/CCSPServerApi.java 中 backupDataSendToCar。KiaProfileBackup.swift:11–55 按 vehicleId 隔离 backupList，backupTitle、memo、regDate 用于列表，backupId 用于发送。MoreView.swift:277–346 点击创建或二次确认发送，返回受理后仍须核对。KiaChinaAPIClient.swift:905–923、1526–1568 收紧通知和旧 CPW 判据，profile、分享成员沿用 769、1180。KiaServiceQuery.swift:85–88 只读 network/model2/IdleAlertSettingIdle.java 和 IdleAlertSettingValet.java 的 maxNotiCount、idletime、speed、speedUnit，不猜单位。未接入 alertvalue 写入。
8. 导航。同文档 103–112，network/model2/FdgDetail.java:5。KiaServiceQuery.swift:89–95 仅展示有效 HTTPS fdgURL 的主机，点击才打开。VehicleMapSheet.swift:128–178 每车本机最多五个不重复地址，百度和高德使用网页搜索链接。未验证外部地图跳转。ui_v3/map/MapBaseActivity.java:529–542、650–658 的 POI src 使用加密索引 30685，未向车机发送 POI。

## 电池和 iOS

[电池字段依据](Battery12VEvidence.md)列出的六项现在由 VehicleStatusDetailView.swift:122–146 按存在性展示，之前「仅保存」的描述已更新。batSoc 无百分号。状态码、模式和两个参考值均为原值，不推断放电保护。4004、4006、4007、4008、4009 见 [提示与错误码](China506Alignment.md) 和 KiaRemoteFeedback.swift:13–25。刷新见 [刷新策略](RefreshEvidence.md)，未增加唤醒或 MQTT。另见 [Siri 和组件](SiriWidgetEvidence.md)、[证书和品牌](PinningBrandEvidence.md)。五个 ATS 主机不能等同于原厂 15 个条目。没有接入 Keystone、CarKey 或解密索引。

## 离线复核入口

BetterBlueKit/Tests/BetterBlueKitTests/Kia506Tests.swift 覆盖 17 个字段往返、错误类型、月份、链接和跨车过滤。KiaChinaRefreshTests.swift:9–95 以 URLProtocol 模拟 UARS、CPW、六种查询、缺失业务码和通知读写，186、348、416、455 起覆盖电池、拒绝码及预约回读。模拟响应不证明服务端采用这些结构。

## 本轮运行结果

- 在嵌套 BetterBlueKit 执行 `swift test --scratch-path /tmp/k5-506-package --filter 'Kia|CCSPResponseErrorTests'`，23 个套件、122 项通过。默认 .build 曾命中同级检出的旧模块路径，独立缓存构建通过。
- BetterBlue 的 Debug、generic/platform=iOS、CODE_SIGNING_ALLOWED=NO 构建通过。Scripts/check-china-alignment.py 对产物确认 7 个 Siri 动作、2 种组件配置、锁屏 Intent、Viewer scheme 和 4 个目标的 5 个 ATS 主机。未提供原包 pinning.plist 作本轮对照。
- Scripts/test-china-refresh.sh 通过，Scripts/check-vehicle-home.sh 运行的 Unity 生命周期场景通过。未安装真机、未操作真实账户或车辆、未验证 APNs 投递、外部地图和真实 TLS 连接。
