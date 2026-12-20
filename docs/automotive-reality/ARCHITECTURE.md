# 接口边界

MainView → VehicleUnityPresentation → UnityRuntimeManager → VehicleRenderBridge v3 → 单一 VehicleHome。Swift 持有视口、手势和业务；Unity 仅表现。环境变化不改变 revision 或模型层级，首帧由实际相机回执确认。预览灯不能当作遥测。后续车辆快照必须区分未知和关闭，不允许由命令提交推断传感器状态。
