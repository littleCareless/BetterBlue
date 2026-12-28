# 驰弦 · K5Garage

为中国市场的起亚 K5 凯酷燃油版（DL3C）开发的 iPhone 与 Apple Watch 客户端。

**这是一个独立维护的二次开发版本。** 原作者 Mark Schmidt 和社区贡献者开发了 [BetterBlue](https://github.com/schmidtwmark/BetterBlue) 与 [BetterBlueKit](https://github.com/schmidtwmark/BetterBlueKit)。驰弦沿用这两个项目的客户端架构与车辆服务库，围绕中国区 Kia Connect、燃油凯酷的配置和中文使用习惯做了适配。感谢原作者以 MIT 许可开放源码。

[开始构建](#开始构建) · [配套 API 库](https://github.com/littleCareless/BetterBlueKit) · [参考项目与致谢](ACKNOWLEDGMENTS.md) · [反馈问题](https://github.com/littleCareless/BetterBlue/issues)

> 驰弦是车主维护的非官方项目，与起亚、现代及其关联公司没有隶属或授权关系。上游的 TestFlight 和发布渠道对应原版应用。请将本分支的问题提交到本仓库。

## 在凯酷上能做什么

| 场景 | 驰弦的处理方式 |
| --- | --- |
| 出门前查看车况 | 首页展示油量、续航、门锁、车窗和更新时间。缺失的车况保留未知状态。 |
| 提前准备座舱 | 可设置仅本次启动的空调参数、保存常用场景或管理预约启动。远程启动参数与实时车内读数分开展示。 |
| 停车后确认状态 | 按车辆能力显示门锁、寻车等操作。服务端受理和车辆实际执行分开判断。 |
| 回顾用车情况 | 查看行程、车辆档案、诊断、12V 电池数据与服务信息。中国区时间按北京时间、24 小时制显示。 |
| 模拟凯酷 | 在「我的 → 添加账号 → 体验模拟凯酷」试用快捷控制、四个空调场景和预约预览。普通模拟账号保存在本机，地图可联网加载底图。完全隔离测试请用 Debug 模式。[本地车机报告、参数说明与测试方法](docs/K5OfflineReview.md) |
| 不打开主界面 | 桌面和锁屏小组件、快捷指令、Apple Watch 与表盘组件提供简要车况或常用入口。具体操作取决于系统与车辆授权。 |

功能受车型配置、地区、账号权限和服务订阅影响。其他车型和海外区域保留了部分上游实现，当前维护重点是燃油凯酷。普通蓝牙钥匙的管理页面不代表已实现手机蓝牙开锁或 Apple 车钥匙。

### 日夜主题与车模

在「我的 → 通用设置 → 日夜主题」选择跟随系统、日间或夜间。跟随系统时，桌面小组件由 iOS 根据当前外观渲染，无需主 App 常驻。手表通过 WatchConnectivity 接收最近一次同步的主题，手机应用退出或设备离线时可能延迟。锁屏和表盘保留系统配色。

在「我的 → 通用设置 → 首页车模」切换 2D 车图和 3D 示意车模。选择 3D 后，应用会在开场动画结束后启动渲染，等首帧就绪再显示车模。若设备不支持 3D 或加载失败，首页会显示原厂车图。可选的 Unity 场景支持摄影棚、远山原野与环绕视角。[场景说明](VehicleEnvironments.md)介绍了背景和天气的区别。车况、权限和操作决策由原生代码处理，车模只负责展示。

## 开始构建

使用 macOS 与 Xcode 26.5 或兼容版本，安装 iOS 和 watchOS SDK。主工程包含手机、手表和两个小组件目标。请递归克隆，让 Xcode 使用仓库内固定版本的 BetterBlueKit。

```sh
git clone --recurse-submodules https://github.com/littleCareless/BetterBlue.git
cd BetterBlue
git submodule update --init --recursive
cp -n Config/Local.xcconfig.template Config/Local.xcconfig
open BetterBlue.xcodeproj
```

1. 在 Xcode 登录自己的 Apple 账号，编辑本机的 `Config/Local.xcconfig`，填写 Team ID、唯一的 Bundle ID 前缀以及可用的容器标识。不要提交这个文件。
2. 免费 Personal Team 可使用下方配置，关闭依赖付费团队的能力。手机与桌面小组件通过同一钥匙串访问组共享展示摘要和主题。推送、iCloud 和跨设备车辆数据同步受签名能力限制。
3. 选中 `BetterBlue` scheme 和已配对的 iPhone，确认所有目标的自动签名，再运行。免费签名受 Apple 的[有效期与设备数量限制](https://developer.apple.com/support/compare-memberships/)。

```xcconfig
BB_ENT_APP = Config/LocalWidgetSharing.entitlements
BB_ENT_WIDGET = Config/LocalWidgetSharing.entitlements
BB_ENT_WATCH = Config/Local.entitlements
BB_ENT_WATCHWIDGET = Config/Local.entitlements
```

### 公开版资源与可选 3D 构建

默认构建可直接使用原生界面。公开仓库不附带未确认再分发许可的车模、原厂座舱和车辆图片、品牌开场动画或 Unity 导出二进制。缺少图片时使用系统图标，缺少开场资源时显示文字。详细边界见[素材说明](docs/automotive-reality/ASSET_LICENSES.md)。

如有自有或获许可的模型，请先核对节点、材质和导入脚本的要求，将兼容文件放到 `BetterBlue/Resources/vehicle-model.glb`。安装 Unity **6000.7.0f1**、iOS Build Support 和 Python 3 后运行以下命令。更换模型通常需要调整节点映射。

```sh
bash Scripts/build-unity-ios.sh
bash Scripts/check-vehicle-home.sh
```

[维护入口](AGENTS.md)说明了 SwiftUI 与 Unity 的职责、资源路径和真机检查方法。历史研究记录仅代表记录当时的工程状态。

## 安全与反馈

- 仅使用自己获授权的账号和车辆。频繁唤醒车辆可能增加 12V 电池负担。请勿在密闭空间远程启动发动机。
- 小组件可能显示缓存数据。锁车等重要操作请核实车辆实际状态。对单位尚未确认的电池字段，详见[12V 数据说明](Battery12VEvidence.md)。
- 提交问题时请说明车型、系统版本、复现步骤和预期行为。请移除 VIN、车牌、位置、手机号、验证码、令牌、PIN 和配对文件。

## 致谢与许可

特别感谢 **Mark Schmidt**、BetterBlue 与 BetterBlueKit 的贡献者，以及 [Hyundai-Kia-Connect](https://github.com/Hyundai-Kia-Connect)、[BlueLinky](https://github.com/Hacksore/bluelinky) 和 [Homey Hyundai/Kia](https://github.com/gruijter/com.gruijter.hyundai_kia) 社区。中国区接口与各地区行为的差异，正是通过这些公开实现逐项核对的。

[完整致谢与来源索引](ACKNOWLEDGMENTS.md)按用途列出了原作、组件、Unity 集成示例和 31 个车辆服务对照项目，并保留查阅时的提交链接。

代码沿用 [MIT License](LICENSE)，保留原作者的版权与许可声明。第三方依赖、商标、模型及其他素材分别适用各自的许可。
