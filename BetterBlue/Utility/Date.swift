//
//  Date.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/8/25.
//

import Foundation

func formatLastUpdated(_ date: Date?) -> String {
    guard let date else {
        return ""
    }
    let calendar = Calendar.current
    let timeFormatter = DateFormatter()
    timeFormatter.locale = Locale(identifier: "zh_CN")
    timeFormatter.dateFormat = "HH:mm"

    if calendar.isDateInToday(date) {
        return "今天 \(timeFormatter.string(from: date))"
    } else if calendar.isDateInYesterday(date) {
        return "昨天 \(timeFormatter.string(from: date))"
    } else {
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "zh_CN")
        dayFormatter.dateFormat = "M月d日 HH:mm"
        return dayFormatter.string(from: date)
    }
}

func compactLastUpdated(_ date: Date?) -> String {
    guard let date else {
        return ""
    }

    let calendar = Calendar.current
    if calendar.isDateInToday(date) {
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "zh_CN")
        timeFormatter.dateFormat = "HH:mm"
        return timeFormatter.string(from: date)
    } else {
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "zh_CN")
        dayFormatter.dateFormat = "M月d日"
        return dayFormatter.string(from: date)
    }
}
