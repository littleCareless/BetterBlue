import AppIntents

struct BetterBlueShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: K5EngineStartIntent(),
            phrases: ["用\(.applicationName)启动引擎", "用\(.applicationName)给\(\.$message)启动引擎"],
            shortTitle: "启动引擎",
            systemImageName: "power"
        )
        AppShortcut(
            intent: K5ClimateStartIntent(),
            phrases: ["用\(.applicationName)启动\(\.$subMessage)", "用\(.applicationName)开启空调", "用\(.applicationName)给\(\.$message)开启空调",
                "Start the AC in \(.applicationName)",
                "Start climate in \(.applicationName)",
                "Turn on climate in \(.applicationName)",
                "Warm up my car in \(.applicationName)",
                "Cool down my car in \(.applicationName)",
                "Pre-condition my car in \(.applicationName)",
                "Start \(\.$subMessage) in \(.applicationName)"],
            shortTitle: "开启空调",
            systemImageName: "fan"
        )
        AppShortcut(
            intent: K5DoorLockIntent(),
            phrases: ["用\(.applicationName)车门上锁", "用\(.applicationName)给\(\.$message)车门上锁",
                "Lock my car in \(.applicationName)",
                "Lock the car in \(.applicationName)",
                "Lock the doors in \(.applicationName)",
                "Lock my \(\.$message) in \(.applicationName)",
                "Lock \(\.$message) in \(.applicationName)"],
            shortTitle: "车门上锁",
            systemImageName: "lock.fill"
        )
        AppShortcut(
            intent: K5DoorUnLockIntent(),
            phrases: ["用\(.applicationName)车门解锁", "用\(.applicationName)给\(\.$message)车门解锁",
                "Unlock my car in \(.applicationName)",
                "Unlock the car in \(.applicationName)",
                "Unlock the doors in \(.applicationName)",
                "Unlock my \(\.$message) in \(.applicationName)",
                "Unlock \(\.$message) in \(.applicationName)"],
            shortTitle: "车门解锁",
            systemImageName: "lock.open.fill"
        )
        AppShortcut(
            intent: K5LightAndHornIntent(),
            phrases: ["用\(.applicationName)闪灯鸣笛", "用\(.applicationName)给\(\.$message)闪灯鸣笛"],
            shortTitle: "闪灯鸣笛",
            systemImageName: "light.beacon.max"
        )
        AppShortcut(
            intent: K5LightIntent(),
            phrases: ["用\(.applicationName)闪灯", "用\(.applicationName)给\(\.$message)闪灯"],
            shortTitle: "闪灯",
            systemImageName: "lightbulb"
        )
        AppShortcut(
            intent: K5LightAndHornLowBeamIntent(),
            phrases: ["用\(.applicationName)近光灯鸣笛", "用\(.applicationName)给\(\.$message)近光灯鸣笛"],
            shortTitle: "近光灯鸣笛",
            systemImageName: "headlight.low.beam"
        )
        AppShortcut(
            intent: StopClimateControlIntent(),
            phrases: [
                "Stop the climate in \(.applicationName)",
                "Turn off climate in \(.applicationName)",
                "Stop the AC in \(.applicationName)",
                "Stop \(\.$vehicle) climate in \(.applicationName)"
            ],
            shortTitle: "Stop Climate",
            systemImageName: "fan.slash"
        )

        // MARK: - Status
        AppShortcut(
            intent: GetVehicleStatusIntent(),
            phrases: [
                "Check my car in \(.applicationName)",
                "Car status in \(.applicationName)",
                "Vehicle status in \(.applicationName)",
                "Is my car locked in \(.applicationName)",
                "What's my range in \(.applicationName)",
                "Check \(\.$vehicle) in \(.applicationName)"
            ],
            shortTitle: "Get Vehicle Status",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: RefreshVehicleStatusIntent(),
            phrases: [
                "Refresh my car in \(.applicationName)",
                "Refresh vehicle status in \(.applicationName)",
                "Update my car status in \(.applicationName)",
                "Refresh \(\.$vehicle) in \(.applicationName)"
            ],
            shortTitle: "Refresh Vehicle",
            systemImageName: "arrow.clockwise"
        )

    }
}
