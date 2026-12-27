import Cocoa
import CoreText
import PDFKit
let folder = URL(fileURLWithPath:CommandLine.arguments[1])
let source = CGPDFDocument(folder.appendingPathComponent("Coast.pdf") as CFURL)!
for (name,total,bitmaps) in [("Long",1200,false),("Illustrated",240,true)] {
    var box = CGRect(x:0,y:0,width:612,height:820)
    let c = CGContext(folder.appendingPathComponent(name+".pdf") as CFURL,mediaBox:&box,nil)!
    var state:UInt64 = 1323
    for i in 0..<total {
        autoreleasepool {
            c.beginPDFPage(nil)
            if i < 2 {c.drawPDFPage(source.page(at:i%4+1)!)}
            else {
                for y in 0..<25 {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string:"FOLIO  /  Performance fixture  ·  Page \(i+1) of \(total)  /  Sample paragraph \(y+1)",attributes:[.font:NSFont.systemFont(ofSize:12)]))
                    c.textPosition = CGPoint(x:38,y:770-28*y)
                    CTLineDraw(line,c)
                }
                if bitmaps {
                    let image = CGContext(data:nil,width:280,height:280,bitsPerComponent:8,bytesPerRow:280*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
                    let buf = image.data!.assumingMemoryBound(to:UInt32.self)
                    for j in 0..<(280*280) {
                        state = state &* 6364136223846793005 &+ 1
                        buf[j] = UInt32(state>>32)
                    }
                    c.draw(image.makeImage()!,in:CGRect(x:300,y:100,width:260,height:260))
                }
            }
            c.endPDFPage()
        }
    }
    c.closePDF()
}
