import SwiftUI
import PDFKit

enum PageOperation:String,CaseIterable,Identifiable {
    case rotate = "旋转", move = "移动", extract = "提取", remove = "删除"
    var id:String {rawValue}
}

extension Reader {
    func commit(_ c:Change) {
        beginChange(c)
        volume.commit(c)
        endChange(c,index:c.target)
        say("已\(c.name)   ·   ⌘Z 撤销")
    }
    func undo() {
        guard volume.undoName != nil else {return}
        let index = current
        switching = true; closeSearch(); clearSelection()
        guard let c = volume.undo() else {switching = false;return}
        endChange(c,index:c.relayout ? c.previous:index)
        say("已撤销\(c.name)")
    }
    func redo() {
        guard volume.redoName != nil else {return}
        switching = true; closeSearch(); clearSelection()
        guard let c = volume.redo() else {switching = false;return}
        endChange(c,index:c.target)
        say("已重做\(c.name)")
    }
    private func beginChange(_ c:Change) {
        switching = true; closeSearch(); clearSelection()
        if c.relayout {canvas.document = nil}
    }
    private func endChange(_ c:Change,index:Int) {
        let old = current
        dirty = volume.dirty; count = volume.count
        current = min(max(0,index),count-1)
        if c.relayout {
            pdf.page(at:current)?.prepareVisibleText()
            canvas.document = nil; canvas.document = pdf
            if c.structural {
                unquote(); chat.pageSpec = ""
                if !chat.turns.isEmpty {chat.reset(); chat.warning = "页码已变化，已清空旧对话。"}
            } else if c.resizing {
                if fit != .page {fit = .width}
                unquote()
            }
        } else {
            var invalid = Set<ObjectIdentifier>()
            for p in c.pages where invalid.insert(ObjectIdentifier(p)).inserted {
                if canvas.visiblePages.contains(p) {canvas.annotationsChanged(on:p)}
            }
        }
        switching = false
        revision += 1
        thumbs = Thumbnails(fileURL ?? Self.demo)
        if c.relayout || current != old {
            let target = current
            adjust();go(target)
        }
        savedSelection = nil
        refreshPane()
        window?.makeFirstResponder(canvas)
    }
    func highlight(underline:Bool = false) {
        guard let s = canvas.readableSelection, !s.pages.isEmpty else {say("请先在 PDF 中拖选文字");return}
        do {try commit(volume.markup(s,color:hue,underline:underline))} catch {say(error.localizedDescription)}
    }
    func newNote() {
        guard volume.canAnnotate else {say("文档为只读");return}
        editingAnnotation = nil; noteText = ""; savedSelection = canvas.readableSelection?.copy() as? PDFSelection
        if savedSelection?.string?.trimmed.isEmpty != false {savedSelection = nil}
        notePage = current; floatPoint = nil;panel = .note
    }
    func editNote(_ mark:PDFAnnotation) {
        guard let p = mark.page else {return}
        editingAnnotation = mark; noteText = ""; savedSelection = nil; notePage = pdf.index(for:p)
        floatPoint = nil;panel = .note
    }
    func noteFromAnswer(_ turn:Turn) {
        guard volume.canAnnotate else {say("文档为只读");return}
        editingAnnotation = nil; savedSelection = nil
        notePage = turn.source.pages.contains(current) ? current : (turn.source.pages.first ?? current)
        noteText = "问：" + turn.question + "\n\n" + turn.answer
        floatPoint = nil;panel = .note
    }
    func finishNote(_ value:String) throws {
        let s = value.trimmed
        let change:Change
        if let a = editingAnnotation {change = try volume.update(a,text:s)}
        else if let selection = savedSelection {change = try volume.markup(selection,color:hue,note:s)}
        else {change = try volume.note(s,on:notePage)}
        panel = nil
        commit(change); showPane(.notes)
    }
    func deleteMark(_ mark:PDFAnnotation) {
        guard let p = mark.page else {return}
        do {let c = try volume.annotationChange("删除批注",deleting:[(p,mark)],focus:current); panel = nil; commit(c)}
        catch {say(error.localizedDescription)}
    }
    func showPane(_ p:Pane) {pane = p;left = true;refreshPane()}
    func refreshPane() {
        scanID = UUID(); scanning = false
        guard left else {return}
        switch pane {
        case .pages:break
        case .outline:
            var items:[OutlineItem] = []
            if let root = pdf.outlineRoot {
                func walk(_ item:PDFOutline,_ level:Int) {
                    guard level<15 else {return}
                    for i in 0..<item.numberOfChildren {
                        guard items.count<5000, let child = item.child(at:i) else {return}
                        if let dest = child.destination ?? (child.action as? PDFActionGoTo)?.destination, let page = dest.page {
                            let n = pdf.index(for:page)
                            if (0..<count).contains(n) {items.append(OutlineItem(title:child.label ?? "第 \(n+1) 页",page:n,level:level,destination:dest))}
                        }
                        walk(child,level+1)
                    }
                }
                walk(root,0)
            }
            outline = items
        case .notes:
            notes = []; scanning = true
            scanNotes(from:0,token:scanID)
        }
    }
    func scanNotes(from start:Int,token:UUID) {
        guard scanID == token, pane == .notes, left else {return}
        var additions = [NoteItem](), i = start
        let time = CFAbsoluteTimeGetCurrent()
        while i<count && i<start+16 {
            if let page = pdf.page(at:i) {
                for a in page.annotations where a.isReaderAnnotation {
                    additions.append(NoteItem(index:i,mark:a,quote:pdf.allowsCopying ? String(a.quotedText.prefix(450)):""))
                }
            }
            i += 1
            if CFAbsoluteTimeGetCurrent()-time > 0.006 {break}
        }
        if !additions.isEmpty {notes.append(contentsOf:additions)}
        if i<count {DispatchQueue.main.asyncAfter(deadline:.now()+0.008){[weak self] in self?.scanNotes(from:i,token:token)}}
        else {scanning = false}
    }
    func jump(_ item:NoteItem) {
        guard let p = pdf.page(at:item.index) else {return}
        releasePageAnchor()
        canvas.go(to:item.mark.bounds.insetBy(dx:-10,dy:-30),on:p)
    }
    func organize(_ kind:PageOperation,at index:Int? = nil) {
        guard volume.canOrganize else {say("文档不允许编辑页面");return}
        startingOperation = kind; targetedPage = index ?? current; panel = .organize
    }
    func chooseMerge(append:Bool = false) {
        guard volume.canOrganize else {say("文档不允许合并");return}
        let dialog = NSOpenPanel();dialog.allowedContentTypes = [.pdf];dialog.allowsMultipleSelection = true
        dialog.prompt = "添加";dialog.title = "选择要合并的 PDF"
        if dialog.runModal() == .OK {
            if append {mergeURLs += dialog.urls}
            else {mergeURLs = dialog.urls;panel = .merge}
        }
    }
    func merge(at index:Int) {
        let urls = mergeURLs
        panel = nil; loading = "准备合并 \(urls.count) 份 PDF…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {try Volume.importedPages(urls)}
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                self.loading = ""
                do {try self.commit(self.volume.inserting(result.get(),at:index,current:self.current))}
                catch {self.alert("合并失败",error.localizedDescription)}
            }
        }
    }

    func find() {
        if query.trimmed.isEmpty {return}
        if searching {pdf.cancelFindString()}
        matches.removeAll(); matchIndex = 0; found = 0; searching = true
        pdf.beginFindString(query.trimmed,withOptions:[.caseInsensitive,.diacriticInsensitive])
    }
    func documentDidBeginPageFind(_ notification:Notification) {
        guard let doc = notification.object as? PDFDocument,doc === pdf,
              let n = (notification.userInfo?[PDFDocumentPageIndexKey] as? NSNumber)?.intValue,
              (0..<doc.pageCount).contains(n) else {return}
        doc.page(at:n)?.prepareVisibleText()
    }
    func didMatchString(_ instance:PDFSelection) {
        guard finding, searching, instance.pages.first?.document === pdf, instance.insideCrop else {return}
        matches.append(instance)
        if matches.count == 1 {showMatch(0)}
        if matches.count < 100 || matches.count%50 == 0 {found = matches.count}
        if matches.count>=5000 {pdf.cancelFindString();searching = false;say("已显示前 5000 项结果")}
    }
    @objc func finishedFind(_ n:Notification) {
        guard let doc = n.object as? PDFDocument, doc === pdf else {return}
        searching = false; found = matches.count
    }
    func showMatch(_ index:Int) {
        guard !matches.isEmpty else {return}
        let n = (index+matches.count)%matches.count;matchIndex = n
        let selection = matches[n]
        releasePageAnchor()
        canvas.setCurrentSelection(selection,animate:false)
        canvas.go(to:selection)
        canvas.scrollSelectionToVisible(nil)
        inspectSelection(show:false)
    }
    func closeSearch() {
        if pdf.isFinding {pdf.cancelFindString()}
        finding = false; searching = false; query = ""; found = 0; matches.removeAll(); matchIndex = 0
    }
    func passage(_ s:PDFSelection) -> Passage {
        let indices = s.pages.map{pdf.index(for:$0)}.filter{(0..<count).contains($0)}
        let text = s.string?.normalizedText ?? ""
        return Passage(label:"选文 · 第 \(pageRanges(indices)) 页",text:text,pages:indices)
    }
    func askSelection(_ prompt:String = "") {
        guard pdf.allowsCopying else {say("此 PDF 不允许复制选文");return}
        guard let s = canvas.readableSelection, s.string?.trimmed.isEmpty == false else {say("请先选择一段文字");return}
        chat.quote = passage(s);chat.scope = .selection; tempQuote = false;floatPoint = nil
        right = true
        if !prompt.isEmpty {chat.draft = prompt}
        chat.focusCount += 1
    }
    func send() {
        let q = chat.draft.trimmed
        guard !q.isEmpty, !chat.busy, !chat.preparing else {return}
        if !chat.ready {panel = .settings;return}
        guard pdf.allowsCopying else {chat.warning = "文档不允许提取文字。";return}
        chat.warning = "";tempQuote = false
        do {
            if chat.scope == .selection {
                guard let source = chat.quote, !source.text.trimmed.isEmpty else {throw Problem("请在 PDF 上拖选要讨论的文字。")}
                chat.send(q,source:source)
                return
            }
            let scope = chat.scope
            let indices = try scope == .page ? [current] : scope == .all ? Array(0..<count) : pageIndices(chat.pageSpec,count:count)
            let state = volume.state
            let description = scope == .all ? "全文 · 共 \(count) 页":"第 \(pageRanges(indices)) 页"
            let token = UUID()
            chat.preparationID = token
            chat.progress = (0, indices.count)
            // PDFKit's displayed document stays on the main thread. Yield between short
            // slices and append in place so processing a long range stays linear.
            Task { @MainActor [weak self] in
                guard let self else {return}
                defer {if chat.preparationID == token {chat.progress = nil}}
                var text = ""
                var included = [Int]()
                included.reserveCapacity(indices.count)
                var lastPaint = CFAbsoluteTimeGetCurrent(), slice = lastPaint
                for (offset, page) in indices.enumerated() {
                    guard chat.preparationID == token, volume.state == state, !chat.busy else {return}
                    autoreleasepool {
                        if let value = self.pdf.page(at:page)?.visibleText, !value.isEmpty {
                            text.append("\n[第 \(page+1) 页]\n")
                            text.append(value)
                            included.append(page)
                        }
                    }
                    let now = CFAbsoluteTimeGetCurrent()
                    if now - slice >= 0.008 {
                        if now - lastPaint >= 0.08 {
                            chat.progress = (offset + 1, indices.count)
                            lastPaint = now
                        }
                        try? await Task.sleep(nanoseconds:1_000_000)
                        slice = CFAbsoluteTimeGetCurrent()
                    }
                }
                guard chat.preparationID == token, volume.state == state, chat.draft.trimmed == q else {return}
                guard !included.isEmpty else {chat.warning = "此范围没有可提取的文字。点击输入框下方的扫描图标，识别当前页。";return}
                let label = description + (included.count < indices.count ? "（仅 \(included.count) 页有文本）":"")
                chat.send(q,source:Passage(label:label,text:text,pages:included))
            }
        } catch {chat.warning = error.localizedDescription}
    }
}
