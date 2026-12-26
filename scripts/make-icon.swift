import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func makeIcon(size: Int) -> CGImage {
    let space = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
    }
    func fillEllipse(_ rect: CGRect, _ hex: UInt32, _ alpha: CGFloat = 1) {
        ctx.setFillColor(color(hex, alpha))
        ctx.fillEllipse(in: rect)
    }

    // Rounded-square tile on the transparent 1024 canvas.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 184, cornerHeight: 184, transform: nil)
    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()

    // Midnight indigo to violet background.
    ctx.drawLinearGradient(gradient([color(0x11173F), color(0x2C2468), color(0x4B2E96)], [0, 0.55, 1]),
                           start: CGPoint(x: 160, y: 120), end: CGPoint(x: 880, y: 930), options: [])

    // Warm glow behind the cup.
    ctx.drawRadialGradient(gradient([color(0xFFB25C, 0.55), color(0xFFB25C, 0.0)], [0, 1]),
                           startCenter: CGPoint(x: 512, y: 600), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 600), endRadius: 360, options: [])

    // Soft light from the top-left.
    ctx.drawRadialGradient(gradient([color(0xFFFFFF, 0.12), color(0xFFFFFF, 0.0)], [0, 1]),
                           startCenter: CGPoint(x: 240, y: 190), startRadius: 0,
                           endCenter: CGPoint(x: 240, y: 190), endRadius: 330, options: [])

    // A couple of faint stars.
    fillEllipse(CGRect(x: 282, y: 250, width: 9, height: 9), 0xFFF2D0, 0.45)
    fillEllipse(CGRect(x: 350, y: 190, width: 5, height: 5), 0xFFF2D0, 0.35)
    fillEllipse(CGRect(x: 245, y: 390, width: 5, height: 5), 0xFFF2D0, 0.3)

    // Crescent moon, cut from cream with an even-odd fill.
    let moon = CGMutablePath()
    moon.addEllipse(in: CGRect(x: 586, y: 258, width: 164, height: 164))
    moon.addEllipse(in: CGRect(x: 622, y: 236, width: 142, height: 142))
    ctx.addPath(moon)
    ctx.setFillColor(color(0xFFF0C8))
    ctx.fillPath(using: .evenOdd)

    // Steam curling up toward the moon.
    let steam = CGMutablePath()
    steam.move(to: CGPoint(x: 458, y: 520))
    steam.addCurve(to: CGPoint(x: 455, y: 380), control1: CGPoint(x: 416, y: 470), control2: CGPoint(x: 494, y: 435))
    steam.addCurve(to: CGPoint(x: 478, y: 300), control1: CGPoint(x: 432, y: 345), control2: CGPoint(x: 452, y: 318))
    steam.move(to: CGPoint(x: 548, y: 520))
    steam.addCurve(to: CGPoint(x: 552, y: 372), control1: CGPoint(x: 588, y: 468), control2: CGPoint(x: 514, y: 430))
    steam.addCurve(to: CGPoint(x: 526, y: 288), control1: CGPoint(x: 574, y: 337), control2: CGPoint(x: 552, y: 304))
    ctx.addPath(steam)
    ctx.setStrokeColor(color(0xFFF4E0, 0.16))
    ctx.setLineWidth(42)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.addPath(steam)
    ctx.setStrokeColor(color(0xFFF4E0, 0.92))
    ctx.setLineWidth(19)
    ctx.strokePath()

    // Saucer shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: color(0x0A0826, 0.55))
    fillEllipse(CGRect(x: 290, y: 724, width: 444, height: 68), 0xDCD5F4)
    ctx.restoreGState()

    // Saucer.
    ctx.saveGState()
    let saucer = CGPath(ellipseIn: CGRect(x: 290, y: 724, width: 444, height: 68), transform: nil)
    ctx.addPath(saucer)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0xFFFFFF), color(0xD9D2F2)], [0, 1]),
                           start: CGPoint(x: 512, y: 724), end: CGPoint(x: 512, y: 792), options: [])
    ctx.restoreGState()

    // Handle behind the cup body.
    let handle = CGMutablePath()
    handle.addEllipse(in: CGRect(x: 588, y: 575, width: 124, height: 132))
    handle.addEllipse(in: CGRect(x: 618, y: 605, width: 64, height: 72))
    ctx.addPath(handle)
    ctx.setFillColor(color(0xF4F1FF))
    ctx.fillPath(using: .evenOdd)

    // Cup body.
    let body = CGMutablePath()
    body.move(to: CGPoint(x: 382, y: 540))
    body.addLine(to: CGPoint(x: 398, y: 680))
    body.addCurve(to: CGPoint(x: 452, y: 728), control1: CGPoint(x: 402, y: 708), control2: CGPoint(x: 422, y: 728))
    body.addLine(to: CGPoint(x: 572, y: 728))
    body.addCurve(to: CGPoint(x: 626, y: 680), control1: CGPoint(x: 602, y: 728), control2: CGPoint(x: 622, y: 708))
    body.addLine(to: CGPoint(x: 642, y: 540))
    body.closeSubpath()
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0xFFFFFF), color(0xE6E0F8)], [0, 1]),
                           start: CGPoint(x: 382, y: 620), end: CGPoint(x: 642, y: 640), options: [])
    ctx.restoreGState()

    // Rim and coffee.
    fillEllipse(CGRect(x: 382, y: 516, width: 260, height: 52), 0xFFFFFF)
    ctx.saveGState()
    let coffee = CGPath(ellipseIn: CGRect(x: 408, y: 527, width: 208, height: 27), transform: nil)
    ctx.addPath(coffee)
    ctx.clip()
    ctx.drawLinearGradient(gradient([color(0x6A3E2C), color(0x2E1B1F)], [0, 1]),
                           start: CGPoint(x: 512, y: 527), end: CGPoint(x: 512, y: 554), options: [])
    ctx.restoreGState()

    // Soft bottom shading and rim light on the tile.
    ctx.drawLinearGradient(gradient([color(0x080620, 0.0), color(0x080620, 0.22)], [0, 1]),
                           start: CGPoint(x: 512, y: 640), end: CGPoint(x: 512, y: 924), options: [])
    ctx.addPath(tile)
    ctx.setStrokeColor(color(0xFFFFFF, 0.14))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

let args = CommandLine.arguments
guard args.count == 3, let size = Int(args[2]), size > 0 else {
    fputs("Usage: make-icon.swift <output.png> <size>\n", stderr)
    exit(2)
}
let url = URL(fileURLWithPath: args[1])
let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, makeIcon(size: size), nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
