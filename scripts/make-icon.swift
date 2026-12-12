// Renders the app icon: swift scripts/make-icon.swift <out.png>
// An open book resting on a lectern, with sound waves rising from its pages.
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func gradient(_ top: UInt32, _ bottom: UInt32) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
}

// Rounded-square body with a drop shadow, per the macOS icon grid (824pt body on 1024 canvas).
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(bodyPath)
ctx.setFillColor(rgb(0x3A2418))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
ctx.drawLinearGradient(gradient(0xD9893B, 0x7A3E1D), start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])

// The lectern: a post on a foot, under a slanted desk.
let wood = gradient(0x5A3220, 0x3A1E12)
func fillWood(_ path: CGPath) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let box = path.boundingBox
    ctx.drawLinearGradient(wood, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
    ctx.restoreGState()
}
fillWood(CGPath(roundedRect: CGRect(x: 330, y: 150, width: 364, height: 44), cornerWidth: 22, cornerHeight: 22, transform: nil))
fillWood(CGPath(rect: CGRect(x: 482, y: 180, width: 60, height: 250), transform: nil))
let desk = CGMutablePath()
desk.move(to: CGPoint(x: 250, y: 410))
desk.addLine(to: CGPoint(x: 774, y: 410))
desk.addLine(to: CGPoint(x: 724, y: 500))
desk.addLine(to: CGPoint(x: 300, y: 500))
desk.closeSubpath()
fillWood(desk)

// The open book on the desk: two pages curving into the spine.
func page(side: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let spine = CGPoint(x: 512, y: 470)
    let outer = 512 + side * 250
    p.move(to: spine)
    p.addCurve(to: CGPoint(x: outer, y: 505), control1: CGPoint(x: 512 + side * 80, y: 520),
               control2: CGPoint(x: 512 + side * 170, y: 505))
    p.addLine(to: CGPoint(x: outer, y: 640))
    p.addCurve(to: CGPoint(x: spine.x, y: 610), control1: CGPoint(x: 512 + side * 170, y: 640),
               control2: CGPoint(x: 512 + side * 80, y: 660))
    p.closeSubpath()
    return p
}
for side: CGFloat in [-1, 1] {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: CGColor(gray: 0, alpha: 0.3))
    ctx.addPath(page(side: side))
    ctx.setFillColor(rgb(0xFFF8EC))
    ctx.fillPath()
    ctx.restoreGState()
    // Lines of text.
    ctx.setStrokeColor(rgb(0xC9B79C))
    ctx.setLineWidth(10)
    ctx.setLineCap(.round)
    for k in 0..<3 {
        let y = CGFloat(545 + k * 28)
        ctx.move(to: CGPoint(x: 512 + side * 50, y: y + 8))
        ctx.addLine(to: CGPoint(x: 512 + side * 205, y: y))
    }
    ctx.strokePath()
}

// Sound waves rising from the book.
ctx.setStrokeColor(rgb(0xFFF8EC, 0.95))
ctx.setLineCap(.round)
for (k, radius) in [90, 160, 230].enumerated() {
    ctx.setLineWidth(30 - CGFloat(k) * 4)
    ctx.setAlpha(1 - CGFloat(k) * 0.22)
    ctx.addArc(center: CGPoint(x: 512, y: 640), radius: CGFloat(radius), startAngle: .pi * 0.3, endAngle: .pi * 0.7, clockwise: false)
    ctx.strokePath()
}
ctx.restoreGState()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
