import Cocoa
@main struct Icon {
    static func main() throws {
        let dir = URL(fileURLWithPath:CommandLine.arguments[1])
        for n in [16,32,128,256,512] {
            for factor in [1,2] {
                let pixels = n*factor
                let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                let icon = radioArt(CGFloat(pixels),hue:0.59)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
                let inset = CGFloat(pixels)*0.09
                icon.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels).insetBy(dx:inset,dy:inset))
                NSGraphicsContext.restoreGraphicsState()
                let suffix = factor == 1 ? "" : "@2x"
                try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("icon_\(n)x\(n)\(suffix).png"))
            }
        }
    }
}
