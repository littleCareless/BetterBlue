//
//  HTTPLogSinkManager.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/11/25.
//

import BetterBlueKit
import Foundation
import SwiftData

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#elseif os(watchOS)
    import WatchKit
#endif

@MainActor
class HTTPLogSinkManager {
    static let shared = HTTPLogSinkManager()
    private var modelContainer: ModelContainer?
    private var deviceType: DeviceType?

    private init() {}

    func configure(with container: ModelContainer, deviceType: DeviceType) {
        modelContainer = container
        self.deviceType = deviceType
        DirectHTTPLog.sink = createLogSink()
    }

    /// Adopts `container` when nothing has configured this process yet.
    /// The main app, watch app and widget timeline provider configure up
    /// front, but an App Intent (Control Center / Lock Screen control,
    /// widget button, Siri) can run in a freshly launched widget extension
    /// where none of them has — `createLogSink()` then returned nil and the
    /// commands it sent were never logged (BetterBlue#109).
    func configureIfNeeded(with container: ModelContainer) {
        guard modelContainer == nil else { return }
        configure(with: container, deviceType: Self.detectCurrentProcessDeviceType())
    }

    func createLogSink() -> HTTPLogSink? {
        guard let deviceType else { return nil }
        return createLogSink(for: deviceType)
    }

    func createLogSink(for deviceType: DeviceType) -> HTTPLogSink? {
        guard let modelContainer else { return nil }

        return { httpLog in
            Self.writer.async {
                do {
                    let context = ModelContext(modelContainer)
                    context.insert(BBHTTPLog(log: httpLog, deviceType: deviceType))
                    try context.save()
                    var oldest = FetchDescriptor<BBHTTPLog>(sortBy: [SortDescriptor(\BBHTTPLog.log.timestamp)])
                    let excess = try context.fetchCount(oldest) - 1000
                    if excess > 0 {
                        oldest.fetchLimit = excess
                        for entry in try context.fetch(oldest) { context.delete(entry) }
                        try context.save()
                    }
                } catch {
                    BBLogger.error(.app, "HTTP log persistence failed: \(error)")
                }
            }
        }
    }

    nonisolated private static let writer = DispatchQueue(label: "BetterBlue.HTTPLogs", qos: .utility)

    static func detectMainAppDeviceType() -> DeviceType {
        #if os(macOS)
            return .mac
        #elseif os(iOS)
            if UIDevice.current.userInterfaceIdiom == .pad {
                return .iPad
            } else {
                return .iPhone
            }
        #else
            return .iPhone
        #endif
    }

    /// `.widget` inside the widget extension — which also runs the control
    /// and widget-button intents — otherwise the containing app's type.
    static func detectCurrentProcessDeviceType() -> DeviceType {
        #if os(watchOS)
            return .watch
        #else
            return Bundle.main.bundleURL.pathExtension == "appex" ? .widget : detectMainAppDeviceType()
        #endif
    }
}
