# 蓝牙钥匙 REST 证据与限制

资料根目录为 本地研究目录 `kia-connect-replica`。下文研究文件相对 07-docs/research，Java 文件相对 02-decompiled/jadx-full/sources/com/ubivelox/bluelink_c。

- CODEX_BLE_KEY_HANDOFF.md:278-310 更正路径参数顺序。交接记录仅确认计数、收到的钥匙和设备三个空结果。本次未访问账户。
- network/DkcProtocolManager.java:433,457 和 network/model/MyRequestKeyListResponse.java:7、OwnerReceivedRequestKeyResponse.java:7 支持请求列表。network/model/OwnersKeySharingListResponse.java:7、OwnersKeySharing.java:15-24 支持车主分享详情。network/DkcServerApi.java:71,137-140 与 network/DkcProtocolManager.java:508-516 对占位符数量及 viewMode 存在歧义，保留原查询，未确认非空响应或该路径可用。
- network/model/SharedKey.java:10-17、BleKeyDevice.java:7-9、KeyShareUserInfo.java:8-10 区分展示字段和 SDK 对象。列表只输出已识别的文本详情和对应操作需要的字符串标识，排除 virtualKeys、virtualKeyInfo 和嵌套用户 ID。未知字段不展示。
- network/DkcServerApi.java:58-60、network/DkcProtocolManager.java:174-191,213-218、network/model/BleKeyAliasChangeRequest.java:5-8 和 ui_v3/more/mycar/request/BleRequestFragment.java:70 支持保留别名、拒绝及撤回本人申请。divType=S 只用于撤回申请。写入未实测，原页面继续回读核对。
- KEYSTONE_RESEARCH_STATUS.md:180 给出 REST 目标。network/DkcServerApi.java:172-173 有分享 POST，但 CODEX_BLE_KEY_HANDOFF.md:315-325 未确认 mode，资产标识依赖 SDK。network/DkcProtocolManager.java:768-773 使用传入的控制令牌。不能拿收到的钥匙标识代替车主资产，也未构造分享写入。
- CODEX_IOS_LOCALIZABLE_FULL.md:711 描述收回效果。bluetooth/KeystoneManager.java:2818-2820,3039-3041 调用 SDK，未找到独立 REST 收回凭据和调用证据。没有将取消申请或 O 分支当成收回授权。
- BetterBlue/Views/DigitalKeyView.swift:4-50,115-126,208-234 是管理页面，车况改为手动刷新。未接入 SDK、本机蓝牙或数字钥匙 2。实现见 BetterBlueKit/Sources/BetterBlueKit/API/KiaChina/KiaBLEKeys.swift:50、65、123、154、177。KiaBLEKeysTests.swift 的 6 项离线用例通过。
