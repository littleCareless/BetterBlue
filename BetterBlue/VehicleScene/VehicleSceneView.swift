//
//  VehicleSceneView.swift
//  BetterBlue
//
//  首屏车模：实时 3D（SceneKit）车辆场景。
//
//  为什么是 SceneKit：RealityKit 的 `RealityView` 在本工程的
//  sheet/NavigationView 容器里只出黑屏（Metal shader 有编译日志，
//  画面为空），已在 iOS 26.5 模拟器上复现；SceneKit 的 SCNView 在
//  同一容器里稳定渲染，并且自带相机轨道控制、惯性与阴影。
//  真实 K5 USDZ 到位后，只需把 `buildCar` 换成 `SCNScene(named:)`，
//  其余交互、光照、状态联动都不用改；渲染器本身可以在
//  `VehicleSceneRenderMode` 里切回 RealityKit 再验证。
//
//  车模说明：仓库里没有 K5 3D 资产（见 docs/UI2.0_PHASE0.md），这里
//  用带圆角的几何体拼出轿车比例，验证的是管线而不是造型。
//  不宣称车门/后备箱/后视镜等部件动画——占位模型没有独立部件。
//

import BetterBlueKit
import SceneKit
import SwiftUI

// MARK: - SwiftUI wrapper

struct VehicleSceneView: UIViewRepresentable {
    let vehicle: BBVehicle
    /// 首屏的嵌入式场景不吃手势（纵向滑动要留给页面滚动）；
    /// 独立页面里可以轨道旋转。
    var allowsOrbit: Bool = true
    /// 首屏的车模直接落在页面底色上，不需要地面；独立页才铺一块
    /// 台面接阴影。
    var showsFloor: Bool = true
    /// 车漆颜色。默认取中性银灰，和深色页面拉开层次。
    var paintColor: UIColor = UIColor(red: 0.72, green: 0.75, blue: 0.79, alpha: 1)
    var tintColor: UIColor = UIColor(red: 0.36, green: 0.63, blue: 1.0, alpha: 1)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.isOpaque = false
        // 模拟器上的 MSAA + HDR + 反射很吃 Metal，容易卡死首帧；
        // 先按最轻的配置跑通，真机再逐项加回来（Phase 6 性能）。
        view.antialiasingMode = .none
        view.isPlaying = false
        view.rendersContinuously = false
        view.preferredFramesPerSecond = 30
        view.allowsCameraControl = allowsOrbit
        view.autoenablesDefaultLighting = false
        view.defaultCameraController.inertiaEnabled = allowsOrbit
        view.defaultCameraController.maximumVerticalAngle = 35
        view.defaultCameraController.minimumVerticalAngle = -8

        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        scene.background.wrapS = .clamp
        scene.background.wrapT = .clamp

        let cameraNode = CameraRig.make()
        scene.rootNode.addChildNode(cameraNode)
        view.defaultCameraController.target = SCNVector3(0, 0.55, 0)
        // 均匀环境光，让 PBR 车漆有基础反射（SceneKit 接受纯色作为
        // 光照环境）。
        scene.lightingEnvironment.contents = UIColor(white: 0.55, alpha: 1)
        scene.lightingEnvironment.intensity = 0.45

        scene.rootNode.addChildNode(VehicleNodeFactory.keyLight())
        scene.rootNode.addChildNode(VehicleNodeFactory.fillLight())
        if showsFloor {
            scene.rootNode.addChildNode(VehicleNodeFactory.floor())
        }

        let car = VehicleNodeFactory.car(
            paintColor: paintColor,
            tintColor: tintColor,
            lampsOn: vehicle.lockStatus == .unlocked
        )
        scene.rootNode.addChildNode(car)

