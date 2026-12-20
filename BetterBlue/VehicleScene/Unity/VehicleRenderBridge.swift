import Foundation

/// The transport carries visual settings only. It has no access to accounts, VINs or vehicle commands.
@MainActor
final class VehicleRenderBridge {
    static let protocolVersion = 3

    struct MirrorState: Equatable {
        enum Pose: Int { case unknown, open, folded }
        var owner: ObjectIdentifier?
        var pose: Pose = .unknown
    }

    struct Viewport: Codable, Equatable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    struct Camera: Codable {
        var yaw: Float
        var zoom: Double
        let panX: Double
        let panY: Double

        init(framing: VehicleCameraFraming) {
            yaw = framing.yaw
            zoom = framing.zoom
            panX = framing.offset.x
            panY = framing.offset.y
        }
    }

    enum Place: String, CaseIterable, Codable {
        case studio, highlands

        static let preferenceKey = "vehiclePlace"

        static func migrateSelection(in defaults: UserDefaults = .standard) {
            guard let stored = defaults.string(forKey: preferenceKey),
                  Place(rawValue: stored) == nil else { return }
            defaults.set(Place.studio.rawValue, forKey: preferenceKey)
        }

        var title: String {
            switch self {
            case .studio: "无缝摄影棚"
            case .highlands: "远山原野"
            }
        }
    }

    enum Weather: String, Codable, Equatable, CaseIterable {
        case sunny, cloudy, rainy, snowy, foggy

        var isAnimated: Bool {
            self == .rainy || self == .snowy || self == .foggy
        }
    }

    struct Message: Codable {
        let version: Int
        let kind: Kind
        var viewport: Viewport?
        var camera: Camera?
        var revision: Int?
        var daylight: Bool?
        var headlamps: Bool?
        var frameInterval: Int?
        var timingRun: String?
        var hourPlusOne: Float?
        var chinaClock: Bool?
        var runningLights: Bool?
        var mirrorPose: Int?
        var resetMirrors: Bool?
        var fogLights: Bool?
        var pull: Double?
        var place: Place?
        var weather: Weather?
        var detail: String?

        init(
            version: Int,
            kind: Kind,
            viewport: Viewport? = nil,
            camera: Camera? = nil,
            revision: Int? = nil,
            daylight: Bool? = nil,
            headlamps: Bool? = nil,
            frameInterval: Int? = nil,
            pull: Double? = nil,
            weather: Weather? = nil,
            detail: String? = nil
        ) {
            self.version = version
            self.kind = kind
            self.viewport = viewport
            self.camera = camera
            self.revision = revision
            self.daylight = daylight
            self.headlamps = headlamps
            self.frameInterval = frameInterval
            #if DEBUG
            if kind == .renderState {
                timingRun = Self.captureID
                hourPlusOne = Self.previewHour.map { $0 + 1 }
            }
            #endif
            self.pull = pull
            self.weather = weather
            self.detail = detail
        }

