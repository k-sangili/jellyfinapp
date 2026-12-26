import AppKit
// Builds the tvOS brand assets (layered app icon + Top Shelf images) from the jellyfish mark.
// Usage: swift scripts/make_icon.swift mark.png --mark
//        swift scripts/make_tv_icons.swift mark.png JellyfinTV/Resources/Assets.xcassets

let mark = NSImage(contentsOfFile: CommandLine.arguments[1])!
let root = URL(fileURLWithPath: CommandLine.arguments[2]).appending(path: "AppIcon.brandassets")

func write(_ json: Any, to dir: URL) {
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let data = try! JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    try! data.write(to: dir.appending(path: "Contents.json"))
}
let info: [String: Any] = ["author": "xcode", "version": 1]

func render(_ w: Int, _ h: Int, background: Bool, markScale: CGFloat?, to url: URL) {
    // The back layer must be fully opaque, so it gets no alpha channel.
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (background ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    let size = CGSize(width: w, height: h)
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    if background {
        let sky = CGGradient(colorsSpace: nil, colors: [rgb(0.10, 0.08, 0.35), rgb(0.05, 0.08, 0.25), rgb(0.02, 0.13, 0.23)] as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
        let c = CGPoint(x: size.width / 2, y: size.height * 0.55)
        let glow = CGGradient(colorsSpace: nil, colors: [rgb(0.36, 0.23, 1, 0.55), rgb(0.36, 0.23, 1, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: size.height * 0.75, options: [])
    }
    if let markScale {
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let side = size.height * markScale
        mark.draw(in: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side))
    }
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}

func imageset(_ dir: URL, _ w: Int, _ h: Int, scales: [Int], background: Bool, markScale: CGFloat?) {
    write(["info": info, "images": scales.map { ["idiom": "tv", "scale": "\($0)x", "filename": "image@\($0)x.png"] }], to: dir)
    for s in scales { render(w * s, h * s, background: background, markScale: markScale, to: dir.appending(path: "image@\(s)x.png")) }
}

func stack(_ name: String, _ w: Int, _ h: Int, scales: [Int]) {
    let dir = root.appending(path: "\(name).imagestack")
    write(["info": info, "layers": [["filename": "Front.imagestacklayer"], ["filename": "Back.imagestacklayer"]]], to: dir)
    for (layer, bg) in [("Front", false), ("Back", true)] {
        let l = dir.appending(path: "\(layer).imagestacklayer")
        write(["info": info], to: l)
        imageset(l.appending(path: "Content.imageset"), w, h, scales: scales, background: bg, markScale: bg ? nil : 1.05)
    }
}

write(["info": info, "assets": [
    ["idiom": "tv", "role": "primary-app-icon", "size": "1280x768", "filename": "App Icon - App Store.imagestack"],
    ["idiom": "tv", "role": "primary-app-icon", "size": "400x240", "filename": "App Icon.imagestack"],
    ["idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720", "filename": "Top Shelf Image Wide.imageset"],
    ["idiom": "tv", "role": "top-shelf-image", "size": "1920x720", "filename": "Top Shelf Image.imageset"],
]], to: root)
stack("App Icon", 400, 240, scales: [1, 2])
stack("App Icon - App Store", 1280, 768, scales: [1])
imageset(root.appending(path: "Top Shelf Image.imageset"), 1920, 720, scales: [1, 2], background: true, markScale: 0.9)
imageset(root.appending(path: "Top Shelf Image Wide.imageset"), 2320, 720, scales: [1, 2], background: true, markScale: 0.9)
