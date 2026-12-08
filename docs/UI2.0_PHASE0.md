# UI 2.0 · Phase 0 工程审计与设计研究

日期：2026-12-09
范围：BetterBlue iOS 客户端（中国区 Kia Connect）
状态：Phase 0 完成；Phase 1 已落地可运行的 3D PoC（占位车模）

---

## 1. 工程审计

### 1.1 结构

| 区域 | 现状 |
|---|---|
| 入口 | `BetterBlue/BetterBlueApp.swift` → `MainView()` |
| 主界面 | `Views/MainView.swift` + `Views/Components/PersistentVehicleSheet.swift`（4200+ 行，分页、滚动、手势引擎） |
| 设计系统 | 本次新建 `BetterBlue/DesignSystem/`（DSColor / DSRadius / DSSpacing / DSShadow / DSTypography / DSCard / DSButton） |
| 车控组件 | `Views/Components/Vehicle/`（Hero / Metrics / QuickActions / StatusBar / TopView / QuickCommandGrid / TopControls） |
| 数据 | `Models/Account.swift`（BBAccount，1357 行）、`Models/Vehicle.swift`（BBVehicle，714 行） |
| 网络 | `BetterBlueKit`（本地 Swift Package 子模块），`KiaChinaAPIClient`、`ChinaCredentialStore`、controlToken 流程 |
| 目标系统 | iOS 26.0 / watchOS 26.1；App 与 Widget/Watch 共享 SwiftData 容器 |
| 资产 | `Assets.xcassets` 内仅 App 图标、颜色与 3 枚自定义 SF Symbol（`custom.car.side…`、`custom.car.top`、`custom.powerplug…`，均未被引用） |

### 1.2 关键结论

1. **没有任何 3D 资产**：仓库内不存在 `.usdz / .glb / .gltf / .obj / .blend / .fbx / .scn / .dae`。
2. **没有 RealityKit / SceneKit 代码**：本次之前，项目纯 2D SwiftUI。
3. **自定义符号可用但未用**：`custom.car.top` / `custom.car.side.rear.open.front.open`
   是 Apple 符号模板格式的单色 SVG，可直接 `Image("custom.car.top")`；
   作为真实模型到位前的俯视/开门插画是现成资产。
4. **业务层可完整复用**：车控指令、等待状态、MFA、错误详情、诊断、预约、
   用户设定（CPW）、NCCW、通知等入口都不需要重写；UI 重构不得改动
   `KiaChinaAPIClient`、`ChinaCredentialStore`、controlToken。
5. **布局代价**：现有 pager 的手势/滚动引擎是为「地图 + 浮层」设计的。
   UI 2.0 已把卡片改为整页（`restingTop = ceiling`、`edgeInset = 0`），
   地图降级为独立页面「车辆位置」。这条路可回滚：`cardLayout` 改回
   `collapsedCardHeight + cardOuterInset` 即恢复浮层行为。

---

## 2. 设计研究（小米汽车 App）

### 2.1 已获取的公开资料

- 官方 SU7 站（`xiaomiev.com/su7`）是**营销页**：全幅车辆摄影 + 短标题 +
  大数字规格，没有车控 UI。可借鉴的是"车辆影像占主导、数字排版收敛、
  大留白"的编辑式节奏，而不是界面结构。
- 车主实测评测（腾讯新闻 2024-05-16，SU7 创始版）对车控首页的描述：
  底部 4 个 Tab（车辆/社区/商城/个人中心），车辆页为首页；顶部是**剩余续航、
  车辆位置、车内温度**；向下滚动出现**胎压**与 **4 个车控功能**；车辆位置卡片
  点进去是停车位置与充电桩地图。
- App Store 上架报道（2024-03）描述车控页：顶部车辆外观（车模）+ 状态 + 续航；
  一排一键按钮（解锁车门、前行李箱、灯光）；下方服务入口（车辆定位、车内温度、
  空调状态、预约充电）。

