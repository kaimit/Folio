import Cocoa
import PDFKit

@main struct EngineTests {
    static func require(_ value:Bool, _ text:String) {
        if !value {print("FAIL",text);exit(1)}
        print("OK", text)
    }
    static func main() throws {
        let original = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let d = PDFDocument(url:original)!
        let v = Volume(d)
        require(d.pageCount == 4 && d.outlineRoot?.numberOfChildren == 4,"Sample metadata")
        require(try pageIndices("1, 3-4, 3",count:4) == [0,2,3],"Range")
        require((try? pageIndices("-1, 9",count:4)) == nil && (try? v.removing([0,1,2,3],current:0)) == nil,"Reject invalid changes")
        let p = d.page(at:0)!
        let select = p.selection(for:CGRect(x:54,y:246,width:480,height:52))!
        print(select.string ?? "NO TEXT")
        try v.commit(v.markup(select,color:.sun,note:"第一则选文笔记"))
        try v.commit(v.note("第一则页面笔记",on:0))
        print(p.annotations.map{$0.subtype}); require(p.annotations.filter{$0.isReaderAnnotation}.count == 2,"Two annotations")
        try v.commit(v.update(p.annotations[1],text:"页面笔记更新"))
        v.undo()
        require(p.annotations[1].contents == "第一则页面笔记","Undo note change")
        v.redo()
        try v.commit(v.watermark(WatermarkStyle(),indices:[0,1],current:0))
        try v.commit(v.removing([1,3],current:1))
        require(d.pageCount == 2,"Delete non-consecutive pages")
        v.undo(); require(d.pageCount == 4,"Undo page delete")
        v.redo()
        try v.commit(v.moving(1,to:0)); require(p == d.page(at:1),"Reorder page"); v.undo()
        try v.commit(v.rotating([1],by:90,current:1))
        let more = try Volume.importedPages([original,original])
        try v.commit(v.inserting(more,at:2,current:0))
        require(d.pageCount == 10 && d.page(at:1)?.rotation == 90,"Merge two files, rotate")
        v.undo(); require(d.pageCount == 2,"Undo merge"); v.redo()
        _ = d.page(at:2)?.string
        try v.commit(v.note("在合并页上添加",on:2))
        let saved = output.appendingPathComponent("saved.pdf")
        try v.write(to:saved)
        v.markSaved(); require(!v.dirty,"Saved")
        try v.commit(v.note("extra",on:0));require(v.dirty,"Dirty");v.undo()
        require(!v.dirty,"Restored saved state")
        try v.write(to:saved)
        let check = PDFDocument(url:saved)!
        require(check.pageCount == 10 && check.page(at:1)?.rotation == 90,"Reopen and check pages")
        let a = check.page(at:0)!.annotations.filter{$0.subtype != "Popup"}
        print(a.map{[$0.subtype,($0.contents ?? "-"),($0.userName ?? "-")]})
        require(a.count == 3 && a.contains{$0.contents == "页面笔记更新"} && a.contains{$0.contents == "第一则选文笔记"} && a.contains{$0.isWatermark},"Annotation round trip")
        require(check.page(at:2)!.string == PDFDocument(url:original)!.page(at:0)!.string,"Merged text retained")
        for i in 0..<d.pageCount {
            let actual = check.page(at:i)!.string?.normalizedText
            let expected = d.page(at:i)!.string?.normalizedText
            require(actual == expected,"Extracted CJK text after reading on page \(i+1)")
        }
        require(check.findString("灯塔",withOptions:[]).count >= 3,"Chinese search after save")
        require(check.page(at:2)!.annotations.contains{$0.contents == "在合并页上添加"},"Preserve edits on imported pages")
        let part = try v.extract([0,3])
        try Volume.export(part,to:output.appendingPathComponent("extracted.pdf"))
        require(PDFDocument(url:output.appendingPathComponent("extracted.pdf"))!.page(at:0)?.string == d.page(at:0)?.string,"CJK extraction after page split")
        require(part.pageCount == 2 && part.page(at:0)?.annotations.filter{$0.subtype != "Popup"}.count == 3,"Extract with notes")
        let again = output.appendingPathComponent("again.pdf")
        let reopened = Volume(check)
        try reopened.commit(reopened.note("重开后新增",on:0))
        try reopened.write(to:again)
        let review = PDFDocument(url:again)!
        require(review.page(at:0)!.annotations.contains{$0.isWatermark} && review.page(at:0)!.annotations.contains{$0.contents == "重开后新增"},"Reopen annotated PDF and edit it again")
        let pageMarks = review.page(at:0)!.annotations
        require(pageMarks.filter{$0.subtype=="Popup"}.count<=pageMarks.filter{$0.subtype=="Text"}.count,"Do not duplicate popup annotations after reopening")
        require(review.page(at:0)!.string == d.page(at:0)!.string,"Chinese after second edit")
        reopened.undo()
        try v.commit(v.removing([0],current:0))
        let pruned = output.appendingPathComponent("pruned.pdf")
        try v.write(to:pruned)
        let reduced = PDFDocument(url:pruned)!
        require(reduced.pageCount == 9 && !reduced.page(at:0)!.annotations.contains{$0.isWatermark},"Deleting a marked page does not move its notes")
        v.undo()
        try v.commit(v.moving(0,to:2))
        try v.write(to:pruned)
        let moved = PDFDocument(url:pruned)!
        require(moved.page(at:2)!.annotations.contains{$0.isWatermark} && moved.page(at:2)!.string == p.string,"Moving a page moves its marks and text")
        v.undo()
        try reopened.commit(reopened.watermark(nil,indices:[0],current:0))
        require(check.page(at:0)!.annotations.filter{$0.subtype != "Popup"}.count == 2,"Remove only Folio stamp")
    }
}
