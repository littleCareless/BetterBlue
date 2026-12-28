//
//  KiaSplashView.swift
//  BetterBlue
//
//  官方 Kia 开场动画（kia_splash.json，Lottie v5.5.7，30fps，61 帧 ≈ 2.03s，360×640）。
//  Core Animation 播放矢量描边与预渲染标志。Canvas 保留用于静帧及离线生成。
//

import CoreGraphics
import SwiftUI

enum KiaSplashDefaults {
    static let enabledKey = "kiaSplashAnimationEnabled"
}

#if os(iOS)
import UIKit

struct KiaSplashView: View {
    let onFinished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFadingOut = false
    @State private var didFinish = false

    // SwiftUI may rebuild the parent while the account and car are being restored.
    private static let source = LottieVectorAnimation.loadBundled(named: "kia_splash")

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.078, blue: 0.122).ignoresSafeArea()
            if let animation = Self.source {
                if reduceMotion || SplashLayers.atlasURL == nil {
                    LottieCanvasFrame(animation: animation, frame: animation.outPoint).ignoresSafeArea()
                } else {
                    SplashLayers(animation: animation).ignoresSafeArea()
                }
            } else {
                Text("KIA").font(.system(size: 44, weight: .bold)).tracking(12).foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .opacity(isFadingOut ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { finishNow() }
        .task(id: reduceMotion) {
            // Static fallbacks have no animation to wait for.
            let duration: TimeInterval
            if !reduceMotion, let animation = Self.source, SplashLayers.atlasURL != nil {
                duration = animation.duration + 0.15
            } else {
                duration = 0.6
            }
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            finishNow()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { finishNow() }
        .accessibilityLabel("起亚开场动画")
        .accessibilityHint("轻点跳过")
    }

    private func finishNow() {
        guard !didFinish else { return }
        didFinish = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24), completionCriteria: .removed) {
            isFadingOut = true
        } completion: {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-SplashTiming") { NSLog("[SplashProbe] dismissed") }
            #endif
            onFinished()
        }
    }
}

#if DEBUG
private final class SplashTiming: NSObject, CAAnimationDelegate {
    func animationDidStart(_ anim: CAAnimation) {
        NSLog("[SplashProbe] compositor started")
    }
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        NSLog("[SplashProbe] compositor finished %d", flag ? 1 : 0)
    }
}
#endif

/// Submit the full animation in a single transaction. Unity's synchronous startup
/// can then occupy the main thread without pausing the render server's clock.
private struct SplashLayers: UIViewRepresentable {
    let animation: LottieVectorAnimation
    static let atlasURL = Bundle.main.url(forResource: "kia_splash_frames", withExtension: "png")
    func makeUIView(context: Context) -> PlaybackView { PlaybackView(animation: animation) }
    func updateUIView(_ view: PlaybackView, context: Context) {}

    final class PlaybackView: UIView {
        private let composition = CALayer()
        private let logo = CALayer()
        private let animation: LottieVectorAnimation
        private var playing = false

        init(animation: LottieVectorAnimation) {
            self.animation = animation
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            composition.bounds = CGRect(x: 0, y: 0, width: animation.width, height: animation.height)
            composition.masksToBounds = true
            layer.addSublayer(composition)
            composition.addSublayer(logo)
            // Only the central 264 × 36 points contain moving artwork other than the strokes.
            logo.frame = CGRect(x: 48, y: 290, width: 264, height: 36)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !bounds.isEmpty else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let scale = min(bounds.width / animation.width, bounds.height / animation.height)
            composition.position = CGPoint(x: bounds.midX, y: bounds.midY)
            composition.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            guard !playing, window != nil, let url = SplashLayers.atlasURL,
                  let image = UIImage(contentsOfFile: url.path)?.cgImage else { return }
            playing = true
            logo.contents = image
            // Scripts/render-kia-splash.sh samples the original matte layers twice per source frame.
            let cells = (0..<96).map { index in
                NSValue(cgRect: CGRect(x: Double(index % 4) / 4, y: Double(index / 4) / 24,
                                       width: 1.0 / 4, height: 1.0 / 24))
            }
            logo.contentsRect = cells.last!.cgRectValue
            let reveal = CAKeyframeAnimation(keyPath: "contentsRect")
            reveal.values = cells
            reveal.calculationMode = .discrete
            reveal.duration = Double(cells.count) / (2 * animation.frameRate)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-SplashTiming") {
                reveal.delegate = SplashTiming()
            }
            #endif
            logo.add(reveal, forKey: "wordmark")
            for layer in animation.layers.prefix(2).reversed() { addStroke(layer) }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-SplashTiming") {
                NSLog("[SplashProbe] scheduled %d layers, %d logo frames", composition.sublayers?.count ?? 0, cells.count)
            }
            #endif
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { setNeedsLayout() }
        }

        private func addStroke(_ source: LottieLayer) {
            guard case let .group(items, transform) = source.shapes.first,
                  case let .trim(trim) = source.shapes.last,
                  case let .path(path) = items.first,
                  case let .stroke(color, _, width, _, _) = items.last else { return }
            let line = CAShapeLayer()
            line.frame = composition.bounds
            let group = transform?.affineTransform(at: 0) ?? .identity
            line.path = path.path(at: 0).applying(group).applying(source.transform.affineTransform(at: 0)).cgPath
            line.fillColor = nil
            line.strokeColor = UIColor(color.color(at: 0)).cgColor
            line.lineWidth = width.value(at: 0)
            line.contentsScale = window?.screen.scale ?? 3
            line.strokeStart = 1
            line.strokeEnd = 1
            composition.addSublayer(line)
            for (key, property) in [("strokeStart", trim.start), ("strokeEnd", trim.end)] {
                let track = CAKeyframeAnimation(keyPath: key)
                track.values = (0...Int(source.outPoint * 2)).map { property.value(at: Double($0) / 2) / 100 }
                track.duration = source.outPoint / animation.frameRate
                line.add(track, forKey: key)
            }
        }
    }
}
#endif

