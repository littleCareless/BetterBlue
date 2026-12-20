# 初始数据

Unity 6000.7.0f1，URP 17.7.0，Graphics 与最高 Quality 指向 Settings/VehicleURP；导出脚本重设活跃管线。Forward，无附加 Renderer Feature，线性色彩、HDR 相机、MSAA 2、Scale 1、主光阴影 2048、阴影距离 50、SRP Batcher 开。旧 Filament 数据不可复用。

## 第一轮 · iPhone 16 Pro Max · Debug

本地未压缩 app 用 du 测得 270 MiB，不是商店下载体积。命令 `python3 Scripts/profile-vehicle.py <CoreDevice-ID> <新目录>`，逐场重启，等 8 秒后启动 DVT graphics 进程 22 秒，包含连接时间。设备级 Device Utilization % 取全部记录，结束后另读 BetterBlue 进程 memResidentSize。原始数据在本机 shots/automotive-reality/round1/。

| 日间空闲 | 样本数 | 设备 GPU 均值 | 进程驻留字节 |
|---|---:|---:|---:|
| 晴 | 14 | 44.79% | 390447104 |
| 雨 | 12 | 85.75% | 370769920 |
| 雪 | 14 | 87.64% | 379633664 |

雨天 -VehicleRenderMetrics -SlowSweep 的 17 条设备 GPU 记录均值 67.71%，Core Animation 首条为 0，后续 59–60。不是 Unity FPS，不能推断单帧耗时。不同频率和系统任务会影响利用率，不能从此反推能耗或渲染瓶颈。仍缺少 CPU/GPU 逐帧时间、P95、峰值内存、首帧、功耗、Draw/SetPass 和持续热状态样本。

## 第二轮 · 同机同脚本

未压缩 Debug app 约 269 MiB。本机 shots/automotive-reality/round2/ 保留 DVT 原始计数。除地平线着色器变化外，雨雪雾空闲间隔从 2 改为 3，交互不变。

| 日间空闲 | 样本数 | 设备 GPU 均值 | 进程驻留字节 |
|---|---:|---:|---:|
| 晴 | 18 | 46.11% | 356679680 |
| 雨 | 20 | 70.65% | 369229824 |
| 雪 | 20 | 78.80% | 378732544 |

雨雪的 Core Animation 计数在开始阶段后多数为 19–20。晴天未改善，雨雪负载仍高。单次短采样、非固定频率、未隔离系统负载，不能证明节电比例，也不代表持续性能达标。优先查全屏填充、透明过绘与静态出图，需 Metal 分项数据后再决定降分辨率或改 LOD。

## 第四轮 · Unity 帧时间（iPhone 16 Pro Max，Debug）

构建 ios.GkWTcW，`-VehicleFrameTiming` 在 Unity 内采集 18 秒，经 `Scripts/capture-frame-timing.py` 取回 vehicle-timing.json，原始数据在 shots/automotive-reality/round4-timing*。日间空闲，默认视角，无交互。

| 场景 | 采集 | 帧数 | 有效 GPU 样本 | 出图间隔均值 / P95 ms | GPU 均值 / P95 ms | 主线程均值 ms |
|---|---|---:|---:|---|---|---:|
| 晴 | 1 | 374 | 141 | 48.2 / 67.9 | 7.15 / 9.39 | 1.43 |
| 雨 | 1 | 387 | 41 | 46.6 / 50.9 | 8.80 / 14.21 | 2.34 |
| 雪 | 1 | 378 | 32 | 47.7 / 51.0 | 21.84 / 32.70 | 2.30 |
| 雪 | 2 | 381 | 35 | 47.4 / 50.7 | 21.08 / 29.60 | 1.77 |
| 晴 | 2 | 293 | 33 | 61.6 / 67.6 | 20.46 / 37.48 | 1.70 |
| 雪 | 3 | 382 | 36 | 47.2 / 50.8 | 21.49 / 46.61 | 1.84 |
| 雾 | 1 | 388 | 42 | 46.5 / 50.8 | 7.82 / 13.68 | 1.79 |

结论与限制：
- 主线程约 1.4–2.3 ms，不是瓶颈。雨雪雾空闲出图间隔约 47 ms（约 21 FPS），符合 20 FPS 空闲目标。
- GPU 帧时间不可作为通过依据。同为晴天，两次均值为 7.15 与 20.46 ms，不能据此判定雪比晴更重。有效 GPU 样本只占约 10%（32–42/约 380），低帧率、按需渲染和设备动态降频都可能影响读数。
- 以上不含交互（60 FPS）场景，也没有 P95 以外的持续热状态、功耗、Draw/SetPass 与峰值内存。
- 下一步需用 Metal GPU Capture / Instruments 分项，或在固定 60 FPS 的旋转场景采集，再判断雪天是否真有额外成本。
