# 未通过生产验收

第二轮也通过完整签名构建和带包检查，已安装到 16 Pro Max。两轮矩阵仅证明默认视角下十种输入有可辨别的画面。日夜横带减弱，雨雪 GPU 负载仍高，详情见 PERFORMANCE_REPORT 和 VISUAL_QA_REPORT。没有通过数字孪生、长测或商用资产门槛。

首轮 `bash Scripts/build-unity-ios.sh` 成功，带 app 参数的 `bash Scripts/check-vehicle-home.sh` 通过签名、Unity Data、arm64 依赖和 11 个生命周期/调度场景。`python3 -m unittest discover -s Scripts/Tests` 通过源文件保护、重复导入一致性、缓冲区与材质断言。实机采样仅见 DEVICE_TEST_REPORT。缺少 K5、真实状态动画、可验证的持续性能与视觉质量；禁止发布为已完成版本。
