#!/bin/bash
# Exercise the production account gates, teardown and refresh path with in-memory spies only.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/Fixture.swift" <<'SWIFT'
import Foundation

enum Brand: String { case fake, hyundai, kia }
enum Region: String { case usa, china, europe }
struct AuthToken: Codable {
    var accessToken = "fixture"
    var refreshToken = "fixture"
    var isValid = true
}
enum KiaNccwService { enum Failure: Error { case missingSession } }
enum KiaUserCenterError: Error { case authenticationRequired(String), endpointUnavailable(String) }
struct APIError: Error {
    enum Kind: String { case invalidCredentials, invalidVehicleSession, serverError, concurrentRequest }
    let message: String
    var errorType: Kind = .serverError
    var code: Int?
    var requiresChinaPINSetup = false
    static func failedRetryLogin() -> Self { Self(message: "fixture") }
}
enum BBLogger {
    enum Category { case app, api }
    static func info(_ category: Category, _ message: String) {}
    static func debug(_ category: Category, _ message: String) {}
    static func warning(_ category: Category, _ message: String) {}
    static func error(_ category: Category, _ message: String) {}
}
@MainActor enum Spy {
    static var calls = [String]()
    static var deactivateOnLogin = false
    static func expect(_ expected: [String]) {
        precondition(calls == expected, "Expected \(expected), got \(calls)")
        calls = []
    }
}
@MainActor enum KeychainTokenStore {
    static func saveVerified(_ value: String, account: String) -> Bool { Spy.calls.append("save"); return true }
    static func load(account: String) -> String? { Spy.calls.append("load"); return nil }
    static func delete(account: String) { Spy.calls.append("delete") }
}
@MainActor struct ChinaCredentialStore {
    static let shared = Self()
    func clearAll() { Spy.calls.append("clear shared") }
}
struct KiaReservationReceipt {}
@MainActor enum ReservationNotice {
    static let key = "notice"
    static func remove(_ receipt: KiaReservationReceipt) { Spy.calls.append("remove notice") }
}
@MainActor struct KiaPageCache {
    let account: UUID
    func load(_ key: String, as type: KiaReservationReceipt.Type) -> Entry? {
        Spy.calls.append("load notice")
        return Entry()
    }
    struct Entry { let value = KiaReservationReceipt() }
    func removeAccount() { Spy.calls.append("remove pages") }
}
struct FetchDescriptor<T> {}
@MainActor final class ModelContext {
    var accounts = [BBAccount]()
    var failedFetch = false
    func fetch(_ request: FetchDescriptor<BBAccount>) throws -> [BBAccount] {
        if failedFetch { throw CancellationError() }
        return accounts.filter { !$0.isDeleted }
    }
    func delete(_ account: BBAccount) { account.isDeleted = true }
    func save() throws {}
}
struct VehicleStatus {
    struct Location { var hasCoordinates = false }
    enum Lock { case unknown }
    var location = Location()
    var lockStatus = Lock.unknown
    var syncDate: Date?
}
@MainActor final class BBVehicle {
    let id = UUID()
    var account: BBAccount?
    var accountId: UUID
    var isLive = true
    var vehicleKey: String?
    var location: VehicleStatus.Location?
    var lockStatus: VehicleStatus.Lock?
    var lastSuccessfulStatusFetch, lastUpdated, syncDate, lastLiveLockAt, locationFetchedAt: Date?
    var offlinePages: KiaPageCache { KiaPageCache(account: accountId) }
    var isChinaKia: Bool { account?.brandEnum == .kia && account?.regionEnum == .china }
    init(_ owner: BBAccount) { account = owner; accountId = owner.id }
    func liveVehicle() throws -> BBVehicle { self }
    func applyFetchedStatus(_ status: VehicleStatus) -> Bool { true }
}
@MainActor struct LiveActivityManager {
    static let shared = Self()
    func updateActivity(for car: BBVehicle, status: VehicleStatus, modelContext: ModelContext) {
        precondition(!BBAccount.offlineReview)
    }
}
@MainActor struct WidgetCenter {
    static let shared = Self()
    func reloadTimelines(ofKind: String) { precondition(!BBAccount.offlineReview) }
}
struct VehiclePlaceCache {
    static let shared = Self()
    func resolve(_ vehicle: BBVehicle) {}
}
struct APIClientConfiguration {
    let region: Region, brand: Brand, username: String, password: String, refreshToken: String?, pin: String
    let accountId: UUID, logSink: String?, rememberMeToken: String?, redactPII: Bool
    let deviceId: String?, onRememberMeTokenRotated: String?
}
struct KiaCPWSettings {}
@MainActor protocol APIClientProtocol {
    func fetchVehicleStatus(for car: BBVehicle, authToken: AuthToken, cached: Bool) async throws -> VehicleStatus
}
extension APIClientProtocol {
    func fetchVehicleStatus(for car: BBVehicle, authToken: AuthToken, cached: Bool) async throws -> VehicleStatus {
        Spy.calls.append("generic status")
        return VehicleStatus()
    }
}
@MainActor final class OtherAPIClient: APIClientProtocol {}
@MainActor final class FakeAPIClient: APIClientProtocol {
    func fetchVehicleStatus(for car: BBVehicle, authToken: AuthToken, cached: Bool) async throws -> VehicleStatus {
        Spy.calls.append("simulated status")
        return VehicleStatus()
    }
}
@MainActor final class CachedAPIClient: APIClientProtocol {
    let underlyingClient: any APIClientProtocol
    init(_ client: any APIClientProtocol) { underlyingClient = client }
}
@MainActor final class KiaChinaAPIClient: APIClientProtocol {
    static var onLogout: (() -> Void)?
    static var onVerify: (() -> Void)?
    func verifyUserPin(pin: String, authToken: AuthToken) async throws -> String? {
        Spy.calls.append("verify")
        Self.onVerify?()
        return "proof"
    }
    static var invalidated = [UUID]()
    static func invalidateControlToken(accountId: UUID) {
        Spy.calls.append("invalidate")
        invalidated.append(accountId)
    }
    func deviceLogout(authToken: AuthToken) async throws {
        Spy.calls.append("logout")
        Self.onLogout?()
    }
    func fetchCPWSettings(vehicleId: String, accessToken: String) async throws -> KiaCPWSettings {
        Spy.calls.append("CPW")
        return KiaCPWSettings()
    }
    func refreshChinaVehicle(_ car: BBVehicle, authToken: AuthToken) async throws -> VehicleStatus {
        Spy.calls.append("live status")
        return VehicleStatus()
    }
    func fetchVehicleStatus(for car: BBVehicle, authToken: AuthToken, cached: Bool,
                            allowDeviceRetry: Bool) async throws -> VehicleStatus {
        precondition(cached && !allowDeviceRetry)
        Spy.calls.append("snapshot")
        return VehicleStatus()
    }
    static func clearBatteryProtection(accountId: UUID, requestStarted: Date) {}
}
@MainActor func createBetterBlueKitAPIClient(configuration: APIClientConfiguration) throws -> any APIClientProtocol {
    Spy.calls.append("create")
    return KiaChinaAPIClient()
}
// INSERT shared

