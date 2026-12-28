# 桥接和调度

选用 3D 时，开场动画淡出和首帧加载期间保留原生背景。仅收到 `ready` 时继续等待，收到匹配当前视口的 `viewportRendered` 且窗口显示成功后再露出车模。背景淡出耗时 0.38 秒，开启「减少动态效果」时跳过淡出。主动选用 2D、指定 `-VehicleImageCheck`、缺少框架或渲染失败时直接显示原厂车图。

冷启动首次等待 25 秒，已启动的渲染器等待 5 秒。尚无画面且 Unity 已就绪时，重试会使用新的视口版本号，因为同一版本只回报一次。若再等 5 秒仍无画面，本次运行使用 2D。已显示的场景在调整尺寸期间保留最后一帧，切到后台或离开首页会取消等待。

已移除长按菜单和 lampPreview。v3 的 runningLights、headlamps、fogLights 分别表示模型日行灯及尾灯、近光、前雾灯。Debug 复拍 -VehicleRunningReview 和 -VehicleStoppedReview 只覆盖渲染输入，不修改业务状态。

v3 renderState 保持 viewport、camera、revision、daylight、headlamps、frameInterval、pull、weather。原生监听电量模式和热状态通知，复用 sendState 的可见性和暂停守卫。trimResources 仍请求卸载未使用资源。未改底栏、拖拽手势、真车命令和账户数据流。