来源：
- https://www.xiaomiev.com/su7
- https://news.qq.com/rain/a/20240516A09W8O00
- https://blog.wongcw.com/2024/03/26/小米汽车app上线苹果app-store-可在线上购车、远端车控/

### 2.2 局限（必须说明）

- 无法安装/运行官方 App，也无法获取官方界面截图；研究只基于官方宣传页与
  第三方上手描述，**未使用 AI 生成的概念图替代真实研究**。
- 因此 UI 2.0 的结构以用户提供的双层交互描述为准，小米公开资料只用于校准
  「车模占主导、信息分层、长列表 + 下拉变身」这一骨架。

### 2.3 与当前实现的对照

| 结构 | 小米（公开描述） | 当前实现 |
|---|---|---|
| 顶部 | 车模 + 状态 + 续航 | 实时 3D 车模（首屏上半）+ 状态胶囊 + 双指标卡 |
| 一键操作 | 解锁 / 前行李箱 / 灯光 | 锁 / 空调 / 充电 / 导航 四个圆形操作（只保留真实可用命令） |
| 服务入口 | 定位 / 温度 / 空调 / 预约充电 | 空调与充电状态条 + 功能格 + 长列表（诊断/预约/钥匙/行程/更多） |
| 下拉 | 未在公开资料中描述 | 顶部继续下拉 → 俯视车模 + 胎压 + 两排 8 宫格（可编辑） |
| 地图 | 位置卡片进入 | 「车辆位置」独立页（`VehicleMapSheet`） |

---

## 3. 3D 模型审计

### 3.1 候选与许可

| 候选 | 形式 | 状态 |
|---|---|---|
| Sketchfab「Kia Optima K5 2021」 | 免费 | 站点限制访问，无法确认下载按钮与许可 |
| Sketchfab「Kia K5 (print3deasy)」 | 免费，约 16.1 万顶点 | 同上；需检查材质与独立部件 |
| TurboSquid/3DExport/RenderHub「KIA K5 GT-Line 2021 (podshyvalov)」 | 付费 | 需购买账号，未获取 |
| CGTrader/Free3D「Kia K5 2021 · SQUIR」 | 129 美元 | 付费，未获取 |

**本轮未下载任何模型**：没有可用的账号/许可，且未经确认的资产不应进入仓库。

### 3.2 接入前必须确认（Blender 审计清单）

拓扑与面数（iOS 实时渲染目标 ≤ 15 万三角面，单材质槽 ≤ 20）· UV 与纹理
分辨率 · PBR 通道完整性（baseColor / metallicRoughness / normal / AO / emissive）·
车漆清漆层 · 玻璃透射 · 轮毂与轮胎分离 · **四门 / 尾门 / 后视镜 / 车灯是否为
独立节点并带正确轴心** · 坐标系（Y-up、车头朝向）· 缩放（真实米制）。

**没有独立部件就不得宣称支持车门/尾门/后视镜/车灯动画。** 当前占位模型只有
车灯是独立节点（材质切换），其余部件动画一律未实现，也未在 UI 上提供。

### 3.3 目标管线

`原始模型（保留不动）→ Blender 副本：清理拓扑/UV/PBR、拆分部件、设枢轴 →
导出 USDZ（≤ 8 万面、纹理 ≤ 2K 每张）→ App 内 RealityKit 或 SceneKit 加载`

---

## 4. 技术选型与验证

### 4.1 RealityKit 先试，结果不通过（模拟器）

- 按计划先写 `RealityView` + `PerspectiveCamera` + PBR 材质 + 定向光。
- iOS 26.5 模拟器（iPhone 17 Pro）：Metal shader 有编译日志，但界面为黑；
  随后整屏变黑、`simctl io screenshot` 持续黑屏，重启模拟器才恢复。
  同一容器内 SceneKit 可正常出图。
