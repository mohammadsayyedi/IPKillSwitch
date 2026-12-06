import AppKit
import CoreGraphics

func renderIcon(pixelSize: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixelSize, height: pixelSize)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    let scale = CGFloat(pixelSize) / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // macOS squircle-like rounded rect (padding ~84px on 1024px canvas)
    let iconRect = CGRect(x: 84, y: 84, width: 856, height: 856)
    let cornerRadius: CGFloat = 192
    let bgPath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18 * scale), blur: 36 * scale, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(bgPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.18, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for gradient background
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.18, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.17, blue: 0.34, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.13, blue: 0.24, alpha: 1.0).cgColor
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 100, y: 940),
        end: CGPoint(x: 924, y: 84),
        options: []
    )

    // Radial glow behind shield
    let glowColors = [
        NSColor(calibratedRed: 0.12, green: 0.78, blue: 0.62, alpha: 0.28).cgColor,
        NSColor(calibratedRed: 0.12, green: 0.78, blue: 0.62, alpha: 0.0).cgColor
    ] as CFArray
    let glowGradient = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: 512, y: 520),
        startRadius: 20,
        endCenter: CGPoint(x: 512, y: 520),
        endRadius: 380,
        options: []
    )

    // Inner border highlight
    ctx.addPath(bgPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
    ctx.setLineWidth(10)
    ctx.strokePath()
    ctx.restoreGState()

    func makeShieldPath(centerX: CGFloat, topY: CGFloat, width: CGFloat, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let halfW = width / 2
        let bottomY = topY - height
        let shoulderY = topY - height * 0.14
        let midY = topY - height * 0.52

        path.move(to: CGPoint(x: centerX, y: topY))
        path.addQuadCurve(
            to: CGPoint(x: centerX + halfW, y: shoulderY),
            control: CGPoint(x: centerX + halfW * 0.58, y: topY - height * 0.02)
        )
        path.addCurve(
            to: CGPoint(x: centerX, y: bottomY),
            control1: CGPoint(x: centerX + halfW, y: midY),
            control2: CGPoint(x: centerX + halfW * 0.45, y: bottomY + height * 0.16)
        )
        path.addCurve(
            to: CGPoint(x: centerX - halfW, y: shoulderY),
            control1: CGPoint(x: centerX - halfW * 0.45, y: bottomY + height * 0.16),
            control2: CGPoint(x: centerX - halfW, y: midY)
        )
        path.addQuadCurve(
            to: CGPoint(x: centerX, y: topY),
            control: CGPoint(x: centerX - halfW * 0.58, y: topY - height * 0.02)
        )
        path.closeSubpath()
        return path
    }

    let shieldPath = makeShieldPath(centerX: 512, topY: 790, width: 470, height: 560)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 28 * scale, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(shieldPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.65, blue: 0.55, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shieldPath)
    ctx.clip()
    let shieldColors = [
        NSColor(calibratedRed: 0.16, green: 0.86, blue: 0.68, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.52, blue: 0.72, alpha: 1.0).cgColor
    ] as CFArray
    let shieldGrad = CGGradient(colorsSpace: colorSpace, colors: shieldColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        shieldGrad,
        start: CGPoint(x: 512, y: 790),
        end: CGPoint(x: 512, y: 230),
        options: []
    )
    ctx.restoreGState()

    let innerShield = makeShieldPath(centerX: 512, topY: 746, width: 396, height: 472)
    ctx.saveGState()
    ctx.addPath(innerShield)
    ctx.setFillColor(NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.20, alpha: 0.92).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Lightning bolt (Kill Switch symbol)
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: 545, y: 695))
    bolt.addLine(to: CGPoint(x: 422, y: 505))
    bolt.addLine(to: CGPoint(x: 508, y: 505))
    bolt.addLine(to: CGPoint(x: 474, y: 330))
    bolt.addLine(to: CGPoint(x: 604, y: 530))
    bolt.addLine(to: CGPoint(x: 518, y: 530))
    bolt.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 24 * scale, color: NSColor(calibratedRed: 1.0, green: 0.30, blue: 0.25, alpha: 0.75).cgColor)
    ctx.addPath(bolt)
    ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.28, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bolt)
    ctx.clip()
    let boltColors = [
        NSColor(calibratedRed: 1.0, green: 0.76, blue: 0.24, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.28, alpha: 1.0).cgColor
    ] as CFArray
    let boltGrad = CGGradient(colorsSpace: colorSpace, colors: boltColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        boltGrad,
        start: CGPoint(x: 512, y: 695),
        end: CGPoint(x: 512, y: 330),
        options: []
    )
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let outIcnsPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"

// Apple ICNS container with native PNG chunks (16px through 1024px Retina)
let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512)
]

var body = Data()
for (ostype, px) in chunks {
    let png = renderIcon(pixelSize: px)
    body.append(contentsOf: ostype.utf8)
    var chunkLen = UInt32(8 + png.count).bigEndian
    body.append(Data(bytes: &chunkLen, count: 4))
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
icns.append(Data(bytes: &totalLen, count: 4))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outIcnsPath))
print("Generated valid AppIcon.icns (\(icns.count) bytes) at \(outIcnsPath)")
