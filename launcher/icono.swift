// Dibuja el ícono (un sticker con la esquina despegada) a 1024 px:  swift icono.swift salida.png
import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGradient(starting: color(0x6A54EA), ending: color(0x3A28A6))!
    .draw(in: NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185), angle: -90)

// Sticker: cuadrado redondeado sin la esquina inferior derecha
let l: CGFloat = 262, r: CGFloat = 762, b: CGFloat = 262, t: CGFloat = 762, k: CGFloat = 110, fold: CGFloat = 190
let sticker = NSBezierPath()
sticker.move(to: NSPoint(x: r - fold, y: b))
sticker.appendArc(from: NSPoint(x: l, y: b), to: NSPoint(x: l, y: t), radius: k)
sticker.appendArc(from: NSPoint(x: l, y: t), to: NSPoint(x: r, y: t), radius: k)
sticker.appendArc(from: NSPoint(x: r, y: t), to: NSPoint(x: r, y: b), radius: k)
sticker.line(to: NSPoint(x: r, y: b + fold))
sticker.close()
color(0xFFFFFF).setFill()
sticker.fill()

// Reverso de la esquina doblada
let corner = NSBezierPath()
corner.move(to: NSPoint(x: r - fold, y: b))
corner.appendArc(from: NSPoint(x: r - fold, y: b + fold), to: NSPoint(x: r, y: b + fold), radius: 60)
corner.line(to: NSPoint(x: r, y: b + fold))
corner.close()
color(0xB9ADFF).setFill()
corner.fill()

// Triángulo de reproducir
let play = NSBezierPath()
play.move(to: NSPoint(x: 432, y: 652))
play.line(to: NSPoint(x: 432, y: 436))
play.line(to: NSPoint(x: 612, y: 544))
play.close()
play.lineWidth = 44
play.lineJoinStyle = .round
color(0x3A28A6).set()
play.fill()
play.stroke()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
