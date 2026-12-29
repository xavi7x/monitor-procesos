// Dibuja el ícono de la app (1024 x 1024). Lo usa Recursos/hacer-icono.sh.
import AppKit

func rgb(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func canvas(_ size: Int, _ draw: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    draw(ctx.cgContext)
    NSGraphicsContext.current = nil
    return rep
}

/// Placa de macOS: cuadrado redondeado de 824 dentro de 1024, con degradado azul noche.
func plate(_ c: CGContext) {
    let r = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: r, cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    c.addPath(path); c.setFillColor(rgb(0x0B1220).cgColor); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(path); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [rgb(0x24456F).cgColor, rgb(0x0B1424).cgColor] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // brillo suave arriba
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [rgb(0x5FA8FF, 0.28).cgColor, rgb(0x5FA8FF, 0).cgColor] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(glow, startCenter: CGPoint(x: 330, y: 900), startRadius: 0,
                         endCenter: CGPoint(x: 330, y: 900), endRadius: 560, options: [])
    c.restoreGState()
    c.addPath(path); c.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor); c.setLineWidth(3); c.strokePath()
}

func bar(_ c: CGContext, _ r: CGRect, _ colors: [NSColor]) {
    c.saveGState()
    c.addPath(CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil)!
    c.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.midY), end: CGPoint(x: r.maxX, y: r.midY), options: [])
    c.restoreGState()
}

// Tres barras, como la lista del monitor: la de arriba es la que más consume.
func drawA(_ c: CGContext) {
    plate(c)
    let x: CGFloat = 250, h: CGFloat = 104, gap: CGFloat = 62
    let top: CGFloat = 512 + h * 1.5 + gap - h
    bar(c, CGRect(x: x, y: top, width: 524, height: h), [rgb(0xFFB340), rgb(0xFF6A1A)])
    bar(c, CGRect(x: x, y: top - (h + gap), width: 372, height: h), [rgb(0x8EC5FF), rgb(0x3D8BFF)])
    bar(c, CGRect(x: x, y: top - 2 * (h + gap), width: 236, height: h), [rgb(0x8EC5FF, 0.75), rgb(0x3D8BFF, 0.75)])
}

func save(_ rep: NSBitmapImageRep, _ name: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icono.png"
save(canvas(1024, drawA), out)
print("Dibujado: \(out)")
