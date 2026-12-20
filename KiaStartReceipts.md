# 中国区远程启动回执（2026-12-20）

在 iPhone 16 Pro Max 上覆盖安装并普通重启，进程目录与新安装目录一致。Debug 2026.11.2 (75)，BetterBlue.debug.dylib 的 SHA-256 为 b5dfbf5943fa026f8c3c881b234f56caccf82ca5468177299ce36d14ee8269b2。

- 对照 KiaComparison/upstream/hyundai_kia_connect_api/hyundai_kia_connect_api/KiaUvoApiCN.py:739–793。BetterBlue/Models/Account.swift:1444–1468 在通过授权后发送一次启动请求，取得 msgId 后才启动限时查询。停止请求获受理、新启动替代、账号车辆变化时停止追踪旧指令。
- BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaChinaAPIClient.swift:1325–1376、1768–1785。仅请求 GET /api/v1/spa/notifications/{regId}/records。HTTP 200 且 retCode=S、resCode=0000，recordId 匹配后解析 success、fail、non-response。无匹配或结果未定则再等 5 秒，45 秒窗口内最多发起 8 次查询。网络错误不重发启动。不会因此查询车况、位置或调用 prewakeup。没有车端电流或唤醒测量。
- BetterBlue/BetterBlueApp.swift:537–550 展示结果并发送本地通知。后续增加了下文的后台执行窗口。
- 真机 Debug 参数 -TestKiaNotice 的报告时间为 2026-12-20T00:42:56Z（手机时钟），permission=2、localDelivered=true、records=VALID_LIST、remoteRegistered=false。只读一次，不保存列表正文。验证了查询和本地通知，未发启动指令。
- 使用 -allowProvisioningUpdates 和 BB_ENT_APP=Config/KiaPush.entitlements 对应的推送权限申请签名，Xcode 拒绝 Personal Team。安装包保留本机签名配置。需具备 Push Notifications 的 Apple Developer Program 团队、匹配的应用标识和描述文件，并由有权为该标识发送的服务端投递。起亚原厂通道是否允许第三方主题仍未知。
- swift test 共 542 项通过。KiaChinaRefreshTests.swift:9–59 使用 URLProtocol 测试启动到回执、编号匹配、业务码、间隔和取消。构建来源、ATS、签名、Unity、刷新与控车授权检查通过。

## 后台查询补充验收

iPhone 16 Pro Max 已覆盖安装并普通重启，进程目录与此次安装目录一致。当前 BetterBlue.debug.dylib 的 SHA-256 为 e7348c89f0036eb9aefaceeaa3a4e102b57380673b8a64a795377e021b0b058d。

- BetterBlue/Models/Account.swift:104–113、1459–1468 和 BetterBlue/BetterBlueApp.swift:458–470、572–590、678–701。在已受理并取得启动编号后申请有限的 UIKit 后台执行时间，等待系统接收本地通知请求后结束。iOS 到期回调会取消任务。45 秒是应用发起查询的窗口上限，系统可能更早暂停。无常驻服务，不保证强制退出、进程被终止或锁屏后仍能收到。
- BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaVehicleHTTP.swift:7–51。后台例外只匹配当前任务选定的注册 ID、起亚中国 HTTPS 主机、GET 和无查询串的通知记录路径。其他车辆、车况和位置仍被拒绝。KiaChinaRefreshTests.swift:326 起验证边界。swift test 543 项通过。
- 真机 Debug 自检 -TestBackgroundReceipt，启动约 5 秒后切换到系统设置。自检延时 10 秒只读一次记录，再提交明确标注自检的本地通知。手机报告时间 2026-12-20T00:50:58Z，background=true、records=VALID_LIST、delivered=true、stillBackground=true。未发送车控，未验证真实启动回执或 APNs。
- 用户配合按侧边键锁屏后进行了第二次独立自检。查询前后 devicectl 两次返回 passcodeRequired=true。新报告时间 2026-12-20T00:52:35Z（手机时钟），background=true、records=VALID_LIST、delivered=true、stillBackground=true。确认本次锁屏短时查询和本地通知送达，未验证系统是否展示横幅、持续 45 秒或真实启动结果。
