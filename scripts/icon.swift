// swift scripts/icon.swift  •  Deterministic vector artwork for the Dock and header.
import AppKit
import CoreGraphics

let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let output = folder.appendingPathComponent("Resources")
let icons = folder.appendingPathComponent(".build/TeleOS.iconset")
try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func render(side: Int, standalone: Bool, to url: URL) throws {
    let c = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
        space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(side) / 1024
    c.scaleBy(x: scale, y: -scale)
    c.translateBy(x: 0, y: -1024)
    func fill(_ path: CGPath, _ tint: CGColor) {
        c.addPath(path)
        c.setFillColor(tint)
        c.fillPath()
    }
    func gradient(_ path: CGPath, _ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(
            CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!,
            start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    func glow(_ p: CGPoint, _ radius: CGFloat, _ tint: Int, _ alpha: CGFloat) {
        c.drawRadialGradient(
            CGGradient(
                colorsSpace: rgb, colors: [color(tint, alpha), color(tint, 0)] as CFArray,
                locations: nil)!, startCenter: p, startRadius: 0, endCenter: p,
            endRadius: radius, options: [])
    }
    func ellipse(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
    }
    func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        let s = CGMutablePath()
        s.move(to: CGPoint(x: x, y: y - r))
        for i in 0..<4 {
            let theta = CGFloat(i) * .pi / 2 - .pi / 2
            func v(_ angle: CGFloat, _ a: CGFloat) -> CGPoint {
                CGPoint(x: x + r * a * cos(angle), y: y + r * a * sin(angle))
            }
            s.addCurve(to: v(theta + .pi / 2, 1), control1: v(theta, 0.23), control2: v(theta + .pi / 2, 0.23))
        }
        fill(s, color(0xffffff))
    }
    if standalone {
        let square = CGPath(
            roundedRect: CGRect(x: 62, y: 62, width: 900, height: 900),
            cornerWidth: 211, cornerHeight: 211, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 24 * scale, color: color(0x080534, 0.37))
        fill(square, color(0x0b1243))
        c.restoreGState()
        gradient(
            square, [color(0x4636cb), color(0x171c63), color(0x090f40)], CGPoint(x: 750, y: 62),
            CGPoint(x: 300, y: 962))
        c.saveGState()
        c.addPath(square)
        c.clip()
        glow(CGPoint(x: 193, y: 115), 500, 0x38dfff, 0.8)
        glow(CGPoint(x: 875, y: 780), 480, 0xc060ff, 0.88)
        glow(CGPoint(x: 344, y: 960), 420, 0x005dff, 0.92)
        glow(CGPoint(x: 770, y: 193), 320, 0x937bff, 0.7)
        for (x, y, r) in [
            (210, 307, 7), (337, 214, 12), (550, 210, 6), (637, 785, 10), (294, 822, 8), (856, 551, 9),
            (480, 737, 7),
        ] {
            fill(ellipse(CGFloat(x), CGFloat(y), CGFloat(r)), color(0xf1faff, 0.82))
        }
        star(269, 262, 34)
        star(537, 815, 30)
        c.addPath(square)
        c.setStrokeColor(color(0xbbfaff, 0.37))
        c.setLineWidth(12)
        c.strokePath()
        c.restoreGState()
    } else {
        c.translateBy(x: 512, y: 512)
        c.scaleBy(x: 1.31, y: 1.31)
        c.translateBy(x: -512, y: -512)
    }
    c.translateBy(x: 512, y: 512)
    c.rotate(by: -0.17)
    c.translateBy(x: -512, y: -512)
    // Orbit with two tapered ends, passing behind the controller.
    let orbit = CGMutablePath()
    orbit.move(to: CGPoint(x: 229, y: 463))
    orbit.addCurve(
        to: CGPoint(x: 709, y: 300), control1: CGPoint(x: 436, y: 318), control2: CGPoint(x: 622, y: 267))
    orbit.addCurve(
        to: CGPoint(x: 800, y: 373), control1: CGPoint(x: 782, y: 327), control2: CGPoint(x: 800, y: 363))
    orbit.addCurve(
        to: CGPoint(x: 159, y: 656), control1: CGPoint(x: 817, y: 520), control2: CGPoint(x: 132, y: 805))
    orbit.addCurve(
        to: CGPoint(x: 229, y: 463), control1: CGPoint(x: 145, y: 614), control2: CGPoint(x: 187, y: 539))
    orbit.addCurve(
        to: CGPoint(x: 201, y: 622), control1: CGPoint(x: 182, y: 553), control2: CGPoint(x: 159, y: 635))
    orbit.addCurve(
        to: CGPoint(x: 763, y: 381), control1: CGPoint(x: 325, y: 638), control2: CGPoint(x: 723, y: 488))
    orbit.addCurve(
        to: CGPoint(x: 229, y: 463), control1: CGPoint(x: 817, y: 257), control2: CGPoint(x: 479, y: 347))
    gradient(
        orbit, [color(0x6cfaff), color(0x8fe1ff), color(0xcaacff)], CGPoint(x: 180, y: 660), CGPoint(x: 789, y: 320)
    )
    let pad = CGMutablePath()
    pad.move(to: CGPoint(x: 373, y: 349))
    pad.addCurve(to: CGPoint(x: 650, y: 349), control1: CGPoint(x: 475, y: 370), control2: CGPoint(x: 552, y: 373))
    pad.addCurve(to: CGPoint(x: 778, y: 463), control1: CGPoint(x: 713, y: 335), control2: CGPoint(x: 754, y: 386))
    pad.addCurve(to: CGPoint(x: 787, y: 672), control1: CGPoint(x: 805, y: 552), control2: CGPoint(x: 833, y: 647))
    pad.addCurve(to: CGPoint(x: 631, y: 605), control1: CGPoint(x: 735, y: 708), control2: CGPoint(x: 665, y: 609))
    pad.addCurve(to: CGPoint(x: 390, y: 605), control1: CGPoint(x: 574, y: 600), control2: CGPoint(x: 443, y: 600))
    pad.addCurve(to: CGPoint(x: 238, y: 672), control1: CGPoint(x: 350, y: 610), control2: CGPoint(x: 296, y: 704))
    pad.addCurve(to: CGPoint(x: 244, y: 463), control1: CGPoint(x: 192, y: 648), control2: CGPoint(x: 209, y: 567))
    pad.addCurve(to: CGPoint(x: 373, y: 349), control1: CGPoint(x: 265, y: 390), control2: CGPoint(x: 305, y: 334))
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -16 * scale), blur: 26 * scale, color: color(0x0b0639, 0.55))
    fill(pad, color(0x8d9eff))
    c.restoreGState()
    gradient(
        pad, [color(0xffffff), color(0xecf8ff), color(0x95bcff)], CGPoint(x: 506, y: 383), CGPoint(x: 549, y: 712))
    let ink = color(0x202060)
    for rect in [CGRect(x: 344, y: 413, width: 47, height: 139), CGRect(x: 298, y: 459, width: 139, height: 47)] {
        fill(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil), ink)
    }
    fill(ellipse(610, 516, 36), color(0x6555e9))
    fill(ellipse(690, 457, 36), color(0x177ac5))
    if standalone { glow(CGPoint(x: 812, y: 319), 94, 0x81f6ff, 0.79) }
    star(812, 319, standalone ? 83 : 94)
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}
try render(side: 512, standalone: false, to: output.appendingPathComponent("Mark.png"))
for points in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let name = "icon_\(points)x\(points)" + (multiplier == 2 ? "@2x" : "") + ".png"
        try render(side: points * multiplier, standalone: true, to: icons.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", icons.path, "-o", output.appendingPathComponent("TeleOS.icns").path]
try p.run()
p.waitUntilExit()
exit(p.terminationStatus)