/// One still frame of the splash, for previews and offline frame checks.
struct KiaSplashStill: View {
    let frame: Double
    var jsonURL: URL?

    var body: some View {
        if let animation = jsonURL.flatMap(LottieVectorAnimation.load(from:))
            ?? LottieVectorAnimation.loadBundled(named: "kia_splash") {
            LottieCanvasFrame(animation: animation, frame: frame)
                .background(Color(red: 0.02, green: 0.078, blue: 0.122))
        }
    }
}

// MARK: - Canvas Renderer

private struct LottieCanvasFrame: View {
    let animation: LottieVectorAnimation
    let frame: Double

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / animation.width, size.height / animation.height)
            let drawWidth = animation.width * scale
            let drawHeight = animation.height * scale
            let originX = (size.width - drawWidth) / 2
            let originY = (size.height - drawHeight) / 2

            var base = context
            base.translateBy(x: originX, y: originY)
            base.scaleBy(x: scale, y: scale)

            // Lottie layers are ordered top-to-bottom (index 0 is frontmost).
            // Render back-to-front; if a layer has tt == 1 (Alpha Matte), the layer immediately
            // preceding it (index - 1) is its matte source (td == 1) and must not be drawn standalone.
            let layers = animation.layers
            var index = layers.count - 1
            while index >= 0 {
                let layer = layers[index]
                defer { index -= 1 }
                if layer.isMatteSource || !layer.isVisible(at: frame) { continue }

                guard let mode = layer.trackMatte, index > 0 else {
                    draw(layer: layer, in: &base, at: frame)
                    continue
                }
                // The matte source is the layer directly above (td == 1). Its alpha, drawn with its own
                // transform and timing, limits where this layer shows. A hidden matte shows nothing.
                let matte = layers[index - 1]
                guard matte.isVisible(at: frame) else { continue }
                var masked = base
                masked.clipToLayer(options: mode == 2 ? .inverse : []) { maskContext in
                    draw(layer: matte, in: &maskContext, at: frame, alphaOnly: true)
                }
                draw(layer: layer, in: &masked, at: frame)
            }
        }
    }

    private func draw(layer: LottieLayer, in context: inout GraphicsContext, at compFrame: Double, alphaOnly: Bool = false) {
        // Keyframe times are relative to the layer's start time.
        let frame = compFrame - layer.startTime
        let opacity = layer.transform.opacity.value(at: frame) / 100.0
        guard opacity > 0.001 else { return }

        var ctx = context
        ctx.opacity *= opacity
        ctx.concatenate(layer.transform.affineTransform(at: frame))

        draw(items: layer.shapes, in: &ctx, at: frame, inheritedTrim: nil, alphaOnly: alphaOnly)
    }

    private func draw(
        items: [LottieShapeItem],
        in context: inout GraphicsContext,
        at frame: Double,
        inheritedTrim: LottieTrim?,
        alphaOnly: Bool = false
    ) {
        // Check for a trim path affecting siblings in this scope.
        let localTrim = items.compactMap { item -> LottieTrim? in
            if case .trim(let trim) = item { return trim }
            return nil
        }.last ?? inheritedTrim

        var collectedPath = Path()
        var hasPath = false
        // Merge Paths (used for the counters inside letters) needs even-odd filling to leave the holes open.
        let mergesPaths = items.contains { if case .merge = $0 { true } else { false } }

        for item in items {
            switch item {
            case .group(let groupItems, let groupTransform):
                var groupCtx = context
                if let groupTransform {
                    let op = groupTransform.opacity.value(at: frame) / 100.0
                    if op <= 0.001 { continue }
                    groupCtx.opacity *= op
                    groupCtx.concatenate(groupTransform.affineTransform(at: frame))
                }
                draw(items: groupItems, in: &groupCtx, at: frame, inheritedTrim: localTrim, alphaOnly: alphaOnly)

            case .path(let shapeProp):
                let subPath = shapeProp.path(at: frame)
                collectedPath.addPath(subPath)
                hasPath = true

            case .rect(let pos, let size, let radius):
                let p = pos.point(at: frame)
                let s = size.point(at: frame)
                let r = min(radius.value(at: frame), min(abs(s.x), abs(s.y)) / 2)
                let rect = CGRect(x: p.x - s.x / 2, y: p.y - s.y / 2, width: s.x, height: s.y)
                let rectPath = r > 0
                    ? Path(roundedRect: rect, cornerRadius: r)
                    : Path(rect)
                collectedPath.addPath(rectPath)
                hasPath = true

            case .fill(let colorProp, let opacityProp, let evenOdd):
                guard hasPath else { continue }
                let op = opacityProp.value(at: frame) / 100.0
                guard op > 0.001 else { continue }
                let color = colorProp.color(at: frame).opacity(op)
                let style = FillStyle(eoFill: evenOdd || mergesPaths)
                context.fill(collectedPath, with: .color(color), style: style)

            case .gradientFill(let grad):
                guard hasPath else { continue }
                let op = grad.opacity.value(at: frame) / 100.0
                guard op > 0.001 else { continue }
                let start = grad.startPoint.point(at: frame)
                let end = grad.endPoint.point(at: frame)
                let stops = grad.stops(at: frame, opacityScale: op)
                guard !stops.isEmpty else { continue }
                // A matte only reads alpha, and a gradient whose end points coincide draws nothing.
                let shading: GraphicsContext.Shading = alphaOnly
                    ? .color(.white.opacity(op))
                    : .linearGradient(Gradient(stops: stops), startPoint: start, endPoint: end)
                context.fill(collectedPath, with: shading, style: FillStyle(eoFill: grad.evenOdd))

            case .stroke(let colorProp, let opacityProp, let widthProp, let lineCap, let lineJoin):
                guard hasPath else { continue }
                let op = opacityProp.value(at: frame) / 100.0
                let width = widthProp.value(at: frame)
                guard op > 0.001, width > 0.001 else { continue }
                let pathToStroke: Path
                if let localTrim {
                    pathToStroke = applyTrim(localTrim, to: collectedPath, at: frame)
                } else {
                    pathToStroke = collectedPath
                }
                let strokeStyle = StrokeStyle(lineWidth: width, lineCap: lineCap, lineJoin: lineJoin)
                context.stroke(pathToStroke, with: .color(colorProp.color(at: frame).opacity(op)), style: strokeStyle)

            case .trim, .merge, .transform:
                break
            }
        }
    }

    private func applyTrim(_ trim: LottieTrim, to path: Path, at frame: Double) -> Path {
        let s = trim.start.value(at: frame) / 100.0
        let e = trim.end.value(at: frame) / 100.0
        let offset = (trim.offset.value(at: frame) / 360.0).truncatingRemainder(dividingBy: 1.0)
        var startFrac = min(s, e) + offset
        var endFrac = max(s, e) + offset
        if startFrac < 0 { startFrac += 1; endFrac += 1 }
        if endFrac <= startFrac { return Path() }
        if endFrac <= 1.0 {
            return path.trimmedPath(from: max(0, startFrac), to: min(1, endFrac))
        } else {
            var combined = path.trimmedPath(from: max(0, startFrac), to: 1.0)
            combined.addPath(path.trimmedPath(from: 0, to: min(1, endFrac - 1.0)))
            return combined
        }
    }
}

