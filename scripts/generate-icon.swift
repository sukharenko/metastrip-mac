#!/usr/bin/env swift
import Cocoa
import CoreGraphics

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconSetDir = rootDir.appendingPathComponent("Sources/MetaStrip/Assets.xcassets/AppIcon.appiconset")
let assetsDir = rootDir.appendingPathComponent("Sources/MetaStrip/Assets.xcassets")

try FileManager.default.createDirectory(at: iconSetDir, withIntermediateDirectories: true)

func makeIcon(size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let cs = CGColorSpaceCreateDeviceRGB()

    // macOS icon safe squircle inset (~10% padding around the 1024 canvas for Tahoe/Sequoia HIG)
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let squirclePath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // 1. Subtle ambient drop shadow under the icon squircle
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.045, color: CGColor(colorSpace: cs, components: [0.02, 0.04, 0.12, 0.48])!)
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.06, 0.10, 0.20, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip to squircle for main Liquid Glass body
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Deep luminous midnight-indigo to arctic-teal base gradient
    let bgColors = [
        CGColor(colorSpace: cs, components: [0.06, 0.09, 0.22, 1.0])!,
        CGColor(colorSpace: cs, components: [0.08, 0.17, 0.34, 1.0])!,
        CGColor(colorSpace: cs, components: [0.09, 0.32, 0.48, 1.0])!,
        CGColor(colorSpace: cs, components: [0.16, 0.48, 0.62, 1.0])!
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.38, 0.74, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Soft caustic radial glows (Liquid Glass internal light refraction)
    let glow1 = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(colorSpace: cs, components: [0.35, 0.85, 1.0, 0.42])!,
            CGColor(colorSpace: cs, components: [0.20, 0.60, 0.95, 0.0])!
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        glow1,
        startCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.18, y: cardRect.minY + cardRect.height * 0.20),
        startRadius: 0,
        endCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.18, y: cardRect.minY + cardRect.height * 0.20),
        endRadius: cardRect.width * 0.68,
        options: []
    )

    let glow2 = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(colorSpace: cs, components: [0.98, 0.56, 0.28, 0.30])!,
            CGColor(colorSpace: cs, components: [0.85, 0.30, 0.55, 0.0])!
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        glow2,
        startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.20, y: cardRect.maxY - cardRect.height * 0.22),
        startRadius: 0,
        endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.20, y: cardRect.maxY - cardRect.height * 0.22),
        endRadius: cardRect.width * 0.52,
        options: []
    )

    // 3. Central Translucent Liquid Glass Photo Frame
    let frameW = cardRect.width * 0.68
    let frameH = cardRect.height * 0.58
    let frameRect = CGRect(
        x: cardRect.midX - frameW / 2,
        y: cardRect.midY - frameH / 2,
        width: frameW,
        height: frameH
    )
    let frameRadius = frameW * 0.14
    let framePath = CGPath(roundedRect: frameRect, cornerWidth: frameRadius, cornerHeight: frameRadius, transform: nil)

    // Frame shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.032, color: CGColor(colorSpace: cs, components: [0.01, 0.03, 0.09, 0.45])!)
    ctx.addPath(framePath)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.12])!)
    ctx.fillPath()
    ctx.restoreGState()

    // Frame glass interior
    ctx.saveGState()
    ctx.addPath(framePath)
    ctx.clip()

    let glassFill = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.28])!,
            CGColor(colorSpace: cs, components: [0.85, 0.95, 1.0, 0.10])!,
            CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.22])!
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        glassFill,
        start: CGPoint(x: frameRect.minX, y: frameRect.maxY),
        end: CGPoint(x: frameRect.maxX, y: frameRect.minY),
        options: []
    )

    // Minimal geometric photo silhouette (mountain peaks + sun) softly embedded in glass
    let mountainPath = CGMutablePath()
    mountainPath.move(to: CGPoint(x: frameRect.minX - s * 0.02, y: frameRect.minY))
    mountainPath.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.34, y: frameRect.minY + frameH * 0.44))
    mountainPath.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.54, y: frameRect.minY + frameH * 0.24))
    mountainPath.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.74, y: frameRect.minY + frameH * 0.52))
    mountainPath.addLine(to: CGPoint(x: frameRect.maxX + s * 0.02, y: frameRect.minY))
    mountainPath.closeSubpath()

    let mountainGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(colorSpace: cs, components: [0.75, 0.96, 1.0, 0.34])!,
            CGColor(colorSpace: cs, components: [0.40, 0.80, 0.98, 0.10])!
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.saveGState()
    ctx.addPath(mountainPath)
    ctx.clip()
    ctx.drawLinearGradient(
        mountainGrad,
        start: CGPoint(x: frameRect.midX, y: frameRect.minY + frameH * 0.55),
        end: CGPoint(x: frameRect.midX, y: frameRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Upper-left half clip (BEFORE the diagonal wipe): glowing amber/coral metadata pills
    let leftHalf = CGMutablePath()
    leftHalf.move(to: CGPoint(x: frameRect.minX, y: frameRect.maxY))
    leftHalf.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.76, y: frameRect.maxY))
    leftHalf.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.24, y: frameRect.minY))
    leftHalf.addLine(to: CGPoint(x: frameRect.minX, y: frameRect.minY))
    leftHalf.closeSubpath()

    ctx.saveGState()
    ctx.addPath(leftHalf)
    ctx.clip()

    // Subtle frosted tint on the "uncleaned" side
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.05, 0.06, 0.14, 0.32])!)
    ctx.fill(frameRect)

    // Metadata tag bars (EXIF / GPS / AI rows)
    let pillSpecs: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
        (0.11, 0.72, 0.34, CGColor(colorSpace: cs, components: [1.0, 0.68, 0.28, 0.92])!), // AI amber
        (0.11, 0.56, 0.26, CGColor(colorSpace: cs, components: [1.0, 0.42, 0.46, 0.88])!), // GPS coral
        (0.11, 0.40, 0.22, CGColor(colorSpace: cs, components: [0.82, 0.88, 1.0, 0.62])!), // EXIF line
        (0.11, 0.25, 0.16, CGColor(colorSpace: cs, components: [0.82, 0.88, 1.0, 0.42])!)  // EXIF line 2
    ]
    let pillH = frameH * 0.095
    for (rx, ry, rw, col) in pillSpecs {
        let pRect = CGRect(
            x: frameRect.minX + frameW * rx,
            y: frameRect.minY + frameH * ry,
            width: frameW * rw,
            height: pillH
        )
        let pPath = CGPath(roundedRect: pRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.addPath(pPath)
        ctx.setFillColor(col)
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Lower-right half clip (AFTER the diagonal wipe): pristine luminous cyan-glass sheen + clean sparkle
    let rightHalf = CGMutablePath()
    rightHalf.move(to: CGPoint(x: frameRect.minX + frameW * 0.76, y: frameRect.maxY))
    rightHalf.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.maxY))
    rightHalf.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.minY))
    rightHalf.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.24, y: frameRect.minY))
    rightHalf.closeSubpath()

    ctx.saveGState()
    ctx.addPath(rightHalf)
    ctx.clip()

    let cleanGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(colorSpace: cs, components: [0.55, 0.96, 1.0, 0.22])!,
            CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.04])!
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        cleanGlow,
        start: CGPoint(x: frameRect.maxX, y: frameRect.maxY),
        end: CGPoint(x: frameRect.midX, y: frameRect.minY),
        options: []
    )

    // Crisp 4-point clean specular star on the cleaned side
    let starCenter = CGPoint(x: frameRect.minX + frameW * 0.76, y: frameRect.minY + frameH * 0.66)
    let starR = frameW * 0.095
    let starInner = starR * 0.24
    let starPath = CGMutablePath()
    starPath.move(to: CGPoint(x: starCenter.x, y: starCenter.y + starR))
    starPath.addQuadCurve(to: CGPoint(x: starCenter.x + starR, y: starCenter.y), control: CGPoint(x: starCenter.x + starInner, y: starCenter.y + starInner))
    starPath.addQuadCurve(to: CGPoint(x: starCenter.x, y: starCenter.y - starR), control: CGPoint(x: starCenter.x + starInner, y: starCenter.y - starInner))
    starPath.addQuadCurve(to: CGPoint(x: starCenter.x - starR, y: starCenter.y), control: CGPoint(x: starCenter.x - starInner, y: starCenter.y - starInner))
    starPath.addQuadCurve(to: CGPoint(x: starCenter.x, y: starCenter.y + starR), control: CGPoint(x: starCenter.x - starInner, y: starCenter.y + starInner))
    starPath.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.025, color: CGColor(colorSpace: cs, components: [0.65, 0.98, 1.0, 0.95])!)
    ctx.addPath(starPath)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.95, 1.0, 1.0, 0.96])!)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState() // end rightHalf
    ctx.restoreGState() // end framePath clip

    // Specular glass border around photo frame
    ctx.saveGState()
    ctx.addPath(framePath)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.55])!)
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Diagonal Liquid Glass Wiper Beam sweeping across the frame
    let pTop = CGPoint(x: frameRect.minX + frameW * 0.82, y: frameRect.maxY + frameH * 0.14)
    let pBot = CGPoint(x: frameRect.minX + frameW * 0.18, y: frameRect.minY - frameH * 0.14)

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.032, color: CGColor(colorSpace: cs, components: [0.55, 0.95, 1.0, 0.85])!)
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.5, s * 0.024))
    ctx.move(to: pTop)
    ctx.addLine(to: pBot)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [0.92, 0.99, 1.0, 0.94])!)
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp white inner core of the wiper beam
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.0, s * 0.009))
    ctx.move(to: pTop)
    ctx.addLine(to: pBot)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 1.0])!)
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Top specular glass crescent reflection across the whole squircle (Liquid Glass finish)
    let highlightRect = CGRect(
        x: cardRect.minX - cardRect.width * 0.15,
        y: cardRect.midY + cardRect.height * 0.08,
        width: cardRect.width * 1.3,
        height: cardRect.height * 0.65
    )
    let highlightGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.24])!,
            CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.0])!
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.saveGState()
    ctx.addEllipse(in: highlightRect)
    ctx.clip()
    ctx.drawLinearGradient(
        highlightGrad,
        start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.midX, y: cardRect.midY),
        options: []
    )
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    // 6. Outer Liquid Glass rim stroke on the squircle
    ctx.saveGState()
    let rimRect = cardRect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004))
    let rimPath = CGPath(roundedRect: rimRect, cornerWidth: cornerRadius - s * 0.004, cornerHeight: cornerRadius - s * 0.004, transform: nil)
    ctx.addPath(rimPath)
    ctx.setLineWidth(max(1.0, s * 0.009))
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.36])!)
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(name: String, px: Int, pt: String, scale: String)] = [
    ("icon_16x16.png", 16, "16x16", "1x"),
    ("icon_16x16@2x.png", 32, "16x16", "2x"),
    ("icon_32x32.png", 32, "32x32", "1x"),
    ("icon_32x32@2x.png", 64, "32x32", "2x"),
    ("icon_128x128.png", 128, "128x128", "1x"),
    ("icon_128x128@2x.png", 256, "128x128", "2x"),
    ("icon_256x256.png", 256, "256x256", "1x"),
    ("icon_256x256@2x.png", 512, "256x256", "2x"),
    ("icon_512x512.png", 512, "512x512", "1x"),
    ("icon_512x512@2x.png", 1024, "512x512", "2x")
]

for item in sizes {
    let rep = makeIcon(size: item.px)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: iconSetDir.appendingPathComponent(item.name))
}

let contentsJSON: [String: Any] = [
    "images": sizes.map { item in
        [
            "filename": item.name,
            "idiom": "mac",
            "scale": item.scale,
            "size": item.pt
        ]
    },
    "info": [
        "author": "xcode",
        "version": 1
    ]
]
let jsonData = try JSONSerialization.data(withJSONObject: contentsJSON, options: [.prettyPrinted, .sortedKeys])
try jsonData.write(to: iconSetDir.appendingPathComponent("Contents.json"))

let rootContents: [String: Any] = [
    "info": [
        "author": "xcode",
        "version": 1
    ]
]
let rootJsonData = try JSONSerialization.data(withJSONObject: rootContents, options: [.prettyPrinted, .sortedKeys])
try rootJsonData.write(to: assetsDir.appendingPathComponent("Contents.json"))

print("Generated AppIcon.appiconset successfully.")
