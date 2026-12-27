import Cocoa
import PDFKit

// The illustration is embedded again as a high-resolution bitmap with subtle
// simulated scan noise. Text, annotations and links remain native PDF objects.
enum EditingFixtures {
    static func make(_ sample:URL,_ url:URL) throws {
        guard let source = CGPDFDocument(sample as CFURL) else {throw Problem("Fixture source")}
        var media = CGRect(x:0,y:0,width:612,height:820)
        guard let ctx = CGContext(url as CFURL,mediaBox:&media,nil) else {throw Problem("Fixture output")}
        for i in 0..<4 {
            try autoreleasepool {
                let area = CGRect(x:54,y:i==0 || i==3 ? 369:65,width:504,height:260)
                let width = 2016,height = 1040
                guard let p = source.page(at:i+1),
                      let bitmap = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
                      let pixels = bitmap.data?.assumingMemoryBound(to:UInt8.self) else {throw Problem("Fixture page")}
                bitmap.scaleBy(x:4,y:4)
                bitmap.translateBy(x:-area.minX,y:-area.minY)
                bitmap.drawPDFPage(p)
                var seed = UInt64(i+57)
                for j in stride(from:0,to:4*width*height,by:4) {
                    seed = seed &* 6364136223846793005 &+ 1
                    let noise = Int(seed>>60)-8
                    for channel in 0..<3 {pixels[j+channel] = UInt8(clamping:Int(pixels[j+channel])+noise)}
                }
                ctx.beginPDFPage(nil)
                ctx.drawPDFPage(p)
                ctx.draw(bitmap.makeImage()!,in:area)
                ctx.setURL(URL(string:"https://example.invalid/folio")! as CFURL,for:CGRect(x:54,y:24,width:80,height:16))
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
    }
}