- 结论：**本次交付使用 SceneKit**（`SCNView` + `UIViewRepresentable`），
  RealityKit 代码路径保留为下一轮在真机上复验的候选；渲染器与场景构建
  已分离（`VehicleSceneView` / `VehicleNodeFactory`），替换成本低。

### 4.2 SceneKit PoC 已实现

| 能力 | 状态 |
|---|---|
| 实时 3D 渲染（PBR 车漆、玻璃、轮胎、灯） | ✅ 首屏可见（`/tmp/hero12.png` 验证） |
| 相机轨道 + 惯性 + 缩放（独立页 `-OpenPage scene`） | ✅ `allowsCameraControl` |
| 双击回到默认视角 | ✅ |
| 车辆状态驱动灯光（上锁熄灭 / 解锁点亮） | ✅ 材质切换，不作为指令成功依据 |
| 渲染生命周期 | ✅ `dismantleUIView` 释放场景，`rendersContinuously = false` |
| 首屏嵌入（非 sheet） | ✅ `VehicleHeroCard` 上半部分 |
| 阴影 / 环境光照 | 部分：主光 + 环境色；地面阴影待真机与真实模型再调 |
| 部件动画（车门/尾门/后视镜） | ❌ 占位模型无独立部件，未实现 |

---

## 5. 分阶段计划

| Phase | 内容 | 出口条件 |
|---|---|---|
| 0（完成） | 工程审计、设计研究、模型审计 | 本文档 |
| 1（进行中） | 3D PoC：SceneKit 管线、首屏嵌入、状态联动；模型采购/下载与 Blender 审计 | 真实 K5 USDZ 进仓库并在真机 60fps 旋转；占位模型被替换 |
| 2 | Design System 收口 + 首页高保真（深色优先，浅色一致） | 首页与真实 App 逐项对照截图；令牌 0 魔法值 |
| 3 | 状态联动与动画（指令中/已受理/成功/失败/未知） | 状态机驱动 UI，无"动画即成功" |
| 4 | 其余页面重构（车况/诊断/空调/位置/预约/通知/车辆管理/个人中心/登录） | 全部页面截图 + 功能回归 |
| 5 | Widget / Watch / 控制中心统一 | 各端截图 |
| 6 | 性能（真机帧率、内存、功耗）与回归 | 交互期间稳定 60fps；静止降频 |

### 当前阻碍

1. **模型获取**：需要你提供 Sketchfab/CGTrader/TurboSquid 账号下的下载文件
   （或已购模型的 FBX/GLB/BLEND），放进仓库后再做 Blender 审计与 USDZ 导出。
2. **真机验证**：3D 帧率、RealityKit 复验、阴影质量都必须在真机上做；
   模拟器的 Metal 截图不稳定（多次黑屏需重启模拟器）。
3. **官方 App 研究**：需要你提供真实车控首页截图（或录屏），
   才能做逐项视觉对照；当前结构以你的交互描述为准。

---

## 6. 本轮代码清单

- `BetterBlue/DesignSystem/*`（7 个文件）
- `BetterBlue/Views/Components/Vehicle/*`（7 个文件：Hero / Metrics /
  QuickActionGrid / StatusBar / TopView / QuickCommandGrid / TopControls）
- `BetterBlue/VehicleScene/VehicleSceneView.swift`（SceneKit 车模与交互）
- `BetterBlue/Views/VehicleMapSheet.swift`（车辆位置独立页）
- `PersistentVehicleSheet.swift`：整页布局、下拉控制台、8 宫格持久化、
  头部齿轮/刷新、中文状态文案
- `MainView.swift`：整页底色、`-SeedFakeAccount` / `-OpenPage map|settings|scene`、
  `.settings` / `.vehicleMap` / `.scenePoC` 路由
- `MoreView` / `VehicleStatusDetailView` / `AutoCareView` / `SettingsView` /
  `Date.swift` / `AppSettings.swift` 等：统一卡片与中文化
