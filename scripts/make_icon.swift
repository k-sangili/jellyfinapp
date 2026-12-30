import AppKit
// Renders the app icon at 1024px: a bioluminescent jellyfish in a deep-ocean
// squircle. Its bell carries a play-button cut-out and its tentacles trail like
// fins in a current.
// Usage: swift scripts/make_icon.swift out.png [--mark | --square]
//   --mark: no background, for in-app use
//   --square: full-bleed and opaque, for iPhone and Apple Watch (the system rounds the corners)

let size: CGFloat = 1024
let markOnly = CommandLine.arguments.contains("--mark")
let square = CommandLine.arguments.contains("--square")
let space = CGColorSpaceCreateDeviceRGB()
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func gradient(_ stops: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { rgb($0.0, $0.1) } as CFArray, locations: stops.map(\.2))!
}

let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Full-bleed icons scale the squircle's straight-edged interior up to the canvas.
if square { ctx.translateBy(x: 512, y: 512); ctx.scaleBy(x: 1024 / 824, y: 1024 / 824); ctx.translateBy(x: -512, y: -512) }

// MARK: Background squircle
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let squircle = square ? CGPath(rect: rect, transform: nil) : CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
if !markOnly {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0x000000, 0.4))
    ctx.addPath(squircle); ctx.setFillColor(rgb(0x000000)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    ctx.drawLinearGradient(gradient([(0x1A1458, 1, 0), (0x0C1440, 1, 0.55), (0x04203A, 1, 1)]),
                           start: CGPoint(x: 512, y: rect.maxY), end: CGPoint(x: 512, y: rect.minY), options: [])
    // ocean glow behind the jellyfish
    ctx.drawRadialGradient(gradient([(0x5B3BFF, 0.55, 0), (0x5B3BFF, 0, 1)]),
                           startCenter: CGPoint(x: 512, y: 640), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 640), endRadius: 420, options: [])
    ctx.drawRadialGradient(gradient([(0x18D6FF, 0.28, 0), (0x18D6FF, 0, 1)]),
                           startCenter: CGPoint(x: 512, y: 260), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 260), endRadius: 380, options: [])
    // light rays from the surface
    for (x, w, a) in [(330.0, 70.0, 0.06), (470.0, 110.0, 0.05), (640.0, 80.0, 0.06)] {
        let ray = CGMutablePath()
        ray.move(to: CGPoint(x: x, y: rect.maxY)); ray.addLine(to: CGPoint(x: x + w, y: rect.maxY))
        ray.addLine(to: CGPoint(x: x + w * 0.4 + 60, y: rect.minY + 200)); ray.addLine(to: CGPoint(x: x + 60, y: rect.minY + 200))
        ray.closeSubpath()
        ctx.addPath(ray); ctx.setFillColor(rgb(0xFFFFFF, a)); ctx.fillPath()
    }
    ctx.restoreGState()
}

if !markOnly { ctx.saveGState(); ctx.addPath(squircle); ctx.clip() }

// MARK: Tentacles
struct Tentacle { var x: CGFloat; var length: CGFloat; var sway: CGFloat; var width: CGFloat }
let tentacles = [
    Tentacle(x: 340, length: 230, sway: -38, width: 20),
    Tentacle(x: 425, length: 300, sway: 42, width: 24),
    Tentacle(x: 512, length: 345, sway: -46, width: 28),
    Tentacle(x: 599, length: 300, sway: 42, width: 24),
    Tentacle(x: 684, length: 230, sway: -38, width: 20),
]
let bellBottom: CGFloat = 520
for t in tentacles {
    let p = CGMutablePath()
    let top = CGPoint(x: t.x, y: bellBottom + 10)
    let end = CGPoint(x: t.x + t.sway * 0.5, y: bellBottom - t.length)
    p.move(to: top)
    p.addCurve(to: CGPoint(x: t.x - t.sway * 0.2, y: bellBottom - t.length * 0.5),
               control1: CGPoint(x: t.x + t.sway, y: bellBottom - t.length * 0.15),
               control2: CGPoint(x: t.x + t.sway, y: bellBottom - t.length * 0.35))
    p.addCurve(to: end,
               control1: CGPoint(x: t.x - t.sway * 0.9, y: bellBottom - t.length * 0.65),
               control2: CGPoint(x: t.x - t.sway * 0.6, y: bellBottom - t.length * 0.9))
    ctx.saveGState()
    ctx.addPath(p)
    ctx.setLineWidth(t.width); ctx.setLineCap(.round)
    ctx.replacePathWithStrokedPath(); ctx.clip()
    ctx.drawLinearGradient(gradient([(0x7FE9FF, 0.95, 0), (0x9B6BFF, 0.55, 0.55), (0x9B6BFF, 0, 1)]),
                           start: top, end: end, options: [])
    ctx.restoreGState()
}