@MainActor final class VehicleRefreshCoordinator {
    static let shared = VehicleRefreshCoordinator()
    var foreground: Bool?
    var suspended = false
    var connected: Bool?
    private var states = [UUID: RequestState]()
    private var flights = [UUID: Flight]()
    private func refreshLocationWithoutPIN(_ car: BBVehicle, context: ModelContext) { fatalError() }
    // INSERT coordinator
}

@MainActor final class BBAccount {
    let id = UUID()
    var brand, region, username, password: String
    var pin = "", refreshToken = ""
    var modelContext, modelContextForMFA: ModelContext?
    var isDeleted = false
    var safeVehicles = [BBVehicle]()
    private var storedAPI: (any APIClientProtocol)?
    var pendingMFAError: APIError?
    var serializedAuthToken, deviceId: String?
    var cachedAuthToken: AuthToken?
    var lastVehiclesFetch: Date?
    static let vehicleListMaxAge: TimeInterval = 7200

    init(_ context: ModelContext, brand: Brand = .kia, region: Region = .china,
         username: String = "fixture", password: String = "") {
        self.brand = brand.rawValue
        self.region = region.rawValue
        self.username = username
        self.password = password
        modelContext = context
        context.accounts.append(self)
    }
    func initialize(modelContext: ModelContext) async throws {
        Spy.calls.append("login")
        if canUseChinaServices { api = KiaChinaAPIClient() }
        else { api = OtherAPIClient() }
        cachedAuthToken = AuthToken()
        if Spy.deactivateOnLogin { VehicleRefreshCoordinator.shared.foreground = false }
    }
    func loadVehicles(modelContext: ModelContext) async throws { Spy.calls.append("list") }
    func shouldReauthenticate(for error: APIError) -> Bool { false }
    func recoverStatusSession(after error: APIError, rejectedToken: AuthToken, modelContext: ModelContext) async throws {
        fatalError("Unexpected reauthentication")
    }
    // INSERT account

