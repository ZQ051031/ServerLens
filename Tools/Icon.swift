import AppKit
import Foundation

// 使用矢量路径绘制各个分辨率，图标随应用一起在本机构建。
func color(_ code: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((code >> 16) & 255) / 255, green: CGFloat((code >> 8) & 255) / 255,
            blue: CGFloat(code & 255) / 255, alpha: alpha)
}
func rect(_ x:CGFloat, _ y:CGFloat, _ width:CGFloat, _ height:CGFloat, _ radius:CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x:x,y:y,width:width,height:height),xRadius:radius,yRadius:radius)
}
func render(_ pixels:Int) -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,
                                 samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                                 bytesPerRow:0,bitsPerPixel:0)!
    let graphics = NSGraphicsContext(bitmapImageRep:image)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let ctx = graphics.cgContext
    ctx.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
    ctx.setShouldAntialias(true)
    let bg = rect(100,104,824,824,191)
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-12),blur:28,color:color(0x111E43,0.3).cgColor)
    color(0x1858D0).setFill(); bg.fill()
    ctx.restoreGState()
    NSGradient(colors:[color(0x4ACBFF),color(0x227CEF),color(0x1947CD)])!.draw(in:bg,angle:-64)
    color(0xFFFFFF,0.33).setStroke(); bg.lineWidth=5; bg.stroke()
    for y:CGFloat in [595,378] {
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-9),blur:15,color:color(0x052E89,0.24).cgColor)
        let rack = rect(239,y,546,158,44)
        NSGradient(starting:color(0xFFFFFF),ending:color(0xC8E7FF))!.draw(in:rack,angle:-90)
        ctx.restoreGState()
        color(0x2967D9).setFill()
        rect(300,y+58,160,41,20).fill()
        for x:CGFloat in [593,675] {
            color(x == 593 ? 0x7FAFEC : 0x1855D3).setFill()
            NSBezierPath(ovalIn:NSRect(x:x,y:y+55,width:48,height:48)).fill()
        }
    }
    let trace = NSBezierPath()
    trace.move(to:NSPoint(x:248,y:254))
    for point in [(362,254),(418,306),(478,203),(556,313),(615,254),(776,254)] {
        trace.line(to:NSPoint(x:point.0,y:point.1))
    }
    color(0x87FFE2).setStroke(); trace.lineJoinStyle = .round; trace.lineCapStyle = .round
    trace.lineWidth = pixels <= 32 ? 45 : 33; trace.stroke()
    graphics.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return image.representation(using:.png,properties:[:])!
}

let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(size * scale).write(to:folder.appendingPathComponent(file))
    }
}