        #if DEBUG
        private static let previewHour: Float? = {
            let args = ProcessInfo.processInfo.arguments
            guard let index = args.firstIndex(of: "-VehicleHour"), index + 1 < args.count,
                  let hour = Float(args[index + 1]), hour >= 0, hour < 24 else { return nil }
            return hour
        }()
        private static let captureID: String? = ProcessInfo.processInfo.arguments.contains("-VehicleFrameTiming")
            ? UUID().uuidString : nil
        #endif

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decode(Int.self, forKey: .version)
            kind = try c.decode(Kind.self, forKey: .kind)
            viewport = try c.decodeIfPresent(Viewport.self, forKey: .viewport)
            camera = try c.decodeIfPresent(Camera.self, forKey: .camera)
            revision = try c.decodeIfPresent(Int.self, forKey: .revision)
            daylight = try c.decodeIfPresent(Bool.self, forKey: .daylight)
            headlamps = try c.decodeIfPresent(Bool.self, forKey: .headlamps)
            frameInterval = try c.decodeIfPresent(Int.self, forKey: .frameInterval)
            timingRun = try c.decodeIfPresent(String.self, forKey: .timingRun)
            hourPlusOne = try c.decodeIfPresent(Float.self, forKey: .hourPlusOne)
            runningLights = try c.decodeIfPresent(Bool.self, forKey: .runningLights)
            mirrorPose = try c.decodeIfPresent(Int.self, forKey: .mirrorPose)
            resetMirrors = try c.decodeIfPresent(Bool.self, forKey: .resetMirrors)
            fogLights = try c.decodeIfPresent(Bool.self, forKey: .fogLights)
            place = try c.decodeIfPresent(String.self, forKey: .place).flatMap(Place.init(rawValue:))
            chinaClock = try c.decodeIfPresent(Bool.self, forKey: .chinaClock)
            pull = try c.decodeIfPresent(Double.self, forKey: .pull)
            // Unity's JsonUtility serializes null string fields as "", not null.
            if let rawWeather = try c.decodeIfPresent(String.self, forKey: .weather), !rawWeather.isEmpty {
                weather = Weather(rawValue: rawWeather)
            } else {
                weather = nil
            }
            detail = try c.decodeIfPresent(String.self, forKey: .detail)
        }
    }

    enum Kind: String, Codable {
        case ready, viewportRendered, failed
        case renderState, trimResources
    }

    private let sendJSON: (String) -> Void
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(sendJSON: @escaping (String) -> Void) {
        self.sendJSON = sendJSON
    }

    func render(viewport: Viewport, camera: VehicleCameraFraming, revision: Int, engineRunning: Bool, frameInterval: Int, pull: CGFloat, daylight: Bool, weather: Weather = .sunny, place: Place = .studio, chinaClock: Bool = false,
                mirrorPose: MirrorState.Pose = .unknown, resetMirrors: Bool = false) {
        var running = engineRunning
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-VehicleRunningReview") { running = true }
        if args.contains("-VehicleStoppedReview") { running = false }
        #endif
        let poorVisibility = weather == .rainy || weather == .snowy || weather == .foggy
        var message = Message(version: Self.protocolVersion, kind: .renderState, viewport: viewport, camera: Camera(framing: camera),
                              revision: revision, daylight: daylight, headlamps: running && (!daylight || poorVisibility),
                              frameInterval: frameInterval, pull: Double(pull), weather: weather)
        message.place = place
        message.chinaClock = chinaClock
        message.runningLights = running
        message.fogLights = running && weather == .foggy
        message.mirrorPose = mirrorPose.rawValue
        message.resetMirrors = resetMirrors
        #if DEBUG
        if args.contains("-VehicleFoldedReview") { message.mirrorPose = MirrorState.Pose.folded.rawValue }
        if args.contains("-VehicleOpenReview") { message.mirrorPose = MirrorState.Pose.open.rawValue }
        if args.contains("-VehicleDay") || args.contains("-VehicleNight") || message.hourPlusOne != nil {
            message.chinaClock = false
        }
        if args.contains("-VehicleRearReview") { message.camera?.yaw = .pi }
        if args.contains("-VehicleGlassReview") { message.camera?.zoom = 2.35 }
        #endif
        send(message)
    }

    func trimResources() {
        send(.init(version: Self.protocolVersion, kind: .trimResources))
    }

    func decode(_ json: String) throws -> Message {
        let message = try decoder.decode(Message.self, from: Data(json.utf8))
        guard message.version == Self.protocolVersion else { throw BridgeError.incompatibleVersion }
        return message
    }

    private func send(_ message: Message) {
        guard let data = try? encoder.encode(message) else { return }
        sendJSON(String(decoding: data, as: UTF8.self))
    }

    private enum BridgeError: Error { case incompatibleVersion }
}
