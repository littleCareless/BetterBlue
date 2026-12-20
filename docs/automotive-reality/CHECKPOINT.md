# 2026-12-13 · 工作区未提交

最新 ios.ADV6Bh，日志 /tmp/k5-hinge.9glmq1，签名、依赖、13 项测试通过，18:18 安装 16 Pro Max。修复镜位朝向，ADV6Bh-b 六张对照复核并普通启动。未执行真实车控。紧邻下文为已修复旧问题。

ios.qNjYCX 已部署并采集 26 张。自动灯光前后对照可辨，但展开镜片朝下，根节点绕 X 轴 -90°，动画覆盖了绑定朝向；已改为在父节点原始朝向上叠加世界 Y 轴旋转，需修复构建验证。

自动灯光轮 ios.f4iDgl，日志 /tmp/k5-autolights.0heQdj。移除手动预览，按原生引擎状态、模式与天气控制模型。自动灯光 20 组合、生命周期 12 项通过；构建已启动，禁止重复打包。

首帧与灯带轮 ios.Q4bans，日志 /tmp/k5-handoff.PDfRAX。一次构建验签、arm64 依赖及 12 项生命周期测试通过。17:20 解锁后复用签名包安装至 iPhone 16 Pro Max，普通启动并核对进程路径成功。未重复编译。仍需复拍 review-vehicle.py --optics、手动长按和首帧录屏。

湿地修复轮 ios.a6wBoC，日志 /tmp/k5-wet.fIAV90。清理旧 staging 中 76 个 Unity/Xcode 中间缓存目录，空间从 8.4 GiB 到 29 GiB，保留产品、日志、原图。一次构建验签、arm64 依赖、导入和 11 项生命周期通过。16:24 安装至 16 Pro Max，20 张实拍完成，普通重启后进程存在。构建后剩 24 GiB。见 VISUAL_QA_REPORT，未验收倒车、双闪及整套灯组。

光学轮 ios.QZfN6s，日志 /tmp/k5-optics.QRudj5。18 个灯具 Renderer、12 个车漆和 7 个玻璃绑定。一次构建签名、依赖、11 项生命周期通过，15:51 装至 16 Pro Max，review-vehicle.py --optics 完成 14 张截图并普通启动。复拍后修改水珠抖动和尺寸、反射强度及灯光，尚未重新构建。磁盘余约 7.4 GiB，先核查空间，勿自动清理用户文件。

13:12 ios.Rx1EdQ 解锁后安装、启动成功。局域网改用 --native 后完成十组截图并恢复普通启动。雨天可见度未通过；后续雨粒三轴、密度、玻璃及车漆水珠修改只在源码，未再打包。下轮统一构建后对比 shots/automotive-reality/Rx1EdQ-c。

13:10 整合轮 ios.Rx1EdQ 已签名，arm64 依赖及 11 项生命周期通过。安装前 16 Pro Max 返回 passcodeRequired: true，未安装、未截图。解锁后从 /tmp/k5-integrated.t1oqiY 的 Signed app 取路径作为 scene-round.sh 第二参数，禁止重复构建。

整合轮 ios.Rx1EdQ，唯一构建日志 /tmp/k5-integrated.t1oqiY。Unity 导入报告 primary 12、glass.0 6、glass.1 1 个 Renderer。仅向 16 Pro Max 部署；中断后先查 Signed app 和锁，不要重新构建。scene-round.sh 第二参数可传已有签名 app，输出目录必须全新。当前不做性能优化，不换模型。

材质轮 1 补记：并行场景构建 ios.HTN6OR 的 vehicle.glb 与 ios.Mr0NuX 经 cmp 完全一致。/tmp/k5-scene-scene1.log 已记录 Signed app、依赖通过及 11 项 PASS。ning 重连后 11:58 单独查询 passcodeRequired: false；场景脚本仍持锁等待自身 lockState 返回，未取得该版截图。不要并发安装。

材质轮 1：导入测试 1/1 PASS，ios.Mr0NuX 签名成功。check-vehicle-home.sh 通过签名和依赖后因 VehicleTwilight.shader、VehicleTwilightGround.shader、VehicleRenderBridge.cs 新于框架而退出，未到生命周期测试。日志 /tmp/k5-model-round1.log、/tmp/k5-model-check1.log。已释放本轮锁；ning 连接重置后离线，未安装或启动。待设备恢复、场景源码稳定后持锁重新构建并验收。

仅操作 BetterBlue，保留原有脏工作区，未同步同级 BetterBlueKit。先读 TASKS.md，核对两个嵌套 Git 状态。首轮 ios.ZMPATu 编译签名、安装、矩阵复核完成；玻璃按摘要识别后的输出用 cmp 确认与导出完全相同。第二轮 ios.ygPK30 修正地平线和空闲动态天气间隔；构建、签名、依赖、11 项测试、16 Pro Max 安装、三场短采样和十张复拍完成。已恢复普通启动。本机证据在 shots/automotive-reality/，属于忽略目录。

第三轮 ios.qCZ3XT 构建、签名、依赖、11 项生命周期与 1 项导入测试通过，16 Pro Max 安装、十组合逐次启动截图并普通重启。见 VISUAL_QA_REPORT.md。画中画遮挡上方，未采性能。下一轮无画中画时复测负载、分离主光与环境反射、改善漆面层次。enableFrameTimingStats 当前为 0。授权和车型校准通过前不将 Tesla 节点绑定为 K5 真实车况。11 Pro 仍锁屏保留旧版，解锁后先采原始基线。

第四轮 ios.GkWTcW：Unity 帧时间采集（enableFrameTimingStats=1，桥接改为 renderState 携带 timingRun）已构建、签名、依赖检查、11 项生命周期测试通过，16 Pro Max 安装并普通重启。新增 Scripts/capture-frame-timing.py。读数不稳定：晴天两次 GPU 均值 7.15 与 20.46 ms，雪天三次 21–22 ms，有效 GPU 样本仅约 10%。不能据此判定性能，也不能归因于雪。主线程 1.4–2.3 ms。下一步：交互旋转场景（60 FPS）采样，或 Metal GPU Capture 分项；之后恢复清漆分层高光和环境反射。11 Pro 仍未取得基线。