        view.scene = scene
        // 必须在 scene 赋值之后再指相机，否则会被 SceneKit 重置掉，
        // 画面就只剩背景色。
        view.pointOfView = cameraNode
        context.coordinator.carNode = car
        context.coordinator.cameraNode = cameraNode
        context.coordinator.homeTransform = cameraNode.transform

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.resetCamera)
        )
        doubleTap.numberOfTapsRequired = 2
        view.addGestureRecognizer(doubleTap)

        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        // 状态变化只改材质，不改结构：3D 动画不是指令成功的依据。
        context.coordinator.carNode.map {
            VehicleNodeFactory.setLamps(
                on: vehicle.lockStatus == .unlocked,
                in: $0
            )
        }
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        view.scene = nil
        view.isPlaying = false
    }

    final class Coordinator: NSObject {
        var carNode: SCNNode?
        var cameraNode: SCNNode?
        var homeTransform: SCNMatrix4 = SCNMatrix4Identity

        @objc func resetCamera() {
            guard let cameraNode else { return }
            cameraNode.transform = homeTransform
        }
    }
}

private enum CameraRig {
    static func make() -> SCNNode {
        let node = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 24
        camera.zNear = 0.1
        camera.zFar = 80
        camera.wantsHDR = false
        camera.wantsExposureAdaptation = false
        node.camera = camera
        // 接近正侧的四分之三视角：车长在画面里占满，车高约四成，
        // 与首屏 196pt 的带状区域比例相称。
        node.position = SCNVector3(4.2, 1.7, 5.6)
        node.look(at: SCNVector3(0, 0.62, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        return node
    }
}

private enum VehicleNodeFactory {
    // MARK: - Lights

    static func keyLight() -> SCNNode {
        let node = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.intensity = 3200
        light.color = UIColor(white: 1, alpha: 1)
        light.castsShadow = true
        light.shadowMode = .deferred
        light.shadowSampleCount = 16
        light.shadowRadius = 6
        light.shadowColor = UIColor(white: 0, alpha: 0.55)
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        node.light = light
        node.eulerAngles = SCNVector3(-0.9, 0.7, 0)
        return node
    }

    static func fillLight() -> SCNNode {
        let node = SCNNode()
        let light = SCNLight()
        light.type = .ambient
        light.intensity = 420
        light.color = UIColor(red: 0.62, green: 0.7, blue: 0.85, alpha: 1)
        node.light = light
        return node
    }

    // MARK: - Floor

    static func floor() -> SCNNode {
        let floor = SCNBox(width: 24, height: 0.04, length: 24, chamferRadius: 0.02)
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(white: 0.09, alpha: 1)
        material.roughness.contents = 0.85
        material.metalness.contents = 0.0
        floor.materials = [material]
        let node = SCNNode(geometry: floor)
        node.position = SCNVector3(0, -0.02, 0)
        return node
    }

    // MARK: - Car

    static func car(paintColor: UIColor, tintColor: UIColor, lampsOn: Bool) -> SCNNode {
        let root = SCNNode()
        root.name = "car"

        let paint = paintMaterial(paintColor)
        let glass = glassMaterial()
        let dark = darkTrimMaterial()

        // 车身：长 4.9（z）、宽 1.9（x）、高 0.55，圆角把棱线磨圆。
        let body = box(size: (1.9, 0.55, 4.9), radius: 0.18, material: paint)
        body.position = SCNVector3(0, 0.56, 0)

        // 车头与车尾略低一点，形成轿车的前后收势。
        let nose = box(size: (1.82, 0.34, 1.25), radius: 0.14, material: paint)
        nose.position = SCNVector3(0, 0.78, 1.62)
        let tail = box(size: (1.86, 0.34, 0.95), radius: 0.14, material: paint)
        tail.position = SCNVector3(0, 0.78, -1.86)

        // 座舱玻璃：一个深色、低矮的"温室"，比车身窄，形成肩线。
        let greenhouse = box(size: (1.52, 0.4, 2.4), radius: 0.18, material: glass)
        greenhouse.position = SCNVector3(0, 1.06, 0.05)

        // 车顶：一条与车身同色的薄盖，压住玻璃上缘。
        let roof = box(size: (1.36, 0.05, 1.5), radius: 0.03, material: paint)
        roof.position = SCNVector3(0, 1.27, 0.08)

        // 轮子：四个圆柱，沿 X 轴横置。
        var wheels: [SCNNode] = []
        for x: Float in [-0.86, 0.86] {
            for z: Float in [1.5, -1.5] {
                let wheel = SCNCylinder(radius: 0.36, height: 0.24)
                wheel.radialSegmentCount = 28
                let material = SCNMaterial()
                material.lightingModel = .physicallyBased
                material.diffuse.contents = UIColor(white: 0.05, alpha: 1)
                material.roughness.contents = 0.72
                wheel.materials = [material]
                let node = SCNNode(geometry: wheel)
                node.eulerAngles.z = .pi / 2
                node.position = SCNVector3(x, 0.36, z)
                wheels.append(node)
            }
        }

        // 灯：解锁时点亮。
        let headLamp = lampNode(on: lampsOn, color: UIColor(red: 1, green: 0.95, blue: 0.84, alpha: 1), name: "head")
        headLamp.position = SCNVector3(0, 0.78, 2.26)
        headLamp.scale = SCNVector3(1.55, 1, 1)
        let tailLamp = lampNode(on: lampsOn, color: UIColor(red: 1, green: 0.2, blue: 0.16, alpha: 1), name: "tail")
        tailLamp.position = SCNVector3(0, 0.82, -2.36)
        tailLamp.scale = SCNVector3(1.7, 1, 1)

        // 后视镜与侧裙压条，给侧面一点细节。
        let mirrorL = box(size: (0.3, 0.09, 0.1), radius: 0.03, material: dark)
        mirrorL.position = SCNVector3(-0.92, 0.98, 0.85)
        let mirrorR = box(size: (0.3, 0.09, 0.1), radius: 0.03, material: dark)
        mirrorR.position = SCNVector3(0.92, 0.98, 0.85)

        [body, nose, tail, greenhouse, roof,
         headLamp, tailLamp, mirrorL, mirrorR].forEach { root.addChildNode($0) }
        wheels.forEach { root.addChildNode($0) }

        // 占位车按真实尺寸建模（车长 4.9 m），首屏的裁切窗口较小，
        // 整体缩到 0.62 让它完整落在画面里。
        root.scale = SCNVector3(0.62, 0.62, 0.62)

        return root
    }

    static func setLamps(on: Bool, in root: SCNNode) {
        for name in ["head", "tail"] {
            guard let node = root.childNode(withName: name, recursively: true),
                  let material = node.geometry?.firstMaterial else { continue }
            let color: UIColor = name == "head"
                ? UIColor(red: 1, green: 0.95, blue: 0.84, alpha: 1)
                : UIColor(red: 1, green: 0.2, blue: 0.16, alpha: 1)
            material.emission.contents = on ? color : UIColor.black
            material.emission.intensity = on ? 1.6 : 0
            node.geometry?.firstMaterial = material
        }
    }

    // MARK: - Helpers

    private static func box(
        size: (Float, Float, Float),
        radius: CGFloat,
        material: SCNMaterial
    ) -> SCNNode {
        let geometry = SCNBox(
            width: CGFloat(size.0),
            height: CGFloat(size.1),
            length: CGFloat(size.2),
            chamferRadius: radius
        )
        geometry.chamferSegmentCount = 6
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    private static func lampNode(on: Bool, color: UIColor, name: String) -> SCNNode {
        let geometry = SCNBox(width: 0.62, height: 0.11, length: 0.06, chamferRadius: 0.03)
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = on ? color : UIColor(white: 0.16, alpha: 1)
        material.emission.contents = on ? color : UIColor.black
        material.emission.intensity = on ? 1.6 : 0
        material.roughness.contents = 0.2
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = name
        return node
    }

    private static func paintMaterial(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.metalness.contents = 0.72
        material.roughness.contents = 0.32
        material.clearCoat.contents = 0.8
        material.clearCoatRoughness.contents = 0.18
        return material
    }

    private static func glassMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(white: 0.05, alpha: 1)
        material.metalness.contents = 0.1
        material.roughness.contents = 0.05
        material.transparency = 0.92
        return material
    }

    private static func darkTrimMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(white: 0.08, alpha: 1)
        material.metalness.contents = 0.4
        material.roughness.contents = 0.5
        return material
    }
}
