#!/bin/bash
# Render the SwiftUI panel on macOS. Colored rows replace command buttons so
# the test measures the grabber against layout, independent of fonts or glass.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
views=BetterBlue/Views/Components/Vehicle
{
    echo 'import SwiftUI'
    cat BetterBlue/DesignSystem/DSSpacing.swift
    sed -n '/^struct DSPressStyle: ButtonStyle {/,/^}/p' BetterBlue/DesignSystem/DSButton.swift
    echo 'enum QuickCommandSlots {'
    sed -n '/^    static let rowSize =/p' "$views/QuickCommandGrid.swift"
    echo '}'
    # Keep the production grabber, row stack, expansion curve and edit hints.
    sed -e '/^import /d' -e '/UIImpactFeedbackGenerator/d' -e '/UISelectionFeedbackGenerator/d' \
        -e '/^    private func row(/,$d' "$views/TopControlsView.swift"
    cat <<'SWIFT'
    private func row(at index: Int, titleOpacity: Double) -> some View {
        VStack(spacing: 0) {
            Color.blue.frame(height: Layout.homeButtonDiameter)
            Color.blue.opacity(titleOpacity).frame(height: Layout.firstRowHeight - Layout.homeButtonDiameter)
        }
    }
    private var editButton: some View { Color.clear.frame(height: Layout.editButtonHeight) }
}
enum DSColor { static let textTertiary = Color.red, textSecondary = Color.gray }
struct VehicleQuickCommand {}
extension EnvironmentValues { @Entry var controlVehicleVIN = "" }

MainActor.assumeIsolated {
    typealias Layout = VehicleConsolePanel.Layout
    for count in [4, 5, 6] {
        var lastHandle = 0
        for step in 0...100 {
            let panel = VehicleConsolePanel(
                vin: "", slots: .constant(Array(repeating: "", count: count)), isEditing: .constant(false),
                palette: [], progress: CGFloat(step) / 100, runningCommandID: nil, handleTopGap: 0,
                onRun: { _ in }, onToggle: {}
            )
            let image = ImageRenderer(content: panel.frame(width: 343).background(.white)).cgImage!
            let pixels = NSBitmapImageRep(cgImage: image)
            var pixel = [Int](repeating: 0, count: 5)
            var handle: Int?
            var lastRow = -1
            for y in 0..<pixels.pixelsHigh {
                pixels.getPixel(&pixel, atX: pixels.pixelsWide / 2, y: y)
                if pixel[0] > pixel[2] + 24, handle == nil { handle = y }
                if pixel[2] > pixel[0] + 4 { lastRow = y }
            }
            let sample = "\(count) slots at \(step)%"
            guard let handle else { fatalError("No grabber for \(sample)") }
            precondition(lastRow >= 0 && lastRow < handle, "Grabber intersects rows for \(sample)")
            precondition(handle >= lastHandle && (step == 0 || handle - lastHandle <= 3), "Jump for \(sample)")
            lastHandle = handle
            if step == 0 { precondition(image.height == Int(Layout.homeFootprint)) }
            if step == 100 {
                let rows = count > QuickCommandSlots.rowSize ? Layout.expandedGridHeight : Layout.firstRowHeight
                precondition(lastRow + 1 == Int(rows), "Missing or displaced row for \(sample)")
                precondition(image.height == Int(rows + Layout.handleHeight + Layout.editButtonHeight))
            }
        }
        print("PASS \(count) shortcuts, 101 pull positions, grabber below all visible rows")
    }
}
SWIFT
} > "$work/main.swift"
xcrun swiftc "$work/main.swift" -o "$work/check"
"$work/check"
