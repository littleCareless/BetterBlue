# 提示词：BetterBlue UI 全面重构（小米汽车 App 级设计语言）

## 角色与目标

你是 iOS 资深 UI 工程师 + 视觉设计师。任务是把 `~/Projects/K5Garage/BetterBlue` 这个 SwiftUI 应用，
从当前的「功能性界面」重构为 **小米汽车 App 同款级别**的视觉与交互品质。

**不做逆向、不复制任何厂商资产。** 只借鉴公开可见的设计语言（布局、层级、留白、圆角、动效节奏），
所有图形、图标、配色由你用 SwiftUI 原生能力重新绘制，使用 SF Symbols，不引入第三方素材包。

---

## 一、当前代码事实（已确认，直接采信，不要重新勘察）

| 项 | 现状 |
|---|---|
| 工程 | `~/Projects/K5Garage/BetterBlue/BetterBlue.xcodeproj`，scheme `BetterBlue` |
| 入口 | `BetterBlue/BetterBlueApp.swift` → `MainView()` + `.modelContainer(container)` |
| 主界面 | `Views/MainView.swift`（1037 行，地图 + 底部持久 Sheet） |
| 主 Sheet | `Views/Components/PersistentVehicleSheet.swift`（4359 行，**核心改造目标**） |
| 设计系统 | **不存在**。只有 `Utility/CustomColors.swift` + `Utility/Backgrounds.swift` 零散定义 |
| 数据模型 | `Models/Vehicle.swift` → `BBVehicle`（lockStatus / climateStatus / gasRange / evStatus / location / doorOpen / trunkOpen / tirePressureWarning / odometer / lastUpdated） |
| 账号 API | `Models/Account.swift`：`lockVehicle` / `unlockVehicle` / `startClimate(...)` / `stopClimate` / `startCharge` / `stopCharge` / `setTargetSOC` / `fetchAndUpdateVehicleStatus(for:modelContext:)` |
| 指令枚举 | `BetterBlueKit/.../VehicleCommands.swift` → `VehicleCommand`（lock/unlock/startClimate/stopClimate/startCharge/stopCharge/setTargetSOC/setChargingSchedule） |
| 弹窗路由 | `Views/Components/VehicleSheetPresentation.swift` → `enum` 含 `vehicleStatus / autoCare / more / engineReservation / userSettings / nccwTest` 等 |
| 调试入口 | 启动参数 `-OpenPage status\|autocare\|userset\|noti\|reservation\|more\|nccw`（**必须保留**） |
| 平台 | 中国区 Kia（`KiaChinaAPIClient`），中文本地化 |

---

## 二、设计规范（必须逐条落实）

### 2.1 设计令牌（新建 `DesignSystem/` 目录统一管理）

```
DesignSystem/
  DSColor.swift      语义色：surface / surfaceElevated / surfaceSunken / textPrimary /
                     textSecondary / textTertiary / separator / accent / success / warning / danger
  DSRadius.swift     卡片 24 / 内嵌 16 / 胶囊 999 / 按钮 14
  DSSpacing.swift    4-8-12-16-20-24-32 栅格
  DSShadow.swift     卡片投影：y=8 blur=24 opacity=0.06（浅色）/ 0.35（深色）
  DSTypography.swift 大数字 48pt rounded semibold / 标题 22pt / 正文 15pt / 标签 12pt
  DSCard.swift       统一卡片容器（圆角 + 材质 + 内边距）
  DSButton.swift     主按钮（胶囊、强调色填充）/ 次按钮（描边）/ 圆形图标按钮
```

**硬性要求**：所有页面禁止直接写 `Color.blue`、`.font(.system(size:))`、`cornerRadius(8)` 这类魔法值，
一律走 `DS*` 令牌。改完之后 `grep -rn 'Color\.(blue|gray|green)' Views/` 应为 0 命中。

### 2.2 视觉语言

- **深色优先**：默认跟随系统，但深色下必须是「近黑 + 层次分明」（`#0A0A0C` 底 / `#16161A` 卡 / `#22222A` 悬浮）
- **大面积留白**：卡片内边距 ≥ 20pt，卡片间距 ≥ 12pt，页面左右边距 20pt
- **大数字**：续航/电量用 44–52pt `rounded` 字重 semibold，单位小字后缀
- **克制的强调色**：全屏只允许一处高饱和色（品牌色），其余用灰阶表达层级
- **圆角统一**：卡片 24pt，内嵌块 16pt，胶囊按钮 999
- **图标**：统一 SF Symbols，线性 `weight(.medium)`，尺寸 20/24/28 三档

### 2.3 主界面结构（重构 `PersistentVehicleSheet`）

```
┌─────────────────────────────┐
│  [车辆名]           [刷新] │  ← 顶部，极简
│                             │
│       ╭───────────╮         │
│       │  车辆可视化 │        │  ← 大卡片：车型轮廓 + 状态光晕
│       │  锁/门/窗   │        │     锁定=冷灰，异常=警示色描边
│       ╰───────────╯         │
│                             │
│  ┌────────┐ ┌────────┐      │
│  │ 续航    │ │ 电量    │      │  ← 双列指标卡
│  │ 412 km │ │ 78%    │      │
│  └────────┘ └────────┘      │
│                             │
│  ┌──┐ ┌──┐ ┌──┐ ┌──┐        │
│  │锁│ │空│ │箱│ │寻│        │  ← 圆形快捷操作（2×4 网格）
│  └──┘ └──┘ └──┘ └──┘        │
│                             │
│  ┌──────────────────────┐   │
│  │ 空调 · 22°C · 已开启  │   │  ← 可展开的横向状态条
│  └──────────────────────┘   │
└─────────────────────────────┘
```

