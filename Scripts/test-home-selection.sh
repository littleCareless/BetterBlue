#!/bin/bash
# Exercise MainView's real selection and restore methods with synthetic rows only.
set -euo pipefail
cd "$(dirname "$0")/.."
source_file=BetterBlue/Views/MainView.swift
xcrun swiftc -frontend -parse "$source_file"
{
cat <<'SWIFT'
import Foundation
import SwiftUI

@propertyWrapper final class Cell<T> { var wrappedValue: T; init(wrappedValue: T) { self.wrappedValue = wrappedValue } }
final class BBAccount {
    let id = UUID()
    let username = "fixture"
    var safeVehicles = [BBVehicle]()
}
final class BBVehicle {
    let id = UUID()
    let vin = "SAME-VIN"
    let displayName = "Fixture"
    let accountId: UUID
    weak var account: BBAccount?
    var isLive = true, isHidden = false
    var sortOrder: Int
    init(_ owner: BBAccount, _ order: Int) {
        account = owner
        accountId = owner.id
        sortOrder = order
        owner.safeVehicles.append(self)
    }
}
enum UserCenterIdentity { static func maskedUsername(_ name: String) -> String { name } }
enum BetterBlueApp { static var offlineReview = false }
final class Store {
    var fail = false, saves = 0
    func save() throws {
        if fail { throw CancellationError() }
        saves += 1
    }
}
final class RefreshSpy {
    enum Reason { case vehicleChanged }
    var shows = 0, requests = 0
    func show(_ car: BBVehicle?, homeVisible: Bool, context: Store, reason: Reason?) {
        shows += 1
        if reason != nil { requests += 1 }
    }
}
@MainActor struct Fixture {
    enum Tab { case vehicle, status }
    let selectedTab = Tab.vehicle
    let modelContext = Store()
    let vehicleRefresh = RefreshSpy()
    let accounts: [BBAccount]
    @Cell var selectedVehicleID: UUID? = nil
    @Cell var locallyRestoredVehicleID: UUID? = nil
    @Cell var vehicleRestoreFailed = false
    @Cell var lastError: String? = "previous failure"
    var displayedVehicles: [BBVehicle] {
        accounts.flatMap(\.safeVehicles).filter { $0.isLive && !$0.isHidden }.sorted { $0.sortOrder < $1.sortOrder }
    }
SWIFT
sed -n '/^    var currentVehicle: BBVehicle? {/,/^    #if DEBUG/p' "$source_file" | sed '$d'
sed -n '/^    private var hiddenVehicles: /,/^    private var needsBinding:/p' "$source_file" | sed '$d'
echo '    func changed(_ id: UUID?) {'
sed -n '/^            \.onChange(of: currentVehicle?\.id) { _, id in$/,/^            }$/p' "$source_file" | sed '1d;$d'
cat <<'SWIFT'
    }
    func check(_ expected: BBVehicle?) {
        let rows = displayedVehicles
        // Both tabs must agree even in the frame before onChange reconciles the UUID.
        precondition(currentVehicle === expected)
        if let expected { precondition(rows[vehicleIndexBinding(for: rows).wrappedValue] === expected) }
        reconcileSelection(rows.map(\.id))
        precondition(selectedVehicleID == expected?.id && currentVehicle === expected)
    }
    func run() {
        check(nil)
        precondition(hiddenVehicles.isEmpty)
        let a = BBVehicle(accounts[0], 0), b = BBVehicle(accounts[1], 1)
        check(a)
        b.sortOrder = -1
        check(a)
        b.sortOrder = 1
        check(a)
        let menu = vehicleIndexBinding(for: displayedVehicles)
        menu.wrappedValue = 1
        check(b)
        b.sortOrder = -1
        check(b)
        menu.wrappedValue = 0
        check(a)
        menu.wrappedValue = 1
        check(b)
        let c = BBVehicle(accounts[0], -2)
        check(b)
        c.isHidden = true
        check(b)
        c.isHidden = false
        c.isLive = false
        check(b)
        a.isHidden = true
        for index in [-1, 0, 2] { menu.wrappedValue = index }
        check(b)
        a.isHidden = false
        b.isHidden = true
        check(a)
        b.isHidden = false
        check(a)
        a.isLive = false
        let d = BBVehicle(accounts[0], -3)
        check(d)
        b.isHidden = true
        d.isHidden = true
        check(nil)
        precondition(hiddenVehicles.map(\.id) == [d.id, b.id])
        restoreVehicle(c)
        precondition(modelContext.saves == 0)
        modelContext.fail = true
        restoreVehicle(b)
        precondition(vehicleRestoreFailed && b.isHidden && lastError != nil)
        check(nil)
        modelContext.fail = false
        restoreVehicle(b)
        check(b)
        changed(b.id)
        precondition(d.isHidden && lastError == nil && modelContext.saves == 1)
        precondition(vehicleRefresh.shows == 0 && vehicleRefresh.requests == 0)
        restoreVehicle(d)
        precondition(d.isHidden && modelContext.saves == 1)
        d.isHidden = false
        check(b)
        vehicleIndexBinding(for: displayedVehicles).wrappedValue = 0
        check(d)
        changed(d.id)
        precondition(locallyRestoredVehicleID == nil)
        precondition(vehicleRefresh.requests == (BetterBlueApp.offlineReview ? 0 : 1))
    }
}
await MainActor.run {
    for offline in [false, true] {
        BetterBlueApp.offlineReview = offline
        Fixture(accounts: [BBAccount(), BBAccount()]).run()
    }
}
print("PASS home selection, stale menus, hidden recovery and refresh isolation")
SWIFT
} | xcrun swift -
