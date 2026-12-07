import AppKit
import Foundation

// 生成一个简单的 App 图标（渐变圆角方块 + 盾牌），输出 .icns
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let sizes = [16, 32, 64, 128, 256, 512, 1024]

func render(_ size: Int) -> Data? {
    let dimension = CGFloat(size)
    let image = NSImage(size: NSSize(width: dimension, height: dimension))
    image.lockFocus()
    guard let context = NSGraphicsContext.current?.cgContext else { image.unlockFocus(); return nil }

    let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
    let inset = dimension * 0.06
    let body = rect.insetBy(dx: inset, dy: inset)
    let radius = dimension * 0.22
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.addPath(path)
    context.clip()
    let colors = [NSColor(calibratedRed: 0.10, green: 0.55, blue: 0.95, alpha: 1).cgColor,
                  NSColor(calibratedRed: 0.05, green: 0.25, blue: 0.65, alpha: 1).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                              locations: [0, 1])!
    context.drawLinearGradient(gradient,
                               start: CGPoint(x: body.minX, y: body.maxY),
                               end: CGPoint(x: body.maxX, y: body.minY),
                               options: [])
    context.restoreGState()

    let symbolConfig = NSImage.SymbolConfiguration(pointSize: dimension * 0.5, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig) {
        let symbolSize = symbol.size
        let scale = min(dimension * 0.62 / symbolSize.width, dimension * 0.62 / symbolSize.height)
        let target = NSSize(width: symbolSize.width * scale, height: symbolSize.height * scale)
        let origin = NSPoint(x: (dimension - target.width) / 2, y: (dimension - target.height) / 2)
        symbol.draw(in: NSRect(origin: origin, size: target))
    }

    image.unlockFocus()
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
    return rep.representation(using: .png, properties: [:])
}

let fileManager = FileManager.default
let iconset = fileManager.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? fileManager.removeItem(at: iconset)
try? fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)

for size in sizes {
    guard let data = render(size) else { continue }
    if size <= 512 {
        try? data.write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    }
    if size >= 32 {
        let half = size / 2
        try? data.write(to: iconset.appendingPathComponent("icon_\(half)x\(half)@2x.png"))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", outputPath]
try? iconutil.run()
iconutil.waitUntilExit()
try? fileManager.removeItem(at: iconset)
exit(iconutil.terminationStatus)