- 卡片纵向堆叠，**支持滑动切换**（`TabView(.page)` 或 `ScrollView` + `scrollTargetBehavior`）
- Sheet 支持多档位：`.height(280)` 折叠态（只显示车辆名 + 锁状态）→ `.large` 展开态
- 折叠/展开用 `.spring(response: 0.42, dampingFraction: 0.86)`

### 2.4 动效

- 所有状态切换（锁定↔解锁、空调开↔关）必须有过渡：图标 `.symbolEffect(.bounce)`，卡片背景 `.easeInOut(0.25)`
- 数字变化用 `.contentTransition(.numericText())`
- 下拉刷新：自定义「车辆呼吸」动效，不用系统默认转圈
- 禁止：超过 0.5s 的动画、弹跳过度的 spring、任何阻塞式全屏 Loading

### 2.5 导航

- 底部 TabView 三档：**车辆 / 服务 / 我的**
  - 车辆 → 主 Sheet 展开态
  - 服务 → 现有 `MoreView` 内容重组（Auto Care / 驾驶洞察 / 预约启动 / 用户设定）
  - 我的 → `SettingsView` + 账号管理
- 所有二级页面统一 `NavigationStack` + 大标题收起、返回按钮自定义

---

## 三、执行阶段（按顺序，每阶段可独立编译验收）

### Phase 1：设计系统地基
1. 新建 `DesignSystem/` 六个文件，实现上述令牌
2. 改造 `CustomColors.swift` / `Backgrounds.swift` 使其成为 DS 的适配层
3. **不改任何业务页面**，只保证编译通过

### Phase 2：主界面重构
1. 拆分 `PersistentVehicleSheet.swift`（4359 行）为：
   - `VehicleHeroCard.swift`（车辆可视化 + 锁状态）
   - `VehicleMetricCards.swift`（续航/电量/里程双列）
   - `QuickActionGrid.swift`（圆形快捷操作）
   - `ClimateStatusBar.swift`（空调状态条）
   - `PersistentVehicleSheet.swift`（仅负责组装 + 档位）
2. 实现折叠/展开多档位
3. 保留所有现有功能与回调，**不得删减**

### Phase 3：二级页面统一
1. `MoreView` / `SettingsView` / `VehicleStatusDetailView` / `AutoCareView` / `SafetyScoreView` 全部套用 DSCard
2. 统一列表样式：`.listStyle(.plain)` + 卡片分组，去掉系统默认分隔线
3. 全站中文化复查（禁止遗留英文标题）

### Phase 4：动效与打磨
1. 状态切换动效
2. 下拉刷新自定义
3. 空状态 / 加载态 / 错误态统一设计（`EmptyStateView` / `LoadingView` / `ErrorView`）

---

## 四、验收标准（必须全部满足）

| 项 | 标准 |
|---|---|
| 编译 | `xcodebuild ... -destination 'generic/platform=iOS Simulator' build` → **BUILD SUCCEEDED** |
| 运行 | 模拟器安装启动，`-OpenPage status` / `more` / `autocare` / `userset` 四个页面均正常渲染，**无崩溃** |
| 功能不减少 | 锁车/解锁/空调/充电/预约/诊断/用户设定/设置 全部可达 |
| 设计令牌 | `grep -rn 'Color\.\(blue\|gray\|green\|red\)' Views/` = 0；`grep -rn 'cornerRadius([0-9]' Views/` = 0 |
| 魔法数字 | 新增代码中无裸 `padding(13)` 类数值 |
| 中文化 | 界面无英文残留（专有名词如 Auto Care 可保留） |
| 深色模式 | 深色下对比度 ≥ 4.5:1，无灰底黑字 |

---

## 五、禁区（违反即失败）

1. **不做逆向**：不读 APK、不分析二进制、不抓包、不碰官方 App
2. **不复制资产**：不使用小米/任何厂商的图片、图标、字体、音效
3. **不减少功能**：现有任何一个入口、按钮、数据字段都不许消失
4. **不破坏中国区逻辑**：`KiaChinaAPIClient`、`ChinaCredentialStore`、controlToken 流程一律不动
5. **不改网络层**：`BetterBlueKit/` 只在必要时改，且必须同步到 `BetterBlue/BetterBlueKit/`
   （`rsync -a --delete --exclude '.build' --exclude '.swiftpm' --exclude 'build' BetterBlueKit/ BetterBlue/BetterBlueKit/`）
6. **不删调试入口**：`-OpenPage` 启动参数必须保留并可用
7. **不做视觉截图验收**：由用户自行确认视觉效果，你只保证代码与构建正确

---

## 六、工作方式

- 每完成一个 Phase 就编译 + 装模拟器 + 跑一次 `-OpenPage` 冒烟，确认无崩溃再进下一阶段
- 模拟器：`DEV=97785701-A43F-4165-B450-8E6071B58F7C`（iPhone 17 Pro / iOS 26.5）
  - `xcrun simctl install $DEV build/Build/Products/Debug-iphonesimulator/BetterBlue.app`
  - `xcrun simctl launch $DEV com.markschmidt.BetterBlue -OpenPage status`
- 日志：`xcrun simctl spawn $DEV log stream --level debug --predicate 'processImagePath CONTAINS "BetterBlue.app/BetterBlue"'`
- 遇到设计取舍，选「更克制、更少装饰」的那个方案
- 不要问「要不要我继续」，直接做到验收标准全绿

---

## 七、交付物

1. `DesignSystem/` 六个文件
2. 重构后的 `Views/`（拆分为上述组件）
3. `docs/UI_REFACTOR_NOTES.md`：记录设计决策、令牌取值理由、每个 Phase 的验收结果
4. 构建日志摘要（BUILD SUCCEEDED + 冒烟结果）
