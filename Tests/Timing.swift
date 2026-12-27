#if DEBUG
import Cocoa
import PDFKit

// In-process smoke benchmark. Only test PDFs with the embedded coastal illustration are accepted.
// Poll the application's own rendered window for the orange sun near the top of the first page.
final class Timing {
    let r:Reader
    let directory:URL
    var tick = CFAbsoluteTimeGetCurrent()
    var ready = 0.0
    var sequence:[String] = []
    var test = "launch"
    init(_ r:Reader,directory:String){
        self.r = r;self.directory = URL(fileURLWithPath:directory)
        sequence = Array(repeating:["Long","Illustrated","Coast"],count:4).flatMap{$0}
    }
    func start() {
        setbuf(stdout,nil)
        tick = startedAt
        ready = CFAbsoluteTimeGetCurrent()
        inspect()
    }
    func inspect() {
        guard let window = r.window, let page = r.pdf.page(at:0) else {return}
        let p = r.canvas.convert(r.canvas.convert(NSPoint(x:211,y:544),from:page),to:nil)
        if let img = CGWindowListCreateImage(.null,.optionIncludingWindow,CGWindowID(window.windowNumber),[.boundsIgnoreFraming,.nominalResolution]) {
            let bitmap = NSBitmapImageRep(cgImage:img)
            let x = Int(p.x),y = Int(window.frame.height-p.y)
            if x>0 && x<bitmap.pixelsWide && y>0 && y<bitmap.pixelsHigh,let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),
               color.redComponent>0.87 && color.greenComponent<0.73 && color.blueComponent<0.59 {
                print("TIME",test,r.count,"ready_ms",Int((ready-tick)*1000),"paint_ms",Int((CFAbsoluteTimeGetCurrent()-tick)*1000))
                next();return
            }
        }
        if CFAbsoluteTimeGetCurrent()-tick>5 {print("NO PAINT",test,p);next();return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.02){[self] in inspect()}
    }
    func next(){
        if sequence.isEmpty {exit(0)}
        // Ensure we cannot accidentally measure the previous document with identical art.
        r.canvas.document = nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18) { [self] in
            test = sequence.removeFirst()
            let url = directory.appendingPathComponent(test+".pdf")
            tick = CFAbsoluteTimeGetCurrent()
            r.firstVisible = { [self] in ready = CFAbsoluteTimeGetCurrent();inspect() }
            r.open(url)
        }
    }
}
#endif
