import Cocoa
import PDFKit

@main struct TransformTests {
    static func check(_ condition:Bool,_ message:String) throws {
        guard condition else {throw Problem("FAIL "+message)}
        print("OK",message)
    }
    static func close(_ a:CGRect,_ b:CGRect) -> Bool {
        abs(a.minX-b.minX)<0.0004 && abs(a.minY-b.minY)<0.0004 &&
        abs(a.width-b.width)<0.0004 && abs(a.height-b.height)<0.0004
    }
    static func main() throws {
        let sample = URL(fileURLWithPath:CommandLine.arguments[1])
        let fm = FileManager.default
        let folder = URL(fileURLWithPath:CommandLine.arguments[2]).appendingPathComponent("transform-\(UUID().uuidString)")
        try fm.createDirectory(at:folder,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:folder)}
        try crops(sample,folder)
        try compression(sample,folder)
    }
    static func crops(_ sample:URL,_ folder:URL) throws {
        let d = PDFDocument(url:sample)!,v = Volume(d),p = d.page(at:0)!
        let before = p.visibleText
        let title = d.findString("潮汐之间",withOptions:[])[0]
        let all = p.selection(for:p.bounds(for:.mediaBox))!
        let strip = CGRect(x:0,y:0.76,width:1,height:0.24)
        try v.commit(v.cropping([0],to:strip,current:0))
        try check(!p.visibleText.contains("潮汐之间") && p.visibleText.contains("海岸笔记") && !title.insideCrop,"Page text and search respect changed crop after text extraction")
        try check(title.clipped(to:d) == nil && all.clipped(to:d)?.string?.normalizedText == p.visibleText,"Clip cached selections and hide excluded characters")
        let sliced = CGRect(x:0.19,y:0.09,width:0.10,height:0.12)
        try v.commit(v.cropping([0],to:sliced,current:0))
        let fragment = title.clipped(to:d)?.string ?? ""
        try check(fragment.contains("汐") && !fragment.contains("潮") && !fragment.contains("间"),"Clip through the middle of a text line")
        v.undo()
        let saved = folder.appendingPathComponent("crop.pdf")
        try v.write(to:saved)
        v.undo()
        try check(!v.dirty && p.visibleText == before && title.insideCrop,"Undo restores text")
        v.redo()
        try check(v.dirty && close(PageGeometry(p)!.visible,strip),"Redo crop")
        let reopened = PDFDocument(url:saved)!,book = Volume(reopened),page = reopened.page(at:0)!
        try check(close(PageGeometry(page)!.visible,strip) && page.visibleText == p.visibleText,"Reopen crop, preserve visible text")
        try book.commit(book.cropping([0],to:PageGeometry.full,current:0))
        try check(page.visibleText == before && reopened.findString("潮汐之间",withOptions:[]).count==1,"Restoring a previously saved crop restores full selection and search")
        try book.write(to:saved,expected:FileRevision(saved))
        try check(PDFDocument(url:saved)!.page(at:0)!.visibleText == before,"Restore and save in place")
        for r in [CGRect(x:0,y:0,width:0,height:1),CGRect(x:0.2,y:0,width:1,height:1),
                  CGRect(x:0.9,y:0,width:-0.1,height:1),CGRect(x:0,y:0,width:0.0001,height:0.0001)] {
            try check((try? book.cropping([0],to:r,current:0)) == nil,"Reject invalid crop \(r)")
        }
        for i in 1...3 {try book.commit(book.rotating([i],by:90*i,current:i))}
        let area = CGRect(x:0.13,y:0.08,width:0.62,height:0.72)
        try book.commit(book.cropping(Array(0...3),to:area,current:1))
        let file = folder.appendingPathComponent("rotated.pdf")
        try book.write(to:file)
        let rotated = PDFDocument(url:file)!
        for i in 0...3 {
            let g = PageGeometry(rotated.page(at:i)!)!
            try check(g.rotation == i*90 && close(g.visible,area),"Proportional crop at \(i*90) degrees")
        }
        try book.commit(book.moving(3,to:0))
        try book.commit(book.removing([2],current:1))
        try book.write(to:file)
        let fewer = PDFDocument(url:file)!
        try check(fewer.pageCount == 3 && fewer.page(at:0)!.rotation == 270 && close(PageGeometry(fewer.page(at:0)!)!.visible,area),"Crop follows page reordering and deletion")
    }
    static func compression(_ sample:URL,_ folder:URL) throws {
        let fm = FileManager.default
        let draft = folder.appendingPathComponent("images.pdf")
        try EditingFixtures.make(sample,draft)
        let d = PDFDocument(url:draft)!,v = Volume(d)
        let passage = d.findString("潮汐之间",withOptions:[])[0]
        try v.commit(v.markup(passage,color:.mint,note:"选文批注"))
        try v.commit(v.note("页边笔记",on:0))
        try v.commit(v.watermark(WatermarkStyle(),indices:[2],current:0))
        let crop = CGRect(x:0.055,y:0.026,width:0.915,height:0.965)
        try v.commit(v.cropping([0,2],to:crop,current:0))
        let images = try CompressionFiles()
        try v.write(to:images.input)
        let before = FileRevision(images.input)!
        let source = PDFDocument(url:images.input)!
        let original = try PDFCompression.run(images,level:.original)
        try check(original.after<=before.size && !original.optimizedImages,"Original quality never produces a bigger output or reduces resolution")
        let balanced = try PDFCompression.run(images,level:.balanced)
        let small = try PDFCompression.run(images,level:.small)
        print("Bytes",before.size,original.after,balanced.after,small.after)
        try check(balanced.after<before.size/2 && small.after<balanced.after,"Balanced and small both reduce an image-heavy document")
        for result in [original,balanced,small] {
            guard let url = result.output else {continue}
            let pdf = PDFDocument(url:url)!
            try check(pdf.pageCount == 4 && pdf.findString("潮汐之间",withOptions:[]).count == 1 && pdf.page(at:0)!.annotations.contains{$0.contents == "选文批注"} && pdf.page(at:0)!.annotations.contains{$0.contents=="页边笔记"} && pdf.page(at:2)!.annotations.contains{$0.isWatermark},"Preserve searchable Chinese and annotations in \(result.level)")
            for i in 0..<4 {
                let p = pdf.page(at:i)!,old = source.page(at:i)!
                try check(PageGeometry(old)!.matches(p) && p.visibleText == old.visibleText && p.annotations.contains{$0.url?.host == "example.invalid"},"Geometry, text and links on page \(i+1)")
            }
        }
        let destination = folder.appendingPathComponent("copy.pdf")
        try balanced.install(at:destination,expected:nil)
        try check(FileRevision(images.input)==before && fm.contentsEqual(atPath:destination.path,andPath:balanced.output!.path),"Export identical preview without modifying original")
        let hardLink = folder.appendingPathComponent("alias.pdf")
        try fm.linkItem(at:destination,to:hardLink)
        try check(FileRevision(destination)!.identifies(FileRevision(hardLink)),"Distinguish the same file under different names")
        let rev = FileRevision(destination)!
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:1256)],ofItemAtPath:destination.path)
        try check((try? small.install(at:destination,expected:rev))==nil && (try? small.install(at:destination,expected:nil))==nil,"Reject conflicting writes")
        try small.install(at:destination,expected:FileRevision(destination))
        try check(fm.contentsEqual(atPath:destination.path,andPath:small.output!.path),"Replace with exact preview bytes")
        let empty = try CompressionFiles()
        try Data("not a PDF".utf8).write(to:empty.input)
        try check((try? PDFCompression.run(empty,level:.balanced)) == nil,"Reject invalid PDF")
        let simple = try CompressionFiles()
        try simple.copyOriginal(sample,revision:FileRevision(sample)!)
        let z = try PDFCompression.run(simple,level:.original)
        try check(z.after < z.before && PDFDocument(url:z.output!)?.outlineRoot?.numberOfChildren==4,"Lossless packing preserves table of contents")
    }
}
