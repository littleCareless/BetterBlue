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
//  真实车模以二进制网格（KiaK5.bin）加载，构建 SCNGeometry；
//  其余交互、光照、状态联动都不用改；渲染器本身可以在
//  `VehicleSceneRenderMode` 里切回 RealityKit 再验证。
//
//  车模：`Resources/KiaK5.bin`（Kia K5 by print3deasy，CC-BY-4.0，
//  经 Blender 减面到 25 万三角面、按几何区域分了车漆/玻璃/轮胎/轮毂/
//  饰条/前后灯 7 个材质槽）。车漆按车辆颜色在运行时重新着色。
//  模型没有独立车门/尾门/后视镜节点，所以不提供这些部件动画。
//  资源缺失时退回几何体占位车，保证首屏永远不会空。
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
        scene.lightingEnvironment.contents = EnvironmentMap.image
        scene.lightingEnvironment.intensity = 0.9

        scene.rootNode.addChildNode(VehicleNodeFactory.keyLight())
        scene.rootNode.addChildNode(VehicleNodeFactory.fillLight())
        scene.rootNode.addChildNode(VehicleNodeFactory.rimLight())
        if showsFloor {
            scene.rootNode.addChildNode(VehicleNodeFactory.floor())
        }

        let skipModel = ProcessInfo.processInfo.arguments.contains("-NoCarModel")
        let car = (skipModel ? nil : VehicleModel.makeNode(
            paintColor: paintColor,
            lampsOn: vehicle.lockStatus == .unlocked
        )) ?? VehicleNodeFactory.car(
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
            VehicleModel.setLamps(on: vehicle.lockStatus == .unlocked, in: $0)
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

// MARK: - K5 mesh model

/// 加载 `Resources/KiaK5.bin`：Blender 导出的紧凑网格（7 个材质组，
/// 位置 + 法线 + 32 位索引），在运行时构造成 `SCNGeometry`。
///
/// 为什么不直接放 USDZ：iOS 26.5 模拟器的 Metal 路径里，同一份
/// USDZ 会让 SCNView 整屏不出图（macOS 的 SCNRenderer 渲染同一文件
/// 正常；模拟器更换分辨率/重启都无效）。程序化构建的几何体与已经
/// 验证过的占位车走完全相同的渲染通路，真机上两种格式都可以再对比。
@MainActor
private enum VehicleModel {
    /// 真实车长 4.9 m → 画面里 3.04 m。
    static let displayScale: Float = 0.62

    private static var cachedSources: [SCNGeometrySource]?
    private static var cachedElements: [SCNGeometryElement]?
    private static var loadFailed = false

    static func makeNode(paintColor: UIColor, lampsOn: Bool) -> SCNNode? {
        guard let geometry = geometry(paintColor: paintColor, lampsOn: lampsOn) else { return nil }
        let node = SCNNode(geometry: geometry)
        node.name = "car"
        // 网格是 Blender 的 Z-up、车头 -Y；转到 SceneKit 的 Y-up、车头 +Z。
        node.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        node.scale = SCNVector3(displayScale, displayScale, displayScale)
        return node
    }

    private static func geometry(paintColor: UIColor, lampsOn: Bool) -> SCNGeometry? {
        guard let sources = load().sources, let elements = load().elements else { return nil }
        let geometry = SCNGeometry(sources: sources, elements: elements)
        geometry.materials = materials(paintColor: paintColor, lampsOn: lampsOn)
        return geometry
    }

    private static func load() -> (sources: [SCNGeometrySource]?, elements: [SCNGeometryElement]?) {
        if let cachedSources, let cachedElements { return (cachedSources, cachedElements) }
        if loadFailed { return (nil, nil) }
        guard let url = Bundle.main.url(forResource: "KiaK5", withExtension: "bin"),
              let data = try? Data(contentsOf: url),
              let mesh = MeshFile(data: data)
        else {
            loadFailed = true
            return (nil, nil)
        }
        let sources = [
            SCNGeometrySource(vertices: mesh.positions),
            SCNGeometrySource(normals: mesh.normals),
        ]
        let elements = mesh.elements
        cachedSources = sources
        cachedElements = elements
        return (sources, elements)
    }

    // MARK: Materials

    private static func materials(paintColor: UIColor, lampsOn: Bool) -> [SCNMaterial] {
        [
            material("K5Paint", color: paintColor, metallic: 0.35, roughness: 0.34, coat: 0.8),
            material("K5Glass", color: UIColor(white: 0.045, alpha: 1), metallic: 0.25, roughness: 0.06),
            material("K5Tire", color: UIColor(white: 0.03, alpha: 1), metallic: 0, roughness: 0.8),
            material("K5Rim", color: UIColor(white: 0.66, alpha: 1), metallic: 0.92, roughness: 0.3),
            material("K5Trim", color: UIColor(white: 0.06, alpha: 1), metallic: 0.35, roughness: 0.42),
            lamp("K5LampF", color: UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1), on: lampsOn),
            lamp("K5LampR", color: UIColor(red: 0.95, green: 0.1, blue: 0.08, alpha: 1), on: lampsOn),
        ]
    }

    private static func material(
        _ name: String, color: UIColor, metallic: CGFloat, roughness: CGFloat, coat: CGFloat = 0
    ) -> SCNMaterial {
        let m = SCNMaterial()
        m.name = name
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = metallic
        m.roughness.contents = roughness
        if coat > 0 {
            m.clearCoat.contents = coat
            m.clearCoatRoughness.contents = 0.12
        }
        m.isDoubleSided = true
        return m
    }

    private static func lamp(_ name: String, color: UIColor, on: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.name = name
        m.lightingModel = .physicallyBased
        m.diffuse.contents = on ? color : UIColor(white: 0.12, alpha: 1)
        m.metalness.contents = 0.2
        m.roughness.contents = 0.15
        m.emission.contents = on ? color : UIColor.black
        m.emission.intensity = on ? 1.4 : 0
        m.isDoubleSided = true
        return m
    }

    static func setLamps(on: Bool, in root: SCNNode) {
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            for (index, material) in geometry.materials.enumerated() {
                guard material.name == "K5LampF" || material.name == "K5LampR" else { continue }
                let isFront = material.name == "K5LampF"
                let color = isFront
                    ? UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1)
                    : UIColor(red: 0.95, green: 0.1, blue: 0.08, alpha: 1)
                material.diffuse.contents = on ? color : UIColor(white: 0.12, alpha: 1)
                material.emission.contents = on ? color : UIColor.black
                material.emission.intensity = on ? 1.4 : 0
                geometry.materials[index] = material
            }
        }
        // 占位车的灯是独立节点，一并处理。
        VehicleNodeFactory.setLamps(on: on, in: root)
    }
}

