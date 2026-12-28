import BetterBlueKit
import CoreLocation
import Foundation
import OSLog

/// Uses the last saved weather until the driver explicitly refreshes the home screen.
@MainActor
@Observable
final class WeatherManager {
    static let shared = WeatherManager()

    // The old UserDefaults value had no owner. Never assign it to the
    // first car opened, especially when switching into a simulated garage.
    struct Scope: Equatable {
        let account: UUID
        let login: String
        let vehicle: UUID
        let registration: String
        let vin: String

        var cache: KiaPageCache {
            // KiaPageCache hashes this namespace before it becomes a path.
            KiaPageCache(account: account, vehicle: [vehicle.uuidString, vin, registration, login].joined(separator: "|"))
        }

        @MainActor init?(_ car: BBVehicle?) {
            guard !BetterBlueApp.offlineReview, let car, car.isLive, !car.isHidden,
                  let owner = car.account, !owner.isDeleted, owner.modelContext === car.modelContext,
                  owner.id == car.accountId, owner.canUseChinaServices,
                  !car.regId.isEmpty, !car.vin.isEmpty else { return nil }
            account = owner.id
            login = owner.loginKey
            vehicle = car.id
            registration = car.regId
            vin = car.vin
        }
    }

    private var selected: Scope?
    private var snapshot: KiaWeatherSnapshot?
    private(set) var isRefreshing = false
    /// Optional debug override (also configurable via launch arg `-VehicleWeather <kind>`).
    var debugOverride: KiaWeatherType?

    @ObservationIgnored private let log = Logger(subsystem: "com.ning.BetterBlue", category: "Weather")
    @ObservationIgnored private lazy var locationHelper = WeatherLocationHelper()
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    private init() {
        #if DEBUG
        debugOverride = Self.launchArgumentWeather()
        #endif
    }

    func select(_ vehicle: BBVehicle?) {
        let next = Scope(vehicle)
        guard next != selected else { return }
        cancel()
        selected = next
        snapshot = next?.cache.load("weather", as: KiaWeatherSnapshot.self)?.value
    }

    private var effectiveWeather: KiaWeatherType {
        debugOverride ?? snapshot?.weatherType ?? .sunny
    }

    func renderWeather(for vehicle: BBVehicle?) -> VehicleRenderBridge.Weather {
        let weather = Scope(vehicle) == selected ? effectiveWeather : debugOverride ?? .sunny
        return switch weather {
        case .sunny: .sunny
        case .cloudy: .cloudy
        case .rainy: .rainy
        case .snowy: .snowy
        case .foggy, .hazy: .foggy
        }
    }

    /// Compact display string for the home header badge (e.g. "雾 -16°" or "晴 26°").
    func badgeText(account: UUID, registration: String) -> String? {
        guard selected?.account == account, selected?.registration == registration else { return nil }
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

    func badgeSymbol(for vehicle: BBVehicle) -> String {
        let weather = Scope(vehicle) == selected ? effectiveWeather : .sunny
        return weather.sfSymbol(isNight: KiaWeatherSnapshot.isNight())
    }

    func cancel() {
        activeTask?.cancel()
    }

    func refresh(account: BBAccount?, vehicle: BBVehicle?) {
        guard let account, let vehicle, vehicle.account === account,
              let target = Scope(vehicle), selected == target else { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isRefreshing = false }

            guard let coord = await self.resolveCoordinate(vehicle: vehicle) else {
                self.log.debug("Skipping weather fetch: no device or vehicle coordinates available")
                return
            }
            guard !Task.isCancelled, target == self.selected, Scope(vehicle) == target else { return }

            if let fetched = await account.fetchChinaWeather(lat: coord.latitude, lon: coord.longitude),
               !Task.isCancelled, target == self.selected, Scope(vehicle) == target {
                self.snapshot = fetched
                target.cache.save(fetched, as: "weather")
            }
        }
    }

    private func resolveCoordinate(vehicle: BBVehicle?) async -> CLLocationCoordinate2D? {
        if let deviceCoord = await locationHelper.requestCurrentCoordinate(timeout: .seconds(3)) {
            return deviceCoord
        }
        if let vehicle, vehicle.isLive, let loc = vehicle.location,
           loc.latitude.isFinite, loc.longitude.isFinite,
           (abs(loc.latitude) > 0.001 || abs(loc.longitude) > 0.001) {
            return CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude)
        }
        return nil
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
