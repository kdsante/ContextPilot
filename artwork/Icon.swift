// Original vector artwork. Run with the path of an empty .iconset directory.
import CoreGraphics
import Foundation
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ value: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let c = [16, 8, 0].map { CGFloat((value >> $0) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: c + [alpha])!
}

func draw(_ pixels: Int) -> CGImage {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                      bytesPerRow: 0, space: rgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    c.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 95, y: 95, width: 834, height: 834),
                      cornerWidth: 194, cornerHeight: 194, transform: nil)
    let small = pixels <= 32
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -13*scale), blur: 22*scale, color: color(0x152d58,0.36))
    c.addPath(tile)
    c.setFillColor(color(0x203e6e))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tile)
    c.clip()
    let ink = CGGradient(colorsSpace: rgb, colors: [color(0x466aab), color(0x294d86), color(0x182f56)] as CFArray,
                         locations: [0, 0.45, 1])!
    c.drawLinearGradient(ink, start: CGPoint(x: 360, y: 928), end: CGPoint(x: 650, y: 95), options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    c.setLineWidth(9)
    c.setStrokeColor(color(0xffffff,0.19))
    c.addPath(tile)
    c.strokePath()
    c.restoreGState()

    // One continuous outline conveys a conversation and a context gauge.
    let bubble = CGMutablePath()
    bubble.move(to: CGPoint(x: 414, y: 315))
    bubble.addLine(to: CGPoint(x: 340, y: 253))
    bubble.addQuadCurve(to: CGPoint(x: 322, y: 263), control: CGPoint(x: 322, y: 240))
    bubble.addLine(to: CGPoint(x: 322, y: 333))
    bubble.addCurve(to: CGPoint(x: 231, y: 493), control1: CGPoint(x: 258, y: 364), control2: CGPoint(x: 231, y: 425))
    bubble.addLine(to: CGPoint(x: 231, y: 538))
    bubble.addCurve(to: CGPoint(x: 512, y: 778), control1: CGPoint(x: 231, y: 683), control2: CGPoint(x: 339, y: 778))
    bubble.addCurve(to: CGPoint(x: 793, y: 538), control1: CGPoint(x: 685, y: 778), control2: CGPoint(x: 793, y: 683))
    bubble.addLine(to: CGPoint(x: 793, y: 493))
    bubble.addCurve(to: CGPoint(x: 607, y: 315), control1: CGPoint(x: 793, y: 385), control2: CGPoint(x: 709, y: 315))
    bubble.closeSubpath()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -9*scale), blur: 20*scale, color: color(0x0b2048,0.45))
    c.setFillColor(color(0xf7fbff))
    c.addPath(bubble)
    c.fillPath()
    c.restoreGState()
    let pivot=CGPoint(x:512,y:476)
    func arc(_ a:CGFloat, _ b:CGFloat, _ paint:UInt32) {
        c.setStrokeColor(color(paint))
        c.setLineWidth(small ? 74:58)
        c.setLineCap(.round)
        c.addArc(center:pivot, radius:171, startAngle:a * .pi, endAngle:b * .pi, clockwise:true)
        c.strokePath()
    }
    arc(1, 0.43, 0x345b9a)
    arc(0.25, 0, 0xf0ab22)
    c.saveGState()
    c.translateBy(x: pivot.x, y: pivot.y)
    c.rotate(by: 0.33 * .pi)
    c.setFillColor(color(0x183355))
    c.move(to:CGPoint(x:0,y:-41))
    c.addLine(to:CGPoint(x:190,y:-10))
    c.addQuadCurve(to:CGPoint(x:190,y:10),control:CGPoint(x:216,y:0))
    c.addLine(to:CGPoint(x:0,y:41))
    c.fillPath()
    c.fillEllipse(in:CGRect(x:-48,y:-48,width:96,height:96))
    c.restoreGState()
    return c.makeImage()!
}

guard CommandLine.arguments.count == 2 else { exit(64) }
let output = URL(fileURLWithPath:CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for multiplier in [1,2] {
        let name = "icon_\(size)x\(size)" + (multiplier == 2 ? "@2x":"") + ".png"
        let url = output.appendingPathComponent(name)
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { exit(1) }
        CGImageDestinationAddImage(dst,draw(size * multiplier),nil)
        if !CGImageDestinationFinalize(dst) { exit(1) }
    }
}
