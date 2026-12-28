#!/bin/bash
# macOS SwiftUI pixel test of the iOS launch cover before its intentional
# dismissal. It tests the backing layer, not UIKit windows or Core Animation.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
python3 - "$work/main.swift" <<'PY'
from pathlib import Path
import sys

src = Path("BetterBlue/Views/Components/KiaSplashView.swift").read_text()
start = src.index("    var body: some View {", src.index("struct KiaSplashView: View"))
body = src[start:src.index("        .contentShape(Rectangle())", start)]
# Retain the production ZStack, paint, sizing and opacity. Swap just the
# UIKit player for the project's Canvas renderer at a selected frame.
body = body.replace("Self.source", "source")
body = body.replace("SplashLayers.atlasURL == nil", "atlasMissing")
body = body.replace("SplashLayers(animation: animation)", "LottieCanvasFrame(animation: animation, frame: frame)")
if "SplashLayers" in body or "LottieCanvasFrame" not in body or ".opacity(isFadingOut" not in body:
    raise SystemExit("Review the launch view and update the macOS harness.")
Path(sys.argv[1]).write_text(src + """
import AppKit
private struct Cover: View {
    let source: LottieVectorAnimation?
    let frame: Double
    var reduceMotion = false
    var atlasMissing = false
    var isFadingOut = false
""" + body + "\n    }\n}\n")
PY
cat >> "$work/main.swift" <<'SWIFT'
private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("FAIL " + message + "\n").utf8))
    exit(1)
}

@MainActor private func composite(_ view: Cover, over base: Color, width: Int, height: Int) -> CGContext {
    let stack = ZStack {
        base
        view
    }.frame(width: CGFloat(width), height: CGFloat(height))
    let render = ImageRenderer(content: stack)
    guard let image = render.cgImage else { fail("No image for frame \(view.frame)") }
    guard image.width == width && image.height == height else { fail("Unexpected extent \(image.width)x\(image.height)") }
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { fail("Could not create bitmap") }
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context
}

@MainActor private func compare(_ view: Cover, width: Int, height: Int) {
    let dark = composite(view, over: .black, width: width, height: height)
    let light = composite(view, over: .white, width: width, height: height)
    // Use the rendered RGB result, not the backing store's alpha format.
    let count = width * height * 4
    let a = dark.data!.assumingMemoryBound(to: UInt8.self)
    let b = light.data!.assumingMemoryBound(to: UInt8.self)
    let identical = memcmp(a, b, count) == 0
    if view.isFadingOut {
        if identical { fail("Black and white indistinguishable after dismissal at \(width)x\(height)") }
    } else if !identical {
        let index = (0..<count).first { a[$0] != b[$0] }!
        fail("Frame \(view.frame) leaked at \(index/4 % width),\(index/4 / width) for \(width)x\(height)")
    }
    withExtendedLifetime((dark, light)) {}
}

MainActor.assumeIsolated {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    guard let source = LottieVectorAnimation.load(from: url), !source.layers.isEmpty else {
        fail("Missing launch artwork")
    }
    let frames = stride(from: source.inPoint, through: source.outPoint, by: 0.5)
    for (width, height) in [(320, 568), (375, 812), (440, 956), (812, 375)] {
        var count = 0
        for frame in frames {
            autoreleasepool {
                compare(Cover(source: source, frame: frame), width: width, height: height)
            }
            count += 1
        }
        compare(Cover(source: source, frame: 0, reduceMotion: true), width: width, height: height)
        compare(Cover(source: source, frame: 0, atlasMissing: true), width: width, height: height)
        compare(Cover(source: nil, frame: 0), width: width, height: height)
        compare(Cover(source: source, frame: 0, isFadingOut: true), width: width, height: height)
        print("PASS \(width)x\(height): \(count) opaque frames, reduced motion, missing atlas, missing JSON and fade control")
    }
}
SWIFT
xcrun swiftc -O -j 1 "$work/main.swift" -o "$work/check"
"$work/check" BetterBlue/Resources/kia_splash.json
