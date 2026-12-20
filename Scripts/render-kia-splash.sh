#!/bin/bash
# Regenerate after changing kia_splash.json. No runtime frame rendering or external tools.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp BetterBlue/Views/Components/KiaSplashView.swift "$tmp/main.swift"
cat >>"$tmp/main.swift" <<'SWIFT'

import AppKit
@MainActor func exportLogo() throws {
    let url = URL(fileURLWithPath:CommandLine.arguments[1])
    guard let source = LottieVectorAnimation.load(from: url) else { fatalError() }
    let logo = LottieVectorAnimation(width: source.width, height: source.height, frameRate: source.frameRate,
                                     inPoint: source.inPoint, outPoint: source.outPoint, layers: Array(source.layers.dropFirst(2)))
    let w = 264, h = 36, columns = 4, rows = 24, scale = 3
    let atlas = CGContext(data:nil, width:w*columns*scale,height:h*rows*scale,bitsPerComponent:8,bytesPerRow:0,
        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    for i in 0..<(columns*rows) {
        autoreleasepool {
            let view = LottieCanvasFrame(animation:logo, frame:Double(i)/2)
                .frame(width:360,height:640).offset(y:12).frame(width:CGFloat(w),height:CGFloat(h)).clipped()
            let renderer = ImageRenderer(content:view)
            renderer.scale = CGFloat(scale)
            let image = renderer.cgImage!
            atlas.draw(image,in:CGRect(x:(i%columns)*w*scale,y:(rows-1-i/columns)*h*scale,width:w*scale,height:h*scale))
        }
    }
    let png = NSBitmapImageRep(cgImage:atlas.makeImage()!).representation(using:.png, properties:[:])!
    try png.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
}
try MainActor.assumeIsolated { try exportLogo() }
SWIFT
xcrun swiftc -O "$tmp/main.swift" -o "$tmp/render"
"$tmp/render" BetterBlue/Resources/kia_splash.json "${1:-BetterBlue/Resources/kia_splash_frames.png}"
