#if DEBUG
import Cocoa
import PDFKit

extension AppChecks {
    func verify(_ condition:Bool, _ message:String) throws {
        if !condition {throw Problem(message)}
        print("PASS",message)
    }
    @MainActor func exerciseDivider(_ distance:CGFloat, _ name:String) async throws {
        let canvas = r.canvas
        let start = canvas.convert(CGPoint(x:canvas.bounds.maxX+0.5,y:canvas.bounds.midY),to:nil)
        let width = canvas.bounds.width, page = r.current
        let original = canvas.scaleFactor
        let p = r.pdf.page(at:page)!
        func top() -> CGFloat {
            canvas.convert(CGPoint(x:canvas.bounds.midX,y:canvas.isFlipped ? 50:canvas.bounds.height-50),to:p).y
        }
        let anchor = top()
        print("Divider",name,start,"initial",width,original,page,anchor,"active",NSApp.isActive,"key",w.isKeyWindow,"hit",w.contentView?.hitTest(start) as Any)
        if !NSApp.isActive || !w.isKeyWindow {
            NSApp.activate(ignoringOtherApps:true)
            w.makeKeyAndOrderFront(nil)
            await wait(220)
        }
        post(.leftMouseDown,start)
        await wait(40)
        var samples = [CGFloat]()
        for i in 1...8 {
            post(.leftMouseDragged,CGPoint(x:start.x+CGFloat(i)*distance/8,y:start.y))
            await wait(52)
            samples.append(canvas.scaleFactor)
        }
        post(.leftMouseUp,CGPoint(x:start.x+distance,y:start.y))
        await wait(260)
        print("Resized",canvas.bounds.width,canvas.scaleFactor,r.current,top(),samples)
        shot(name)
        try verify(abs(canvas.bounds.width-width-distance)<3,"Sidebar tracks drag")
        try verify(Set(samples).count >= 3,"Zoom updates before mouse up")
        let expected = (canvas.bounds.width-48)/p.bounds(for:.cropBox).width
        try verify(abs(expected-canvas.scaleFactor)<0.003,"Page fits resized document pane")
        try verify(r.current == page,"Keeps current page")
    }
    @MainActor func regression() async throws {
        guard let server = ProcessInfo.processInfo.environment["FOLIO_TEST_SERVER"],server.hasPrefix("http://127.0.0.1:") else {throw Problem("Local server required")}
        r.chat.testProfile(server)
        await wait(420)
        print("Focused window",w.isKeyWindow,NSApp.isActive)
        click(w.frame.width-60,29);await wait(420)
        print("Toolbar closed",!r.right,"key",w.isKeyWindow)
        if !r.right {click(w.frame.width-60,29);await wait(420)}
        print("Toolbar opened",r.right)
        if !r.right {r.right = true;await wait(200)}
        r.adjust(.reading);r.go(0);await wait(220)
        dragText();await wait(250)
        print("Selectable before stamp",r.canvas.currentSelection?.string ?? "none")
        r.clearSelection()
        try r.commit(r.volume.watermark(WatermarkStyle(),indices:[0],current:0))
        r.go(0);await wait(320);dragText();await wait(300)
        print("Selectable over stamp",r.canvas.currentSelection?.string ?? "none",w.isKeyWindow)
        r.clearSelection();r.undo();await wait(250)
        let grow = min(160,w.frame.width-900+22)
        try await exerciseDivider(-grow,"resize-wide")
        let u = folder.appendingPathComponent("InPlace-\(UUID().uuidString).pdf")
        let fm = FileManager.default
        try fm.copyItem(at:Reader.demo,to:u)
        defer {try? fm.removeItem(at:u)}
        r.open(u)
        await wait(550)
        try verify(!r.isSample && r.fileURL == u,"Opened a writable PDF")
        r.go(2)
        await wait(180)
        try await exerciseDivider(grow,"resize-narrow")
        r.zoom(1.65,exact:true)
        await wait(150)
        try await exerciseDivider(-grow,"resize-manual")
        let old = r.scale
        r.right = false
        await wait(320)
        try verify(r.scale>old,"Hide Copilot expands PDF")
        r.right = true
        await wait(320)
        try verify(abs(r.scale-old)<2,"Show Copilot fits PDF")
        r.go(0)
        let first = r.pdf.page(at:0)!
        let originalText = first.string
        let selection = first.selection(for:CGRect(x:54,y:246,width:480,height:52))!
        try r.commit(r.volume.markup(selection,color:.sun,note:"高亮的批注"))
        try r.commit(r.volume.note("直接保存测试",on:0))
        try verify(r.dirty,"Unsaved annotation state")
        let saveKey = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
                context:nil,characters:"s",charactersIgnoringModifiers:"s",isARepeat:false,keyCode:1)!
        let handled = NSApp.mainMenu?.performKeyEquivalent(with:saveKey) ?? false
        try verify(handled && !r.dirty && r.fileURL == u,"First Command-S saves in place")
        func checkFile(_ count:Int, _ expected:[String]) throws {
            let doc = PDFDocument(url:u)!
            let p = doc.page(at:0)!
            try verify(doc.pageCount == count && p.string == originalText,"Reopen retains text and page count")
            let notes = p.annotations.filter{$0.isReaderAnnotation}.compactMap{$0.contents}
            try verify(notes.sorted() == expected.sorted(),"All notes, no duplicate marks")
        }
        let marks = ["高亮的批注","直接保存测试"]
        try checkFile(4,marks)
        let strip = CGRect(x:0,y:0.76,width:1,height:0.24)
        try r.commit(r.volume.cropping([0],to:strip,current:0))
        await wait(120)
        try verify(r.current==0,"Short cropped page remains the target in continuous mode")
        try verify(r.save(),"Save crop and annotations directly")
        r.open(u);await wait(440)
        print("Restored target",r.current,"PDFView center",r.canvas.currentPage.map{r.pdf.index(for:$0)} as Any)
        try verify(r.current==0,"Reopen short cropped page without switching to next one")
        r.finding = true;r.query = "潮汐之间";r.find();await wait(380)
        try verify(!r.searching && r.found == 0,"Find ignores content outside visible crop")
        r.closeSearch()
        try verify(r.current==0,"Closing search keeps the cropped page selected")
        r.chat.scope = .page;r.chat.draft = "test-crop";r.send()
        for _ in 0..<140 where r.chat.preparing || r.chat.busy {await wait(50)}
        try verify(r.chat.turns.last?.answer == "verified","Only visible page text reaches the assistant")
        r.chat.reset()
        try r.commit(r.volume.cropping([0],to:PageGeometry.full,current:0))
        r.finding = true;r.query = "潮汐之间";r.find();await wait(380)
        print("Restored search",r.current,r.searching,r.found,r.canvas.currentSelection?.string as Any,r.pdf.page(at:0)!.visibleText.count,r.pdf.page(at:0)!.bounds(for:.cropBox))
        try verify(!r.searching && r.found == 1 && r.canvas.readableSelection?.string == "潮汐之间","Restore makes excluded title searchable and selectable")
        r.closeSearch()
        try verify(r.save(),"Save restored page")
        try checkFile(4,marks)
        try r.commit(r.volume.note("连续保存",on:0))
        try r.commit(r.volume.removing([1],current:0))
        try verify(r.save(),"Save again with a page edit")
        try checkFile(3,marks+["连续保存"])
        r.undo();r.undo()
        try verify(r.save(),"Save after undo")
        try checkFile(4,marks)
        r.open(u);await wait(480)
        try r.commit(r.volume.note("重开修改",on:0))
        try verify(r.save(),"Save re-opened file")
        try checkFile(4,marks+["重开修改"])
        let snapshot = FileRevision(u)!
        try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:1234)],ofItemAtPath:u.path)
        let bytes = try Data(contentsOf:u)
        do {try r.volume.write(to:u,expected:snapshot);throw Problem("Unexpected overwrite")}
        catch let e as Problem {try verify(e.message.contains("已停止保存"),"External change rejected")}
        try verify(try Data(contentsOf:u) == bytes,"External change preserved")
        r.open(folder.appendingPathComponent("Long.pdf"));await wait(550)
        try verify(r.count == 1200,"Long fixture opened")
        r.chat.scope = .all;r.chat.draft = "cancel";r.send();await wait(45);r.chat.stop();await wait(100)
        try verify(r.chat.turns.isEmpty && !r.chat.preparing,"Cancelled extraction sends nothing")
        for (scope,query,total) in [(ReadingScope.custom,"test-custom",203),(.all,"test-all",1200),(.selection,"test-selection",1)] {
            r.chat.scope = scope
            r.chat.pageSpec = "1,3-203,1200"
            if scope == .selection {r.chat.quote = Passage(label:"选文",text:String(repeating:"参",count:56000)+"尾注",pages:[0])}
            r.chat.draft = query
            let start = Date()
            r.send()
            while r.chat.busy || r.chat.preparing {
                if Date().timeIntervalSince(start)>32 {throw Problem("Timeout during \(query)")}
                await wait(50)
            }
            let last = r.chat.turns.last
            print(query,Date().timeIntervalSince(start),r.chat.warning,last?.error ?? "")
            try verify(last?.answer == "verified" && last?.question == query && last?.source.pages.count == total,"Range received \(query)")
        }
        try verify(r.chat.turns.count == 3,"One request per question")
    }
}
#endif
