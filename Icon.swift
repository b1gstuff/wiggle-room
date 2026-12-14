import AppKit

// Package the transparent master in the native 1x and 2x Finder representations.
guard CommandLine.arguments.count == 2,
      let source = NSImage(contentsOfFile: "Resources/WiggleRoom.png"),
      let master = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
      master.width == master.height, master.width >= 1024 else { exit(1) }

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
        // Use the same centered 824 pt tile and shadow at every Finder scale.
        let unit = CGFloat(n) / 1024
        ctx.scaleBy(x:unit, y:unit)
        let tile = CGPath(roundedRect: CGRect(x:100,y:100,width:824,height:824),
                          cornerWidth:216,cornerHeight:216,transform:nil)
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-11*unit),blur:21*unit,
                      color:CGColor(gray:0,alpha:0.32))
        ctx.setFillColor(CGColor(gray:0.2,alpha:1))
        ctx.addPath(tile)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(tile)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(master, in: CGRect(x:100, y:100, width:824, height:824))
        guard let pixelImage = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: pixelImage).representation(using: .png, properties: [:]) else { exit(1) }
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try data.write(to: output.appendingPathComponent(name))
    }
}
