# Filament 车模渲染 — 卡顿 / 无法下拉问题交接文档

## 0. 一句话现状
主 App 已默认用 Filament 渲染 Tesla Model 3（正式模型），真机上：车模显示正常、车漆白色正常、
背景透明无分割；但**水平拖动卡顿**、**首页下拉展开车控菜单失效**。本文给接手 agent 完整上下文。

## 1. 架构分层（自顶向下）

```
BetterBlue App (SwiftUI)
└─ HomePageComponents.swift / HomeHeroStage
   └─ VehicleSceneView (Router, VehicleSceneViewRouter.swift)
      ├─ VehicleSceneViewSceneKit   ← SceneKit 兜底（默认关闭）
      └─ VehicleSceneViewFilament   ← 当前默认，SwiftUI 包装
         └─ VehicleRenderer (Swift, @MainActor, ObservableObject)
            └─ VehicleRenderSurface (UIViewRepresentable, 包 FVRenderView)
               └─ FVRenderView (ObjC++ UIView, CAMetalLayer) ← 真正的渲染层
                  └─ Filament Engine v1.80.0 (Metal backend)
```

### 关键文件（绝对路径）
- 主 App 首页车模调用点：`BetterBlue/Views/Components/Vehicle/HomePageComponents.swift` 第 60-70 行
- 路由：`BetterBlue/VehicleScene/VehicleSceneViewRouter.swift`
- SwiftUI 包装：`BetterBlue/VehicleScene/VehicleSceneViewFilament.swift`
- Swift 渲染器：`Packages/VehicleRenderer/Sources/VehicleRenderer/VehicleRenderer.swift`
- SwiftUI 表面：`Packages/VehicleRenderer/Sources/VehicleRenderer/VehicleRenderSurface.swift`
- **ObjC++ 渲染层（核心）**：`Packages/VehicleRenderer/Sources/FilamentBridge/FilamentBridge.mm`
- 桥接头：`Packages/VehicleRenderer/Sources/FilamentBridge/include/FilamentBridge.h`
- 下拉/展开逻辑：`BetterBlue/Views/Components/PersistentVehicleSheet.swift`

## 2. 画布层（FVRenderView）详解 —— 最重要

`FVRenderView` 是 `UIView` 子类，`+layerClass` 返回 `CAMetalLayer`。它是 Filament 与 UIKit/SwiftUI 的**唯一交汇点**，
两个问题都出在这里。

### 2.1 渲染循环（当前是"按需渲染"，刚改，真机未充分验证）
- 早期版本：`CADisplayLink` 30fps 持续 `renderFrame()` → 真机卡。
- **当前版本**：已移除 DisplayLink。渲染只在事件发生时触发：
  - `VehicleRenderer.load()` 完成后 `asyncAfter 0.1s` 画首帧
  - `setCameraMode / setTransitionProgress / setOrbitYaw / setPart / setBodyColor` 各调一次 `renderFrame`
  - `FVRenderView.layoutSubviews` 里画一帧（首帧/旋转屏兜底）
  - `handlePan` 里每次拖动调一次 `renderFrame`
- 相关代码：`FilamentBridge.mm` 第 320-342 行 `renderFrame`、第 112-118 行 `layoutSubviews`

### 2.2 renderFrame 具体做什么（第 320-342 行）
```
1. 读 self.bounds → 乘 contentScaleFactor 得 px（真机 iPhone16ProMax scale=3，370x252pt → 1110x756px）
2. 若 drawableSize 变化 → 更新 CAMetalLayer.drawableSize
3. 若 _swapChain 为空 → createSwapChain(layer) + setViewport + setProjection(40°, aspect, 0.1, 1000)
4. 若 _cameraDirty → setCameraProgress（重算 lookAt）
5. setClearOptions(clearColor alpha=0, clear=true, discard=false) ← 透明背景
6. beginFrame → render → endFrame
```
**潜在性能点**：
- 每次 `renderFrame` 都重建 clearOptions（便宜）
- `_swapChain` 一旦建立不重建，但 drawableSize 变化时 Metal 内部会重新分配 drawable（**贵**）
- 真机 scale=3 意味着每帧渲染 1110x756，且是 TRANSLUCENT 混合 + 684K 三角面

### 2.3 相机与取景（第 223-256 行 setCameraProgress）
- 用 glTF asset 的 `Aabb`（局部坐标）算 `_bboxCenter` / `_bboxHalf`
- 取三轴最大半长 `longHalf` 作为取景依据（跨车型通用）
- `fitOverview = (longHalf/tan(fov/2))*0.88`（首页斜侧）
- `fitTopdown = (longHalf/tan(fov/2))*1.55`（展开俯视）
- progress 0→1 用 `mix` 在两视角间插值，这就是"下拉跟手相机动画"的实现
- `_cameraDirty` 脏标记：参数变化才重算 lookAt
- **注意**：`setCameraProgress` 里每 60 帧打一次 FVLOG（cc 计数器），不是性能问题但会污染日志