    static func checkManualVerification() async throws {
        let context = ModelContext()
        func fixture(brand: Brand = .kia) -> BBAccount {
            let entry = BBAccount(context, brand: brand)
            entry.cachedAuthToken = AuthToken()
            entry.api = KiaChinaAPIClient()
            entry.pin = "0123"
            return entry
        }
        func denied(_ account: BBAccount, in scope: ModelContext) async throws {
            do {
                try await account.verifySavedChinaPIN(modelContext: scope)
                fatalError("Invalid PIN verification reached success")
            } catch KiaUserCenterError.authenticationRequired {}
        }
        try await denied(fixture(brand: .fake), in: context)
        try await denied(fixture(), in: ModelContext())
        let empty = fixture()
        empty.cachedAuthToken = AuthToken(accessToken: "")
        try await denied(empty, in: context)
        let invalid = fixture()
        invalid.pin = "１２３４"
        try await denied(invalid, in: context)
        if offlineReview {
            try await denied(fixture(), in: context)
            Spy.expect([])
            return
        }
        try await fixture().verifySavedChinaPIN(modelContext: context)
        Spy.expect(["verify"])
        for change in 0..<5 {
            let account = fixture()
            KiaChinaAPIClient.onVerify = {
                switch change {
                case 0: account.cachedAuthToken = AuthToken(accessToken: "replacement")
                case 1: account.pin = "4321"
                case 2: account.isDeleted = true
                case 3: account.modelContext = nil
                default: account.brand = Brand.fake.rawValue
                }
            }
            defer { KiaChinaAPIClient.onVerify = nil }
            do {
                try await account.verifySavedChinaPIN(modelContext: context)
                fatalError("Stale authorization accepted")
            } catch is CancellationError {}
            Spy.expect(["verify"])
        }
    }

    static func checkLocalOnly(_ account: BBAccount) async throws {
        let context = account.modelContext!
        account.safeVehicles = [BBVehicle(account)]
        account.api = CachedAPIClient(KiaChinaAPIClient())
        account.serializedAuthToken = String(decoding: try JSONEncoder().encode(AuthToken()), as: UTF8.self)
        precondition(account.authToken == nil && account.api == nil)
        account.authToken = AuthToken(accessToken: "fake_access_token_fixture")
        precondition(account.chinaAPI == nil && account.makeChinaClient(modelContext: context) == nil)
        let webToken = await account.currentAccessTokenForWeb()
        precondition(webToken == nil)
        do {
            _ = try await account.readCPWSettings(vehicleId: "fixture")
            fatalError("Access to CPW should be denied")
        } catch KiaNccwService.Failure.missingSession {}
        try account.repairChinaWebLoginIdentity(modelContext: context)
        precondition(!account.canUseChinaServices)
        await logoutAndRemoveAccount(account, modelContext: context)
        precondition(account.isDeleted)
        Spy.expect([])
    }