// MARK: Bell
let bell = CGMutablePath()
let left: CGFloat = 262, right: CGFloat = 762, crown: CGFloat = 840
bell.move(to: CGPoint(x: left, y: bellBottom))
bell.addCurve(to: CGPoint(x: 512, y: crown), control1: CGPoint(x: left, y: 740), control2: CGPoint(x: 370, y: crown))
bell.addCurve(to: CGPoint(x: right, y: bellBottom), control1: CGPoint(x: 654, y: crown), control2: CGPoint(x: right, y: 740))
// scalloped rim
let scallops = 5
let step = (right - left) / CGFloat(scallops)
for i in 0..<scallops {
    let x0 = right - step * CGFloat(i)
    bell.addQuadCurve(to: CGPoint(x: x0 - step, y: bellBottom), control: CGPoint(x: x0 - step / 2, y: bellBottom - 52))
}
bell.closeSubpath()

// glow
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 90, color: rgb(0xC45BFF, 0.9))
ctx.addPath(bell); ctx.setFillColor(rgb(0xB06BFF)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bell); ctx.clip()
ctx.drawLinearGradient(gradient([(0xFF7AD9, 1, 0), (0xA45BFF, 1, 0.5), (0x46D9FF, 1, 1)]),
                       start: CGPoint(x: 380, y: crown), end: CGPoint(x: 640, y: bellBottom - 50), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
// glassy highlight
ctx.drawRadialGradient(gradient([(0xFFFFFF, 0.55, 0), (0xFFFFFF, 0, 1)]),
                       startCenter: CGPoint(x: 400, y: 760), startRadius: 0,
                       endCenter: CGPoint(x: 400, y: 760), endRadius: 230, options: [])
// inner rim shading
ctx.drawLinearGradient(gradient([(0x000000, 0, 0), (0x1A0B5C, 0.35, 1)]),
                       start: CGPoint(x: 512, y: 640), end: CGPoint(x: 512, y: bellBottom - 50), options: [])
ctx.restoreGState()

// MARK: Play cut-out
let cx: CGFloat = 528, cy: CGFloat = 668, r: CGFloat = 92
let p1 = CGPoint(x: cx - r * 0.8, y: cy + r), p2 = CGPoint(x: cx - r * 0.8, y: cy - r), p3 = CGPoint(x: cx + r, y: cy)
let tri = CGMutablePath()
tri.move(to: CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2))
tri.addArc(tangent1End: p2, tangent2End: p3, radius: 24)
tri.addArc(tangent1End: p3, tangent2End: p1, radius: 24)
tri.addArc(tangent1End: p1, tangent2End: p2, radius: 24)
tri.closeSubpath()
ctx.saveGState()
if markOnly {
    ctx.setBlendMode(.clear)
    ctx.addPath(tri); ctx.fillPath()
} else {
    ctx.addPath(tri); ctx.clip()
    ctx.drawLinearGradient(gradient([(0x1A1458, 1, 0), (0x0C1440, 1, 1)]),
                           start: CGPoint(x: cx, y: cy + r), end: CGPoint(x: cx, y: cy - r), options: [])
}
ctx.restoreGState()

// MARK: Bubbles
if !markOnly {
    for (x, y, rad, a) in [(760.0, 820.0, 16.0, 0.35), (800.0, 720.0, 9.0, 0.3), (250.0, 330.0, 11.0, 0.25), (720.0, 300.0, 7.0, 0.3), (290.0, 860.0, 8.0, 0.25)] {
        let c = CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)
        ctx.setStrokeColor(rgb(0xBFF4FF, a)); ctx.setLineWidth(3); ctx.strokeEllipse(in: c)
        ctx.setFillColor(rgb(0xBFF4FF, a * 0.35)); ctx.fillEllipse(in: c)
    }
    ctx.restoreGState()
}

img.unlockFocus()
var rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
if square {
    // App Store icons must be exactly 1024 px with no alpha channel.
    let flat = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    flat.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    rep = NSBitmapImageRep(cgImage: flat.makeImage()!)
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
