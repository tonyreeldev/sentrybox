// Dibuja el ícono de Sentrybox (caja isométrica: prompt en una cara, luces de estado en la otra).
// Cada tamaño se dibuja a su medida: los pequeños (≤ 64 px) llevan menos detalle y trazos más gruesos.
// Uso: swift scripts/make-icon.swift <carpeta.iconset> [png-1024]
import AppKit
import CoreGraphics

let args = CommandLine.arguments.dropFirst()
let iconset = args.first ?? "AppIcon.iconset"
let preview = args.dropFirst().first

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let cs = CGColorSpace(name: CGColorSpace.sRGB)!

func render(pixels: Int) -> CGImage {
    let simple = pixels <= 64
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Se dibuja en un lienzo lógico de 1024 con el origen arriba a la izquierda.
    let k = CGFloat(pixels) / 1024
    ctx.scaleBy(x: k, y: k)
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high

    func path(_ points: [CGPoint]) -> CGPath {
        let p = CGMutablePath(); p.addLines(between: points); p.closeSubpath(); return p
    }
    func gradient(_ path: CGPath, _ c1: CGColor, _ c2: CGColor, from: CGPoint, to: CGPoint) {
        ctx.saveGState(); ctx.addPath(path); ctx.clip()
        let g = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    // Fondo: mosaico de macOS (824 px en 1024). Pizarra media, no casi negra, para que se distinga
    // del Dock y de los menús oscuros; borde claro y brillo arriba.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    // En pequeño la sombra se recorta en un recuadro oscuro: sin sombra.
    if !simple { ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: color(0x000000, 0.5)) }
    ctx.addPath(tilePath); ctx.setFillColor(color(0x2B3142)); ctx.fillPath()
    ctx.restoreGState()
    gradient(tilePath, color(0x4A5470), color(0x262B3A), from: CGPoint(x: 0, y: tile.minY), to: CGPoint(x: 0, y: tile.maxY))
    // Brillo radial arriba.
    ctx.saveGState(); ctx.addPath(tilePath); ctx.clip()
    let glow = CGGradient(colorsSpace: cs, colors: [color(0xFB923C, 0.22), color(0xFB923C, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 300), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 300), endRadius: 420, options: [])
    ctx.restoreGState()
    ctx.addPath(tilePath)
    ctx.setStrokeColor(color(0x6B7591, 0.9)); ctx.setLineWidth(simple ? 14 : 6); ctx.strokePath()

    // Caja isométrica, más grande que antes.
    let s: CGFloat = 1.14
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 512 + (x - 512) * s, y: 530 + (y - 530) * s) }
    let top = p(512, 236), right = p(752, 375), center = p(512, 514), left = p(272, 375)
    let depth: CGFloat = 278 * s
    let bottom = CGPoint(x: center.x, y: center.y + depth)
    let leftLow = CGPoint(x: left.x, y: left.y + depth), rightLow = CGPoint(x: right.x, y: right.y + depth)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 40, color: color(0x000000, 0.6))
    ctx.addPath(path([left, top, right, rightLow, bottom, leftLow])); ctx.setFillColor(color(0x1A1D26)); ctx.fillPath()
    ctx.restoreGState()

    let leftFace = path([left, center, bottom, leftLow])
    let rightFace = path([center, right, rightLow, bottom])
    let topFace = path([top, right, center, left])
    gradient(leftFace, color(0x262B3A), color(0x181B24), from: left, to: bottom)
    gradient(rightFace, color(0x1A1D27), color(0x101218), from: center, to: rightLow)
    gradient(topFace, color(0xFED7AA), color(0xF97316), from: top, to: center)

    ctx.setLineJoin(.round)
    ctx.setLineWidth(simple ? 10 : 5)
    ctx.setStrokeColor(color(0xFFE4C7, 0.7))
    ctx.addPath(path([top, right, center, left])); ctx.strokePath()
    if !simple {
        ctx.setStrokeColor(color(0x4A5268)); ctx.setLineWidth(4)
        ctx.addPath(path([left, center, bottom, leftLow])); ctx.strokePath()
        ctx.addPath(path([center, right, rightLow, bottom])); ctx.strokePath()
    }

    func onFace(_ o: CGPoint, _ e: CGPoint, _ u: CGFloat, _ v: CGFloat) -> CGPoint {
        CGPoint(x: o.x + (e.x - o.x) * u, y: o.y + (e.y - o.y) * u + depth * v)
    }
    func leftPt(_ u: CGFloat, _ v: CGFloat) -> CGPoint { onFace(left, center, u, v) }
    func rightPt(_ u: CGFloat, _ v: CGFloat) -> CGPoint { onFace(center, right, u, v) }

    // Prompt ">_".
    ctx.setStrokeColor(color(0xFDBA74))
    ctx.setLineCap(.round)
    ctx.setLineWidth(simple ? 62 : 36)
    ctx.move(to: leftPt(0.20, 0.28)); ctx.addLine(to: leftPt(0.44, 0.46)); ctx.addLine(to: leftPt(0.20, 0.64))
    ctx.strokePath()
    ctx.setLineWidth(simple ? 56 : 32)
    ctx.move(to: leftPt(0.54, 0.68)); ctx.addLine(to: leftPt(0.80, 0.68)); ctx.strokePath()

    // Luces de estado (en pequeño, solo las luces, más grandes).
    let leds: [UInt32] = [0x22C55E, 0x22C55E, 0xF59E0B]
    for (i, led) in leds.enumerated() {
        let v0 = 0.20 + CGFloat(i) * 0.24, v1 = v0 + 0.14
        if !simple {
            ctx.addPath(path([rightPt(0.14, v0), rightPt(0.86, v0), rightPt(0.86, v1), rightPt(0.14, v1)]))
            ctx.setFillColor(color(0x2E3446)); ctx.fillPath()
        }
        let c = rightPt(simple ? 0.66 : 0.76, v0 + 0.07)
        let r: CGFloat = simple ? 24 : 16
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: simple ? 0 : 20, color: color(led, 0.9))
        ctx.setFillColor(color(led))
        ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.restoreGState()
    }
    return ctx.makeImage()!
}

func write(_ img: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    write(render(pixels: base), "\(iconset)/icon_\(base)x\(base).png")
    write(render(pixels: base * 2), "\(iconset)/icon_\(base)x\(base)@2x.png")
}
if let preview { write(render(pixels: 1024), preview) }
print("iconset: \(iconset)")
