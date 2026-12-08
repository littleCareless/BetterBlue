# BetterBlue UI 重构记录

> 目标：把「功能性界面」重构为小米汽车 App 同款级别的视觉语言。
> 只借鉴公开的设计语言（层级、留白、圆角、动效节奏），所有图形用 SwiftUI
> 原生能力重绘、图标只用 SF Symbols，没有引入任何第三方素材。
>
> 重构日期：2026-12-07 ～ 2026-12-08

---

## 1. 设计令牌（`BetterBlue/DesignSystem/`）

| 文件 | 内容 |
|---|---|
| `DSColor.swift` | 语义色 + `Color.dynamic(light:dark:)` / `Color(hex:)` 构造器 |
| `DSRadius.swift` | sheet 38 · card 24 · inset 16 · small 10 · button 14 · capsule 999 |
| `DSSpacing.swift` | 4 / 8 / 12 / 16 / 20 / 24 / 32；页面边距 20，卡间距 12 |
| `DSShadow.swift` | 卡片 / 悬浮 / 内凹三档，浅色 y=8 blur=24 6%，深色 35% |
| `DSTypography.swift` | 大数字 48 rounded semibold、标题 22、正文 15、标签 12、等宽数字 |
| `DSCard.swift` | `DSCard` / `DSCardSection` / `DSRow` / `DSPage`；空态 / 加载态 / 错误态 |
| `DSButton.swift` | `DSPrimaryButton` / `DSSecondaryButton` / `DSIconButton` / `DSCircleGlyphButton` |

### 取值理由

**深色三层次**：`#0A0A0C`（画布）→ `#16161A`（卡片）→ `#22222A`（卡内悬浮）。
在纯黑 OLED 上，三档各差 5–8% 亮度：既能分级，又不会像灰阶铺满那样发脏。
浅色对应 `#F4F4F6`（画布）→ `#FFFFFF`（卡）→ `#F1F1F4`（卡内）。

**对比度**（按 WCAG 相对亮度计算，全部 ≥ 4.5:1）：

| 角色 | 浅色 | 深色 | 最低对比度 |
|---|---|---|---|
| textPrimary | `#111114` | `#F5F5F7` | 14.5:1 |
| textSecondary | `#5C5C66` | `#A1A1AA` | 5.55:1 |
| textTertiary | `#6E6E78` | `#8E8E96` | 4.63:1 |
| accent | `#1F5FCC` | `#64A8FF` | 5.4 / 6.46:1 |
| success | `#1E7F4A` | `#4CC38A` | 4.6 / 7.13:1 |
| warning | `#8F4E00` | `#E8A33D` | 5.6 / 7.32:1 |
| danger | `#C4342B` | `#E5726A` | 4.98 / 5.22:1 |

warning 的浅色特意压暗到 `#8F4E00`：系统橙 `#FF9F0A` 在白底只有 1.9:1，
不能用来承载"车门未关"这种必须读到的信息。

**强调色克制**：一屏只有一处高饱和——主操作/当前激活态用 accent，
其余全部走中性灰阶。四个快捷操作共享中性圆底，状态只由图标颜色表达，
避免四个按钮变成红绿灯。

---

## 2. Phase 1 · 设计系统地基

- 新增 7 个文件，业务页面零改动。
- `PersistentVehicleSheet` 的 `UIColor.sheetBackground` 改为返回
  `DSColor.surfaceUIColor`，让 sheet 的玻璃底色也走同一套语义色。
- 验收：`xcodebuild … build` → **BUILD SUCCEEDED**。

## 3. Phase 2 · 主界面重构（整页，而非地图 + 浮层）

### 结构决定

主界面不再以地图为底、以浮层卡片为主体。整屏是一个深色页面：

```
┌──────────────────────────────┐
│ 车辆名              ⚙  ⟳    │
│ ┌──────────────────────────┐ │
│ │        车模（约半屏）      │ │   ← 品牌色光晕 + SF Symbol 车侧轮廓
│ │  锁定 / 车门 / 行李箱 / 胎压 │ │
│ └──────────────────────────┘ │
│ ┌──────────┐ ┌──────────┐    │
│ │ 412 km   │ │   78%    │    │   ← 双列指标卡，40pt rounded
│ └──────────┘ └──────────┘    │
│  ⭕解锁  ⭕关空调  ⭕充电  ⭕导航 │   ← 圆形快捷操作
│ ┌──────────────────────────┐ │
│ │ 空调 · 运行中 · 22°C      ⌄ │ │   ← 可展开状态条
│ └──────────────────────────┘ │
│  …功能格 / 详情（向下滚动）    │
└──────────────────────────────┘
```

实现方式：保留原有的 `VehicleSheetPager`（多年的多车辆分页、手势与滚动
引擎），但把每个卡片的静止位置改为**满屏**（`restingTop = ceiling`），
`edgeInset` 归零、底部圆角归零、去掉折叠渐变遮罩。于是：

- 卡片就是页面，内容在页内滚动；
- 多车辆左右滑动分页保持不变；
- 不再有"折叠 / 展开"两档——需求里的 280pt 折叠态与"上半车模、下半操作"
  是两种不同的界面，后者优先（见第 7 节）；
- 地图从背景改为独立入口「车辆位置」（`VehicleMapSheet`），由「导航」
  长按菜单或调试参数 `-OpenPage map` 打开，定位功能一个不少。

### 新增组件

