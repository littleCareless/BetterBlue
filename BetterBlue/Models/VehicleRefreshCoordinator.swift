import BetterBlueKit
import Foundation
import MapKit
import Network
import SwiftData
import WidgetKit

/// SwiftData's BBVehicle remains the shared snapshot used by every screen.
/// This coordinator owns request timing and transient state, never a second snapshot.
@MainActor
@Observable
final class VehicleRefreshCoordinator {
    static let shared = VehicleRefreshCoordinator()

    enum Reason: String {
        case coldLaunch, foregroundResume, homePageVisible, manualRefresh
        case remoteCommandCompleted, networkRestored, periodicRefresh, vehicleChanged
        case systemUpdate

        var forced: Bool {
            self == .coldLaunch || self == .manualRefresh || self == .remoteCommandCompleted || self == .systemUpdate
        }
    }

    struct ChinaRefreshPolicy {
        static func stale(_ fetched: Date?, now: Date) -> Bool {
            guard let fetched else { return false }
            return now.timeIntervalSince(fetched) > 600
        }

        static func allows(_ reason: Reason, active: Bool) -> Bool {
            active && reason == .manualRefresh
        }
    }

    enum Configuration {
        static let validFor: TimeInterval = 15
        static let minimumInterval: TimeInterval = 5
        static let pollInterval: Duration = .seconds(60)
        static let timeout: Duration = .seconds(35)
        static let retryCount = 2
        static let maximumBackoff: TimeInterval = 120
    }

    struct RequestState {
        var lastAttempt: Date?
        var refreshing = false
        var error: APIError?
        var nextAutomaticAttempt: Date?
        var failures = 0
    }

    private struct Flight {
        let id: UUID
        let task: Task<VehicleStatus?, Error>
        let timeout: Task<Void, Never>
        let cached: Bool
        let reason: Reason
    }

    private var states: [UUID: RequestState] = [:]
    private(set) var connected: Bool?
    @ObservationIgnored private var flights: [UUID: Flight] = [:]
    @ObservationIgnored private var periodic: Task<Void, Never>?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var foreground: Bool?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var hasActivated = false
    @ObservationIgnored private var visibleVehicle: BBVehicle?
    @ObservationIgnored private var visibleID: UUID?
    @ObservationIgnored private var context: ModelContext?

    func state(for vehicle: BBVehicle) -> RequestState { states[vehicle.id] ?? RequestState() }

    func allowsRefresh(for account: BBAccount, reason: Reason) -> Bool {
        if BBAccount.offlineReview { return account.isSimulatedAccount && reason == .manualRefresh }
        guard account.requiresChinaManualRefresh else { return true }
        #if os(watchOS)
        return false
        #else
        return ChinaRefreshPolicy.allows(reason, active: foreground == true && !suspended)
        #endif
    }

    func isStale(_ vehicle: BBVehicle, now: Date = .now) -> Bool {
        if vehicle.account?.requiresChinaManualRefresh == true {
            return ChinaRefreshPolicy.stale(vehicle.lastSuccessfulStatusFetch ?? vehicle.lastUpdated ?? vehicle.syncDate, now: now)
        }
        guard let fetched = vehicle.lastSuccessfulStatusFetch else { return true }
        let age = now.timeIntervalSince(fetched)
        return age < 0 || age >= Configuration.validFor
    }

    func lifecycle(active: Bool, background: Bool, vehicle: BBVehicle?, homeVisible: Bool, context: ModelContext) {
        guard !BBAccount.offlineReview else { return }
        let first = !hasActivated
        if active { hasActivated = true }
        foreground = active
        suspended = background
        if active || background { KiaVehicleHTTP.shared.setBackground(background) }
        BBLogger.info(.app, "[vehicle-refresh] lifecycle active=\(active) background=\(background)")
        if background {
            for id in flights.filter({ $0.value.reason != .systemUpdate }).keys { cancel(id) }
        }
        watchNetwork()
        show(vehicle, homeVisible: homeVisible, context: context,
             reason: active ? (first ? .coldLaunch : .foregroundResume) : nil)
    }

