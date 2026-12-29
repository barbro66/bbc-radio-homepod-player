import Cocoa

// Original vector artwork, drawn at the destination resolution.
func radioArt(_ size: CGFloat, hue: CGFloat, badge: String = "") -> NSImage {
    let image = NSImage(size:NSSize(width:size,height:size))
    image.lockFocus()
    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.scale(by:size/100)
    transform.concat()
    let bounds = NSRect(x:0,y:0,width:100,height:100)
    let tile = NSBezierPath(roundedRect:bounds,xRadius:23,yRadius:23)
    tile.addClip()
    NSGradient(starting:NSColor(srgbRed:0.06,green:0.1,blue:0.24,alpha:1),
               ending:NSColor(calibratedHue:hue,saturation:0.91,brightness:0.85,alpha:1))!.draw(in:bounds,angle:55)
    for i in 0..<4 {
        let r = CGFloat(11+i*12)
        let ring = NSBezierPath(ovalIn:NSRect(x:89-r,y:88-r,width:2*r,height:2*r))
        NSColor.white.withAlphaComponent(0.16).setStroke()
        ring.lineWidth = 2
        ring.stroke()
    }
    NSColor.white.setFill()
    if badge.isEmpty {
        for (i,h) in [12,30,50,24,66,42,18].enumerated() {
            let frame = NSRect(x:17+i*10,y:50-h/2,width:6,height:h)
            NSBezierPath(roundedRect:frame,xRadius:3,yRadius:3).fill()
        }
    } else {
        let font = NSFont.systemFont(ofSize:badge.count < 2 ? 67 : (badge.count < 3 ? 46 : 31),weight:.black)
        let attrs:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:NSColor.white]
        let extent = (badge as NSString).size(withAttributes:attrs)
        (badge as NSString).draw(at:NSPoint(x:(100-extent.width)/2,y:(100-extent.height)/2),withAttributes:attrs)
    }
    NSGraphicsContext.restoreGraphicsState()
    image.unlockFocus()
    return image
}
