import SwiftUI
import PDFKit

// An AppKit drag surface keeps hit testing, the page image and the frame in the
// same top-left coordinate system, including on Retina displays.
struct CropSurface:NSViewRepresentable {
    let image:NSImage
    let size:CGSize
    let crop:CGRect
    let update:(CGRect)->Void
    func makeNSView(context:Context)->CropCanvas {CropCanvas()}
    func updateNSView(_ view:CropCanvas,context:Context) {
        view.image = image
        view.pageSize = size
        view.region = crop
        view.update = update
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for:view)
    }
}

final class CropCanvas:NSView {
    override var isFlipped:Bool {true}
    var image:NSImage?
    var pageSize = CGSize(width:1,height:1)
    var region = PageGeometry.full
    var update:((CGRect)->Void)?
    private let ink = NSColor(rgb:0x078875)
    private var startPoint = CGPoint.zero
    private var startBox = CGRect.zero
    private struct Handle:OptionSet {
        var rawValue:Int
        static let left = Handle(rawValue:1)
        static let right = Handle(rawValue:2)
        static let top = Handle(rawValue:4)
        static let bottom = Handle(rawValue:8)
        static let move = Handle(rawValue:16)
        static let draw = Handle(rawValue:32)
    }
    private var drag:Handle = []
    var paper:CGRect {
        let scale = max(0,min((bounds.width-48)/pageSize.width,(bounds.height-40)/pageSize.height))
        let w = pageSize.width*scale, h = pageSize.height*scale
        return CGRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h)
    }
    private var box:CGRect {
        let p = paper
        return CGRect(x:p.minX+region.minX*p.width,y:p.minY+region.minY*p.height,
                      width:region.width*p.width,height:region.height*p.height)
    }
    private func handle(at p:CGPoint)->Handle {
        let b = box
        if b.insetBy(dx:-10,dy:-10).contains(p) {
            var h:Handle = []
            let tx = min(b.width*0.28,9),ty = min(b.height*0.28,9)
            if abs(p.x-b.minX)<tx {h.insert(.left)}
            else if abs(p.x-b.maxX)<tx {h.insert(.right)}
            if abs(p.y-b.minY)<ty {h.insert(.top)}
            else if abs(p.y-b.maxY)<ty {h.insert(.bottom)}
            if !h.isEmpty {return h}
            if b.contains(p),region != PageGeometry.full {return .move}
        }
        return .draw
    }
    override func resetCursorRects() {
        let b = box
        addCursorRect(paper,cursor:.crosshair)
        if region != PageGeometry.full {addCursorRect(b,cursor:.openHand)}
        for x in [b.minX,b.maxX] {
            addCursorRect(CGRect(x:x-8,y:b.minY,width:16,height:b.height),cursor:.resizeLeftRight)
        }
        for y in [b.minY,b.maxY] {
            addCursorRect(CGRect(x:b.minX,y:y-8,width:b.width,height:16),cursor:.resizeUpDown)
            for x in [b.minX,b.maxX] {
                addCursorRect(CGRect(x:x-9,y:y-9,width:18,height:18),cursor:.crosshair)
            }
        }
    }
    override func mouseDown(with event:NSEvent) {
        startPoint = convert(event.locationInWindow,from:nil)
        guard paper.insetBy(dx:-10,dy:-10).contains(startPoint) else {return}
        startBox = region
        drag = event.modifierFlags.contains(.option) ? .draw:handle(at:startPoint)
        if drag == .move {NSCursor.closedHand.set()}
    }
    override func mouseDragged(with event:NSEvent) {
        let p = paper
        guard !drag.isEmpty, p.width > 0,p.height > 0 else {return}
        let point = convert(event.locationInWindow,from:nil)
        let dx = (point.x-startPoint.x)/p.width,dy = (point.y-startPoint.y)/p.height
        let smallestX = min(1,max(1/pageSize.width,8/p.width))
        let smallestY = min(1,max(1/pageSize.height,8/p.height))
        var l = startBox.minX,t = startBox.minY,r = startBox.maxX,b = startBox.maxY
        if drag == .move {
            let x = min(1-r,max(-l,dx)),y = min(1-b,max(-t,dy))
            l += x;r += x;t += y;b += y
        } else if drag == .draw {
            let x = (startPoint.x-p.minX)/p.width,y = (startPoint.y-p.minY)/p.height
            l = max(0,min(x,x+dx));r = min(1,max(x,x+dx))
            t = max(0,min(y,y+dy));b = min(1,max(y,y+dy))
            guard r-l >= smallestX,b-t >= smallestY else {return}
        } else {
            if drag.contains(.left) {l = max(0,min(r-smallestX,l+dx))}
            if drag.contains(.right) {r = min(1,max(l+smallestX,r+dx))}
            if drag.contains(.top) {t = max(0,min(b-smallestY,t+dy))}
            if drag.contains(.bottom) {b = min(1,max(t+smallestY,b+dy))}
        }
        region = CGRect(x:l,y:t,width:r-l,height:b-t)
        needsDisplay = true
        update?(region)
    }
    override func mouseUp(with event:NSEvent) {
        if !drag.isEmpty,convert(event.locationInWindow,from:nil) != startPoint {mouseDragged(with:event)}
        drag = []
        needsDisplay = true
        window?.invalidateCursorRects(for:self)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let image,let ctx = NSGraphicsContext.current?.cgContext else {return}
        let p = paper,b = box
        guard !p.isEmpty else {return}
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-2),blur:6,color:NSColor.black.withAlphaComponent(0.14).cgColor)
        ctx.setFillColor(NSColor.white.cgColor);ctx.fill(p)
        ctx.restoreGState()
        image.draw(in:p,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high.rawValue])
        ctx.addRect(p);ctx.addRect(b)
        ctx.setFillColor(NSColor(rgb:0x092d34).withAlphaComponent(0.48).cgColor)
        ctx.fillPath(using:.evenOdd)
        if !drag.isEmpty {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(0.7)
            for k in [1.0/3.0,2.0/3.0] {
                let x = b.minX+b.width*k,y = b.minY+b.height*k
                ctx.move(to:CGPoint(x:x,y:b.minY));ctx.addLine(to:CGPoint(x:x,y:b.maxY))
                ctx.move(to:CGPoint(x:b.minX,y:y));ctx.addLine(to:CGPoint(x:b.maxX,y:y))
            }
            ctx.strokePath()
        }
        ctx.setStrokeColor(NSColor.white.cgColor);ctx.setLineWidth(3);ctx.stroke(b)
        ctx.setStrokeColor(ink.cgColor);ctx.setLineWidth(1.6);ctx.stroke(b)
        for x in [b.minX,b.midX,b.maxX] {
            for y in [b.minY,b.midY,b.maxY] {
                let centerX = x == b.midX, centerY = y == b.midY
                if centerX && centerY || centerX && b.width<46 || centerY && b.height<46 {continue}
                let w:CGFloat = centerX ? 18:centerY ? 6:9
                let h:CGFloat = centerX ? 6:centerY ? 18:9
                let path = NSBezierPath(roundedRect:CGRect(x:x-w/2,y:y-h/2,width:w,height:h),xRadius:2.5,yRadius:2.5)
                ink.setFill();path.fill();NSColor.white.setStroke();path.lineWidth = 1.25;path.stroke()
            }
        }
    }
}

