// Genera l'icona dell'app (Packaging/AppIcon.icns): due scintille di "vetro" su un fondo indaco,
// nello stile a strati di macOS 26.
// Uso: swift tools/make-icon.swift <cartella-di-uscita>

import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Packaging")
let iconset = out.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

/// Stella a quattro punte con i lati concavi.
func sparkle(center p: NSPoint, radius r: CGFloat, waist: CGFloat = 0.12) -> NSBezierPath {
    let path = NSBezierPath()
    let tips = (0..<4).map { i -> NSPoint in
        let a = CGFloat(i) * .pi / 2 + .pi / 2
        return NSPoint(x: p.x + cos(a) * r, y: p.y + sin(a) * r)
    }
    path.move(to: tips[0])
    for i in 1...4 {
        let to = tips[i % 4], from = tips[i - 1]
        let control = NSPoint(x: p.x + (from.x - p.x + to.x - p.x) * waist, y: p.y + (from.y - p.y + to.y - p.y) * waist)
        path.curve(to: to, controlPoint1: control, controlPoint2: control)
    }
    path.close()
    return path
}

/// Un livello di vetro: chiaro, con ombra morbida e bordo luminoso. `k` scala le misure con la dimensione.
func glass(_ path: NSBezierPath, k: CGFloat, alpha: CGFloat = 0.92) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0, 0, 0, 0.28)
    shadow.shadowBlurRadius = 22 * k
    shadow.shadowOffset = NSSize(width: 0, height: -10 * k)
    shadow.set()
    color(1, 1, 1, alpha).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [color(1, 1, 1, 0.95), color(0.86, 0.9, 1, 0.8)])!.draw(in: path.bounds, angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    color(1, 1, 1, 0.95).setStroke()
    path.lineWidth = max(1, 2.5 * k)
    path.stroke()
}

func render(_ size: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Le misure sono pensate su 512 px; margine e raggio come le icone di macOS (area utile 824 su 1024).
    let k = size / 512
    let inset = size * 100 / 1024
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    let mid = NSPoint(x: size / 2, y: size / 2)

    // Fondo: ombra sotto, gradiente indaco, luce del vetro in alto e bordo chiaro.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0, 0, 0, 0.25)
    shadow.shadowBlurRadius = 18 * k
    shadow.shadowOffset = NSSize(width: 0, height: -8 * k)
    shadow.set()
    color(0.36, 0.42, 1).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0.36, 0.42, 1), color(0.18, 0.12, 0.62)])!.draw(in: shape, angle: -90)
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [color(1, 1, 1, 0.28), color(1, 1, 1, 0)])!
        .draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    color(1, 1, 1, 0.35).setStroke()
    shape.lineWidth = max(1, 2 * k)
    shape.stroke()

    // Le due scintille: la grande al centro, la piccola in alto a sinistra.
    glass(sparkle(center: NSPoint(x: mid.x + 18 * k, y: mid.y - 14 * k), radius: 150 * k), k: k)
    glass(sparkle(center: NSPoint(x: mid.x - 92 * k, y: mid.y + 100 * k), radius: 52 * k), k: k, alpha: 0.8)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(CGFloat(base)).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(CGFloat(base * 2)).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try p.run()
p.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
print(out.appendingPathComponent("AppIcon.icns").path)
