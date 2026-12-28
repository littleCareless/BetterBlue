import CoreGraphics

/// Maps the shortcut-zone drag distance to the shared hero/camera progress.
enum VehiclePullTransition {
    static let maximumPull: CGFloat = 120

    static func progress(startingAt start: CGFloat, translationY: CGFloat) -> CGFloat {
        min(1, max(0, start + translationY / maximumPull))
    }

    /// Project a short flick without letting a cancelled touch change detents.
    static func destination(progress: CGFloat, velocity: CGFloat, origin: CGFloat, cancelled: Bool) -> CGFloat {
        if cancelled { return origin >= 0.5 ? 1 : 0 }
        if progress == 0 || progress == 1 { return progress }
        let projected = progress + velocity * 0.09 / maximumPull
        return projected >= 0.5 ? 1 : 0
    }
}
