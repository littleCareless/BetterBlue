import BetterBlueKit
import CoreLocation
import Foundation
import OSLog

/// Uses the last saved weather until the driver explicitly refreshes the home screen.
@MainActor
@Observable
final class WeatherManager {
    static let shared = WeatherManager()

    private static let cacheKey = "com.ning.BetterBlue.weatherSnapshot.v1"

    private(set) var snapshot: KiaWeatherSnapshot?
    private(set) var isRefreshing = false
    /// Optional debug override (also configurable via launch arg `-VehicleWeather <kind>`).
    var debugOverride: KiaWeatherType?

    @ObservationIgnored private let log = Logger(subsystem: "com.ning.BetterBlue", category: "Weather")
    @ObservationIgnored private let locationHelper = WeatherLocationHelper()
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    private init() {
        snapshot = Self.loadCachedSnapshot()
        #if DEBUG
        debugOverride = Self.launchArgumentWeather()
        #endif
    }

    var effectiveWeather: KiaWeatherType {
        debugOverride ?? snapshot?.weatherType ?? .sunny
    }

    var renderWeather: VehicleRenderBridge.Weather {
        switch effectiveWeather {
        case .sunny: .sunny
        case .cloudy: .cloudy
        case .rainy: .rainy
        case .snowy: .snowy
        case .foggy, .hazy: .foggy
        }
    }

    /// Compact display string for the home header badge (e.g. "雾 -16°" or "晴 26°").
    var badgeText: String? {
        if let override = debugOverride {
            if let temp = snapshot?.formattedTemp {
                return "\(override.rawValue) \(temp)"
            }
            return override.rawValue
        }
        guard let snapshot else { return nil }
        if let temp = snapshot.formattedTemp {
            return "\(snapshot.conditionText) \(temp)"
        }
        return snapshot.conditionText
    }

    var badgeSymbol: String {
        effectiveWeather.sfSymbol(isNight: KiaWeatherSnapshot.isNight())
    }

    func bannerImageName(isNight: Bool) -> String {
        effectiveWeather.bannerImageName(isNight: isNight)
    }

    func cancel() {
        activeTask?.cancel()
    }

    func refresh(account: BBAccount?, vehicle: BBVehicle?) {
        guard let account, account.brandEnum == .kia, account.regionEnum == .china else { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isRefreshing = false }

            guard let coord = await self.resolveCoordinate(vehicle: vehicle) else {
                self.log.debug("Skipping weather fetch: no device or vehicle coordinates available")
                return
            }
            guard !Task.isCancelled else { return }

            if let fetched = await account.fetchChinaWeather(lat: coord.latitude, lon: coord.longitude), !Task.isCancelled {
                self.snapshot = fetched
                Self.saveCachedSnapshot(fetched)
            }
        }
    }

    private func resolveCoordinate(vehicle: BBVehicle?) async -> CLLocationCoordinate2D? {
        if let deviceCoord = await locationHelper.requestCurrentCoordinate(timeout: .seconds(3)) {
            return deviceCoord
        }
        if let loc = vehicle?.location,
           loc.latitude.isFinite, loc.longitude.isFinite,
           (abs(loc.latitude) > 0.001 || abs(loc.longitude) > 0.001) {
            return CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude)
        }
        return nil
    }

    private static func loadCachedSnapshot() -> KiaWeatherSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(KiaWeatherSnapshot.self, from: data)
    }

    private static func saveCachedSnapshot(_ snapshot: KiaWeatherSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: cacheKey)
    }

    #if DEBUG
    private static func launchArgumentWeather() -> KiaWeatherType? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-VehicleWeather"), idx + 1 < args.count else {
            return nil
        }
        return KiaWeatherType.fromDebugToken(args[idx + 1])
    }
    #endif
}

// MARK: - Lightweight One-Shot Location Helper

@MainActor
private final class WeatherLocationHelper: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestCurrentCoordinate(timeout: Duration) async -> CLLocationCoordinate2D? {
        if let recent = manager.location, abs(recent.timestamp.timeIntervalSinceNow) < 900 {
            return recent.coordinate
        }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return nil
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
            return nil
        case .authorizedWhenInUse, .authorizedAlways:
            break
        @unknown default:
            return nil
        }

        return await withCheckedContinuation { cont in
            self.continuation?.resume(returning: nil)
            self.continuation = cont
            self.manager.requestLocation()

            Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(with: self?.manager.location?.coordinate)
            }
        }
    }

    private func finish(with coordinate: CLLocationCoordinate2D?) {
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(returning: coordinate)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coord = locations.last?.coordinate
        Task { @MainActor [weak self] in
            self?.finish(with: coord)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finish(with: nil)
        }
    }
}
