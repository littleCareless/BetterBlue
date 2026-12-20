#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
{
    cat BetterBlueKit/Sources/BetterBlueKit/Models/KiaReservationReceipt.swift
    cat <<'SWIFT'
let base = Date(timeIntervalSince1970: 1800000000)
func time(_ offset: Double) -> Date { base.addingTimeInterval(offset) }
var r = KiaReservationReceipt(scheduled: base, minutes: 10, submission: "test")
precondition(r.nextCheck(now: time(-60)) == time(5))
for (at, next) in [(5,15), (15,35)] {
    r.lastAutomaticAttempt = time(Double(at))
    r.observe(.empty, at: time(Double(at)))
    precondition(r.nextCheck(now: time(Double(at))) == time(Double(next)))
}
var late = r
late.lastAutomaticAttempt = time(600)
precondition(late.nextCheck(now: time(600)) == nil)
precondition(r.nextCheck(now: time(3600)) == nil)
for result in [KiaReservationReceipt.Evidence.success, .failure, .noResponse] {
    var final = r
    final.observe(result, at: time(20))
    precondition(final.nextCheck(now: time(21)) == nil)
}
var absent = r
absent.missingBeforeStart = true
precondition(absent.nextCheck(now: time(22)) == nil)
absent = r
absent.cancelled = true
precondition(absent.nextCheck(now: time(22)) == nil)
precondition(KiaReservationReceipt(scheduled: base, minutes: 10, submission: nil).nextCheck(now: base) == nil)
let saved = try PropertyListEncoder().encode(r)
let restored = try PropertyListDecoder().decode(KiaReservationReceipt.self, from: saved)
precondition(restored.nextCheck(now: time(20)) == time(35))
print("PASS reservation receipt scheduling, persistence and terminal conditions")
SWIFT
} | xcrun swift -