/// `KiaK5.bin` 的解析器。
///
/// 布局（小端）：
/// `magic "K5G1" | u32 vertCount | u32 triCount | u32 matCount`
/// `vertCount × (f32 px, py, pz, nx, ny, nz)`
/// `triCount × (u32 i0, i1, i2)`（按材质分组连续存放）
/// `matCount × u32`（每组的三角形数）
private struct MeshFile {
    let positions: [SCNVector3]
    let normals: [SCNVector3]
    let elements: [SCNGeometryElement]

    init?(data: Data) {
        guard data.count > 16, data.prefix(4) == Data("K5G1".utf8) else { return nil }
        var vertexCount = 0
        var triangleCount = 0
        var materialCount = 0
        var reader = data.dropFirst(4)
        func read<T>(_ type: T.Type) -> T? {
            let size = MemoryLayout<T>.size
            guard reader.count >= size else { return nil }
            let value = reader.prefix(size).withUnsafeBytes { $0.loadUnaligned(as: T.self) }
            reader = reader.dropFirst(size)
            return value
        }
        guard let vc = read(UInt32.self), let tc = read(UInt32.self), let mc = read(UInt32.self) else { return nil }
        vertexCount = Int(vc)
        triangleCount = Int(tc)
        materialCount = Int(mc)
        guard vertexCount > 0, triangleCount > 0, materialCount > 0 else { return nil }

        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        positions.reserveCapacity(vertexCount)
        normals.reserveCapacity(vertexCount)
        for _ in 0 ..< vertexCount {
            guard let px = read(Float.self), let py = read(Float.self), let pz = read(Float.self),
                  let nx = read(Float.self), let ny = read(Float.self), let nz = read(Float.self)
            else { return nil }
            positions.append(SCNVector3(px, py, pz))
            normals.append(SCNVector3(nx, ny, nz))
        }

        var indices: [UInt32] = []
        indices.reserveCapacity(triangleCount * 3)
        for _ in 0 ..< (triangleCount * 3) {
            guard let index = read(UInt32.self) else { return nil }
            indices.append(index)
        }

        var groupCounts: [Int] = []
        groupCounts.reserveCapacity(materialCount)
        for _ in 0 ..< materialCount {
            guard let count = read(UInt32.self) else { return nil }
            groupCounts.append(Int(count))
        }

        self.positions = positions
        self.normals = normals
        var elements: [SCNGeometryElement] = []
        elements.reserveCapacity(materialCount)
        var cursor = 0
        for count in groupCounts {
            let end = min(indices.count, cursor + count * 3)
            guard end > cursor else { cursor = end; continue }
            let element = SCNGeometryElement(
                indices: Array(indices[cursor ..< end]),
                primitiveType: .triangles
            )
            elements.append(element)
            cursor = end
        }
        self.elements = elements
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

    static func rimLight() -> SCNNode {
        let node = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.intensity = 1400
        light.color = UIColor(red: 0.82, green: 0.88, blue: 1, alpha: 1)
        node.light = light
        node.eulerAngles = SCNVector3(-0.35, -2.4, 0)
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

// MARK: - Environment

/// 纯色环境会让车漆看起来像塑料；一张上亮下暗的渐变图能给 PBR 车漆
/// 提供真实的高光带，成本只是一张 512×256 的内存图片。
private enum EnvironmentMap {
    static let image: UIImage = {
        let size = CGSize(width: 512, height: 256)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let colors = [
                UIColor(white: 0.03, alpha: 1).cgColor,
                UIColor(white: 0.28, alpha: 1).cgColor,
                UIColor(white: 0.92, alpha: 1).cgColor,
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0, 0.58, 1]
            ) else { return }
            context.cgContext.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }
    }()
}
