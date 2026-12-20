import AppKit

let resources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let set = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func graphic(_ side: Int, tile: Bool, to url: URL) throws {
    let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
    c.translateBy(x: 512, y: 512)
    func circle(_ radius: CGFloat) -> CGRect {
        CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
    }
    func gradient(_ stops: [Int]) -> CGGradient {
        CGGradient(colorsSpace: rgb, colors: stops.map { color($0) } as CFArray, locations: nil)!
    }
    func metal(_ r: CGFloat, _ stops: [Int], path: CGPath? = nil) {
        c.saveGState()
        c.addPath(path ?? CGPath(ellipseIn: circle(r), transform: nil))
        c.clip()
        c.drawLinearGradient(gradient(stops), start: CGPoint(x: -0.25 * r, y: r),
                             end: CGPoint(x: 0.25 * r, y: -r), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    func disk(_ radius: CGFloat, _ fill: Int) {
        c.setFillColor(color(fill))
        c.fillEllipse(in: circle(radius))
    }
    if tile {
        let tile = CGPath(roundedRect: circle(412), cornerWidth: 188, cornerHeight: 188, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: color(0x000000, alpha: 0.35))
        c.addPath(tile)
        c.fillPath()
        c.restoreGState()
        metal(412, [0x8c88a6, 0x454056, 0x171420], path: tile)
        metal(406, [0x504d67, 0x252336, 0x100e1e], path: CGPath(roundedRect: circle(406), cornerWidth: 182, cornerHeight: 182, transform: nil))
    } else { c.scaleBy(x: 1.48, y: 1.48) }
    c.saveGState()
    if tile { c.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x000000, alpha: 0.7)) }
    disk(337, 0x050a11)
    c.restoreGState()
    metal(333, [0xe8f4fc, 0x455665, 0x1a232f, 0x9ca9b0])
    metal(326, [0x233440, 0x070b15, 0x384453])
    disk(309, 0x0c131d)
    c.saveGState()
    for i in 0..<120 {
        c.setFillColor(color(0xb9cdd7, alpha: i % 5 == 0 ? 0.52 : 0.31))
        c.fill(CGRect(x: -1.5, y: 280, width: 3, height: i % 5 == 0 ? 19 : 10))
        c.rotate(by: .pi / 60)
    }
    c.restoreGState()
    metal(269, [0x030916, 0x405159, 0x98b1c2])
    disk(262, 0x020914)
    let tones = [0xe3ccff, 0xc39aff, 0x9b75ff, 0x6965fa, 0x587bea, 0x769fff, 0xb5b0ff]
    let step = 2 * CGFloat.pi / CGFloat(tones.count)
    for (i, tone) in tones.enumerated() {
        c.saveGState()
        c.rotate(by: step * CGFloat(i))
        c.move(to: CGPoint(x: 248, y: 0))
        c.addArc(center: .zero, radius: 248, startAngle: 0, endAngle: step, clockwise: false)
        c.addLine(to: CGPoint(x: 112 * cos(step * 2), y: 112 * sin(step * 2)))
        c.addLine(to: CGPoint(x: 112 * cos(step), y: 112 * sin(step)))
        c.closePath()
        let path = c.path!
        c.clip()
        c.drawLinearGradient(gradient([tone, 0x271951]), start: CGPoint(x: 163, y: 170),
                             end: CGPoint(x: 150, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.addPath(path)
        c.setStrokeColor(color(0x020f1b, alpha: 0.7))
        c.setLineWidth(4)
        c.strokePath()
        c.restoreGState()
    }
    c.drawRadialGradient(gradient([0x08061c, 0x121031, 0x42347e, 0x0d0a21]),
                         startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 95, options: [])
    c.setFillColor(color(0xf1eaff, alpha: 0.8))
    c.fillEllipse(in: CGRect(x: -61, y: 29, width: 31, height: 31))
    c.setFillColor(color(0xffffff, alpha: 0.6))
    c.fillEllipse(in: CGRect(x: -22, y: 19, width: 12, height: 12))
    let image = NSBitmapImageRep(cgImage: c.makeImage()!)
    try image.representation(using: .png, properties: [:])!.write(to: url)
}

try graphic(384, tile: false, to: resources.appendingPathComponent("Lens.png"))
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        try graphic(size * scale, tile: true, to: set.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
