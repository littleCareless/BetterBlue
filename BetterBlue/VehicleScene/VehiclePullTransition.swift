import CoreGraphics

/// Maps the shortcut-zone drag distance to the shared hero/camera progress.
enum VehiclePullTransition {
    static let maximumPull: CGFloat = 120

    static func progress(startingAt start: CGFloat, translationY: CGFloat) -> CGFloat {
        min(1, max(0, start + translationY / maximumPull))
    }
}