    func show(_ vehicle: BBVehicle?, homeVisible: Bool, context: ModelContext, reason: Reason?) {
        let nextID = vehicle?.id
        let changed = visibleID != nextID
        visibleID = nextID
        visibleVehicle = vehicle
        self.context = context
        let automatic = vehicle?.isLive == true
            && vehicle?.account.map { allowsRefresh(for: $0, reason: .periodicRefresh) } == true
        if changed || foreground != true || !automatic || !homeVisible {
            periodic?.cancel()
            periodic = nil
        }
        guard foreground == true, automatic, let vehicle else { return }
        if let reason { enqueue(vehicle, context: context, reason: reason) }
        if homeVisible && periodic == nil {
            periodic = Task { [weak self, weak vehicle] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: Configuration.pollInterval) }
                    catch { return }
                    guard let self, let vehicle, self.foreground == true, self.visibleID == nextID else { return }
                    _ = try? await self.refresh(vehicle, context: context, reason: .periodicRefresh)
                }
            }
        }
    }

    func commandCompleted(_ vehicle: BBVehicle, context: ModelContext) {
        guard vehicle.isLive, let account = vehicle.account,
              allowsRefresh(for: account, reason: .remoteCommandCompleted) else { return }
        // A response started before command acceptance cannot confirm the command.
        cancel(vehicle.id)
        enqueue(vehicle, context: context, reason: .remoteCommandCompleted)
    }

    private func enqueue(_ vehicle: BBVehicle, context: ModelContext, reason: Reason) {
        Task { _ = try? await refresh(vehicle, context: context, reason: reason) }
    }

    private func watchNetwork() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let restored = self.connected == false && connected
                self.connected = connected
                if restored, self.foreground == true,
                   let vehicle = self.visibleVehicle, vehicle.isLive, let account = vehicle.account,
                   self.allowsRefresh(for: account, reason: .networkRestored), let context = self.context {
                    self.enqueue(vehicle, context: context, reason: .networkRestored)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "BetterBlue.vehicle-refresh.network"))
    }

    /// Returns nil when an automatic request is suppressed by freshness or backoff.
    @discardableResult
    func refresh(_ vehicle: BBVehicle, context: ModelContext, reason: Reason, cached: Bool = true) async throws -> VehicleStatus? {
        try Task.checkCancellation()
        guard vehicle.isLive, let account = vehicle.account, vehicle.accountId == account.id,
              !suspended || reason == .systemUpdate else { throw CancellationError() }
        // A legacy Web login can still have the old form's brand. Apply the real
        // account's policy before cache selection, scheduling or joining a flight.
        guard allowsRefresh(for: account, reason: reason) else { return nil }
        let china = account.requiresChinaManualRefresh
        let cached = china ? false : cached
        let id = vehicle.id
        if let flight = flights[id] {
            if flight.cached == cached {
                BBLogger.debug(.app, "[vehicle-refresh] merged reason=\(reason.rawValue)")
                return try await flight.task.value
            }
            // A pre-existing live request and a passive read must never overwrite one another.
            _ = try? await flight.task.value
            return try await refresh(vehicle, context: context, reason: reason, cached: cached)
        }
        let now = Date()
        let state = states[id] ?? RequestState()
        let elapsedSinceAttempt = state.lastAttempt.map { now.timeIntervalSince($0) } ?? Configuration.minimumInterval
        let delay = elapsedSinceAttempt >= 0 ? max(0, Configuration.minimumInterval - elapsedSinceAttempt) : 0
        if !reason.forced {
            guard isStale(vehicle, now: now), delay == 0 || reason == .networkRestored,
                  reason == .networkRestored || (state.nextAutomaticAttempt ?? .distantPast) <= now else { return nil }
            if connected == false { return nil }
        }

        let requestID = UUID()
        changeState(id) { $0.refreshing = true }
        let operation = Task<VehicleStatus?, Error> {
            defer { finish(id, requestID: requestID) }
            if delay > 0 {
                try await Task.sleep(for: .seconds(delay))
            }
            let attempts = china ? 1 : Configuration.retryCount
            for attempt in 0 ..< attempts {
                try Task.checkCancellation()
                guard vehicle.isLive, vehicle.account === account, vehicle.accountId == account.id,
                      account.requiresChinaManualRefresh == china, allowsRefresh(for: account, reason: reason)
                else { throw CancellationError() }
                changeState(id) { $0.lastAttempt = .now }
                BBLogger.info(.app, "[vehicle-refresh] request reason=\(reason.rawValue) cloud=\(cached) attempt=\(attempt + 1)")
                do {
                    let requestStarted = Date()
                    var status = try await account.fetchVehicleStatus(
                        for: vehicle, modelContext: context, cached: cached, bypassLocalCache: true,
                        singleAttempt: china, reason: reason
                    )
                    try Task.checkCancellation()
                    guard flights[id]?.id == requestID, vehicle.isLive, vehicle.account === account,
                          vehicle.accountId == account.id else { throw CancellationError() }
                    let previousReport = vehicle.syncDate
                    if vehicle.isChinaKia {
                        if reason == .manualRefresh, status.location.hasCoordinates,
                           (vehicle.locationFetchedAt ?? .distantPast) <= requestStarted {
                            vehicle.location = status.location
                            vehicle.locationFetchedAt = .now
                        } else if let previous = vehicle.location {
                            status.location = previous
                        }
                        // A timestamp-less or older cloud snapshot cannot supersede a live lock read.
                        if reason != .manualRefresh, let live = vehicle.lastLiveLockAt,
                           (status.syncDate ?? .distantPast) <= live {
                            status.lockStatus = vehicle.lockStatus ?? .unknown
                        }
                    }
                    let accepted = vehicle.applyFetchedStatus(status)
                    if accepted, vehicle.isChinaKia, reason == .manualRefresh {
                        vehicle.lockStatus = status.lockStatus
                        vehicle.lastLiveLockAt = status.syncDate ?? requestStarted
                    }
                    try context.save()
                    if reason == .manualRefresh, vehicle.isChinaKia {
                        VehiclePlaceCache.shared.resolve(vehicle)
                    }
                    changeState(id) {
                        $0.error = nil
                        $0.failures = 0
                        $0.nextAutomaticAttempt = nil
                    }
                    BBLogger.info(.app, "[vehicle-refresh] success reason=\(reason.rawValue) applied=\(accepted) reportTime=\(status.syncDate != nil) previousReport=\(previousReport != nil)")
                    if accepted {
                        if vehicle.isChinaKia, reason == .manualRefresh {
                            KiaChinaAPIClient.clearBatteryProtection(accountId: vehicle.accountId, requestStarted: requestStarted)
                        }
                        if reason != .systemUpdate && !BBAccount.offlineReview {
                            LiveActivityManager.shared.updateActivity(for: vehicle, status: status, modelContext: context)
                            WidgetCenter.shared.reloadTimelines(ofKind: "BetterBlueWidget")
                        }
                    }
                    return accepted ? status : nil
                } catch {
                    try Task.checkCancellation()
                    if error is CancellationError { throw error }
                    if attempt + 1 < attempts, connected != false, Self.isRetryable(error) {
                        try await Task.sleep(for: .seconds(Configuration.minimumInterval * pow(2, Double(attempt))))
                        continue
                    }
                    if reason == .manualRefresh, vehicle.isChinaKia,
                       (error as? APIError)?.requiresChinaPINSetup == true {
                        // Cloud lock snapshots can predate the actual lock. The location GET
                        // uses the normal login session and can run while the user sets a PIN.
                        if vehicle.lastLiveLockAt == nil {
                            vehicle.lockStatus = .unknown
                            try context.save()
                        }
                        refreshLocationWithoutPIN(vehicle, context: context)
                    }
                    recordFailure(error, vehicleID: id, reason: reason)
                    throw error
                }
            }
            return nil
        }
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: Configuration.timeout) }
            catch { return }
            guard let self, self.flights[id]?.id == requestID else { return }
            self.recordFailure(URLError(.timedOut), vehicleID: id, reason: reason)
            self.cancel(id)
        }
        flights[id] = Flight(id: requestID, task: operation, timeout: timeout, cached: cached, reason: reason)
        return try await operation.value
    }

    private var locationReads: [UUID: Task<Void, Never>] = [:]

    private func refreshLocationWithoutPIN(_ car: BBVehicle, context: ModelContext) {
        let id = car.id
        guard locationReads[id] == nil, let account = car.account,
              !KiaChinaAPIClient.isBatteryProtected(accountId: car.accountId) else { return }
        let started = Date()
        let registration = car.regId
        locationReads[id] = Task { @MainActor in
            defer { locationReads[id] = nil }
            guard foreground == true, car.isLive,
                  let point = try? await account.fetchChinaMapLocation(for: car, context: context),
                  !Task.isCancelled, foreground == true, car.isLive, car.account === account,
                  car.regId == registration, (car.locationFetchedAt ?? .distantPast) <= started else { return }
            car.location = point
            car.locationFetchedAt = .now
            do {
                try context.save()
                VehiclePlaceCache.shared.resolve(car)
            } catch { BBLogger.warning(.app, "车辆位置缓存保存失败") }
        }
    }

    private static func isRetryable(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return error is URLError }
        if api.code == 429 { return false }
        if let code = api.code {
            if (500 ... 599).contains(code) { return true }
            let errors: [URLError.Code] = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed]
            if errors.contains(where: { $0.rawValue == code }) { return true }
        }
        return api.errorType == .serverError || api.errorType == .concurrentRequest
    }

    private func recordFailure(_ error: Error, vehicleID: UUID, reason: Reason) {
        changeState(vehicleID) {
            $0.failures = min($0.failures + 1, 6)
            $0.nextAutomaticAttempt = .now.addingTimeInterval(
                min(Configuration.maximumBackoff, Configuration.minimumInterval * pow(2, Double($0.failures)))
            )
            $0.error = error as? APIError ?? APIError(message: error.localizedDescription)
        }
        BBLogger.warning(.app, "[vehicle-refresh] failure reason=\(reason.rawValue) type=\((error as? APIError)?.errorType.rawValue ?? "transport")")
    }

    private func changeState(_ id: UUID, _ update: (inout RequestState) -> Void) {
        update(&states[id, default: RequestState()])
    }

    private func cancel(_ id: UUID) {
        guard let flight = flights[id] else { return }
        finish(id, requestID: flight.id)
        flight.task.cancel()
    }

    private func finish(_ id: UUID, requestID: UUID) {
        guard let flight = flights[id], flight.id == requestID else { return }
        flights.removeValue(forKey: id)
        flight.timeout.cancel()
        changeState(id) { $0.refreshing = false }
    }
}

