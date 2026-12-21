import AppKit
import CoreGraphics

// Builds the app artwork from the supplied brand logo (Logo/WT logo.svg):
//   <out>/AppIcon.iconset/*.png   — the logo at every macOS icon size
//   <out>/MenuBarIcon.png         — a monochrome template cut from the logo's glyph
//
// Run:  swift Tools/GenerateIcon.swift [outputDir]
// build.sh then runs `iconutil` to turn the .iconset into AppIcon.icns.

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "./.build/icons"
let projectDir = FileManager.default.currentDirectoryPath
let fm = FileManager.default

/// The brand logo — SVG preferred (vector, scales cleanly), PNG as a fallback.
func loadLogo() -> NSImage? {
    for name in ["Logo/WT logo.svg", "Logo/WT logo.png"] {
        let url = URL(fileURLWithPath: "\(projectDir)/\(name)")
        if fm.fileExists(atPath: url.path), let image = NSImage(contentsOf: url) {
            return image
        }
    }
    return nil
}

guard let logo = loadLogo() else {
    FileHandle.standardError.write(Data("❌ Could not load Logo/WT logo.svg or .png\n".utf8))
    exit(1)
}

/// Draw the logo, aspect-fit, into a square bitmap of `size` points.
func renderLogo(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    let canvas = CGFloat(size)
    let aspect = logo.size.width / max(logo.size.height, 1)
    var w = canvas, h = canvas
    if aspect > 1 { h = canvas / aspect } else { w = canvas * aspect }
    let rect = NSRect(x: (canvas - w) / 2, y: (canvas - h) / 2, width: w, height: h)

    logo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, to path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// MARK: - App icon

let iconset = "\(outDir)/AppIcon.iconset"
try? fm.removeItem(atPath: iconset)
try! fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)

let renditions: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in renditions {
    write(renderLogo(size: px), to: "\(iconset)/\(name)")
}

// MARK: - Menu bar template

// Menu bar icons must be a single-colour silhouette that macOS tints for light/dark
// bars. The logo is a dark glyph on a bright tile, so keep the dark pixels and drop
// the tile: alpha ramps in as luminance falls, which preserves the antialiased edges.
func makeTemplate(size: Int) -> NSBitmapImageRep {
    let scale = 4
    let src = renderLogo(size: size * scale)     // supersample, then average down
    let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: size * 4, bitsPerPixel: 32)!

    // Work on raw bytes — colorAt/setColor go through a colour-space conversion that
    // fails for the SVG-backed bitmap.
    guard let sp = src.bitmapData, let op = out.bitmapData else { return out }
    let srcRow = src.bytesPerRow

    for y in 0..<size {
        for x in 0..<size {
            var acc = 0.0
            for dy in 0..<scale {
                for dx in 0..<scale {
                    let p = sp + (y * scale + dy) * srcRow + (x * scale + dx) * 4
                    let r = Double(p[0]) / 255, g = Double(p[1]) / 255
                    let b = Double(p[2]) / 255, a = Double(p[3]) / 255
                    // Premultiplied: recover the true colour before judging luminance.
                    let lum = a > 0.01 ? (0.299 * r + 0.587 * g + 0.114 * b) / a : 1
                    // Fully opaque below 0.35 luminance, fading out by 0.60.
                    acc += min(max((0.60 - lum) / 0.25, 0), 1) * a
                }
            }
            let alpha = UInt8(min(max(acc / Double(scale * scale), 0), 1) * 255)
            let q = op + y * (size * 4) + x * 4
            q[0] = 0; q[1] = 0; q[2] = 0; q[3] = alpha   // black, varying alpha
        }
    }
    return out
}

write(makeTemplate(size: 36), to: "\(outDir)/MenuBarIcon.png")

print("✅ Icons generated from Logo/WT logo")
