import AppKit
import ImageIO
import UniformTypeIdentifiers

let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let width = 1320
let height = 2868
let W = CGFloat(width)
let H = CGFloat(height)
func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: H - y - h, width: w, height: h)
}
func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255,
        alpha: alpha)
}
func image(_ path: String) -> NSImage {
    let url = base.appendingPathComponent(path + ".png")
    guard let rep = NSBitmapImageRep(data: try! Data(contentsOf: url)) else { fatalError("Missing \(url)") }
    let result = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
    rep.size = result.size
    result.addRepresentation(rep)
    return result
}
let paper = image("paper")
func background(_ index: Int) {
    let scale = H / paper.size.height
    let offset = [0, 1, 2, 2.95, 3.82, 4.35, 1.9, 0.25][index] * W
    paper.draw(in: NSRect(x: -offset, y: 0, width: paper.size.width * scale, height: H))
}
func label(
    _ value: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight, ink: NSColor,
    tracking: CGFloat = 0, maxWidth: CGFloat = 1140, right: Bool = false
) {
    var attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: ink, .kern: tracking,
    ]
    let str = value as NSString
    let initial = str.size(withAttributes: attrs).width
    if initial > maxWidth {
        attrs[.font] = NSFont.systemFont(ofSize: size * maxWidth / initial, weight: weight)
    }
    let sz = str.size(withAttributes: attrs)
    precondition(sz.width <= maxWidth + 4, value)
    str.draw(at: NSPoint(x: right ? x - sz.width : x, y: H - y - sz.height), withAttributes: attrs)
}
func panel(
    _ img: NSImage, crop: NSRect, x: CGFloat, y: CGFloat, w: CGFloat, radius: CGFloat = 64, phone: Bool = false
) {
    precondition(crop.minY >= 0 && crop.maxY <= img.size.height && crop.maxX <= img.size.width)
    let frame = rect(x, y, w, w * crop.height / crop.width)
    let screen = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
    let pad: CGFloat = phone ? 20 : 0
    let outer = NSBezierPath(
        roundedRect: frame.insetBy(dx: -pad, dy: -pad), xRadius: radius + pad, yRadius: radius + pad)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 70
    shadow.shadowOffset = NSSize(width: 0, height: -38)
    shadow.shadowColor = color(0x442504, 0.23)
    shadow.set()
    color(phone ? 0x1a1918 : 0xfffcf6).setFill()
    outer.fill()
    NSGraphicsContext.restoreGraphicsState()
    if phone {
        let rim = NSBezierPath(
            roundedRect: frame.insetBy(dx: -23, dy: -23), xRadius: radius + 23, yRadius: radius + 23)
        rim.lineWidth = 8
        color(0x736759).setStroke()
        rim.stroke()
        rim.lineWidth = 3
        color(0xe1d1ba).setStroke()
        rim.stroke()
    }
    NSGraphicsContext.saveGraphicsState()
    screen.addClip()
    img.draw(
        in: frame,
        from: NSRect(x: crop.minX, y: img.size.height - crop.maxY, width: crop.width, height: crop.height),
        operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
}
let titles = [
    ["资产全貌", "一眼看清"], ["资产和负债", "一起记"], ["回到那一天", "查看净资产"], ["每天的变化", "每月的结余"],
    ["离财务自由", "还有多久"], ["你的资产", "值多少克黄金"], ["用历史数据", "回测策略"], ["轻点一下", "隐藏金额"],
]
let englishTitles = [
    ["Your assets", "at a glance"], ["Assets and debts", "in one place"], ["Your net worth", "on any date"],
    ["Daily changes", "Monthly balances"],
    ["Your path to", "financial freedom"], ["Your assets", "in grams of gold"], ["Backtest your", "strategy"],
    ["Hide balances", "with a tap"],
]
let names = [
    "01-overview", "02-records", "03-history", "04-calendar", "05-freedom", "06-gold", "07-backtest", "08-privacy",
]
func paint(_ index: Int, _ locale: String) {
    let en = locale == "en-US"
    let dark = index == 3 || index == 7
    let flipped = index == 2 || index == 5
    let titlesForPage = (en ? englishTitles : titles)[index]
    let black = color(dark ? 0xFFF8EB : 0x251F19)
    let ochre = color(dark ? 0xF1C689 : 0x87521C)
    let muted = color(dark ? 0xE4D5BD : 0x725F4B)
    background(index)
    if dark {
        color(0x221B15, index == 3 ? 0.83 : 0.9).setFill()
        rect(0, 0, W, H).fill()
    } else {
        color(0xFFFDFA, index == 1 || index == 6 ? 0.54 : 0.22).setFill()
        rect(0, 0, W, H).fill()
    }
    func source(_ key: String) -> NSImage {
        let pic = image("raw/\(locale)/\(key)")
        precondition(pic.size == NSSize(width: width, height: height))
        return pic
    }
    func detail(_ key: String, _ start: CGFloat, _ end: CGFloat, _ y: CGFloat, _ w: CGFloat = 1152) {
        panel(source(key), crop: NSRect(x: 0, y: start, width: W, height: end - start), x: (W - w) / 2, y: y, w: w)
    }
    let y: CGFloat = flipped ? 2010 : 181
    let hero = index == 0 || index == 7
    let point: CGFloat = en ? (hero ? 173 : 153) : (hero ? 192 : 170)
    let topInk = flipped ? color(0x291B11) : black
    let lowerInk = flipped ? color(0x683B0D) : ochre
    label(
        en ? "Asset Time Machine" : "资产时光机", x: 90, y: 76, size: 38, weight: .semibold, ink: muted,
        tracking: en ? -0.6 : 3)
    label(
        en ? "Sample data" : "示例数据", x: 1230, y: 78, size: 35, weight: .medium, ink: muted, tracking: en ? 0 : 2,
        right: true)
    label(titlesForPage[0], x: 83, y: y, size: point, weight: .bold, ink: topInk, tracking: en ? -5 : -6)
    label(
        titlesForPage[1], x: 83, y: y + point * 1.15, size: point, weight: .bold, ink: lowerInk,
        tracking: en ? -5 : -6)
    switch index {
    case 0, 7:
        let key = index == 0 ? "home" : "privacy"
        panel(
            source(key), crop: NSRect(x: 0, y: 0, width: W, height: H), x: 65, y: 777, w: 1190, radius: 165,
            phone: true)
    case 1:
        detail("records", 195, 735, 735, 1120)
        detail("records", 790, en ? 1975 : 1920, 1240, 1120)
        detail("records", en ? 1980 : 1925, 2430, en ? 2300 : 2260, 1120)
    case 2:
        detail("calendar", 200, 1470, 414, 1196)
    case 3:
        detail("scroll", 893, 1824, 838, 1180)
        detail("scroll", 1840, 2596, 1735, 1180)
    case 4:
        panel(
            source("params"), crop: NSRect(x: 45, y: 1615, width: 1230, height: 699),
            x: 100, y: 702, w: 1120)
        detail("freedom", 1160, 1643, 1384, 1120)
        detail("freedom", 1654, 2599, 1836, 1120)
    case 5:
        detail("gold", 200, 1470, 410, 1196)
    case 6:
        detail("strategy", 365, 863, 803, 1196)
        detail("strategy", 864, 1700, 1320, 1196)
        detail("strategy", 2229, 2443, 2142, 1196)
    default: break
    }
}

for locale in ["zh-Hans", "en-US"] {
    let out = base.appendingPathComponent("posters/\(locale)")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for index in names.indices {
        autoreleasepool {
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = NSSize(width: W, height: H)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current?.imageInterpolation = .high
            paint(index, locale)
            NSGraphicsContext.restoreGraphicsState()
            let url = out.appendingPathComponent(names[index] + ".png")
            // AppKit drawing requires RGBA; App Store uploads require an opaque RGB PNG.
            let rgba = bitmap.bitmapData!
            var rgb = Data(count: width * height * 3)
            rgb.withUnsafeMutableBytes { buffer in
                let target = buffer.bindMemory(to: UInt8.self)
                for y in 0..<height {
                    for x in 0..<width {
                        let source = y * bitmap.bytesPerRow + x * 4
                        let dest = (y * width + x) * 3
                        target[dest] = rgba[source]
                        target[dest + 1] = rgba[source + 1]
                        target[dest + 2] = rgba[source + 2]
                    }
                }
            }
            let opaque = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24,
                bytesPerRow: width * 3, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: [],
                provider: CGDataProvider(data: rgb as CFData)!, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)!
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, opaque, nil)
            precondition(CGImageDestinationFinalize(destination))
            print(url.path)
        }
    }
}

for locale in ["zh-Hans", "en-US"] {
    let iw = 330
    let ih = 717
    let gap = 18
    let w = 4 * iw + 5 * gap
    let h = 2 * ih + 3 * gap
    let sheet = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
        bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
    NSGraphicsContext.current?.imageInterpolation = .high
    color(0xE7E3DC).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    for (i, name) in names.enumerated() {
        let pos = NSRect(x: gap + i % 4 * (iw + gap), y: gap + (1 - i / 4) * (ih + gap), width: iw, height: ih)
        image("posters/\(locale)/\(name)").draw(in: pos)
    }
    NSGraphicsContext.restoreGraphicsState()
    try sheet.representation(using: .jpeg, properties: [.compressionFactor: 0.95])!.write(
        to: base.appendingPathComponent("overview-\(locale).jpg"))
}
