# 普通蓝牙钥匙管理

仅当中国区车辆列表中当前车辆的 `detailInfo.bleFunc` 为字符串 `"1"` 时，在「我的」和「更多」显示入口。账号级列表可能含其他车辆，设备和车主分享按当前车辆查询。未返回列表、解析失败和网络失败均不能视为空列表。

## 接口证据

DKC 前缀为 `/api/v1/apps/dkc/dkcsa`。下表中 D 为注册设备 ID，U 为 JWT uid，C 为车辆注册 ID，V 为 VIN。LIVE_VERIFIED 表示有真实响应记录，STATIC_VERIFIED 表示有调用源码，SPEC 表示仍有待确认的参数。

| 用途 | 方法与路径 | 证据 |
|---|---|---|
| 车辆能力 | GET /api/v1/vehicles | LIVE_VERIFIED，iPhone 16 Pro Max |
| 四项数量 | GET data/owner/D/U/sharekeycnt | LIVE_VERIFIED，iPhone 16 Pro Max |
| 我的钥匙 | GET data/user/D/U/sharekey | LIVE_VERIFIED，iPhone 16 Pro Max |
| 设备 | GET data/owner/D/U/C/device | LIVE_VERIFIED，iPhone 16 Pro Max |
| 收到的请求 | GET data/owner/D/U/req/sharekey | LIVE_VERIFIED，iPhone 16 Pro Max |
| 发出的请求 | GET data/user/D/U/req/sharekey | LIVE_VERIFIED，iPhone 16 Pro Max |
| 车主分享 | GET data/owner/D/U/C/sharekey | LIVE_VERIFIED，iPhone 16 Pro Max，采用交接更正 |
| 车况 | GET data/car/D/U/V/status | LIVE_VERIFIED，iPhone 16 Pro Max |
| 修改别名 | POST mod/nick/sharekey | STATIC_VERIFIED，使用已收到钥匙的 virtualKeyAssetId |
| 取消本人请求 | POST mod/cancel/sharekey | STATIC_VERIFIED，divType 为 S，省略空手机号和资产 ID |
| 拒绝请求 | POST mod/refusal/owner/req/sharekey | STATIC_VERIFIED |
| 现有车辆详情、状态和位置页 | GET /api/v1/spa/vehicles/C/profile、status/latest、location | STATIC_VERIFIED，复用现有客户端，车况另有 v2 路径 |
| DKC 详情 | GET data/D/U/mUserUId/V/参数/detail/car | SPEC，末项为 S.getString2(2445) |
| DKC 位置 | GET data/car/D/U/mUserUId/参数/searchType/location | SPEC，searchType 同时作为请求头，未找到上层实参 |

DKC 的 mUserUId 由 setUserUId 独立设置。未把它猜成 JWT uid，也未向这两个 SPEC 路径发出请求。接受请求、绑定、申请、分享和实际用钥匙均提示使用原厂 App。没有发起 Irdeto 登录或蓝牙连接。

## 验证

在工程内的 BetterBlueKit 运行 `swift test --filter KiaBLEKeysTests`。Debug 启动参数 `-BLEKeyReadCheck` 使用已登录的当前车辆，打开管理页，输出读取结果和记录数量。检查不提交写请求。修改操作需在页面选择具体记录，提交后回读对应列表。


2026-12-13 在 iPhone 16 Pro Max 使用现有账号验证。7 个 DKC GET 均返回 HTTP 200 并解析成功。四项计数为 0，五个列表为空，车况返回一个状态对象。没有可修改的钥匙或可操作的请求，未执行 POST。非空记录展示与写入回读仍需实车账号有对应数据后验证。
