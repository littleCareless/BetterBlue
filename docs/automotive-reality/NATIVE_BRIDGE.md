# 桥接和调度

Unity 可用但未确认首帧时保留原生背景，两秒后才淡入 2D 兜底；明确失败、未配置或 VehicleImageCheck 仍直接显示原车图。有效 viewportRendered 后背景 0.38 秒淡出，减少动态效果开启时不动画。已移除长按菜单和 lampPreview。v3 的 runningLights、headlamps、fogLights 分别表示模型日行灯及尾灯、近光、前雾灯。Debug 复拍 -VehicleRunningReview 和 -VehicleStoppedReview 只覆盖渲染输入，不修改业务状态。

v3 renderState 保持 viewport、camera、revision、daylight、headlamps、frameInterval、pull、weather。原生监听电量模式和热状态通知，复用 sendState 的可见性和暂停守卫。trimResources 仍请求卸载未使用资源。未改底栏、拖拽手势、真车命令和账户数据流。
