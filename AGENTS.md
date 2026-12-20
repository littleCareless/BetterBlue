# BetterBlue 维护入口

从本目录执行构建。应用工程是 `BetterBlue.xcodeproj`，scheme 为 `BetterBlue`。实际 API 包是本仓库里的 `BetterBlueKit/`，单独检查它的 Git 状态。历史 CHECKPOINT 记录中的阶段目录、手工重签和预览开关已过时。

## 首页和主题

- `BetterBlue/Views/MainView.swift` 管理底栏，`Components/PersistentVehicleSheet.swift` 管理列表、下拉进度和数据绑定。后者的实际路径从 `BetterBlue/Views/` 开始。
- `BetterBlue/Views/Components/Vehicle/HomePageComponents.swift` 中的 HomeHeroStage 是唯一首页车模入口。HomeDualCards 负责油量和温度，ProgressBarTrack 接收 0 至 100 的百分数。不要把空调设定值作为实测车温。
- `QuickCommandGrid.swift` 负责玻璃按钮，`TopControlsView.swift` 负责展开布局。VehicleHeroCard 只参与旧尺寸测量。GuestVehicleHome 是访客视图。
- 日夜外观只在「我的 → 通用设置 → 日夜主题」选择。ProfileView 和 BetterBlueApp 共用 profileAppearance，Unity 从 SwiftUI 获取配色。首页不加切换按钮。

## 唯一渲染和打包路径

- 3D 仅使用 Unity。Swift 桥接和相机在 `BetterBlue/VehicleScene/Unity/`，Unity 渲染源码在 `UnityVehicle/Assets/Scripts/`。滚动越界只限制投影位置，不得用视口相交与否决定 Unity 的开关。首帧未就绪、缺框架、失败时统一显示 VehicleArtwork.swift 中的 2D 图。不接入其他 3D 引擎。
- Swift/UI 改动直接用 Xcode 构建。首次检出或修改 Unity、着色器、模型、Unity 导出流程时先运行 `bash Scripts/build-unity-ios.sh`，它把 Unity 导出到 UnityVehicle/Runtime。Xcode 的 Embed Unity vehicle scene 阶段负责复制和签名。不要手工拼装 app，也不要直接编辑 Runtime、.unity-build、DerivedData 或 Unity 导出副本。
- 用 `bash Scripts/check-vehicle-home.sh` 检查渲染入口和生命周期。传入构建出的 .app 路径可另外检查签名、Unity Data、原厂图和依赖。安装前核对目标设备。真机日夜检查可用 Debug 启动参数 -VehicleDay 或 -VehicleNight，加 -VehicleHomeBottom 和 -VehicleEdgeCheck 可复现滚动越界。-VehicleImageCheck 单独验证 2D 占位。最后普通启动。区分单测、真机程序驱动和手指操作。