    static func checkRemoval() async throws {
        let context = ModelContext()
        let owner = BBAccount(context)
        owner.cachedAuthToken = AuthToken()
        let mock = BBAccount(context, brand: .fake)
        mock.api = CachedAPIClient(FakeAPIClient())
        precondition(mock.api != nil)
        mock.cachedAuthToken = AuthToken(accessToken: "fake_access_token_fixture")
        _ = try await VehicleRefreshCoordinator.shared.refresh(BBVehicle(mock), context: context, reason: .manualRefresh)
        Spy.expect(["simulated status"])
        mock.cachedAuthToken = nil
        try await checkLocalOnly(mock)
        try await checkLocalOnly(BBAccount(context, brand: .fake, username: "china-1234ABCD"))
        try await checkLocalOnly(BBAccount(context, username: "testaccount@betterblue.com", password: "betterblue"))
        await logoutAndRemoveAccount(owner, modelContext: ModelContext())
        precondition(!owner.isDeleted)
        Spy.expect([])
        if offlineReview {
            try await checkLocalOnly(owner)
            return
        }

        let other = BBAccount(context)
        await logoutAndRemoveAccount(other, modelContext: context)
        Spy.expect(["invalidate", "delete", "remove pages"])
        precondition(KiaChinaAPIClient.invalidated == [other.id])
        context.failedFetch = true
        await logoutAndRemoveAccount(BBAccount(context), modelContext: context)
        Spy.expect(["invalidate", "delete", "remove pages"])
        context.failedFetch = false
        let mismatchedID = BBVehicle(owner), detached = BBVehicle(owner)
        mismatchedID.accountId = UUID()
        detached.isLive = false
        owner.safeVehicles = [BBVehicle(owner), BBVehicle(other), mismatchedID, detached]
        _ = try await owner.readCPWSettings(vehicleId: "fixture")
        Spy.expect(["create", "CPW"])
        await logoutAndRemoveAccount(owner, modelContext: context)
        precondition(owner.isDeleted)
        Spy.expect(["invalidate", "create", "logout", "delete", "load notice", "remove notice", "remove pages", "clear shared"])

        let changed = BBAccount(context)
        changed.cachedAuthToken = AuthToken()
        KiaChinaAPIClient.onLogout = { changed.cachedAuthToken = AuthToken(accessToken: "new-session") }
        await logoutAndRemoveAccount(changed, modelContext: context)
        KiaChinaAPIClient.onLogout = nil
        precondition(!changed.isDeleted && changed.cachedAuthToken?.accessToken == "new-session")
        Spy.expect(["invalidate", "create", "logout"])
        removeAccount(changed, modelContext: context)
        precondition(KiaChinaAPIClient.invalidated.last == changed.id)
        Spy.expect(["invalidate", "delete", "remove pages", "clear shared"])

        let pending = BBAccount(context, brand: .hyundai, region: .usa, username: "china-0123abcd")
        pending.api = CachedAPIClient(KiaChinaAPIClient())
        precondition(pending.api == nil)
        await logoutAndRemoveAccount(BBAccount(context), modelContext: context)
        Spy.expect(["invalidate", "delete", "remove pages"])
        removeAccount(pending, modelContext: context)
        Spy.expect(["delete"])
    }

    static func checkRefresh() async throws {
        let context = ModelContext()
        let coordinator = VehicleRefreshCoordinator.shared
        let reasons: [VehicleRefreshCoordinator.Reason] = [
            .coldLaunch, .foregroundResume, .homePageVisible, .networkRestored, .periodicRefresh,
            .vehicleChanged, .remoteCommandCompleted, .systemUpdate, .manualRefresh
        ]
        for legacy in [true, false] {
            let owner = legacy ? BBAccount(context, brand: .hyundai, region: .usa, username: "china-A1B2c3d4") : BBAccount(context)
            let car = BBVehicle(owner)
            owner.cachedAuthToken = AuthToken()
            precondition(owner.requiresChinaManualRefresh)
            for active: Bool? in [nil, false, true] {
                coordinator.foreground = active
                for reason in reasons where offlineReview || active != true || reason != .manualRefresh {
                    let value = try await coordinator.refresh(car, context: context, reason: reason)
                    precondition(value == nil)
                }
                try await owner.fetchAndUpdateVehicleStatus(for: car, modelContext: context)
                if active != true || offlineReview {
                    try await owner.fetchAndUpdateVehicleStatus(for: car, modelContext: context, cached: false,
                                                               forceVehicleListRefresh: true)
                }
            }
            coordinator.suspended = true
            _ = try await coordinator.refresh(car, context: context, reason: .systemUpdate)
            _ = try? await coordinator.refresh(car, context: context, reason: .manualRefresh)
            coordinator.suspended = false
            precondition(car.isChinaKia != legacy)
            Spy.expect([])
            guard !offlineReview else { continue }
            _ = try await coordinator.refresh(car, context: context, reason: .manualRefresh)
            precondition(car.isChinaKia)
            Spy.expect(["login", "live status"])
            _ = try await owner.fetchVehicleStatus(for: car, modelContext: context, cached: true,
                                                   bypassLocalCache: true, singleAttempt: true)
            Spy.expect(["snapshot"])
            for reason in reasons where reason != .manualRefresh {
                do {
                    _ = try await owner.fetchVehicleStatus(for: car, modelContext: context, cached: true,
                                                           bypassLocalCache: true, singleAttempt: true, reason: reason)
                    fatalError("Passive requests cannot use the direct snapshot path")
                } catch is CancellationError {}
            }
            Spy.expect([])
        }
        guard !offlineReview else { return }

        let watch = BBAccount(context, brand: .hyundai, region: .usa, username: "china-1234ABCD")
        watch.cachedAuthToken = AuthToken()
        let car = BBVehicle(watch)
        do {
            _ = try await watch.fetchVehicleStatus(for: car, modelContext: context, cached: false,
                                                   bypassLocalCache: true, singleAttempt: false)
            fatalError("A Watch appearance refresh crossed the migration boundary")
        } catch is CancellationError {}
        precondition(car.isChinaKia)
        Spy.expect([])

        Spy.deactivateOnLogin = true
        do {
            _ = try await coordinator.refresh(car, context: context, reason: .manualRefresh)
            fatalError("The app became inactive before the read")
        } catch is CancellationError {}
        Spy.expect(["login"])
        Spy.deactivateOnLogin = false
        coordinator.foreground = true
        let foreign = BBAccount(context, brand: .hyundai, region: .usa, username: "china-Z234ABCD")
        precondition(!foreign.requiresChinaManualRefresh)
        _ = try await coordinator.refresh(BBVehicle(foreign), context: context, reason: .coldLaunch)
        Spy.expect(["login", "generic status"])
    }
}