// Find the bounding box of non-white pixels in the same preview the user sees.
// This is a suggestion only, with a small safety margin and no automatic commit.
enum MarginDetector {
    static func content(in image:NSImage) -> CGRect? {
        guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
        let w = cg.width,h = cg.height
        guard w>8,h>8,w<=4096,h<=4096 else {return nil}
        var pixels = [UInt8](repeating:255,count:w*h*4)
        var rows = [Int](repeating:0,count:h),cols = [Int](repeating:0,count:w)
        let ok = pixels.withUnsafeMutableBytes { data -> Bool in
            guard let ctx = CGContext(data:data.baseAddress,width:w,height:h,bitsPerComponent:8,
                                      bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return false}
            ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
            for y in 0..<h {
                for x in 0..<w {
                    let p = (y*w+x)*4
                    if min(data[p],data[p+1],data[p+2]) < 234 {rows[y]+=1;cols[x]+=1}
                }
            }
            return true
        }
        guard ok,let a = cols.firstIndex(where:{$0>=2}),let b = cols.lastIndex(where:{$0>=2}),
              let c = rows.firstIndex(where:{$0>=2}),let d = rows.lastIndex(where:{$0>=2}) else {return nil}
        let rect = CGRect(x:CGFloat(a)/CGFloat(w),y:CGFloat(c)/CGFloat(h),
                          width:CGFloat(b+1-a)/CGFloat(w),height:CGFloat(d+1-c)/CGFloat(h))
        return rect.insetBy(dx:-0.012,dy:-0.012).intersection(PageGeometry.full)
    }
}