/// Only manual location reads start geocoding. Views read the last matching
/// address even when a tab is re-created or the refresh finished offscreen.
@MainActor
@Observable
final class VehiclePlaceCache {
    static let shared = VehiclePlaceCache()
    private struct Place: Codable {
        let point: VehicleStatus.Location
        let name: String
    }
    private var entries: [UUID: Place] = [:]
    @ObservationIgnored private var pending: [UUID: VehicleStatus.Location] = [:]

    private func key(_ id: UUID) -> String { "vehicle.place.zh.v1." + id.uuidString }

    func name(for vehicle: BBVehicle) -> String? {
        guard !BBAccount.offlineReview, vehicle.isLive, let point = vehicle.location, point.hasCoordinates else { return nil }
        let place = entries[vehicle.id] ?? UserDefaults.standard.data(forKey: key(vehicle.id)).flatMap {
            try? JSONDecoder().decode(Place.self, from: $0)
        }
        guard let place, place.point == point else { return nil }
        return place.name
    }

    func resolve(_ vehicle: BBVehicle) {
        guard !BBAccount.offlineReview, vehicle.isLive else { return }
        let id = vehicle.id
        guard let point = vehicle.location, point.hasCoordinates, name(for: vehicle) == nil,
              pending[id] != point else { return }
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              let request = MKReverseGeocodingRequest(location: location) else { return }
        request.preferredLocale = Locale(identifier: "zh_CN")
        pending[id] = point
        Task { @MainActor [weak vehicle] in
            defer { if pending[id] == point { pending[id] = nil } }
            guard let items = try? await request.mapItems, let vehicle, vehicle.isLive,
                  vehicle.location == point, pending[id] == point else { return }
            let candidates = items.flatMap { item in
                [item.address?.shortAddress, item.address?.fullAddress, item.name, item.addressRepresentations?.cityName]
            }
            let names = candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard let name = names.first(where: { $0.unicodeScalars.contains { $0.properties.isIdeographic } })
                    ?? names.first else { return }
            let place = Place(point: point, name: name)
            entries[id] = place
            UserDefaults.standard.set(try? JSONEncoder().encode(place), forKey: key(id))
        }
    }
}