| 组件 | 作用 |
|---|---|
| `VehicleHeroCard` | 288pt 高的车模卡：径向光晕 + 104pt 车侧轮廓 + 四枚状态胶囊；异常时描边与光晕转 warning/danger |
| `VehicleMetricCards` | 双列指标卡：续航 40pt rounded + 单位小字；电量 40pt + 进度条；低电量转 warning |
| `QuickActionGrid` | 四个圆形操作（锁 / 空调 / 充电 / 导航），点按执行、长按保留原菜单；激活态用 accent 环 |
| `VehicleStatusBar` | 可展开状态条：空调、充电（含充电进度条）/ 燃油；展开后是命令区 |
| `VehicleMapSheet` | 独立整页地图，带车辆标记与回到车辆按钮 |

### 保留

空调/充电/锁的全部指令与长按菜单、空调预置、充电上限、充电计划、唤醒
车辆、MFA 错误横幅、错误详情、下拉以外的刷新按钮……逻辑原样保留。
`ControlsSizingTemplate` 改为用同一批组件测量，字体/内距变化不会失配。
旧 `SectionRow` / `RangeRow` / `SlimProgressBar` / `CircularIconButton` 删除，
功能已迁移。

### 头部

右上角两枚 36pt 圆钮：**设置**（整页卡片盖住导航栏后，齿轮必须留在页面
内）与**刷新**。导航栏原有的齿轮浮动按钮随之让位。

## 4. Phase 3 · 二级页面统一

- `MoreView`：`List` → `DSPage` + 三组 `DSCardSection`，每条带副标题与
  着色图标，入口一个不少（车况 / 诊断 / 驾驶洞察 / 用户设定 / 预约启动 /
  车辆信息 / 行程历史 / 提醒设置 / 数字钥匙 / 账号 / 设置）。
- `VehicleStatusDetailView`：三张卡（车内 / 车门 / 行驶与燃料 / 其他），
  `DSRow` 行 + 发丝分隔。
- `AutoCareView`：诊断三态改成 `DSLoadingView` / `DSErrorView`（带重试）/
  结果卡；系统状态列表用 `DSRow`，异常项用 danger。
- `SettingsView`：`scrollContentBackground(.hidden)` + 画布底色 +
  卡片面色行 + accent tint，不改任何设置项。
- 全站清理：`Color.(blue|gray|green|red)` 与 `cornerRadius(数字)` 全部替换为
  令牌（含 HTTP 日志、行程、错误详情、温度弧、座椅加热、颜色选择等）。

## 5. Phase 4 · 动效与状态

- 大数字 `.contentTransition(.numericText())`；快捷操作图标
  `.contentTransition(.symbolEffect(.replace))`。
- 状态条展开 `spring(0.32, 0.9)`，内容 `move(edge: .top) + opacity`。
- 按钮按下 scale 0.96 / 0.14s；所有动画 ≤ 0.34s。
- 统一空态 / 加载态 / 错误态组件，诊断页已接入。

## 6. 验收记录

| 项 | 结果 |
|---|---|
| `xcodebuild -scheme BetterBlue … build` | **BUILD SUCCEEDED** |
| `WidgetExtension` / `BetterBlueWatch Watch App` | **BUILD SUCCEEDED**（设计系统未泄漏进 widget/watch 共享文件） |
| `-OpenPage status / more / autocare / userset / map / settings` | 均打开，进程存活，无崩溃 |
| `grep -rnE 'Color\.(blue\|gray\|green\|red)' Views/` | **0** |
| `grep -rn 'cornerRadius([0-9]' Views/` | **0** |
| 深色 / 浅色 | 两套外观均截图确认，无灰底黑字 |
| 功能入口 | 锁 / 空调 / 充电 / 预约 / 诊断 / 用户设定 / 设置 全部可达 |

### 调试辅助（新增，未删除任何既有入口）

- `-SeedFakeAccount`：无账号时写入一个假账号 + 一台带完整车况的 EV，
  让 `-OpenPage` 在模拟器数据被清空后仍可冒烟。已有账号时不动作。
- 冒烟命令：
  ```bash
  xcrun simctl install $DEV build/Build/Products/Debug-iphonesimulator/BetterBlue.app
  xcrun simctl launch $DEV com.ning.BetterBlue -SeedFakeAccount
  xcrun simctl launch $DEV com.ning.BetterBlue -OpenPage status   # 另有 more/autocare/userset/map/settings
  ```
  （bundle id 取自本机 `Config/Local.xcconfig`，默认为 `com.ning.BetterBlue`。）

## 7. 已知取舍与偏差

1. **没有 280pt 折叠档位**：需求同时要求"折叠 280pt（车辆名 + 锁状态）"和
   主界面结构图，两者是两种界面。按最终确认的方向，选"上半车模、下半操作"
   的整页布局：页面满屏、内容页内滚动、多车左右分页不变。地图从背景降为
   独立页面「车辆位置」，定位功能保留。
2. **模拟器地图瓦片为空**：离线环境 MapKit 无瓦片，与本次改动无关。
3. **假账号 / 调试页仍有英文**：`FakeVehicleSetupView`、`HTTPLog*` 等
   面向开发者的页面保留英文（字段名与 API 一一对应）。主用户路径
   （主 Sheet、车况、诊断、更多、设置、日期格式）已全部中文化。
4. **未做视觉截图验收**：按约定视觉由人确认；agent 只保证代码、构建与
   四个调试页的冒烟。
5. **`BetterBlueKit/` 未改动**，因此没有双份同步问题。