### 2.4 手势层（第 104-146 行）—— 下拉失效的关键
当前实现：在 `FVRenderView.initWithFrame` 里加了原生 `UIPanGestureRecognizer`：
```
pan.delegate = self
pan.cancelsTouchesInView = NO
[self addGestureRecognizer:pan]
```
- `gestureRecognizerShouldBegin`（第 120 行）：`fabs(v.x) > fabs(v.y)*1.3` 才启动，意图是"只识别水平，垂直放行"
- `shouldRecognizeSimultaneouslyWithGestureRecognizer` 返回 YES
- `handlePan`（第 131 行）：累计水平位移 → `_orbitYaw += dx*0.008` → `_cameraDirty=YES` → `renderFrame`
- SwiftUI 层的 DragGesture 已移除（之前用 simultaneousGesture 仍和 ScrollView 冲突）

**bug 已在最新构建修复（接手时确认）**：
原 `handlePan` 里的 `static float lastX = 0;` 是函数级静态变量：
- 所有 FVRenderView 实例共享（虽然当前只有一个）
- pan 结束（UIGestureRecognizerStateEnded/Cancelled）时**没有重置**
- 下一次拖动从 Began 分支设 `lastX = t.x`，但如果 translation 在 Began 时不是 0，dx 会跳变
- 这会造成"拖动突然跳一下"和异常渲染触发

**下拉失效的可能原因（给接手 agent 的排查方向）**：
1. 首页调用点 `HomePageComponents.swift` 第 67 行原本有 `.allowsHitTesting(false)`，
   我为了"让 3D 视图接手势"**已移除它**。检查当前文件确认是否真的移除了。
   移除后 3D 视图会吃触摸 → 可能反而阻断外层 ScrollView 下拉。
   这是最可疑的回归点：**恢复 `.allowsHitTesting(false)` 可能同时修复下拉**，
   但那样 3D 又收不到 pan，需要权衡（见第 5 节方案）。
2. `gestureRecognizerShouldBegin` 用 velocity 判断方向，快速垂直下拉时 velocity.x 可能瞬时大于 velocity.y，
   导致 pan 误启动并（即使 simultaneous）干扰 ScrollView。
3. `cancelsTouchesInView=NO` + simultaneous=YES 理论上不拦截，但 UIScrollView 的 pan 与自定义 pan
   同时激活时，若自定义 pan 的 `translationInView` 变化触发 `renderFrame`（同步 Metal 提交），
   可能阻塞主线程 → 表现为"下拉没反应/很滞涩"。
4. `layoutSubviews` 里调 `renderFrame`：下拉时 SwiftUI 会改 3D view 的 frame/position，
   触发布局 → 每帧 renderFrame → 主线程 + GPU 双重压力 → 下拉卡顿到像"拉不动"。
   **这条也很可疑**：下拉展开时 expandProgress 变化 → SwiftUI 重布局 → layoutSubviews → renderFrame，
   和 `setTransitionProgress` 的 renderFrame 重复，一帧可能渲染 2-3 次。

### 2.5 SwiftUI 包装层（VehicleSceneViewFilament.swift）
- 只做：加载资源、观察 `expandProgress` 调 `renderer.setTransitionProgress`
- `.onAppear` 不再覆盖车漆（保留 GLB 原色）
- 无手势（手势全在 ObjC++ 层）

## 3. 画布层与 SwiftUI 背景的关系（透明背景）
- 首页 `HomeHeroStage` 的独立渐变背景**已移除**，Header/3D/按钮区共用一个页面底色
- Filament 侧：`setBlendMode(TRANSLUCENT)` + `clearColor alpha=0` + `discard=false`
- `didMoveToWindow` 里 `layer.opaque=NO`、`backgroundColor=clear`
- 真机当前表现：**背景分割感已消失**（用户确认）

## 4. 模型与场景
- 正式模型：`BetterBlue/Resources/vehicle-model.glb` = Tesla Model 3（旧记录标注 FormDrive，模型授权未核实），18MB
  - 已用 Blender 做 ×0.01 缩放 + Z 轴 π 旋转，烘焙进节点 transform
  - 402,642 顶点 / 684,315 三角面 / 301 节点 / 58 材质 / 56 贴图
  - 部件动画节点（FormDrive 配置，已核对真实存在）：
    `door_lf_dummy / door_lr_dummy / door_rf_dummy / door_rr_dummy`（车门，绕 Z）
    `door_lf_glass.0_0` 等（车窗，滑动）
    `bonnet_dummy`（前备箱，绕 X）、`boot_dummy`（后备箱，绕 X）
