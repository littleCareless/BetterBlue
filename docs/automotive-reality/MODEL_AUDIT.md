# 源 GLB 结构审查

2026-12-13 材质轮 1：Tesla Model 3 替代资产两套 wheels 网格的 POSITION 局部 Y/Z 跨度分别为 wheels.3 0.746/0.746、wheels.6 0.583/0.583、wheels.4 0.411/0.411。按尺寸暂判胎体、轮圈、盘体；hub_rf.0、hub_rb.0 为非完整圆形的固定件候选，不能据此确认卡钳结构。hub_rf.1 仅 4 顶点，保留原材质。存在座椅皮革、地毯、方向盘、内灯材质，座舱完整性及胎纹未核实。boot_dummy 局部平移约 (0, −1.692, 0.597)，bonnet_dummy 约 (0, 1.326, 0.237)，不能推导旋转轴；未改 pivot、UV 或几何。

301 节点，176 Mesh，58 材质，22 图像；按 primitive 累加 402642 个 POSITION、684315 个索引三角形，不是每帧提交数。176 个 primitive 均有 NORMAL 和 TEXCOORD_0，12 个有第二 UV，均无 TANGENT，动画数组为空。不能据此判断 Unity 导入后切线缺失。

`uv run --with numpy python Scripts/audit-vehicle.py` 遍历实际二进制 accessor，结果留在本地 shots/automotive-reality/model-audit.json。未发现非有限属性、精确零面积几何、同 primitive 内重复索引三角形或长度偏差超过 1% 的法线。不能排除同位置异索引重面、反向法线和细长面。

52 个网格共 43257 个三角形 UV0 行列式为零。另按原图 RGBA 各通道极值检查：37219 个绑定纯色底图、48 个无底图，5990 个绑定有变化的底图，其中 tembus_red.0 为 5720、texture_Buttons.0 为 246、wheels.6 为 16、movsteer_1.0.0 为 8。可能是有意定点取色；按材质核对图集前禁止批量重展。四扇门均有独立 glass.0_0 子网格命名，左右前门 dummy 局部 X 约 ±1.006，后门约 ±1.033，不是 Unity 世界坐标标定结果。

有四个 door_*_dummy、boot_dummy、bonnet_dummy、wheel_rf_dummy。未核实轴心、嵌套变换、玻璃分离、轮轴复用、曲面连续性、重复面、胎纹和穿插。未做盲目减面或改变节点。FILAMENT_HANDOFF.md 第 115 行把同路径同统计的资产标作 FormDrive Tesla Model 3，16 Pro Max 截图外观吻合。按替代模型处理，不是 Kia K5。
