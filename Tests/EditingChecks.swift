#if DEBUG
import Cocoa
import PDFKit

extension AppChecks {
    func menuKey(_ key:String,code:UInt16,modifiers:NSEvent.ModifierFlags = [.command,.shift])->Bool {
        let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers,
                                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
                                context:nil,characters:key,charactersIgnoringModifiers:key,
                                isARepeat:false,keyCode:code)!
        return NSApp.mainMenu?.performKeyEquivalent(with:e) ?? false
    }
    func surface(_ v:NSView)->CropCanvas? {
        if let canvas = v as? CropCanvas {return canvas}
        for child in v.subviews {if let result = surface(child){return result}}
        return nil
    }
    func postSheet(_ window:NSWindow,_ kind:NSEvent.EventType,_ p:CGPoint) {
        let event = NSEvent.mouseEvent(with:kind,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:kind == .leftMouseUp ? 0:1)!
        NSApp.postEvent(event,atStart:false)
    }
    @MainActor func sheetClick(_ x:CGFloat,_ y:CGFloat) async throws {
        guard let sheet = w.attachedSheet else {throw Problem("Sheet unavailable")}
        let p = CGPoint(x:x,y:sheet.frame.height-y)
        postSheet(sheet,.leftMouseDown,p);await wait(65)
        postSheet(sheet,.leftMouseUp,p);await wait(230)
    }
    @MainActor func sheetText(_ x:CGFloat,_ y:CGFloat,_ text:String) async throws {
        try await sheetClick(x,y)
        guard let field = w.attachedSheet?.firstResponder as? NSTextView else {throw Problem("Text field not active")}
        field.selectAll(nil)
        field.insertText(text,replacementRange:field.selectedRange())
        await wait(150)
    }
    @MainActor func dragBox(_ canvas:CropCanvas,from a:CGPoint,to b:CGPoint) async throws {
        guard let sheet = w.attachedSheet else {throw Problem("Sheet unavailable")}
        let p = canvas.paper
        for i in 0...10 {
            let t = CGFloat(i)/10
            let point = CGPoint(x:p.minX+(a.x+t*(b.x-a.x))*p.width,y:p.minY+(a.y+t*(b.y-a.y))*p.height)
            postSheet(sheet,i == 0 ? .leftMouseDown:i == 10 ? .leftMouseUp:.leftMouseDragged,canvas.convert(point,to:nil))
            await wait(26)
        }
    }
    @MainActor func editing() async throws {
        await wait(500)
        if ProcessInfo.processInfo.environment["FOLIO_PREVIEW_TEST"] == "1" {
            try await checkCompression(gestures:false)
            return
        }
        NSApp.activate(ignoringOtherApps:true)
        w.makeKeyAndOrderFront(nil)
        await wait(260)
        for _ in 0..<30 where !w.isKeyWindow {await wait(100)}
        print("Test UI",r.isSample,w.isVisible,w.isKeyWindow,NSApp.isActive,w.occlusionState.contains(.visible))
        try verify(r.isSample && w.isVisible,"Test window displays the sample")
        let pressed = menuKey("k",code:40)
        print("Key equivalent",pressed)
        if !pressed,let menu = NSApp.mainMenu?.item(withTitle:"页面")?.submenu,let item = menu.item(withTitle:"裁剪页面…") as? Command {
            print("Item",item.keyEquivalent,item.keyEquivalentModifierMask)
            item.run()
        }
        try verify(r.panel == .crop,"Open crop via menu")
        await wait(530)
        shot("crop-initial")
        guard let sheet = w.attachedSheet,let content = sheet.contentView,let canvas = surface(content) else {throw Problem("No crop canvas")}
        print("Sheet",sheet.frame,"preview",canvas.frame,canvas.paper)
        try await dragBox(canvas,from:CGPoint(x:0.061,y:0.054),to:CGPoint(x:0.933,y:0.900))
        let area = canvas.region
        print("Dragged",area)
        try verify(abs(area.width-0.872)<0.015 && abs(area.height-0.846)<0.015,"Draw selection")
        try await dragBox(canvas,from:CGPoint(x:area.maxX,y:area.maxY),to:CGPoint(x:0.962,y:0.999))
        try verify(canvas.region.height > area.height,"Resize corner")
        try await dragBox(canvas,from:CGPoint(x:0.4,y:0.45),to:CGPoint(x:0.408,y:0.43))
        try verify(canvas.region.minY < area.minY,"Move selection")
        await wait(280);shot("crop-preview")
        let result = canvas.region
        try await sheetClick(sheet.frame.width-67,sheet.frame.height-43)
        await wait(400);shot("crop-applied")
        guard let page = r.pdf.page(at:0),let g = PageGeometry(page) else {throw Problem("Missing first page")}
        print("Applied",g.visible, r.dirty)
        try verify(r.dirty && abs(g.visible.minX-result.minX)<0.001 && abs(g.visible.height-result.height)<0.001,"Applied crop from GUI")
        try r.volume.write(to:folder.appendingPathComponent("ui-cropped.pdf"))
        r.undo();await wait(300)
        try verify(!r.dirty && PageGeometry(page)?.visible == PageGeometry.full,"Undo crop")
        r.redo();try verify(r.dirty,"Redo crop")
        r.undo()
        await wait(300)
        r.showCrop()
        await wait(500)
        guard let cropPanel = w.attachedSheet,let surface = surface(cropPanel.contentView!) else {throw Problem("No crop view")}
        try await sheetClick(506,335)
        print("Auto crop rect",surface.region)
        try verify(surface.region.width<0.94 && surface.region.width>0.78,"Find white borders")
        try await sheetClick(582,120)
        await wait(250);shot("crop-all")
        try await sheetClick(cropPanel.frame.width-66,cropPanel.frame.height-43)
        await wait(400)
        try verify((0..<4).allSatisfy{r.pdf.page(at:$0)!.bounds(for:.cropBox).width<590},"Apply to all pages")
        r.undo()
        r.showCrop();await wait(490)
        guard let custom = w.attachedSheet else {throw Problem("No custom crop")}
        try await sheetClick(666,121)
        try await sheetText(515,158,"1, 3-4")
        try await sheetText(516,292,"9000")
        try await sheetClick(custom.frame.width-66,custom.frame.height-43)
        try verify(r.panel == .crop && !r.dirty,"Reject excessive margin")
        try await sheetText(516,292,"8.5")
        try await sheetText(509,246,"11")
        try await sheetClick(126,447)
        shot("crop-custom")
        try await sheetClick(custom.frame.width-66,custom.frame.height-43)
        await wait(480)
        for i in 0...3 {
            let page = r.pdf.page(at:i)!
            let box = page.bounds(for:.cropBox)
            let delta = page.bounds(for:.mediaBox).maxY - box.maxY
            try verify(abs(box.minX-(i==1 ? 0:8.5*72/25.4))<0.05 && abs(delta-(i==1 ? 0:11*72/25.4))<0.05,"Custom page range and mm fields on \(i+1)")
        }
        r.undo();await wait(200)
        try await checkCompression()
    }
    @MainActor func waitForResult(_ level:CompressionLevel = .balanced) async throws -> CompressionSession {
        for _ in 0..<400 {
            await wait(55)
            guard let m = r.compressionCheck,m.level == level,!m.working else {continue}
            if !m.problem.isEmpty {throw Problem(m.problem)}
            if m.result?.level==level {return m}
        }
        throw Problem("Compression did not finish")
    }
    @MainActor func checkCompression(gestures:Bool = true) async throws {
        let u = folder.appendingPathComponent("海岸手记 · 图文版.pdf")
        let copy = folder.appendingPathComponent("compressed-copy.pdf")
        let fm = FileManager.default
        let stage = folder.appendingPathComponent("qa-\(UUID().uuidString)")
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:stage)}
        let working = stage.appendingPathComponent(u.lastPathComponent)
        try await Task.detached {try EditingFixtures.make(Reader.demo,working)}.value
        r.open(working);await wait(560)
        try verify(!r.isSample && r.fileURL==working,"Editing fixture opened")
        let original = FileRevision(working)!
        try verify(menuKey("s",code:1,modifiers:[.option,.command]) && r.panel == .compress,"Compress shortcut opens sheet")
        let model = try await waitForResult()
        try verify(model.canSave && model.result!.savings>25,"Actual size reduced")
        print("Compression sheet dimensions",w.attachedSheet?.frame as Any,model.result!.before,model.result!.after)
        await wait(450);shot("compress-ready")
        if gestures {try await sheetClick(657,129)}
        else {
            model.level = .original;await wait(35)
            model.level = .small
        }
        await wait(200);shot("compress-small")
        if model.level != .small {model.level = .small}
        _ = try await waitForResult(.small)
        await wait(250)
        print("Small",model.result!.before,model.result!.after)
        if gestures {try await sheetClick(356,414);await wait(200);shot("compress-detail")}
        let target = stage.appendingPathComponent("海岸手记 · 图文版 - 压缩版.pdf")
        let panel = model.exportPanel(r)
        try verify(panel.nameFieldStringValue==target.lastPathComponent &&
                   panel.directoryURL?.resolvingSymlinksInPath().path==stage.resolvingSymlinksInPath().path,
                   "System save panel targets the expected folder and file name")
        if ProcessInfo.processInfo.environment["FOLIO_UI_EXPORT"] == "1" {
            NSApp.activate(ignoringOtherApps:true)
            print("Test export folder",stage.lastPathComponent)
            let timer = Timer(timeInterval:135,repeats:false){_ in MainActor.assumeIsolated {panel.cancel(nil)}}
            timer.fireDate = Date(timeIntervalSinceNow:135)
            RunLoop.main.add(timer,forMode:.modalPanel)
            guard panel.runModal() == .OK,let chosen = panel.url,chosen.path == target.path else {
                throw Problem("Export cancelled or test target changed")
            }
            timer.invalidate()
        }
        model.export(r,to:target)
        for _ in 0..<80 where r.panel != nil {await wait(60)}
        try verify(fm.fileExists(atPath:target.path),"Export creates the expected copy")
        try verify(fm.contentsEqual(atPath:target.path,andPath:model.result!.output!.path),"Saved file identical to preview")
        try Data(contentsOf:target).write(to:copy,options:.atomic)
        await wait(320)
        try verify(FileRevision(working)==original && !r.dirty && r.panel == nil,"Export leaves source alone")
        try verify(FileRevision(copy)?.size==model.result!.after,"Export equals preview")
        let selected = r.pdf.page(at:0)!.selection(for:CGRect(x:54,y:246,width:480,height:52))!
        try r.commit(r.volume.markup(selected,color:.mint,note:"选文批注"))
        try r.commit(r.volume.note("页边笔记",on:0,position:CGPoint(x:461,y:734)))
        try r.commit(r.volume.watermark(WatermarkStyle(),indices:[1],current:0))
        let crop = CGRect(x:0.055,y:0.026,width:0.915,height:0.965)
        try r.commit(r.volume.cropping([0,2],to:crop,current:0))
        let expected = PageGeometry(r.pdf.page(at:0)!)!
        r.showCompression()
        let revised = try await waitForResult()
        try verify(revised.canSave && revised.result!.savings>25,"Compress unsaved crop, notes and watermark")
        await wait(340);shot("compress-edited")
        let bytes = revised.result!.after
        await revised.save(r,to:working,replacing:true,expected:original)
        await wait(340)
        try verify(revised.problem.isEmpty && r.panel==nil && !r.dirty && FileRevision(working)?.size==bytes,"Replace current document with preview")
        try verify(expected.matches(r.pdf.page(at:0)!) && r.pdf.page(at:1)!.annotations.contains{$0.isWatermark},"Retains crop and watermark")
        try verify(r.pdf.page(at:0)!.annotations.contains{$0.contents=="选文批注"},"Retains highlight")
        try r.commit(r.volume.note("压缩后新增笔记",on:0,position:CGPoint(x:423,y:666)))
        try verify(r.save(),"Can edit compressed PDF")
        let final = PDFDocument(url:working)!
        print("After annotation",FileRevision(working)!.size)
        try verify(FileRevision(working)!.size < original.size/2 && final.page(at:0)!.annotations.contains{$0.contents=="压缩后新增笔记"},"New save uses compressed images")
        try verify(final.page(at:0)!.annotations.filter{$0.subtype == "Popup"}.count<=2,"No duplicate note popups after compression")
        let proof = folder.appendingPathComponent("with-compression.pdf")
        try Data(contentsOf:working).write(to:proof,options:.atomic)
        try verify(final.findString("灯塔",withOptions:[]).count>=3,"Chinese remains searchable")
        r.showCompression()
        let conflict = try await waitForResult()
        if conflict.canSave {
            let last = FileRevision(working)!
            try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:1234)],ofItemAtPath:working.path)
            let before = try Data(contentsOf:working)
            await conflict.save(r,to:working,replacing:true,expected:last)
            try verify(try Data(contentsOf:working)==before && !conflict.problem.isEmpty,"Prevent external overwrite")
        }
        r.panel = nil
    }
}
#endif