- IBL：`vehicle-ibl.ktx`（cmgen v1.44 生成，当前 App 用 v1.80 加载）
- 光照：IBL intensity 30000 + SUN 50000（为白色车漆恢复过）；后处理已关

## 5. 卡顿分析要点（按可能性排序）
1. **重复渲染**：`layoutSubviews` + `setTransitionProgress` + `setOrbitYaw` 可能在同一帧多次调 `renderFrame`。
   下拉时 SwiftUI 重布局尤其严重。建议：加渲染节流（>=16ms 间隔），或去掉 layoutSubviews 里的渲染只留首帧。
2. **TRANSLUCENT + scale=3**：1110x756 每帧 alpha 混合 684K 面，真机 Metal 开销大。
   建议：拖动时把 `contentScaleFactor` 临时降到 1.5~2，松手恢复。
3. **静态 lastX bug**（见 2.4）：导致异常 renderFrame 调用。
4. **drawerSize 变化重建**：下拉改变 view 尺寸时若触发 drawableSize 变化，Metal 重分配贵。
5. 相机 dirty 逻辑：`setCameraProgress` 每次都执行完整 lookAt + FVLOG，虽不算重但可优化。

## 6. 无法下拉分析要点（按可能性排序）
1. **`.allowsHitTesting(false)` 被我移除**（HomePageComponents.swift 第 67 行）——最可疑回归点。
   原设计让 ScrollView 接管所有触摸。恢复它大概率修复下拉，但 3D  pan 会失效。
   **推荐方案**：恢复 `.allowsHitTesting(false)`，把水平旋转改到外层容器用 SwiftUI 手势 +
   `renderer.setOrbitYaw()`（注意：之前 SwiftUI simultaneousGesture 方案失败过，需换思路，
   例如只在 3D 区域右上角的独立 small hit area 处理，或用 `UIGestureRecognizerDelegate` 更精细地
   让 ScrollView 的 pan 优先、只在某些情况接管）。
2. `gestureRecognizerShouldBegin` 用 velocity 判方向不可靠（快速垂直下拉可能误判）。
   改成用 `translationInView` 累计位移判方向更稳。
3. `renderFrame` 在 pan 回调里同步执行，阻塞主线程 → 下拉"拉不动"的体感。
   改成 pan 只更新数据 + 标记 dirty，由统一的节流渲染器异步出帧。

## 7. 真机环境
- iPhone 16 Pro Max，iOS 开发者模式已开
- 构建：`xcodebuild -project BetterBlue.xcodeproj -scheme BetterBlue -configuration Debug \
  -destination 'id=DEVICE_ID' -derivedDataPath build-device -allowProvisioningUpdates CODE_SIGNING_ALLOWED=YES build`
- 安装：`xcrun devicectl device install app --device <UDID> <app路径>`（**不要先 uninstall**，会丢证书信任）
- 启动：`xcrun devicectl --timeout 15 device process launch --device <UDID> com.ning.BetterBlue -- -SeedFakeAccount`
- 证书信任：设置→通用→VPN与设备管理→开发者 App→信任（卸载会重置）
- 无真机截图工具（devicectl 无截图，未装 libimobiledevice），靠用户目视反馈

## 8. 用户明确反馈（真机）
1. 车模可拖动但**非常卡**
2. 背景透明分割感**已消失**（修好了）
3. 下拉展开**无效**
4. 车漆白色**正确**（修好了）

## 9. 已尝试且无效的方案（别重复）
- SwiftUI `.gesture(DragGesture)` → 吞掉下拉
- SwiftUI `.simultaneousGesture(DragGesture)` → 仍吞掉下拉
- 30fps CADisplayLink 持续渲染 → 卡
- 关后处理 + 相机脏标记 → 仍卡（用户最新反馈）
- 原生 pan + 按需渲染 → **当前构建，用户还没反馈效果**（本文基于这一版）

## 10. 建议接手顺序
1. 先看 `handlePan` 的 static lastX bug 并修掉
2. 加渲染节流 + 去掉 layoutSubviews 的重复渲染
3. 用 translation 而非 velocity 判横向
4. 如果下拉仍不行：恢复 `.allowsHitTesting(false)`，把水平旋转挪到外层容器
5. 若还卡：拖动时降 contentScaleFactor 到 2