// MARK: - Lightweight Lottie Vector Model

private struct LottieVectorAnimation {
    let width: Double
    let height: Double
    let frameRate: Double
    let inPoint: Double
    let outPoint: Double
    let layers: [LottieLayer]

    var duration: Double {
        max(0.1, (outPoint - inPoint) / max(1, frameRate))
    }

    static func loadBundled(named name: String) -> LottieVectorAnimation? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { return nil }
        return load(from: url)
    }

    static func load(from url: URL) -> LottieVectorAnimation? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let w = (root["w"] as? NSNumber)?.doubleValue ?? 360
        let h = (root["h"] as? NSNumber)?.doubleValue ?? 640
        let fr = (root["fr"] as? NSNumber)?.doubleValue ?? 30
        let ip = (root["ip"] as? NSNumber)?.doubleValue ?? 0
        let op = (root["op"] as? NSNumber)?.doubleValue ?? 61
        let rawLayers = root["layers"] as? [[String: Any]] ?? []
        let layers = rawLayers.compactMap(LottieLayer.init(json:))
        return LottieVectorAnimation(width: w, height: h, frameRate: fr, inPoint: ip, outPoint: op, layers: layers)
    }
}

private struct LottieLayer {
    let startTime: Double
    let inPoint: Double
    let outPoint: Double
    let trackMatte: Int?
    let isMatteSource: Bool
    let transform: LottieTransform
    let shapes: [LottieShapeItem]

