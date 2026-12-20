# 中国区起亚车况刷新

依据 CODEX_STATUS_REFRESH_LOGIC.md:333–339、368。以下为源码核对，策略脚本及构建通过，未发真车请求。

- BetterBlue/Views/MainView.swift:241–243 已传递首次激活及场景变化。BetterBlue/Models/VehicleRefreshCoordinator.swift:24–44、86–108 首次激活只登记，真正从后台返回时最多判断一次，短暂失焦不重置。优先用最近成功读取时间，旧缓存回退到 lastUpdated 或 syncDate。无缓存或无时间仅允许手动刷新。恰好 600 秒和未来时间均不自动读。
- BetterBlue/Models/VehicleRefreshCoordinator.swift:122、137、158、172–179、207–210 排除页面、换车、周期、命令完成、网络恢复、系统和手表请求。前台自动请求只读云端且仅尝试一次，手动请求保留调用方的 cached 选择。其他市场沿用原调度。
- BetterBlue/Models/Vehicle.swift:341–343 中国区不进入命令确认轮询。
- BetterBlueWatch Watch App/WatchVehicleView.swift:161、210、253 阻止自动请求，保留手动刷新云端快照。303、326 行在受理后直接返回。
- BetterBlue/Utility/LiveActivityManager.swift:292、309、405、439 拦截后台唤醒、调试活动、命令活动和循环读取。
- Scripts/test-china-refresh.sh:1 可用 bash Scripts/test-china-refresh.sh 独立检查生产策略的时间边界、前台生命周期和请求类型。

- BetterBlue/Models/VehicleRefreshCoordinator.swift:217、BetterBlue/Models/Account.swift:962–971、BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaChinaAPIClient.swift:1158–1189 对前台被动读取禁止会话及设备恢复后重试。KiaChinaRefreshTests.swift:31–39 验证 4002 仅一次请求。
- Widget/VehicleAppIntents.swift:148–163 保留用户明确触发的快捷指令刷新。BetterBlue/Views/DigitalKeyView.swift:158–173 初次加载仅查钥匙管理列表，手动刷新时才查钥匙车况。
