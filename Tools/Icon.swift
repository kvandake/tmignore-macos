import AppKit

// Resolution-independent artwork in a 1024 pt coordinate space.
func draw(_ c: CGContext, small: Bool) {
    func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
                blue: Double(hex & 255) / 255, alpha: alpha)
    }
    func gradient(_ path: CGPath, _ colors: [Int], _ start: CGPoint, _ end: CGPoint) {
        c.saveGState()
        c.addPath(path)
        c.clip()
        let ramp = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors.map { color($0) } as CFArray, locations: nil)!
        c.drawLinearGradient(ramp, start: start, end: end, options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        c.restoreGState()
    }
    func rounded(_ x: Int,_ y: Int,_ w: Int,_ h: Int,_ r: Int) -> CGPath {
        CGPath(roundedRect: CGRect(x:x,y:y,width:w,height:h), cornerWidth: CGFloat(r), cornerHeight: CGFloat(r), transform: nil)
    }
    let base = rounded(100,100,824,824,190)
    c.saveGState()
    c.setShadow(offset: CGSize(width:0,height:-10), blur: 20, color:color(0x001623,0.34))
    c.addPath(base)
    c.fillPath()
    c.restoreGState()
    gradient(base, [0x127B83,0x083C52,0x061831], CGPoint(x:260,y:930), CGPoint(x:670,y:105))
    c.addPath(base)
    c.setLineWidth(4)
    c.setStrokeColor(color(0xC6FAFF,0.3))
    c.strokePath()
    let center = CGPoint(x:500,y:528)
    let arc = CGMutablePath()
    arc.addArc(center:center, radius:267, startAngle: .pi * 1.28, endAngle: .pi * 0.94, clockwise:false)
    let ring = arc.copy(strokingWithWidth: small ? 86 : 68, lineCap:.round, lineJoin:.round, miterLimit:1)
    gradient(ring,[0xBEFFEC,0x61FFDC,0x0CBFB6],CGPoint(x:450,y:820),CGPoint(x:450,y:220))
    let arrow = CGMutablePath()
    arrow.move(to:CGPoint(x:146,y:632))
    arrow.addLine(to:CGPoint(x:225,y:512))
    arrow.addLine(to:CGPoint(x:340,y:604))
    arrow.closeSubpath()
    c.setLineJoin(.round)
    c.setLineWidth(31)
    c.setFillColor(color(0x71FFDF))
    c.setStrokeColor(color(0x71FFDF))
    c.addPath(arrow)
    c.drawPath(using:.fillStroke)
    c.setStrokeColor(color(0xF5FFFF))
    c.setLineWidth(small ? 66 : 51)
    c.setLineCap(.round)
    c.move(to:CGPoint(x:500,y:691))
    c.addLine(to:center)
    c.addLine(to:CGPoint(x:583,y:469))
    c.strokePath()
    let badge = CGPath(ellipseIn:CGRect(x:573,y:161,width:286,height:286), transform:nil)
    c.addPath(badge)
    c.setLineWidth(32)
    c.setStrokeColor(color(0x092439))
    c.strokePath()
    gradient(badge,[0xFFCE78,0xFF8335],CGPoint(x:690,y:430),CGPoint(x:760,y:171))
    c.setFillColor(color(0x152636))
    c.addPath(rounded(629,278,174,52,26))
    c.fillPath()
}

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory:true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = points * scale
        let context = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        draw(context, small:n<=32)
        let bitmap = NSBitmapImageRep(cgImage:context.makeImage()!)
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name))
    }
}
