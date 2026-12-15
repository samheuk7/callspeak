import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Usage: swift generate-icon.swift <source-png> <output-1024-png>\n", stderr)
    exit(1)
}

let inputPath = args[1]
let outputPath = args[2]

guard let nsImage = NSImage(contentsOfFile: inputPath),
      let srcCG = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load source PNG: \(inputPath)\n", stderr)
    exit(1)
}

let canvasSize = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

guard let ctx = CGContext(
    data: nil,
    width: canvasSize,
    height: canvasSize,
    bitsPerComponent: 8,
    bytesPerRow: canvasSize * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

ctx.interpolationQuality = .high
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Apple HIG macOS icon grid: 824x824 rounded square centered inside 1024x1024 canvas
let iconInset: CGFloat = 100
let iconRect = CGRect(
    x: iconInset,
    y: iconInset,
    width: CGFloat(canvasSize) - iconInset * 2,
    height: CGFloat(canvasSize) - iconInset * 2
)
let cornerRadius: CGFloat = 185.0
let squirclePath = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)

func cgPath(from bezier: NSBezierPath) -> CGPath {
    let path = CGMutablePath()
    var pts = [NSPoint](repeating: .zero, count: 3)
    for i in 0..<bezier.elementCount {
        switch bezier.element(at: i, associatedPoints: &pts) {
        case .moveTo:
            path.move(to: pts[0])
        case .lineTo:
            path.addLine(to: pts[0])
        case .curveTo, .cubicCurveTo:
            path.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
        case .quadraticCurveTo:
            path.addQuadCurve(to: pts[1], control: pts[0])
        case .closePath:
            path.closeSubpath()
        @unknown default:
            break
        }
    }
    return path
}

let maskPath = cgPath(from: squirclePath)

// 1. Soft macOS Dock drop shadow beneath the squircle
ctx.saveGState()
ctx.setShadow(
    offset: CGSize(width: 0, height: -18),
    blur: 32,
    color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.36])!
)
ctx.addPath(maskPath)
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.07, 0.11, 0.19, 1.0])!)
ctx.fillPath()
ctx.restoreGState()

// 2. Clip to squircle and draw source artwork edge-to-edge inside iconRect
ctx.saveGState()
ctx.addPath(maskPath)
ctx.clip()
ctx.draw(srcCG, in: iconRect)

// 3. Subtle specular border highlight for native macOS polish
ctx.addPath(maskPath)
ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.18])!)
ctx.setLineWidth(4.0)
ctx.strokePath()
ctx.restoreGState()

guard let outCG = ctx.makeImage() else {
    fputs("Failed to finalize output CGImage\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: outCG)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outURL)
print("Generated CallSpeak macOS icon PNG at \(outputPath)")
