> 当前构建和首页入口以 [AGENTS.md](AGENTS.md) 为准。以下历史阶段使用过的手动嵌入脚本、渲染开关和构建目录不再使用。

# Unity 车辆渲染迁移检查点

## 阶段 1 · 工程审查与技术选型

- `HomeHeroStage` 是真实首页和游客首页共用的车模入口。`VehicleSceneView` 路由 Filament / SceneKit，车辆详情也复用该路由。仅在两个首页入口接入 Unity，详情页继续使用原渲染器。
- 当前 `PersistentVehicleSheet` 同时将下拉进度交给车模相机、环境、车模上方留白与车控布局。Unity 路径将前三者固定，车控继续使用原生布局和进度。Filament 回退保持原交互。
- `MainView` 用透明度保留「控车」Tab 的视图，所以单用 `onDisappear` 无法暂停引擎。显式使用 Tab、ScenePhase、原生弹层和车模可见区域决定渲染活动。`BBVehicle`、账号与车控命令继续归原生所有。
- 验证命令 `xcodebuild -version`、`xcodebuild -version -sdk iphoneos SDKVersion`、`xcrun devicectl list devices`、`df -h .`。本机 Xcode `26.5 (17F42)`、iOS SDK `26.5`，未发现 Unity Editor 和 iOS Build Support，可用磁盘约 2.3 GiB。iPhone 16 Pro Max 当前不可用，iPhone 11 Pro 已配对。此阶段仅新增检查点。
- 目标版本 Unity `6000.7.0f1` LTS、URP `17.7.0`、设备构建 `arm64 / Metal / IL2CPP`。Unity 与 URP 组合按官方发布信息选定，Xcode、真机与 glTFast 实际兼容性待 Editor 构建检验。

### 官方边界与实现取舍

