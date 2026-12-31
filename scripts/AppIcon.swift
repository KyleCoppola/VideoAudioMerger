import AppKit

// Original artwork, drawn at each native size. The two halves represent the input tracks.
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [red, green, blue, alpha])!
}

func drawIcon(pixels: Int) -> Data {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    ctx.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 188, cornerHeight: 188, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 25 * scale, color: rgb(0.04, 0.03, 0.23, 0.3))
    ctx.addPath(tile)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile)
    ctx.clip()
    let colors = [rgb(0.46, 0.38, 1), rgb(0.23, 0.23, 0.72), rgb(0.06, 0.12, 0.32)]
    ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
                           start: CGPoint(x: 280, y: 935), end: CGPoint(x: 710, y: 120),
                           options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
    ctx.addPath(tile)
    ctx.setLineWidth(9)
    ctx.setStrokeColor(rgb(1, 1, 1, 0.22))
    ctx.strokePath()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 16 * scale, color: rgb(0.04, 0.04, 0.25, 0.28))
    ctx.move(to: CGPoint(x: 265, y: 672))
    ctx.addQuadCurve(to: CGPoint(x: 323, y: 704), control: CGPoint(x: 265, y: 743))
    ctx.addLine(to: CGPoint(x: 544, y: 545))
    ctx.addQuadCurve(to: CGPoint(x: 544, y: 479), control: CGPoint(x: 589, y: 512))
    ctx.addLine(to: CGPoint(x: 323, y: 320))
    ctx.addQuadCurve(to: CGPoint(x: 265, y: 352), control: CGPoint(x: 265, y: 281))
    ctx.closePath()
    ctx.setFillColor(rgb(1, 1, 1))
    ctx.fillPath()
    let heights: [CGFloat] = pixels <= 32 ? [205, 406, 236] : [176, 326, 436, 255, 116]
    let spacing: CGFloat = pixels <= 32 ? 88 : 55
    let width: CGFloat = pixels <= 32 ? 56 : 36
    for (index, height) in heights.enumerated() {
        let x = 706 + (CGFloat(index) - CGFloat(heights.count - 1) / 2) * spacing
        let rect = CGRect(x: x - width / 2, y: 512 - height / 2, width: width, height: height)
        ctx.setFillColor(rgb(0.25, 1, 0.87))
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
        ctx.fillPath()
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for factor in 1...2 {
        let suffix = factor == 2 ? "@2x" : ""
        let name = "icon_\(points)x\(points)\(suffix).png"
        try drawIcon(pixels: points * factor).write(to: destination.appendingPathComponent(name),
                                                   options: .withoutOverwriting)
    }
}

// Include the matching multiresolution Windows icon when an ICO filename is provided.
if CommandLine.arguments.count == 3 {
    let sizes = [16, 32, 48, 64, 128, 256]
    var result = Data([0, 0, 1, 0, UInt8(sizes.count), 0])
    var images = Data()
    for size in sizes {
        let image = drawIcon(pixels: size)
        let side = UInt8(truncatingIfNeeded: size)
        result.append(contentsOf: [side, side, 0, 0, 1, 0, 32, 0])
        for integer in [image.count, 6 + 16 * sizes.count + images.count] {
            var value = UInt32(integer).littleEndian
            withUnsafeBytes(of: &value) { result.append(contentsOf: $0) }
        }
        images.append(image)
    }
    try (result + images).write(to: URL(fileURLWithPath: CommandLine.arguments[2]),
                                options: .withoutOverwriting)
}