@main struct Checks {
    @MainActor static func main() async throws {
        try await BBAccount.checkManualVerification()
        try await BBAccount.checkRemoval()
        try await BBAccount.checkRefresh()
        print("Account isolation and vehicle refresh passed (offlineReview=\(BBAccount.offlineReview))")
    }
}
SWIFT

python3 - "$work/Fixture.swift" <<'PY'
from pathlib import Path
import sys

fixture = Path(sys.argv[1])
program = fixture.read_text()
account = Path("BetterBlue/Models/Account.swift").read_text()
coordinator = Path("BetterBlue/Models/VehicleRefreshCoordinator.swift").read_text()
enums = Path("BetterBlueKit/Sources/BetterBlueKit/Models/CoreEnums.swift").read_text()

def block(source, begin, end="\n    }"):
    start = source.index(begin)
    return source[start:source.index(end, start) + len(end)]

def members(source, names):
    return "\n".join(block(source, "    " + name, "\n    }()" if name.startswith("static let ") else "\n    }")
                     for name in names)

program = program.replace("// INSERT shared", block(enums, "public func isTestAccount(", "\n}"))
program = program.replace("// INSERT coordinator", members(coordinator, [
    "enum Reason:", "struct ChinaRefreshPolicy", "enum Configuration", "struct RequestState", "private struct Flight",
    "func allowsRefresh(", "func isStale(", "@discardableResult\n    func refresh(", "private static func isRetryable(",
    "private func recordFailure(", "private func changeState(", "private func cancel(", "private func finish("
]))
program = program.replace("// INSERT account", members(account, [
    "var brandEnum:", "var regionEnum:", "static let offlineReview:", "var isSimulatedAccount:",
    "var canUseChinaServices:", "var requiresChinaManualRefresh:", "private var hasChinaWebLoginIdentity:",
    "static func validChinaPIN(", "func verifySavedChinaPIN(",
    "private var api:", "private var authToken:", "func makeChinaClient(", "var chinaAPI:",
    "func currentAccessTokenForWeb(", "func readCPWSettings(", "private func repairChinaWebLoginIdentity(",
    "func fetchVehicleStatus(", "func fetchAndUpdateVehicleStatus(", "private func isOnlyChinaAccount(",
    "static func removeAccount(", "static func logoutAndRemoveAccount("
]))
assert "// INSERT" not in program
for forbidden in ("import Security", "SecItem", "import BetterBlueKit", "URLSession", "UserDefaults"):
    assert forbidden not in program, forbidden
fixture.write_text(program)
PY

xcrun swiftc -D DEBUG -parse-as-library "$work/Fixture.swift" -o "$work/check"
for mode in ordinary -OfflineK5Review; do
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
        "$work/check" "$mode"
done