    init?(json: [String: Any]) {
        guard (json["ty"] as? Int) == 4 else { return nil }
        startTime = (json["st"] as? NSNumber)?.doubleValue ?? 0
        inPoint = (json["ip"] as? NSNumber)?.doubleValue ?? 0
        outPoint = (json["op"] as? NSNumber)?.doubleValue ?? 61
        trackMatte = json["tt"] as? Int
        isMatteSource = (json["td"] as? Int) == 1
        transform = LottieTransform(json: json["ks"] as? [String: Any] ?? [:])
        let rawShapes = json["shapes"] as? [[String: Any]] ?? []
        shapes = rawShapes.compactMap(LottieShapeItem.parse)
    }

    func isVisible(at frame: Double) -> Bool {
        frame >= inPoint && frame < outPoint
    }
}

private struct LottieTransform {
    let anchor: LottieVectorProp
    let position: LottieVectorProp
    let scale: LottieVectorProp
    let rotation: LottieScalarProp
    let opacity: LottieScalarProp

    init(json: [String: Any]) {
        anchor = LottieVectorProp(json: json["a"], defaultValue: [0, 0])
        if let pDict = json["p"] as? [String: Any], (pDict["s"] as? Bool) == true {
            let xProp = LottieScalarProp(json: pDict["x"], defaultValue: 0)
            let yProp = LottieScalarProp(json: pDict["y"], defaultValue: 0)
            position = LottieVectorProp(splitX: xProp, splitY: yProp)
        } else {
            position = LottieVectorProp(json: json["p"], defaultValue: [0, 0])
        }
        scale = LottieVectorProp(json: json["s"], defaultValue: [100, 100])
        rotation = LottieScalarProp(json: json["r"], defaultValue: 0)
        opacity = LottieScalarProp(json: json["o"], defaultValue: 100)
    }

    func affineTransform(at frame: Double) -> CGAffineTransform {
        let p = position.point(at: frame)
        let a = anchor.point(at: frame)
        let s = scale.point(at: frame)
        let r = rotation.value(at: frame) * .pi / 180.0

        var t = CGAffineTransform.identity
        t = t.translatedBy(x: p.x, y: p.y)
        if abs(r) > 0.0001 {
            t = t.rotated(by: r)
        }
        t = t.scaledBy(x: s.x / 100.0, y: s.y / 100.0)
        t = t.translatedBy(x: -a.x, y: -a.y)
        return t
    }
}

private struct LottieTrim {
    let start: LottieScalarProp
    let end: LottieScalarProp
    let offset: LottieScalarProp
}

private struct LottieGradientFill {
    let stopCount: Int
    let colors: LottieVectorProp
    let startPoint: LottieVectorProp
    let endPoint: LottieVectorProp
    let opacity: LottieScalarProp
    let evenOdd: Bool

    func stops(at frame: Double, opacityScale: Double) -> [Gradient.Stop] {
        let values = colors.values(at: frame)
        let colorCount = min(stopCount, values.count / 4)
        guard colorCount > 0 else { return [] }
        let alphaOffset = colorCount * 4
        let hasAlphaStops = values.count >= alphaOffset + 2
        var result: [Gradient.Stop] = []
        result.reserveCapacity(colorCount)
        for i in 0..<colorCount {
            let base = i * 4
            let loc = min(1, max(0, values[base]))
            let r = min(1, max(0, values[base + 1]))
            let g = min(1, max(0, values[base + 2]))
            let b = min(1, max(0, values[base + 3]))
            var a = 1.0
            if hasAlphaStops {
                a = sampleAlpha(at: loc, values: values, startIndex: alphaOffset)
            }
            result.append(.init(color: Color(red: r, green: g, blue: b, opacity: a * opacityScale), location: loc))
        }
        return result
    }