- [Unity 6.7 UaaL](https://docs.unity.com/en-us/engine/6000.7/manual/platform-specific/iphone/ios-developing/unityasa-library-ios) 和 [Objective-C Project Type](https://docs.unity.com/en-us/engine/6000.7/manual/platform-specific/iphone/ios-developing/structure-of-xcode-project) 确认导出 `UnityFramework`、嵌入运行、单 Runtime 和全屏渲染限制。SwiftUI 业务宿主可保留，Unity 导出须为 Objective-C。普通页面退出使用暂停，彻底退出后同进程无法重开。
- 实读 [uaal-example](https://github.com/Unity-Technologies/uaal-example) `e185c59` 的 [iOS](https://github.com/Unity-Technologies/uaal-example/blob/master/docs/ios.md)、[iOS Swift](https://github.com/Unity-Technologies/uaal-example/blob/master/docs/iosSwift.md)、原生 runner 及双向插件。采用 Data 加入 Framework、公开宿主方法与持久原生 UI 的思路。Swift 示例明确指定 Unity `7000.0.0a7`，用于理解宿主与消息流程，不能作为 6.7 的 Swift 导出兼容依据。参考 [nativePlugin-example](https://github.com/Unity-Technologies/nativePlugin-example) `553ef36` 的 C ABI、托管 P/Invoke 和线程边界。构建参考 [Batch Mode](https://docs.unity.com/en-us/engine/6000.7/manual/building-and-publishing/build-command-line)。
- 优先实读 [unity-swiftui](https://github.com/bdeweygit/unity-swiftui) `4937f31` 的 `Unity.swift`、`UIViewContainer.swift` 和 `PostProcessBuild.cs`。局部显示会移入 Unity 根视图，额外抓取 CAMetalLayer drawable 并关闭线程检查。采用独立宿主和导出后处理思想，局部根视图搬移、Metal drawable 探测与禁用诊断均不采用。
- 实读 [DavidPeicho 实现](https://github.com/DavidPeicho/unity-swiftui-example) `7cbdf5b` 及 [2020 文章](https://davidpeicho.github.io/blog/unity-integration-swiftui/)、[2021 修订](https://davidpeicho.github.io/blog/unity-swiftui-integration-revisited/)。旧例的 root view 重挂载、UIKit 生命周期修改和原生 UI 覆盖属于社区策略。实读 [UnityInSwiftUI](https://github.com/chiahsien/UnityInSwiftUI) `e21d87f` 的 README 与 NativeCallProxy，确认字符串载荷桥接可行，Unity 2020 示例不作为 6.7 兼容依据。
- 选择 Unity 保有自己的全屏 UIWindow，原生 UIWindow 承接 SwiftUI 控件，在车模槽位做透明合成。双 UIWindow 按公开 UIKit API 管理，属于本项目宿主设计，仍需真机验证。任何呈现失败都继续使用 Filament。
- [Unity Editor 条款](https://unity.com/legal/editor-terms-of-service/software) 和 [Industry 条款](https://unity.com/legal/industry-terms-of-service) 将汽车用途列为可能的 Industry 用途，并规定总财务指标、代客户服务口径与部署范围。当前缺少项目主体、服务关系与授权信息，尚不能确认 Personal 适用，也没有启用或承诺任何许可证。
- 后续创建 Unity 场景与版本化桥接、原生单例、正式主页渲染路由和构建脚本，再验证原生构建与设备运行。

## 阶段 2 · 原生宿主与消息协议

- 修改 `BetterBlue/VehicleScene/Unity/`、`BetterBlue.xcodeproj/project.pbxproj`、`MainView.swift`、`Components/Vehicle/HomePageComponents.swift`、`PersistentVehicleSheet.swift`。主 App 通过 Objective-C UaaL 入口动态加载 Framework。全应用只有一个 `UnityRuntimeManager`，SwiftUI 的布局只提供车模槽位，普通 Tab 切换及前后台切换暂停或恢复玩家。
- 接收渲染 `ready`、`viewportRendered` 和失败事件，并验证协议版本及 viewport 修订号。等待超时只会切换回退。Unity 只接收构图、模型展示状态、渲染间隔等值。SwiftData、登录与远程车控在原生层。
- 进入后台或离开首页时暂停 Unity；可见时收到内存警告请求 Unity 清理未使用资源，隐藏时卸载并在本次进程使用 Filament。SwiftUI 动画由原生继续刷新。UIKit 生命周期转发采用官方 Objective-C 示例形态，iOS 26 SDK 对部分 UIApplicationDelegate 方法有弃用提示，实际行为待真机确认。
- 原生初次构建暴露 Xcode Debug dylib 无法直接链接 `__mh_execute_header`。已改用 dyld 的可执行映像头。`xcrun --sdk iphoneos clang++ -fobjc-arc -fsyntax-only -target arm64-apple-ios26.0 -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" BetterBlue/VehicleScene/Unity/UnityNativeHost.mm` 已通过，原生整体构建正在复验。
- 已知问题：真实的 UIKit 双窗口与 SwiftUI 透明合成、首帧交接、旋转尺寸匹配和前后台内存尚无真机结果。

## 阶段 3 · 生产 Unity 工程与导出

- 新增 `UnityVehicle/Assets/Editor/VehicleIOSBuild.cs`、`Assets/Scripts`、`Assets/Plugins/iOS`、`Packages/manifest.json`、`ProjectSettings/ProjectVersion.txt`。导入现有内嵌纹理的 GLB，生成 URP 场景、固定相机、暮光天空、灯光和接收阴影的地面。用 URP 相机渲染回调发事件，`OnDemandRendering` 以 60 Hz 为目标，动态切换渲染间隔 1 / 4。现有 GLB 保留源材质，经 glTFast Editor 导入，车漆、车灯和玻璃还需设备画面核对。
- 版本固定 Unity `6000.7.0f1 LTS`、URP `17.7.0`、glTFast `6.21.0`。Unity Registry 元数据表明 glTFast 的最低 Unity 版本为 `6000.0`，正式的依赖锁和 iOS 运行兼容结果需通过 Editor 导出确认。主 App 的 Xcode 和 SDK 版本见阶段 1。
- `Scripts/build-unity-ios.sh` 使用 Batch Mode、PostProcessBuild、xcodebuild 生成签名 App，日志、依赖审计和生成 workspace 同目录。`Scripts/embed-unity-frameworks.sh` 由 Xcode 显式启用，原生普通构建不要求 Unity 产物。开发版可用启动参数 `-UseUnityVehicleRenderer` 选择 Unity；缺少产物或启动失败自动回退，未通过真机验收前默认 Filament。
- `bash -n Scripts/build-unity-ios.sh Scripts/embed-unity-frameworks.sh` 与 `plutil -lint BetterBlue.xcodeproj/project.pbxproj` 通过。运行 `Scripts/build-unity-ios.sh` 在检查本地 Unity Editor 的步骤以状态码 2 停止。本机当前约 2.2 GiB 空间，Unity Editor、iOS Build Support 和 Unity 授权均未能验证。
- 后续在具有相应许可、Unity Editor、iOS Build Support 和磁盘空间的构建机运行 `Scripts/build-unity-ios.sh`，确认两个 Xcode target 的链接和签名，再在真机验证窗口叠加、手势、热切换与性能。验收记录包含 Unity 初始化次数、Ready 耗时、空闲和交互 FPS、背景 GPU 使用量、内存警告和多次进入退出后的内存。

## 阶段 4 · 本机构建与验收边界

- 最终原生构建通过。命令 `xcodebuild -quiet -project BetterBlue.xcodeproj -scheme BetterBlue -configuration Debug -destination 'generic/platform=iOS' -allowProvisioningUpdates build`。该产物验证 SwiftUI、Objective-C loader、原生业务与 Filament 回退的编译和链接，产物中没有 UnityFramework。`git diff --check`、Xcode 项目语法、shell 语法、Unity 包 JSON 检查通过。
- 使用 `xcrun swiftc -swift-version 6` 对实际 `VehicleRenderBridge.swift` 做独立冒烟，验证渲染参数、相机数据、Ready、viewport 修订号、资源清理以及不兼容版本拒收。使用 iPhoneOS clang 对 Unity 侧 `.mm` 插件做 Objective-C++ 语法检查。C# 和 Shader 仍需 Unity Editor 编译，原生冒烟不能代替双端运行。
- 横向拖动、双指缩放与构图重置沿用原生手势并通过桥接更新 Unity。首页垂直下拉只驱动原生车控区域，不把进度发送给 Unity。前灯预览通过模型灯光处理，灯腔材质效果仍待实机核对。
- Unity Batch Mode 实际尝试止于本机缺少 Editor，未得到 UnityFramework 或 Unity 真机包。最近一次设备发现中 iPhone 16 Pro Max 不可用，iPhone 11 Pro 已配对。本阶段未安装任何新的设备版本，未取得真机截图、录屏和性能数据。
- 真机验收时先运行 `Scripts/build-unity-ios.sh`，用 `xcrun devicectl device install app --device <设备> <脚本输出的签名 App>` 安装，再执行 `xcrun devicectl device process launch --device <设备> --terminate-existing com.ning.BetterBlue -- -UseUnityVehicleRenderer`。对比同一设备普通启动的 Filament 回退，观察手势中途反向、Tab 切换、前后台恢复、轮胎接地和灯光。使用 Instruments 的 Time Profiler、Metal System Trace 和 Allocations 记录空闲/交互帧间隔、CPU/GPU 占用、峰值内存和反复切换后内存。

## 阶段 5 · Unity 6.7 安装与 iPhone 11 Pro 构建

- 磁盘清理后从约 22 GiB 可用空间开始。Mac 本机 `x86_64`。Unity 官方 Release API 返回 `6000.7.0f1 (ea2b73bb28cf)` 的 Intel Mac Editor 安装包 `5,114,014,746` B 和 iOS Build Support `906,553,388` B。安装后官方标称占用合计约 13.4 GB。
- Unity Hub 4.0.3 已在 `/Applications/Unity Hub.app` 安装并启动，校验 SHA-256 及应用签名。两个 Unity 安装包下载至临时目录，从官方发布元数据验证大小、校验和与安装签名。iOS 模块签名已核实为 Unity Technologies SF，通过 Apple 公证。
- 设备链路已识别 iPhone 11 Pro，已配对，系统 `27.3 / 24C5049d`。本阶段尚未构建或安装 Unity 版。等待编辑器安装及本项目适用的 Unity 席位激活后继续使用 `Scripts/build-unity-ios.sh`。
- 安装完成并实测：`/Applications/Unity/Hub/Editor/6000.7.0f1/Unity.app` 为 x86_64，iOS 模块位于同版 `PlaybackEngines/iOSSupport`。两个安装包的 Release API 校验和与 Developer ID Installer 签名均通过，Editor 应用通过 `codesign --verify --deep --strict`。安装临时包已清理，最初原生构建环境保持不变。
- 第二轮磁盘清理仅处理可重建的旧更新下载、浏览器缓存、包管理缓存和 Xcode DerivedData。约 69 GiB 的 `Downloads/123pan` 已按用户选择保留；发现的一对同名压缩包是同一 inode 的硬链接，删除单个路径不会释放空间。Unity 导入阶段实测剩余约 16 GiB。
- 第一次 `Scripts/build-unity-ios.sh` 实际进入 Unity 编译，在 `QualitySettings.SetRenderPipelineAssetAt` 报 `CS0117`。已改用本版公开的 `QualitySettings.renderPipeline`，重试时 `Assembly-CSharp-Editor` 和 Unity 项目代码已编译通过，进入 URP 资源导入。当前技术上激活的计划是 Unity Personal，非游戏用途适用资格按项目方要求待确认。

## 阶段 6 · Unity 版实际构建

- 用户确认本次仅个人自用真机测试且符合当前 Personal 许可资格，范围不包含第三方部署。当前 Unity Hub 的 Editor 许可已在首轮项目导入时通过技术验证。
- `Scripts/build-unity-ios.sh` 重试通过 C# 编译、车模与 URP 资源导入、IL2CPP 生成、Objective-C iOS 工程输出及 `PostProcessBuild`。`xcodebuild -target UnityFramework` arm64 构建成功，已生成包含 `Data` 的 `UnityFramework.framework`。
- 记录 `UnityVehicle/Packages/packages-lock.json` 与构建留档 `Unity-packages-lock.json`，已解析 URP `17.7.0`、glTFast `6.21.0`。输出目录 `.unity-build/ios.T8w6G7`，同处包含原始 Unity 与 Xcode 日志。主 App 正在链接和签名，尚未进行安装。设备 iPhone 11 Pro 通过 CoreDevice 无线隧道可用，开发者模式已开启。

## 阶段 7 · 签名封装与无线真机验证

- 修改 `BetterBlue.xcodeproj/project.pbxproj`、`Scripts/build-unity-ios.sh`、`Scripts/embed-unity-frameworks.sh`。原生构建完成后再嵌入 Unity 与它依赖的动态框架，保留 Xcode 脚本沙盒。签名脚本复用主 App 的开发签名身份，封装前后对比 entitlements，并用 `codesign --verify --deep --strict` 核验。已确认签名包内包含 arm64 UnityFramework 及 `Data/level0`。
- 使用 `xcrun devicectl device install app` 无线安装到 iPhone 11 Pro，并以 `-UseUnityVehicleRenderer` 启动。真机日志确认 `framework=true`、视口可用。首次快照通过 `pymobiledevice3 developer dvt screenshot --userspace --mobdev2 --udid <UDID> <输出>` 获取，显示低电量系统弹窗使车页 inactive。首帧、下拉手势与性能待前台恢复后核验。
- 新增独立验收包开关 `K5_UNITY_VEHICLE_PREVIEW=1 Scripts/build-unity-ios.sh`。本次复用通过验证的 UnityFramework，增量构建主 App 后以同一变量执行封装脚本，再次完成签名校验和无线安装。常规构建保持 Filament 默认路径，验收包从桌面启动即尝试 Unity，并继续保留失败回退。
- 最终验收包未传启动参数，真机日志仍确认自动选择 Unity、原生窗口和车模区域均可用。12:29 本机无线截图再次确认低电量弹窗使车页保持 inactive。用户当前无法接触设备，留待设备可操作时核验 Unity Ready、首帧、手势、渲染对比以及 CPU/GPU/内存；本次截图仅证明系统阻塞。Mac 最终可用约 19 GiB。

## 阶段 8 · 无接触远程验收尝试

- iPhone 11 Pro 仍在同一无线开发连接中。DVT 真机截图确认低电量提示仍遮挡控车页。用未纳入正式工程的签名 XCUITest runner 查找标题「电池电量不足」及其「关闭」按钮。正式 App 无代码或部署变更。
- `xcodebuild test -project RemoteAcceptance.xcodeproj -scheme RemoteAcceptance -destination 'id=<UDID>' -allowProvisioningUpdates` 完成构建与 runner 安装，设备端在执行测试前以 code 74 退出。备用 `pymobiledevice3 developer dvt xcuitest --userspace --mobdev2 --timeout 55 <runner-bundle-id>` 完成连接，测试计划超时。再次截图确认 iOS 显示「为 XCTest 输入 iPhone 密码 / Enable UI Automation」，需要在设备上授权。
- 远程未关闭低电量弹窗，未取得 Unity Ready 或首帧日志。验收包仍在 iPhone 上。测试日志和仅用于定位系统阻塞的截图在 `.unity-build/ios.T8w6G7/device/`。
- 实验结束后已通过 `xcrun devicectl device uninstall app` 卸载临时 runner。复查截图显示系统的 XCTest 授权提示仍在屏幕上，正式验收包仍保留。

## 阶段 9 · Unity 迁移静态验收

- 结论为构建产物通过，发布验收暂缓。沿实际首页入口审查 `PersistentVehicleSheet`、`HomeHeroStage`、`VehicleUnityPresentation`、`UnityRuntimeManager`、Objective-C++ 宿主和 C# 消息接收。此前安装的真机包以 `codesign --verify --deep --strict`、`lipo -archs`、`plutil -extract` 检查通过，包含 arm64 UnityFramework、验收包标志和 `Data/level0`。用 Python 独立复核现有框架的依赖清单；现有 Mach-O 清单仅有 UnityFramework 自身的 @rpath install name。
- 新增一次性 Swift 6 冒烟命令 `xcrun swiftc -swift-version 6 <临时入口> BetterBlue/VehicleScene/VehiclePullTransition.swift BetterBlue/VehicleScene/Unity/VehicleRenderBridge.swift`，实际运行通过 120 pt 映射、截断、中途反向以及 renderState JSON、viewportRendered 修订号和协议版本拒收。Xcode 项目、shell 语法和 `git diff --check` 通过。Unity 路径固定车模区域和背景进度，原生车控单独驱动布局；原生 SwiftUI 业务保留真实状态及命令。
- 已确认 `UnityRuntimeManager.swift` 的 watchdog 只覆盖 Ready。收到 Ready 后缺少当前 revision 的 viewportRendered 超时，可能一直使用 Filament 且没有明确失败；detach 也未取消并清空待处理 watchdog。后续需按每次可见视口修订管理首帧时限，并验证快速离开、返回和前后台切换。
- 已复现 `Scripts/build-unity-ios.sh` 的 macOS awk 正则报错，进程替换未把失败传给外层脚本，动态依赖校验可能被跳过。现有签名包经独立核对，后续需让解析错误及缺库直接中止构建。
- `HomePageComponents.swift` 的 Unity 分支关闭了展开态车身状态及胎压覆盖层，包含 Unity 预热时仍由 Filament 画车的阶段。后续需为固定视角重新安排原生状态显示。Unity URP 产物的 `m_SoftShadowsSupported` 为 0，源 GLB 无 clearcoat 和 transmission 扩展；柔和阴影、清漆和玻璃效果不能按效果通过验收。
- 本阶段仅更新检查点，未修改业务、渲染或构建脚本，也未对设备执行操作。双窗口合成、触摸命中、首帧时延、真实帧率和 CPU/GPU/内存指标待真机验证。

## 阶段 10 · 静态验收问题修复及重建

- 首帧回退修改 `BetterBlue/VehicleScene/Unity/UnityRuntimeManager.swift`、`VehicleUnityPresentation.swift`。冷启动从有效视口开始最多等待 25 秒，首次成功展示后的新视口最多等待 5 秒。只有当前视口的 `viewportRendered` 且原生窗口呈现成功才取消计时。`Ready` 只开启消息发送；连续视口变化不延长已启动的等待。离开、退后台和视图卸载会清理等待，重入恢复同一 Runtime 并要求新修订回执。超时暂停 Unity，以同一 SwiftUI 页面继续 Filament。
- 构建依赖校验修改 `Scripts/build-unity-ios.sh`、`Scripts/embed-unity-frameworks.sh`，新增 `Scripts/verify-unity-dependencies.py`。签名封装前读取 arm64 Mach-O load commands，按宿主及加载链 rpath 递归核验 Unity 的框架和动态库。解析错误、找不到架构、缺库都中止。用三层真实 arm64 Mach-O 测试完整依赖成功、删除间接 dylib 失败、非 Mach-O 依赖失败。
- 状态标记恢复涉及 `BetterBlue/Views/Components/Vehicle/HomePageComponents.swift`、`VehicleUnityPresentation.swift`。SwiftUI 读取现有状态，Unity 透窗绘制后在同一车模区域叠加标记。Unity 预热和 Filament 回退也使用原生状态视图。固定斜视下调整发动机与后备箱标记的位置，未增加 Unity 相机下拉联动。
- 软阴影修改 `UnityVehicle/Assets/Editor/VehicleIOSBuild.cs`，新增持久化 `UnityVehicle/Assets/Settings/VehicleURP.asset` 与对应 Renderer 和 meta 文件。启用主灯软阴影，采用 Low 滤波质量。构建器通过 URP 的公开 getter 检查此配置，避免用反射或修改私有字段。Unity Batch Mode、IL2CPP 和 Objective-C 工程导出已通过。
- 重建命令为 `K5_UNITY_VEHICLE_PREVIEW=1 Scripts/build-unity-ios.sh`，工作目录 `.unity-build/ios.ySDTLX`。UnityFramework、原生签名包和回退冒烟最终结果待下条记录。
- 离线回退冒烟使用正式 Swift 状态机和桥接代码，替换宿主窗口与 Unity 调用为本地测试对象。六项通过：无 Ready、有 Ready 无帧、离开后重入并拒收旧回执、正常展示取消超时、反复变更视口仍按期回退、原生呈现失败回退。已核实导出时 GraphicsSettings 选中新 URP 资源，iPhone 的默认质量级别走该全局配置。UnityFramework 的 arm64 Xcode 构建通过。
- 完整重建通过，`Unity.log`、`UnityFramework-xcodebuild.log` 与 `BetterBlue-xcodebuild.log` 均记录成功。签名包为 `.unity-build/ios.ySDTLX/native/Build/Products/Debug-iphoneos/BetterBlue.app`，约 212 MiB。复核 `codesign --verify --deep --strict`、arm64、`Data/level0`、依赖校验及 `K5UnityVehiclePreview=true` 均通过。
- 本阶段没有安装、启动或控制 iPhone。后续在 iPhone 11 Pro 安装本阶段产物，验收首帧与回退、退后台重入、状态标记的合成与位置、软阴影的观感和渲染性能。

## 阶段 11 · 车况自动刷新调查及实施

- 已确认原路径的冷启动在 MainView.onAppear 加载账号车辆和状态，首页另有一个独立 task。MainView 的 scenePhase → active 只调用 Live Activity 同步。旧定时器检查 300 秒有效期，lastError 非空时直接跳过。根因前两项已由代码确认，现有 iPhone 控制台历史只含演示账号运行样本，尚无真实 Kia 登录下的冷启动/回前台对照 HTTP 日志。
- 中国区状态函数原先忽略 cached，优先调用 v2 状态和定位，涉及 PIN 换 controlToken。手动刷新还调用 prewakeup。常规刷新改走 v1 status/latest 云端查询与 v1 位置，显式 live 路径仍由现有客户端提供，常规路径不调用 prewakeup。HTTP 状态读取绕过 URLCache。
- 新增 `BetterBlue/Models/VehicleRefreshCoordinator.swift`，复用 BBVehicle/SwiftData 持久化，处理单车在途请求、前台有效期、调度、限流、超时、取消、退避、网络恢复和旧回执保护。暂定 15 秒有效期、5 秒最小请求间隔、首页 60 秒轮询，属于本地策略，待中国区真实记录调整。
- 远程命令现有提交路径保留。中国区可用真实执行记录时分辨已接受、已确认、失败和超时，去除缺少记录 ID 时使用占位 ID 的轮询。状态确认使用同一协调器。UI 将车端上报时间和查询成功时间分开，刷新时保留已有状态和原有下拉交互。
- 正在进行 Xcode 编译、无真实车控的请求验证和回归检查。代码路径和本地 HTTP 验证结果会与真实 Kia 账号的设备验证分开记录。
- 阶段 11 完整签名构建已通过，产物为 `.unity-build/refresh.MnOdkz/native/Build/Products/Debug-iphoneos/BetterBlue.app`。Swift 协调器与本地 TCP HTTP 服务的 8 个检查通过，覆盖冷启动、后台 30 秒与 5 分钟等效时间、快速切换、去重、503 保留快照、网络恢复和旧回执、命令完成后的旧请求取消、35 秒超时。日志在 `.unity-build/refresh.MnOdkz/refresh-check/`。中国区 URLProtocol 夹具的 5 项通过，含 4010 后换发 token 并读取状态。真机锁屏/后台、真实账号 HTTP 和远程执行仍待验收。该阶段未部署。

## 阶段 12 · 真机画面复现与 Unity 单一场景

- iPhone 11 Pro 的展开态截图位于 `.unity-build/refresh.MnOdkz/device-overlay/current.png`。画面含一辆 Unity 车模。URP 在车模矩形中自绘天空与地面，矩形外露出原生 VehicleEnvironment，形成整块硬边。用户明确保留下拉/上拉链路，要求暮光、地面和车模全部由 Unity 绘制。
- 修改 Unity `VehicleIOSBuild.cs`、`VehicleRenderBridge.cs`、暮光 skybox 与地面 shader，以及原生 `VehicleUnityPresentation.swift`、`VehicleRenderBridge.swift`、主页和游客页背景。移除车模矩形挖孔，统一采用全屏 URP 相机。偏轴投影延伸到全屏，在三种尺寸上检查车模原槽的投影坐标保持一致。SwiftUI 仅把标题、车控、车况标记和原生卡片叠在场景上。下拉状态机与按钮动线未改；Unity 验收路径启动时不挂载 Filament，异常仍可选择备用渲染。
- 首轮导出在 Metal 编译定位到新地面 shader 缺少 URP Core include，已补齐。构建脚本新增车模 shader 错误门禁，避免误封装有错误的渲染资源。正在重建签名包。
- 二次 Unity Metal shader 导出和 arm64 UnityFramework 编译通过。在 375×812、430×932 和横屏 812×375 下复核投影中心及四角等价。正式 Scene 只有一台全屏相机。iPhone SDK 单独检查 NavigationStack 透明背景 API 通过。下一步为原生包签名和 iPhone 11 Pro 两个布局状态的画面对照。
- 完整签名包 `.unity-build/ios.jyDhMA/native/Build/Products/Debug-iphoneos/BetterBlue.app` 已无线安装到 iPhone 11 Pro。真机日志收到 Unity Ready 和当前视口的渲染回执。实拍展开态 `.unity-build/ios.jyDhMA/device/expanded.png` 显示同一片场景从状态栏贯通到两排快捷车控，旧矩形边界消失，原生车辆状态和按钮均在原位。当前白色车漆高光仍偏亮，需独立调光。用户正在验证真实手势，默认态对照待补。
- 用户实际慢慢上滑收起之后，补抓默认态 `.unity-build/ios.jyDhMA/device/collapsed.png`。用 AppKit 对比展开/默认两帧未被标记遮住的车头及前轮区域，平均 RGB 差值为 0，说明这两帧的旧版相机和车模位置一致。随后把指标卡渐变放到按钮下方，增量签名包已无线安装。连续使用仍发现视口在有效/无效之间变化，且有一帧只显示 Unity、没有原生 UI。

## 阶段 13 · 全屏窗口稳定性和俯视相机恢复

- 用户报告手势节点整页闪烁，并明确恢复下拉期间车模从斜视到俯视的旋转。Unity 6.7 官方 UaaL 文档仍规定全屏渲染。本项目保留全屏 Unity player 与 SwiftUI 覆盖，调整窗口和相机的行为。
- `UnityNativeHost.mm` 固定 Unity 在原生窗口下方，原生窗口保持接收触摸和系统前景事件；播放器重新显示时先设层级，并恢复原生 key window。`VehicleUnityPresentation.swift` 对部分裁切的视口保留连续定位，`UnityRuntimeManager.swift` 在当前视口重绘期间保留上一帧，首帧/更新超时仍能回退。
- 将现有原生手势与回弹的同一进度通过协议 v3 传给 Unity。相机从手动操作后当前的斜视姿态插值至车头朝上的正俯视，收起走同一路径。车辆 transform 未被过渡修改。原生车辆状态重新采用俯视位置。同时降低 Unity 主光、补光与反射，减少上一版真机看到的车漆发白。
- 构建命令 `K5_UNITY_VEHICLE_PREVIEW=1 Scripts/build-unity-ios.sh`。正在验证窗口重绘状态机、签名包与真机。

### 阶段 13 验证补记
- .unity-build/ios.UYxcPC 下 UnityFramework、BetterBlue 两份 xcodebuild 日志均 BUILD SUCCEEDED，device/install.log 确认 11 Pro 安装。模拟宿主测试 .unity-build/view-transition-check/results.log 七项 PASS，包含进度反向和重绘超时。
- xcrun devicectl device process launch --terminate-existing --device "$K5_DEVICE_ID" com.ning.BetterBlue 分别以默认参数及追加 -- -TopConsole 启动，pymobiledevice3 developer dvt screenshot 记录 device/home13.png、top13.png，最后恢复普通启动。演示车辆，静帧确认斜视和俯视，未验证连续手势闪烁。
- UnityNativeHost.mm 全屏下层窗口，VehicleRenderBridge.cs 用 Frustum 定位上方车模。浅色模式按钮下过渡短，俯视地面单调。后续优先连续手势逐帧检查窗口与投影，再调整环境和卡片衔接。小米汽车隐私政策及元墟蔚来 App 案例仅确认产品功能，未确认其 iOS 渲染视口。

## 阶段 14 · Unity 日间与星夜
- 在现有全屏 URP 世界中切换两套天空、地面、主辅光和程序 HDR 反射。VehicleRenderBridge.cs、VehicleIOSBuild.cs、VehicleTwilight*.shader 负责场景。原生 VehicleUnityPresentation、VehicleRenderBridge、UnityRuntimeManager 跟随根层 colorScheme，更新投影回执不重复呈现窗口，修正像素取整越界。PersistentVehicleSheet、HomePageComponents、GuestVehicleHome、QuickCommandGrid 共用卡片过渡、渐显标记与玻璃按钮。Debug 支持 -VehicleDay / -VehicleNight、-TopConsole、-VehicleRenderMetrics -SlowSweep。
- Scripts/prepare-unity-vehicle.py 只对导出副本调整九组材质。已比对 GLB 二进制分块 18331352 字节一致。bash Scripts/test-unity-lifecycle.sh 八项 PASS，覆盖日夜切换保留进度、反向、重绘不重复 present 和超时回退等，见 .unity-build/ios.aPlDKg/lifecycle.log。
- 首次导出发现 glTFast 6.21 的 22 条错误码 25 ImageConversionNotEnabled，旧包 UYxcPC 也记录 Failed to import。该次 aPlDKg 停止后续打包，补 com.unity.modules.imageconversion、纹理数量检查和日志拦截。重新执行 K5_UNITY_VEHICLE_PREVIEW=1 Scripts/build-unity-ios.sh。待验证导入、签名、真机。
- 重建目录 .unity-build/ios.byQGOK。Unity 6000.7.0f1 解析 com.unity.modules.imageconversion@1.0.0，Unity.log 确认 K5 vehicle imported textures: 22，原导入错误消失。Xcode 26.5 / iOS SDK 26.5。
- .unity-build/ios.byQGOK 的 UnityFramework、BetterBlue 签名与依赖检查通过。iPhone 11 Pro 无线安装，device/day-00、night-00、top-00 为首次对照。调整日间标题和刷新文字对比度后再次增量编译签名并安装，见 header.log、device/install-final.log、finalDay-00.png 和 finalNight-00.png。夜间 24 秒 Debug 进度往返共 40 张抽样，见 device/review.png；未见整页丢失，转动时地平线随相机倾斜。非触摸录屏，不能排除帧间闪烁。

## 阶段 15 · 底栏连续背景和原生液态玻璃
- 真机确认旧版 MainView 的 VStack 给底栏单独分配高度且用 DSColor.canvas 铺满底部。改为同页 safeAreaInset，底栏仅保留原生 glassEffect。HomePageComponents、ProfileView、TopControlsView、QuickCommandGrid 接入玻璃卡片、编辑和交互按钮、地图及状态标签。PersistentVehicleSheet 展开态补足卡片渐变上沿距离，避免下方卡片露出。
- 增量构建 xcodebuild -workspace .unity-build/ios.byQGOK/BetterBlueUnity.xcworkspace -scheme BetterBlue -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath .unity-build/ios.byQGOK/native -allowProvisioningUpdates build，然后 K5_UNITY_VEHICLE_PREVIEW=1 Scripts/embed-unity-frameworks.sh 嵌入相同通过验收的框架。待签名与设备截图。
- 玻璃版 glass.log BUILD SUCCEEDED，glass-embed.log 依赖验证、codesign --verify --deep --strict 和无线安装通过。device/install-glass.log 记录安装序列 4896。iPhone 11 Pro 当前恢复无调试参数启动，进程 4288。device/glassDefault-00.png 日间首页、glassTop-00.png 夜间首页（首次请求展开时实际捕获首页）、glassExpanded-00.png 夜间展开。展开时地面贯通底边，首页列表在导航下方透出，原专用底色条已消失。一次连续调试重启报 CoreDevice 10004，后两次启动成功，设备 systemCrashLogs 未找到当日 BetterBlue 崩溃记录。未验证我的页、真实手势逐帧和高刷性能。可用磁盘约 2.8 GiB，仅清理了编译缓存及与框架目录逐字节一致的中间静态库副本。

## 阶段 16 · 沉浸底栏和车控动作分组
- MainView / PersistentVehicleSheet 通过 ConsoleProgressKey 按下拉进度隐藏底栏、禁用命中，保持 safeAreaInset 不变。ProfileView 删除模型车灯预览、手动刷新及多余参数，保留车页刷新。HomePageComponents / TopControlsView 加强未知状态及胎压文字对比。
- QuickCommandGrid 将启动/关闭、上锁/解锁、开窗/关窗分别分组，明确选择后走同一真实 API。独立保留闪灯鸣笛、闪灯、后备箱。六个入口按 VIN 保存新排序并兼容旧顺序。取消拖动中的按压降透明度，固定圆形底色。未发送实车指令。
- groups.log 签名上机，日夜展开状态底栏消失，但 groupHome-00 截图识别到单页 VStack 垂直居中造成裁切。改用 GeometryReader 顶部对齐，两项尾行在普通和编辑模式居中。按阶段 15 的增量命令重建，见 anchor.log。待真机复查。

## Phase 17 · 2026-12-12 快捷车控按行展开
- TopControlsView.swift、QuickCommandGrid.swift、PersistentVehicleSheet.swift、HomePageComponents.swift：移除旧单行副本与分页裁剪。第一排常驻，第二排在进度超过 10% 后按 smoothstep 位移和显现，完全展开才可点按并显示编辑。卡片独立平移，滚动内容尺寸不随展开改变。
- 在 BetterBlue 下 stage="$PWD/.unity-build/ios.byQGOK"；xcodebuild -workspace "$stage/BetterBlueUnity.xcworkspace" -scheme BetterBlue -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$stage/native" -allowProvisioningUpdates build；K5_UNITY_VEHICLE_PREVIEW=1 Scripts/embed-unity-frameworks.sh "$stage/frameworks" "$stage/native/Build/Products/Debug-iphoneos/BetterBlue.app"；codesign --verify --deep --strict 通过。devicectl 安装 iPhone 11 Pro 序号 4912。
- device/capture.sh rowsTop -VehicleNight -TopConsole、sweepRows -VehicleDay -VehicleRenderMetrics -SlowSweep、rowsHome。rows-review.png 40 帧采样显示单排→两排→单排，独立 rowsTop 显示编辑，普通启动恢复首页。未验证手指快速反向、跨行拖排和实际车控，自动采样不能排除单帧闪烁。

## Phase 18 · 展开态留白
QuickCommandGrid 改为左起排列；MainView、TopControlsView、PersistentVehicleSheet 共享底栏高度，展开时利用隐藏底栏的空间按进度增加间距。沿用 Phase 17 构建签名安装命令，stretch2.log 成功，11 Pro 安装 4928。device/stretchFinal-00-preview.png 对比 stretchAgain，首排下移约 32pt、编辑下移约 49pt。未验证其他屏幕及手动拖排。

## Phase 19 · 展开车模下移
PersistentVehicleSheet.swift：Unity 锚点和状态标识随进度共用最多 24pt 位移，受横条间距约束。沿用 Phase 17 构建签名安装命令（lower.log），11 Pro 安装 4936，capture.sh lower -VehicleNight -TopConsole。lower-00-preview.png 对比 stretchFinal，车和标识下移约 24pt，横条与按钮位置相同。未验证手势中间帧。
