#if DEBUG
import Cocoa
import PDFKit

final class AppChecks {
    let r:Reader
    let folder:URL
    init(_ r:Reader,folder:String){self.r = r;self.folder = URL(fileURLWithPath:folder)}
    func shot(_ name:String) {
        guard let w = r.window else {return}
        print("Shot",name,"window",w.frame,"canvas",r.canvas.bounds,"current",r.current,"zoom",r.scale)
        for item in [w,w.attachedSheet].compactMap({$0}) {
            if let cg = CGWindowListCreateImage(.null,.optionIncludingWindow,CGWindowID(item.windowNumber),[.boundsIgnoreFraming,.nominalResolution]) {
                let data = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])
                try? data?.write(to:folder.appendingPathComponent(name+(item === w ? "":"Sheet")+".png"))
            }
        }
    }
    var w:NSWindow {r.window!}
    func post(_ kind:NSEvent.EventType,_ pt:CGPoint) {
        let e = NSEvent.mouseEvent(with:kind,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:kind == .leftMouseUp ? 0:1)!
        NSApp.postEvent(e,atStart:false)
    }
    func click(_ x:CGFloat,_ y:CGFloat) {
        let p = CGPoint(x:x,y:w.frame.height-y)
        print("click",x,y,w.contentView!.superview!.hitTest(p) as Any)
        post(.leftMouseDown,p);post(.leftMouseUp,p)
    }
    func dragText() {
        let p = r.pdf.page(at:0)!
        for i in 0...15 {
            let q = r.canvas.convert(CGPoint(x:56+CGFloat(i)*21,y:292),from:p)
            let pt = r.canvas.convert(q,to:nil)
            if i == 0 {print("drag",q,pt,w.contentView!.hitTest(pt) as Any)}
            post(i == 0 ? .leftMouseDown:i == 15 ? .leftMouseUp:.leftMouseDragged,pt)
        }
    }
    func wait(_ ms:UInt64) async {try? await Task.sleep(nanoseconds:ms*1000000)}
    func start() {
        r.firstVisible = nil
        setbuf(stdout,nil)
        print("App ready",CFAbsoluteTimeGetCurrent()-startedAt)
        r.chat.profile = Profile()
        if ProcessInfo.processInfo.environment["FOLIO_EDITING"] == "1" {
            Task { @MainActor [self] in
                do {try await editing();exit(0)}
                catch {print("FAIL",error);exit(1)}
            }
            return
        }
        if ProcessInfo.processInfo.environment["FOLIO_REGRESSION"] == "1" {
            Task { @MainActor [self] in
                do {try await regression();exit(0)}
                catch {print("FAIL",error);exit(1)}
            }
            return
        }
        Task { @MainActor [self] in
            await wait(530);shot("start")
            dragText()
            await wait(500)
            print("selected",r.canvas.currentSelection?.string ?? "NONE","floating",r.floatPoint as Any,"quote",r.chat.quote?.text ?? "NONE")
            shot("drag")
            if let pt = r.floatPoint {
                let p = r.canvas.convert(NSPoint(x:pt.x+118,y:r.canvas.isFlipped ? pt.y:r.canvas.bounds.height-pt.y),to:nil)
                click(p.x,w.frame.height-p.y)
                await wait(320)
                print("Ask result",r.chat.focusCount,"scope",r.chat.scope)
                shot("ask")
                if let addr = ProcessInfo.processInfo.environment["FOLIO_TEST_SERVER"] {
                    r.chat.testProfile(addr)
                    r.chat.draft = "这段文字在描述什么？"
                    await wait(200)
                    click(w.frame.width-42,w.frame.height-64)
                    await wait(800);shot("reply")
                    print("Chat turn",r.chat.turns.count,"answer",r.chat.turns.last?.answer ?? "NONE","failure",r.chat.turns.last?.error ?? "-")
                    if let last = r.chat.turns.last {
                        r.noteFromAnswer(last)
                        await wait(410); shot("replyNote")
                        try? r.finishNote(r.noteText)
                        await wait(360)
                        print("Saved answer to note",r.notes.first?.mark.contents?.contains("车站") ?? false)
                        r.undo();r.showPane(.pages)
                        r.chat.scope = .custom;r.chat.pageSpec = "2, 4";r.chat.draft = "再说明一下"
                        r.send();await wait(800)
                        print("Follow-up",r.chat.turns.count,r.chat.turns.last?.source.pages ?? [],r.chat.warning,r.chat.busy)
                        r.chat.scope = .all;r.chat.draft = "请概括全文";r.send();await wait(800)
                        print("Entire document",r.chat.turns.count,r.chat.turns.last?.source.pages ?? [],r.chat.warning)
                        r.chat.scope = .page;r.chat.draft = "本页呢？";r.send();await wait(800)
                        print("Current page",r.chat.turns.count,r.chat.turns.last?.source.pages ?? [],r.chat.warning)
                        dragText();await wait(220)
                    }
                    r.chat.reset()
                    r.chat.profile = Profile()
                }
            }
            r.highlight();r.showPane(.notes)
            await wait(320);shot("mark")
            r.undo();r.showPane(.pages)
            print("Checking note editing")
            dragText();await wait(200)
            r.newNote()
            await wait(450);shot("note")
            try? r.finishNote("一则测试笔记")
            await wait(400)
            print("Note",r.notes.first?.mark.contents ?? "missing")
            r.undo();r.showPane(.pages)
            r.finding = true;r.query = "灯塔";r.find()
            for _ in 0..<30 where r.searching {await wait(80)};print("search",r.found,r.searching)
            r.closeSearch();r.clearSelection()
            click(w.frame.width-57,26);await wait(300)
            print("Toggled right:",r.right)
            if !r.right {click(w.frame.width-57,26);await wait(300)}
            print("Settings start")
            r.panel = .settings
            await wait(500);shot("settings");r.panel = nil
            await wait(380);print("Watermark start");r.panel = .mark
            await wait(430);shot("watermark");r.panel = nil
            await wait(400)
            r.panel = .ocr
            await wait(2200);shot("ocr");r.panel = nil
            await wait(370)
            print("Organizer start")
            r.organize(.remove)
            await wait(450);shot("organize");r.panel = nil
            await wait(380)
            r.mergeURLs = [Reader.demo,Reader.demo]
            r.panel = .merge
            await wait(450);shot("merge");r.panel = nil
            await wait(370)
            do {
                try r.commit(r.volume.watermark(WatermarkStyle(),indices:[0],current:0))
                r.go(0)
                await wait(400);dragText();await wait(400)
                print("Select over watermark",r.canvas.currentSelection?.string ?? "none")
                shot("watermarked")
                r.clearSelection()
                try r.commit(r.volume.removing([1],current:0))
                await wait(350);print("Pages after delete",r.count)
                r.undo()
                try r.commit(r.volume.rotating([0],by:90,current:0))
                await wait(450);shot("rotated")
                r.undo(); r.go(2)
                await wait(350);print("Go page 3",r.current,"actual",r.pdf.index(for:r.canvas.currentPage!))
                r.go(0)
                let u = folder.appendingPathComponent("gui-export.pdf")
                try r.commit(r.volume.note("界面保存测试", on:0))
                try r.volume.write(to:u)
                let result = PDFDocument(url:u)!
                print("UI round trip",result.page(at:0)?.string == r.pdf.page(at:0)?.string,
                      result.page(at:0)?.annotations.contains{$0.contents == "界面保存测试"} ?? false)
            } catch {print("editing failure",error)}
            r.window?.setContentSize(NSSize(width:900,height:610))
            await wait(480);shot("compact")
            exit(0)
        }
    }
}
#endif