    private func sampleAlpha(at location: Double, values: [Double], startIndex: Int) -> Double {
        let pairCount = (values.count - startIndex) / 2
        guard pairCount > 0 else { return 1.0 }
        var prevLoc = values[startIndex]
        var prevAlpha = values[startIndex + 1]
        if location <= prevLoc { return prevAlpha }
        for i in 1..<pairCount {
            let curLoc = values[startIndex + i * 2]
            let curAlpha = values[startIndex + i * 2 + 1]
            if location <= curLoc {
                let span = max(0.0001, curLoc - prevLoc)
                let t = (location - prevLoc) / span
                return prevAlpha + (curAlpha - prevAlpha) * t
            }
            prevLoc = curLoc
            prevAlpha = curAlpha
        }
        return prevAlpha
    }
}

private enum LottieShapeItem {
    case group([LottieShapeItem], LottieTransform?)
    case path(LottiePathProp)
    case rect(pos: LottieVectorProp, size: LottieVectorProp, radius: LottieScalarProp)
    case fill(color: LottieColorProp, opacity: LottieScalarProp, evenOdd: Bool)
    case gradientFill(LottieGradientFill)
    case stroke(color: LottieColorProp, opacity: LottieScalarProp, width: LottieScalarProp, cap: CGLineCap, join: CGLineJoin)
    case trim(LottieTrim)
    case merge
    case transform(LottieTransform)

    static func parse(_ json: [String: Any]) -> LottieShapeItem? {
        guard (json["hd"] as? Bool) != true, let ty = json["ty"] as? String else { return nil }
        switch ty {
        case "gr":
            let rawItems = json["it"] as? [[String: Any]] ?? []
            var items: [LottieShapeItem] = []
            var groupTransform: LottieTransform?
            for raw in rawItems {
                if let parsed = parse(raw) {
                    if case .transform(let tr) = parsed {
                        groupTransform = tr
                    } else {
                        items.append(parsed)
                    }
                }
            }
            return .group(items, groupTransform)
        case "sh":
            return .path(LottiePathProp(json: json["ks"]))
        case "rc":
            return .rect(
                pos: LottieVectorProp(json: json["p"], defaultValue: [0, 0]),
                size: LottieVectorProp(json: json["s"], defaultValue: [0, 0]),
                radius: LottieScalarProp(json: json["r"], defaultValue: 0)
            )
        case "fl":
            return .fill(
                color: LottieColorProp(json: json["c"]),
                opacity: LottieScalarProp(json: json["o"], defaultValue: 100),
                evenOdd: (json["r"] as? Int) == 2
            )
        case "gf":
            let gDict = json["g"] as? [String: Any] ?? [:]
            let pCount = gDict["p"] as? Int ?? 2
            return .gradientFill(LottieGradientFill(
                stopCount: pCount,
                colors: LottieVectorProp(json: gDict["k"], defaultValue: []),
                startPoint: LottieVectorProp(json: json["s"], defaultValue: [0, 0]),
                endPoint: LottieVectorProp(json: json["e"], defaultValue: [0, 0]),
                opacity: LottieScalarProp(json: json["o"], defaultValue: 100),
                evenOdd: (json["r"] as? Int) == 2
            ))
        case "st":
            let capInt = json["lc"] as? Int ?? 2
            let joinInt = json["lj"] as? Int ?? 2
            let cap: CGLineCap = capInt == 1 ? .butt : (capInt == 3 ? .square : .round)
            let join: CGLineJoin = joinInt == 1 ? .miter : (joinInt == 3 ? .bevel : .round)
            return .stroke(
                color: LottieColorProp(json: json["c"]),
                opacity: LottieScalarProp(json: json["o"], defaultValue: 100),
                width: LottieScalarProp(json: json["w"], defaultValue: 1),
                cap: cap,
                join: join
            )
        case "tm":
            return .trim(LottieTrim(
                start: LottieScalarProp(json: json["s"], defaultValue: 0),
                end: LottieScalarProp(json: json["e"], defaultValue: 100),
                offset: LottieScalarProp(json: json["o"], defaultValue: 0)
            ))
        case "mm":
            return .merge
        case "tr":
            return .transform(LottieTransform(json: json))
        default:
            return nil
        }
    }
}

