#!/bin/bash
# Render the app and widget crops natively on macOS, without an iOS runtime.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
test -x /usr/bin/sandbox-exec
python3 - "$work/main.swift" <<'PY'
from pathlib import Path
import sys

art = Path("BetterBlue/Views/Components/Vehicle/VehicleArtwork.swift").read_text()
util = Path("BetterBlue/Utility/ViewExtensions.swift").read_text()
colors = Path("BetterBlue/DesignSystem/DSColor.swift").read_text()
image = util[util.index("struct K5FactoryImage:"):].split("#endif", 1)[0]
image = image.replace("UIImage(named:", "asset(named:").replace("Image(uiImage:", "Image(nsImage:")
art = art[art.index("struct VehicleStudioBackdrop:"):]
colors = colors[colors.index("enum DSColor {"):colors.index("    static var surfaceUIColor")]
Path(sys.argv[1]).write_text(r"""
import SwiftUI
import AppKit

private func require(_ value: Bool, _ issue: String) {
    guard value else {
        FileHandle.standardError.write(Data(("FAIL " + issue + "\n").utf8))
        exit(1)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: opacity)
    }
    static func dynamic(light: UInt32, lightOpacity: Double = 1, dark: UInt32, darkOpacity: Double = 1) -> Color {
        CommandLine.arguments[1] == "dark" ? Color(hex: dark, opacity: darkOpacity) : Color(hex: light, opacity: lightOpacity)
    }
}

func asset(named name: String) -> NSImage? {
    let base = name == "WidgetK5" ? "Widget" : "BetterBlue"
    let path = base + "/Assets.xcassets/" + name + ".imageset/" + name + ".png"
    guard let image = NSImage(contentsOfFile: path) else { fatalError("Missing " + path) }
    return image
}
""" + colors + "}\n" + image + "\n" + art + "\n")
PY
cat >> "$work/main.swift" <<'SWIFT'
@MainActor func render<V: View>(_ view: V) -> NSBitmapImageRep {
    let night = CommandLine.arguments[1] == "dark"
    // Unpremultiplying a nearly transparent shadow amplifies byte rounding.
    // Compare the visible result on the same opaque canvas as the app.
    let renderer = ImageRenderer(content: view.background(DSColor.canvas)
        .environment(\.colorScheme, night ? .dark : .light))
    renderer.scale = 2
    guard let cg = renderer.cgImage else { fatalError("Missing frame") }
    let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
    return NSBitmapImageRep(data: png)!
}

func bluePixels(_ image: NSBitmapImageRep) -> Int {
    var pixel = [Int](repeating: 0, count: 5)
    var count = 0
    for y in 0..<image.pixelsHigh {
        for x in 0..<image.pixelsWide {
            image.getPixel(&pixel, atX: x, y: y)
            if pixel[2] > 105 && pixel[2] > 2 * max(pixel[0], pixel[1]) { count += 1 }
        }
    }
    return count
}

MainActor.assumeIsolated {
    for compact in [false, true] {
        let original = asset(named: compact ? "WidgetK5" : "dl3c_ABP")!
        require(original.size == CGSize(width: compact ? 570 : 940, height: 380), "Unexpected size \(original.size)")
        // The original PNG must fail the visual check, even on a tiny widget.
        for width in [CGFloat(96), 180, 460] {
            let raw = render(Image(nsImage: original).resizable().scaledToFit().frame(width: width))
            let styled = render(K5FactoryImage(compactCrop: compact).frame(width: width))
            let control = bluePixels(raw), remaining = bluePixels(styled)
            require(control > 12 && remaining == 0, "Badge \(compact) at \(width), \(control) pixels before and \(remaining) after")
        }
    }
    for (w, header, stage) in [(CGFloat(320), CGFloat(120), CGFloat(120)), (375, 144, 244), (440, 162, 275), (390, 159, 363)] {
        let backdrop = VehicleStudioBackdrop(header: header, stage: stage)
            .frame(width: w, height: header + stage + 96)
        let rendered = render(backdrop)
        // The glow's top and bottom edges and the sky/floor join should be smooth.
        for x in [10, rendered.pixelsWide / 5, rendered.pixelsWide - 10] {
            var prev = [Int](repeating: 0, count: 5), current = prev
            rendered.getPixel(&prev, atX: x, y: 0)
            for y in 1..<rendered.pixelsHigh {
                rendered.getPixel(&current, atX: x, y: y)
                let delta = (0..<3).reduce(0) { $0 + abs(current[$1] - prev[$1]) }
                require(delta <= 20, "Backdrop seam at \(x), \(y) on \(w) pt, delta \(delta)")
                swap(&prev, &current)
            }
        }
        let hero = render(VehicleHeroArtwork().frame(width: w - 32, height: stage))
        require(bluePixels(hero) == 0, "Unexpected placeholder on \(w) pt")
    }
    print("PASS \(CommandLine.arguments[1]) original crops, six model labels, four hero sizes and backdrop continuity")
}
SWIFT
xcrun swiftc -O -j 1 "$work/main.swift" -o "$work/check"
for appearance in light dark; do
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
        "$work/check" "$appearance"
done
