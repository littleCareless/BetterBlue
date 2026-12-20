import BetterBlueKit
import Foundation

func formatLastUpdated(_ date: Date?) -> String {
    date.map { ChinaDisplayTime.compact($0, seconds: true) } ?? ""
}

func compactLastUpdated(_ date: Date?) -> String {
    date.map { ChinaDisplayTime.compact($0) } ?? ""
}