// MARK: - Keyframe Properties & Bezier Easing

private struct LottieKeyframe<Value> {
    let time: Double
    let startValue: Value
    let endValue: Value?
    let hold: Bool
    let outX: Double
    let outY: Double
    let inX: Double
    let inY: Double

    func ease(_ t: Double) -> Double {
        if hold { return 0 }
        let clamped = min(1, max(0, t))
        if abs(outX - outY) < 0.001 && abs(inX - inY) < 0.001 {
            return clamped
        }
        return LottieBezier.solve(x: clamped, x1: outX, y1: outY, x2: inX, y2: inY)
    }
}

private enum LottieBezier {
    static func solve(x: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        var t = x
        for _ in 0..<6 {
            let cx = sample(t, x1, x2) - x
            if abs(cx) < 1e-4 { break }
            let dx = derivative(t, x1, x2)
            if abs(dx) < 1e-5 { break }
            t = min(1, max(0, t - cx / dx))
        }
        return sample(t, y1, y2)
    }

    private static func sample(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
    }

    private static func derivative(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * p1 + 6 * u * t * (p2 - p1) + 3 * t * t * (1 - p2)
    }

    static func extractHandle(_ dict: [String: Any]?, axis: String, fallback: Double) -> Double {
        guard let raw = dict?[axis] else { return fallback }
        if let num = raw as? NSNumber { return num.doubleValue }
        if let arr = raw as? [NSNumber], let first = arr.first { return first.doubleValue }
        return fallback
    }
}

private struct LottieScalarProp {
    private let staticValue: Double
    private let keyframes: [LottieKeyframe<Double>]

    init(json: Any?, defaultValue: Double) {
        guard let dict = json as? [String: Any] else {
            staticValue = defaultValue
            keyframes = []
            return
        }
        let animated = (dict["a"] as? Int) == 1
        if !animated {
            if let num = dict["k"] as? NSNumber {
                staticValue = num.doubleValue
            } else if let arr = dict["k"] as? [NSNumber], let first = arr.first {
                staticValue = first.doubleValue
            } else {
                staticValue = defaultValue
            }
            keyframes = []
        } else {
            staticValue = defaultValue
            let rawKfs = dict["k"] as? [[String: Any]] ?? []
            var parsed: [LottieKeyframe<Double>] = []
            for kf in rawKfs {
                let t = (kf["t"] as? NSNumber)?.doubleValue ?? 0
                let s = (kf["s"] as? [NSNumber])?.first?.doubleValue
                    ?? (kf["s"] as? NSNumber)?.doubleValue ?? defaultValue
                let e = (kf["e"] as? [NSNumber])?.first?.doubleValue
                    ?? (kf["e"] as? NSNumber)?.doubleValue
                let hold = (kf["h"] as? Int) == 1
                let oDict = kf["o"] as? [String: Any]
                let iDict = kf["i"] as? [String: Any]
                parsed.append(LottieKeyframe(
                    time: t, startValue: s, endValue: e, hold: hold,
                    outX: LottieBezier.extractHandle(oDict, axis: "x", fallback: 0),
                    outY: LottieBezier.extractHandle(oDict, axis: "y", fallback: 0),
                    inX: LottieBezier.extractHandle(iDict, axis: "x", fallback: 1),
                    inY: LottieBezier.extractHandle(iDict, axis: "y", fallback: 1)
                ))
            }
            keyframes = parsed
        }
    }

    func value(at frame: Double) -> Double {
        guard !keyframes.isEmpty else { return staticValue }
        if frame <= keyframes[0].time { return keyframes[0].startValue }
        for i in 0..<(keyframes.count - 1) {
            let cur = keyframes[i]
            let next = keyframes[i + 1]
            if frame < next.time {
                let span = max(0.0001, next.time - cur.time)
                let progress = cur.ease((frame - cur.time) / span)
                let endVal = cur.endValue ?? next.startValue
                return cur.startValue + (endVal - cur.startValue) * progress
            }
        }
        return keyframes.last?.startValue ?? staticValue
    }
}

private struct LottieVectorProp {
    private let staticValues: [Double]
    private let keyframes: [LottieKeyframe<[Double]>]
    private let split: (LottieScalarProp, LottieScalarProp)?

    init(splitX: LottieScalarProp, splitY: LottieScalarProp) {
        staticValues = []
        keyframes = []
        split = (splitX, splitY)
    }

