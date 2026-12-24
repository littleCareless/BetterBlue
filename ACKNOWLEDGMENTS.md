# 驰弦的来源与致谢

感谢每一位公开实现、编写文档、记录车型差异和维护项目的开发者。以下按实际用途列出来源，便于追溯一项功能从哪里来、哪些结论仍需要实车验证。

## 原作与二次开发

- **Mark Schmidt（[schmidtwmark](https://github.com/schmidtwmark)）与所有上游贡献者**。驰弦基于 [BetterBlue](https://github.com/schmidtwmark/BetterBlue) 的 SwiftUI 客户端、手表、小组件和快捷指令架构开发。
- [BetterBlueKit](https://github.com/schmidtwmark/BetterBlueKit) 提供车辆模型、区域客户端和共享服务层。当前使用[中国区二开仓库](https://github.com/littleCareless/BetterBlueKit)，由主工程的 Git 子模块固定版本。两个仓库均保留原作者 MIT 声明。

## 客户端、渲染与工具

- [nkristek/Highlight](https://github.com/nkristek/Highlight) 提供语法高亮。可选的 Live Activity 后端使用 [Parse 的 node-apn](https://www.npmjs.com/package/@parse/node-apn) 与 [AWS SDK for JavaScript](https://github.com/aws/aws-sdk-js)。
- 控车验证默认开启、Watch 写前指令日志、Widget 过期翻转与首页状态分级的设计参考 [0dthq/rivolt](https://github.com/0dthq/rivolt)（MIT，Copyright (c) 2026 ZeroDowntime LLC）与 [q10283245/zhilian-car-control](https://github.com/q10283245/zhilian-car-control)（MIT，Copyright (c) 2026 q10283245 and contributors）的 UI/策略层；仅借设计并以驰弦自己的类型重写，未引入其协议、SDK 或素材。
- 感谢 Apple 的 Swift、SwiftUI、SwiftData、WidgetKit、App Intents 与 WatchConnectivity，以及 [Unity](https://unity.com/)、[URP](https://docs.unity3d.com/Manual/urp/)、[glTFast](https://github.com/Unity-Technologies/com.unity.cloud.gltfast) 与 [Khronos glTF](https://github.com/KhronosGroup/glTF) 社区。开场资源的解析参考 [Lottie 格式](https://lottie.github.io/lottie-spec/)。
- Unity 宿主、生命周期和导出处理参考 [Unity 的 UaaL 示例](https://github.com/Unity-Technologies/uaal-example)、[原生插件示例](https://github.com/Unity-Technologies/nativePlugin-example)、[bdeweygit/unity-swiftui](https://github.com/bdeweygit/unity-swiftui)、[DavidPeicho/unity-swiftui-example](https://github.com/DavidPeicho/unity-swiftui-example)、[David Peicho 的集成文章](https://davidpeicho.github.io/blog/unity-integration-swiftui/) 与 [chiahsien/UnityInSwiftUI](https://github.com/chiahsien/UnityInSwiftUI)。[迁移记录](CHECKPOINT.md)保留了各方案的取舍。
- 感谢 [Google Filament](https://github.com/google/filament) 对早期渲染原型的支持。旧记录将测试模型归于 FormDrive，原始作者与许可尚待确认，未随公开源码分发。
- [SwiftLint](https://github.com/realm/SwiftLint) 与 [SwiftLintPlugins](https://github.com/SimplyDanny/SwiftLintPlugins) 出现在上游工具配置中。当前本地包构建关闭了插件。发布前使用 [Gitleaks](https://github.com/gitleaks/gitleaks) 辅助检查敏感信息。

## 车辆服务参考

感谢起亚与现代的产品和服务团队。中国区字段核对还参考了 Kia Connect 5.06 的界面、服务行为和本地研究记录。项目由社区独立维护。

上游代码和文档另有引用 [andyfase/egmp-bluelink-scriptable](https://github.com/andyfase/egmp-bluelink-scriptable)（欧洲区及命令配置）、[TMA84/bluelink-refresh-token](https://github.com/TMA84/bluelink-refresh-token)（账号帮助）、[dahlb/kia_hyundai_api](https://github.com/dahlb/kia_hyundai_api)（环视功能研究）。也感谢 [Home Assistant](https://www.home-assistant.io/)、[Homey](https://homey.app/)、[Homebridge](https://homebridge.io/)、[Node-RED](https://nodered.org/) 和 [ioBroker](https://www.iobroker.net/) 的集成社区。

下面 31 个项目来自接口对照、12V 电池和远程控制三组本地源码调研。短哈希链接到查阅时的版本。多种集成可能共用同一个客户端，不能将其视作独立的实车验证。这里列出研究来源，不表示引入了全部代码、取得素材授权或获得相关项目背书。

### 中国区接口与第三方集成（4）

- [Hacksore/bluelinky](https://github.com/Hacksore/bluelinky) · [`ffa89fe5`](https://github.com/Hacksore/bluelinky/tree/ffa89fe5d72fe4683af55e2fe6453146e6931bf1)
- [gruijter/com.gruijter.hyundai_kia](https://github.com/gruijter/com.gruijter.hyundai_kia) · [`4f99a5a8`](https://github.com/gruijter/com.gruijter.hyundai_kia/tree/4f99a5a8ffc560bdec7565c70fe8fa64dfbf56e2)
- [Hyundai-Kia-Connect/hyundai_kia_connect_api](https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api) · [`125bf82d`](https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api/tree/125bf82d93e5b7b8fd3f683acab15b11070a4ede)
- [Hyundai-Kia-Connect/kia_uvo](https://github.com/Hyundai-Kia-Connect/kia_uvo) · [`470bfe44`](https://github.com/Hyundai-Kia-Connect/kia_uvo/tree/470bfe449e0fd262426abd6dff98b042ccdca72d)

### 12V 电池字段与各地区实现（19）

- [JanJaapKo/BlUVO](https://github.com/JanJaapKo/BlUVO) · [`9ff03fa4`](https://github.com/JanJaapKo/BlUVO/tree/9ff03fa40515c3976bbc3debbb496b2149b4b80c)
- [Marcels-Custom-Coding/Hyundai-Kia-Genesis-Pleos-HA](https://github.com/Marcels-Custom-Coding/Hyundai-Kia-Genesis-Pleos-HA) · [`f065b526`](https://github.com/Marcels-Custom-Coding/Hyundai-Kia-Genesis-Pleos-HA/tree/f065b526901bb2b9a469aad9736e202de43e5002)
- [phillip9933/HyundaiJP](https://github.com/phillip9933/HyundaiJP) · [`2340e285`](https://github.com/phillip9933/HyundaiJP/tree/2340e285284bdb236debeaa292c53520df249a0e)
- [acidpop/UVO](https://github.com/acidpop/UVO) · [`c7d2bcff`](https://github.com/acidpop/UVO/tree/c7d2bcfff29e642f9158f01d981d630050e5ca9b)
- [TaiPhamD/bluelink](https://github.com/TaiPhamD/bluelink) · [`1d8a8901`](https://github.com/TaiPhamD/bluelink/tree/1d8a8901b8ce39e1aa610e0e0e973df9553b68ea)
- [MrPhtevens/bluelink-au](https://github.com/MrPhtevens/bluelink-au) · [`1d66ad44`](https://github.com/MrPhtevens/bluelink-au/tree/1d66ad44c681e75076221d6f206cbee6446d58f4)
- [thassman/bluelink-py](https://github.com/thassman/bluelink-py) · [`4f0e2055`](https://github.com/thassman/bluelink-py/tree/4f0e205574351b6c978b16ad1100a95ce5eaf640)
- [CreasolTech/domoticz-hyundai-kia](https://github.com/CreasolTech/domoticz-hyundai-kia) · [`0879de2f`](https://github.com/CreasolTech/domoticz-hyundai-kia/tree/0879de2f6fdca225d76961ddd246837841b7eec3)
- [dahlb/ha_kia_hyundai](https://github.com/dahlb/ha_kia_hyundai) · [`6e45c6ac`](https://github.com/dahlb/ha_kia_hyundai/tree/6e45c6ac5783688157546f1391d20784da458751)
- [MarcusTaz/ha_kia_hyundai_USA](https://github.com/MarcusTaz/ha_kia_hyundai_USA) · [`b6092251`](https://github.com/MarcusTaz/ha_kia_hyundai_USA/tree/b60922515fd2926cc5f0d975037a8f9b44c60704)
- [sridroid/hacs-bluelink](https://github.com/sridroid/hacs-bluelink) · [`0826ffac`](https://github.com/sridroid/hacs-bluelink/tree/0826ffac8a0a1c461b33dfa80af5f13cec4089d2)
- [Camblin/hyundai_bluelink_kr](https://github.com/Camblin/hyundai_bluelink_kr) · [`83c189fb`](https://github.com/Camblin/hyundai_bluelink_kr/tree/83c189fb98980f558931fa1d18c72e9c85becf66)
- [ZuinigeRijder/hyundai_kia_connect_monitor](https://github.com/ZuinigeRijder/hyundai_kia_connect_monitor) · [`3757243a`](https://github.com/ZuinigeRijder/hyundai_kia_connect_monitor/tree/3757243a097281bf40c4ef512a6d7c89e6b05295)
- [sharozdawa/kia-connect-mcp](https://github.com/sharozdawa/kia-connect-mcp) · [`21d9a453`](https://github.com/sharozdawa/kia-connect-mcp/tree/21d9a45374441056fdb91264918bf2c19c773c8d)
- [amargo/kia-hyundai-tracker](https://github.com/amargo/kia-hyundai-tracker) · [`616fa856`](https://github.com/amargo/kia-hyundai-tracker/tree/616fa856b126c16eb19b5b83bcda352842233036)
- [frenck/kia_connect](https://github.com/frenck/kia_connect) · [`d84ffe48`](https://github.com/frenck/kia_connect/tree/d84ffe489ab7fb49179a359f5fd74fb549422741)
- [WilbertOnGithub/kiauvo](https://github.com/WilbertOnGithub/kiauvo) · [`4f153c3f`](https://github.com/WilbertOnGithub/kiauvo/tree/4f153c3ffac41b575942eaaadcbc316743b2247f)
- [agreedrn/pybluelinkca](https://github.com/agreedrn/pybluelinkca) · [`5f41754f`](https://github.com/agreedrn/pybluelinkca/tree/5f41754f9a31b5a4a674e7eff4703cbed90e08aa)
- [chrisglencross/scrape-solarman](https://github.com/chrisglencross/scrape-solarman) · [`e2b8ab0b`](https://github.com/chrisglencross/scrape-solarman/tree/e2b8ab0bf8b8bd86bb4abd6c937bc33e53be03c4)

### 远程控制与自动化集成（8）

- [advaitranade/bluelink-autolock](https://github.com/advaitranade/bluelink-autolock) · [`c46c8b20`](https://github.com/advaitranade/bluelink-autolock/tree/c46c8b20ed01f21e095b57d74a0360b3b6412126)
- [SteffeyDev/homebridge-hyundai-bluelink](https://github.com/SteffeyDev/homebridge-hyundai-bluelink) · [`649e9c80`](https://github.com/SteffeyDev/homebridge-hyundai-bluelink/tree/649e9c8011d1a290d308c25ac7813ab32cd57624)
- [daanielcruz/hyundai-bluelink-brazil](https://github.com/daanielcruz/hyundai-bluelink-brazil) · [`4334ef28`](https://github.com/daanielcruz/hyundai-bluelink-brazil/tree/4334ef28aa1b83448aeee098406b3e8d779aafc2)
- [gsdevme/hyundai-bluelink-mqtt](https://github.com/gsdevme/hyundai-bluelink-mqtt) · [`b7ea7614`](https://github.com/gsdevme/hyundai-bluelink-mqtt/tree/b7ea7614f824d90ecad3cfb6f141bbf03ca28fb9)
- [Newan/ioBroker.bluelink](https://github.com/Newan/ioBroker.bluelink) · [`59cb5a92`](https://github.com/Newan/ioBroker.bluelink/tree/59cb5a924ed8c5e2478dc23e96160369a91758ca)
- [nathancoleman/ion](https://github.com/nathancoleman/ion) · [`5e8beeca`](https://github.com/nathancoleman/ion/tree/5e8beeca9a4b67b2e1ecf781d782e085b08b2352)
- [chrischall/kiaaccess-mcp](https://github.com/chrischall/kiaaccess-mcp) · [`30216d43`](https://github.com/chrischall/kiaaccess-mcp/tree/30216d43db000e54e7ac1aace4dff585bc3ee905)
- [SondreNjaastad/node-red-contrib-bluelinky](https://github.com/SondreNjaastad/node-red-contrib-bluelinky) · [`77d43ad8`](https://github.com/SondreNjaastad/node-red-contrib-bluelinky/tree/77d43ad8ee2d14cab0a638959cf22ea1c1232160)