    init(json: Any?, defaultValue: [Double]) {
        split = nil
        guard let dict = json as? [String: Any] else {
            staticValues = defaultValue
            keyframes = []
            return
        }
        let animated = (dict["a"] as? Int) == 1
        if !animated {
            if let arr = dict["k"] as? [NSNumber] {
                staticValues = arr.map(\.doubleValue)
            } else {
                staticValues = defaultValue
            }
            keyframes = []
        } else {
            staticValues = defaultValue
            let rawKfs = dict["k"] as? [[String: Any]] ?? []
            var parsed: [LottieKeyframe<[Double]>] = []
            for kf in rawKfs {
                let t = (kf["t"] as? NSNumber)?.doubleValue ?? 0
                let s = (kf["s"] as? [NSNumber])?.map(\.doubleValue) ?? defaultValue
                let e = (kf["e"] as? [NSNumber])?.map(\.doubleValue)
                let hold = (kf["h"] as? Int) == 1
                let oDict = kf["o"] as? [String: Any]
                let iDict = kf["i"] as? [String: Any]
                parsed.append(LottieKeyframe(
                    time: t, startValue: s, endValue: e, hold: hold,
                    outX: LottieBezier.extractHandle(oDict, axis: "x", fallback: 0),
                    outY: LottieBezier.extractHandle(oDict, axis: "y", fallback: 0),
                    inX: LottieBezier.extractHandle(iDict, axis: "x", fallback: 1),
                    inY: LottieBezier.extractHandle(iDict, axis: "y", fallback: 1)
                ))
            }
            keyframes = parsed
        }
    }

    func values(at frame: Double) -> [Double] {
        if let split {
            return [split.0.value(at: frame), split.1.value(at: frame)]
        }
        guard !keyframes.isEmpty else { return staticValues }
        if frame <= keyframes[0].time { return keyframes[0].startValue }
        for i in 0..<(keyframes.count - 1) {
            let cur = keyframes[i]
            let next = keyframes[i + 1]
            if frame < next.time {
                let span = max(0.0001, next.time - cur.time)
                let progress = cur.ease((frame - cur.time) / span)
                let endVals = cur.endValue ?? next.startValue
                let count = min(cur.startValue.count, endVals.count)
                return (0..<count).map { idx in
                    cur.startValue[idx] + (endVals[idx] - cur.startValue[idx]) * progress
                }
            }
        }
        return keyframes.last?.startValue ?? staticValues
    }

    func point(at frame: Double) -> CGPoint {
        let v = values(at: frame)
        return CGPoint(x: v.count > 0 ? v[0] : 0, y: v.count > 1 ? v[1] : 0)
    }
}

private struct LottieColorProp {
    private let vector: LottieVectorProp

    init(json: Any?) {
        vector = LottieVectorProp(json: json, defaultValue: [1, 1, 1, 1])
    }

    func color(at frame: Double) -> Color {
        let v = vector.values(at: frame)
        guard v.count >= 3 else { return .white }
        let scale = (v[0] > 1.0 || v[1] > 1.0 || v[2] > 1.0) ? 255.0 : 1.0
        let a = v.count >= 4 ? min(1, max(0, v[3])) : 1.0
        return Color(red: v[0] / scale, green: v[1] / scale, blue: v[2] / scale, opacity: a)
    }
}

private struct LottieShapeGeometry {
    let vertices: [CGPoint]
    let inTangents: [CGPoint]
    let outTangents: [CGPoint]
    let closed: Bool

    init?(json: [String: Any]) {
        guard let rawV = json["v"] as? [[NSNumber]], !rawV.isEmpty else { return nil }
        let rawI = json["i"] as? [[NSNumber]] ?? []
        let rawO = json["o"] as? [[NSNumber]] ?? []
        vertices = rawV.map { CGPoint(x: $0.first?.doubleValue ?? 0, y: $0.count > 1 ? $0[1].doubleValue : 0) }
        inTangents = (0..<vertices.count).map { idx in
            guard idx < rawI.count, rawI[idx].count >= 2 else { return .zero }
            return CGPoint(x: rawI[idx][0].doubleValue, y: rawI[idx][1].doubleValue)
        }
        outTangents = (0..<vertices.count).map { idx in
            guard idx < rawO.count, rawO[idx].count >= 2 else { return .zero }
            return CGPoint(x: rawO[idx][0].doubleValue, y: rawO[idx][1].doubleValue)
        }
        closed = (json["c"] as? Bool) ?? false
    }

    func toPath() -> Path {
        var path = Path()
        guard let first = vertices.first else { return path }
        path.move(to: first)
        let count = vertices.count
        for i in 1..<count {
            let prev = vertices[i - 1]
            let cur = vertices[i]
            let cp1 = CGPoint(x: prev.x + outTangents[i - 1].x, y: prev.y + outTangents[i - 1].y)
            let cp2 = CGPoint(x: cur.x + inTangents[i].x, y: cur.y + inTangents[i].y)
            path.addCurve(to: cur, control1: cp1, control2: cp2)
        }
        if closed, count > 1 {
            let last = vertices[count - 1]
            let cp1 = CGPoint(x: last.x + outTangents[count - 1].x, y: last.y + outTangents[count - 1].y)
            let cp2 = CGPoint(x: first.x + inTangents[0].x, y: first.y + inTangents[0].y)
            path.addCurve(to: first, control1: cp1, control2: cp2)
            path.closeSubpath()
        }
        return path
    }

    static func lerp(_ a: LottieShapeGeometry, _ b: LottieShapeGeometry, t: Double) -> LottieShapeGeometry {
        guard a.vertices.count == b.vertices.count else { return t < 0.5 ? a : b }
        func mix(_ p1: CGPoint, _ p2: CGPoint) -> CGPoint {
            CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t)
        }
        return LottieShapeGeometry(
            vertices: zip(a.vertices, b.vertices).map(mix),
            inTangents: zip(a.inTangents, b.inTangents).map(mix),
            outTangents: zip(a.outTangents, b.outTangents).map(mix),
            closed: a.closed
        )
    }

    private init(vertices: [CGPoint], inTangents: [CGPoint], outTangents: [CGPoint], closed: Bool) {
        self.vertices = vertices
        self.inTangents = inTangents
        self.outTangents = outTangents
        self.closed = closed
    }
}

private struct LottiePathProp {
    private let staticGeometry: LottieShapeGeometry?
    private let keyframes: [LottieKeyframe<LottieShapeGeometry>]

    init(json: Any?) {
        guard let dict = json as? [String: Any] else {
            staticGeometry = nil
            keyframes = []
            return
        }
        let animated = (dict["a"] as? Int) == 1
        if !animated {
            staticGeometry = (dict["k"] as? [String: Any]).flatMap(LottieShapeGeometry.init(json:))
            keyframes = []
        } else {
            staticGeometry = nil
            let rawKfs = dict["k"] as? [[String: Any]] ?? []
            var parsed: [LottieKeyframe<LottieShapeGeometry>] = []
            for kf in rawKfs {
                let t = (kf["t"] as? NSNumber)?.doubleValue ?? 0
                let sRaw = (kf["s"] as? [[String: Any]])?.first ?? (kf["s"] as? [String: Any])
                let eRaw = (kf["e"] as? [[String: Any]])?.first ?? (kf["e"] as? [String: Any])
                guard let sGeom = sRaw.flatMap(LottieShapeGeometry.init(json:)) else { continue }
                let eGeom = eRaw.flatMap(LottieShapeGeometry.init(json:))
                let hold = (kf["h"] as? Int) == 1
                let oDict = kf["o"] as? [String: Any]
                let iDict = kf["i"] as? [String: Any]
                parsed.append(LottieKeyframe(
                    time: t, startValue: sGeom, endValue: eGeom, hold: hold,
                    outX: LottieBezier.extractHandle(oDict, axis: "x", fallback: 0),
                    outY: LottieBezier.extractHandle(oDict, axis: "y", fallback: 0),
                    inX: LottieBezier.extractHandle(iDict, axis: "x", fallback: 1),
                    inY: LottieBezier.extractHandle(iDict, axis: "y", fallback: 1)
                ))
            }
            keyframes = parsed
        }
    }

    func path(at frame: Double) -> Path {
        if let staticGeometry { return staticGeometry.toPath() }
        guard !keyframes.isEmpty else { return Path() }
        if frame <= keyframes[0].time { return keyframes[0].startValue.toPath() }
        for i in 0..<(keyframes.count - 1) {
            let cur = keyframes[i]
            let next = keyframes[i + 1]
            if frame < next.time {
                let span = max(0.0001, next.time - cur.time)
                let progress = cur.ease((frame - cur.time) / span)
                let endGeom = cur.endValue ?? next.startValue
                return LottieShapeGeometry.lerp(cur.startValue, endGeom, t: progress).toPath()
            }
        }
        return keyframes.last?.startValue.toPath() ?? Path()
    }
}
