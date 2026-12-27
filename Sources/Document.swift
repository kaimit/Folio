import Cocoa
import PDFKit
import CoreText

struct Problem: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedText: String {
        // Normalize the CJK radical glyphs emitted by some embedded fonts, while preserving math and punctuation.
        guard unicodeScalars.contains(where:{(0x2e80...0x2fdf).contains($0.value)}) else {return trimmed}
        var value = ""
        for scalar in unicodeScalars {
            if (0x2e80...0x2fdf).contains(scalar.value) {value += String(scalar).precomposedStringWithCompatibilityMapping}
            else {value.unicodeScalars.append(scalar)}
        }
        return value.trimmed
    }
    var singleLine: String { split(whereSeparator: { $0.isWhitespace }).joined(separator:" ") }
}

func pageIndices(_ specification: String, count: Int) throws -> [Int] {
    var pages = IndexSet()
    let normalized = specification.replacingOccurrences(of:"，", with:",").replacingOccurrences(of:"–", with:"-").replacingOccurrences(of:"—",with:"-")
    for component in normalized.components(separatedBy:",") {
        let pair = component.components(separatedBy:"-").map { Int($0.trimmed) }
        guard (1...2).contains(pair.count), let a = pair[0], let b = pair[pair.count - 1],
              a > 0, a <= b, b <= count else { throw Problem("页码应在 1 到 \(count) 之间，例如 1, 3-5。") }
        pages.insert(integersIn: (a-1)..<b)
    }
    return Array(pages)
}
func pageRanges(_ indices: [Int]) -> String {
    IndexSet(indices).rangeView.map { $0.count == 1 ? String($0.lowerBound+1) : "\($0.lowerBound+1)-\($0.upperBound)" }.joined(separator:", ")
}

enum Hue: Int, CaseIterable, Identifiable {
    case sun, mint, sky, rose, lilac
    var id: Int { rawValue }
    var title: String { ["柠檬黄","薄荷绿","晴空蓝","珊瑚粉","丁香紫"][rawValue] }
    var color: NSColor { NSColor(rgb:[0xffdf61,0x72e3b1,0x7bd2ff,0xff91aa,0xcda6fd][rawValue]) }
}
extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat((rgb >> 8)&255)/255, blue: CGFloat(rgb&255)/255, alpha: 1)
    }
}
struct WatermarkStyle {
    var text = "仅供内部参考"
    var opacity = 0.22
    var size = 48.0
    var angle = 30.0
    var color = 0x415971
    var tiled = false
}

// A standard stamp with a vector appearance stream. Reading text and other annotations stay intact.
final class TextStamp: PDFAnnotation {
    var style = WatermarkStyle()
    static let author = "Folio · Watermark"
    override func copy(with zone:NSZone? = nil) -> Any {
        let clone = TextStamp(bounds:bounds,forType:.stamp,withProperties:nil)
        clone.style = style; clone.contents = contents; clone.userName = userName; clone.shouldPrint = shouldPrint
        return clone
    }
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let w = bounds.width, h = bounds.height
        context.clip(to:bounds)
        context.translateBy(x:bounds.midX,y:bounds.midY)
        let s = style
        let a = NSAttributedString(string:s.text, attributes:[
            .font:NSFont.systemFont(ofSize:s.size,weight:.semibold),
            .foregroundColor:NSColor(rgb:s.color).withAlphaComponent(s.opacity)])
        let line = CTLineCreateWithAttributedString(a)
        var ascent:CGFloat = 0, descent:CGFloat = 0
        let length = CTLineGetTypographicBounds(line,&ascent,&descent,nil)
        let theta = s.angle * .pi / 180
        let inkWidth = abs(cos(theta))*length + abs(sin(theta))*(ascent+descent)
        let inkHeight = abs(sin(theta))*length + abs(cos(theta))*(ascent+descent)
        let nx = s.tiled ? 2 : 1, ny = s.tiled ? 3 : 1
        let dx = w/CGFloat(nx), dy = h/CGFloat(ny)
        let scale = min(1, dx*0.88/max(inkWidth,1), dy*0.88/max(inkHeight,1))
        for row in 0..<ny {
            for col in 0..<nx {
                context.saveGState()
                context.translateBy(x:dx*(CGFloat(col)+0.5)-w/2, y:dy*(CGFloat(row)+0.5)-h/2)
                context.rotate(by:theta)
                context.scaleBy(x:scale,y:scale)
                context.textMatrix = .identity
                context.textPosition = CGPoint(x:-length/2,y:-(ascent-descent)/2)
                CTLineDraw(line,context)
                context.restoreGState()
            }
        }
    }
}
extension PDFAnnotation {
    var subtype: String { (type ?? "").trimmingCharacters(in:CharacterSet(charactersIn:"/")) }
    var isWatermark: Bool { subtype == "Stamp" && userName == TextStamp.author }
    var isReaderAnnotation: Bool { ["Highlight","Underline","StrikeOut","Text","FreeText"].contains(subtype) }
    var kindTitle: String {
        switch subtype {
        case "Highlight":return "高亮"
        case "Underline":return "下划线"
        case "StrikeOut":return "删除线"
        default:return "笔记"
        }
    }
    var quotedText: String {
        guard let page, ["Highlight","Underline","StrikeOut"].contains(subtype) else {return ""}
        let area = bounds.intersection(page.bounds(for:.cropBox))
        guard !area.isEmpty else {return ""}
        page.prepareVisibleText()
        return page.selection(for:area)?.string?.normalizedText ?? ""
    }
}
typealias Mark = (page:PDFPage, annotation:PDFAnnotation)
struct Change {
    let name: String
    let structural: Bool
    let resizing: Bool
    var relayout:Bool {structural || resizing}
    let target: Int
    let previous: Int
    let pages: [PDFPage]
    let apply: () -> Void
    let reverse: () -> Void
    var identity = UUID()
    init(_ name:String, target:Int, previous:Int? = nil, changed:[PDFPage] = [], structural:Bool = false, resizing:Bool = false,
         apply:@escaping ()->Void, reverse:@escaping ()->Void) {
        self.name = name; self.target = target; self.previous = previous ?? target
        self.structural = structural; self.resizing = resizing; pages = changed; self.apply = apply; self.reverse = reverse
    }
}
struct ImportedPages {
    let display: [PDFPage]
    let pristine: [PDFPage]
}

// Track the exact file opened, including replacement by another application.
struct FileRevision: Equatable {
    let target:URL
    let device:UInt64
    let inode:UInt64
    let size:UInt64
    let modified:Date
    init?(_ url:URL) {
        target = url.resolvingSymlinksInPath().standardizedFileURL
        guard let attributes = try? FileManager.default.attributesOfItem(atPath:target.path),
              let id = attributes[.systemFileNumber] as? NSNumber,
              let volume = attributes[.systemNumber] as? NSNumber,
              let length = attributes[.size] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else {return nil}
        device = volume.uint64Value
        inode = id.uint64Value
        size = length.uint64Value
        modified = date
    }
    func identifies(_ other:FileRevision?) -> Bool {
        guard let other else {return false}
        return device == other.device && inode == other.inode
    }
}

extension CGPDFDocument {
    var containsAttachments:Bool {
        guard let catalog else {return false}
        var names:CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(catalog,"Names",&names)
        var object:CGPDFObjectRef?
        return (names.map{CGPDFDictionaryGetObject($0,"EmbeddedFiles",&object)} ?? false)
            || CGPDFDictionaryGetObject(catalog,"AF",&object)
            || CGPDFDictionaryGetObject(catalog,"Collection",&object)
    }
    var hasSignatureFlags:Bool {
        guard let catalog else {return false}
        var form:CGPDFDictionaryRef?,permissions:CGPDFDictionaryRef?,object:CGPDFObjectRef?
        if CGPDFDictionaryGetDictionary(catalog,"Perms",&permissions),let permissions,
           CGPDFDictionaryGetObject(permissions,"DocMDP",&object) {return true}
        var flags:CGPDFInteger = 0
        return CGPDFDictionaryGetDictionary(catalog,"AcroForm",&form) && form.map {
            CGPDFDictionaryGetInteger($0,"SigFlags",&flags) && flags & 1 != 0
        } == true
    }
}

final class Volume {
    let pdf: PDFDocument
    // On macOS 14, PDFKit text extraction can mutate a CID font's ToUnicode map on write.
    // Keep a file-backed second document that is never searched, rendered or selected.
    // Its pages stay lazy. Mirror page operations and copy edited annotations at export time.
    private let pristine: PDFDocument?
    private let modified = NSHashTable<PDFPage>(options:.strongMemory)
    private let resized = NSHashTable<PDFPage>(options:.strongMemory)
    private var past:[Change] = [], future:[Change] = []
    private var initial = UUID(), saved: UUID?
    var state: UUID { past.last?.identity ?? initial }
    var dirty: Bool { state != saved }
    var undoName:String? {past.last?.name}
    var redoName:String? {future.last?.name}
    var count: Int { pdf.pageCount }
    var canAnnotate:Bool {pristine != nil && !pdf.isEncrypted && pdf.allowsCommenting}
    var canOrganize:Bool {pristine != nil && !pdf.isEncrypted && pdf.allowsDocumentAssembly}
    var hasChangedPages = false
    var edited = Set<ObjectIdentifier>()
    init(_ pdf:PDFDocument) {
        self.pdf = pdf
        if !pdf.isEncrypted,let url = pdf.documentURL,let source = PDFDocument(url:url),source.pageCount == pdf.pageCount {
            pristine = source
        } else {pristine = nil}
        saved = initial
    }
    func exportDocument() throws -> PDFDocument {
        guard let source = pristine,source.pageCount == pdf.pageCount else {throw Problem("无法验证原始 PDF 的页面，请保留原文件后重试。")}
        for active in modified.allObjects where active.document === pdf {
            let index = pdf.index(for:active)
            guard index >= 0,index < count,let target = source.page(at:index) else {continue}
            // Leave links, form widgets, existing stamps and other embedded objects alone.
            let existing = target.annotations
            for (n,mark) in existing.enumerated() where mark.isReaderAnnotation || mark.isWatermark {
                let popup = mark.popup
                // PDFKit can give a Text annotation a second wrapper for its
                // popup on reopen. Only remove a paired Folio popup, never the
                // independent popup of an unrelated annotation.
                let paired:PDFAnnotation? = {
                    guard popup != nil,mark.subtype == "Text",mark.userName == "Folio",n+1<existing.count else {return nil}
                    let next = existing[n+1]
                    guard next.subtype == "Popup",next.contents == mark.contents else {return nil}
                    return next
                }()
                target.removeAnnotation(mark)
                if let item = paired ?? popup,target.annotations.contains(where:{$0 === item}) {target.removeAnnotation(item)}
            }
            for mark in active.annotations where mark.isReaderAnnotation || mark.isWatermark {
                guard let copy = mark.copy() as? PDFAnnotation else {throw Problem("复制第 \(index+1) 页批注失败。")}
                target.addAnnotation(copy)
            }
        }
        return source
    }
    // Collect expectations on the UI thread. While the compression sheet is
    // preparing a draft, only the serial writer touches the export document.
    struct WritePlan {
        fileprivate let document:PDFDocument
        fileprivate let marks:[Int:[String]]
        fileprivate let frames:[Int:PageGeometry]
        fileprivate let attachments:Bool

        func write(to url:URL,expected:FileRevision? = nil) throws {
            try Volume.export(document,to:url,expected:expected) { check in
                if attachments && check.documentRef?.containsAttachments != true {
                    throw Problem("无法完整保留嵌入附件，已停止写入，原件未更改。")
                }
                for (i,contents) in marks {
                    guard let page = check.page(at:i), Volume.markContents(page) == contents else {
                        throw Problem("第 \(i+1) 页批注未能完整写入，原文件未更改。")
                    }
                }
                for (i,geometry) in frames {
                    guard let page = check.page(at:i),geometry.matches(page) else {
                        throw Problem("第 \(i+1) 页裁剪范围校验失败，原文件未更改。")
                    }
                }
            }
        }
    }
    func prepareWrite() throws -> WritePlan {
        let document = try exportDocument()
        // Force a complete serialization. PDFKit's incremental writer can
        // ignore copied annotations and in-memory page box changes.
        if modified.count > 0 || resized.count > 0 || hasChangedPages {
            document.insert(PDFPage(),at:document.pageCount)
            document.removePage(at:document.pageCount-1)
        }
        var marks = [Int:[String]](), frames = [Int:PageGeometry]()
        for page in modified.allObjects where page.document === pdf {
            let i = pdf.index(for:page)
            if (0..<count).contains(i) {marks[i] = Self.markContents(page)}
        }
        for page in resized.allObjects where page.document === pdf {
            let i = pdf.index(for:page)
            if (0..<count).contains(i) {
                guard let geometry = PageGeometry(page) else {throw Problem("无法校验第 \(i+1) 页的尺寸。")}
                frames[i] = geometry
            }
        }
        return WritePlan(document:document,marks:marks,frames:frames,attachments:pdf.documentRef?.containsAttachments == true)
    }
    func write(to url:URL, expected:FileRevision? = nil) throws {
        try prepareWrite().write(to:url,expected:expected)
    }
    private static func markContents(_ page:PDFPage) -> [String] {
        page.annotations.filter {$0.isReaderAnnotation || $0.isWatermark}.map {
            $0.subtype + "\n" + ($0.contents ?? "").replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        }.sorted()
    }

    func track(_ change:Change) {
        if change.structural {hasChangedPages = true}
        for page in change.pages {
            edited.insert(ObjectIdentifier(page))
            if change.resizing {resized.add(page)} else {modified.add(page)}
        }
    }
    func commit(_ c: Change) {
        c.apply(); track(c); past.append(c); future.removeAll()
        if past.count > 80 {initial = past.removeFirst().identity}
    }
    @discardableResult func undo() -> Change? {
        guard let c = past.popLast() else {return nil}
        c.reverse(); track(c); future.append(c); return c
    }
    @discardableResult func redo() -> Change? {
        guard let c = future.popLast() else {return nil}
        c.apply(); track(c); past.append(c); return c
    }
    func markSaved() {saved = state}
    func checkPages(_ indices:[Int]) throws {
        guard canOrganize else {throw Problem("此文档为只读，无法修改页面。")}
        guard !indices.isEmpty, indices == Array(IndexSet(indices.filter{$0 >= 0 && $0 < count})) else {throw Problem("请检查所选页码。")}
    }
    func cropping(_ indices:[Int],to rect:CGRect,current:Int) throws -> Change {
        try checkPages(indices)
        guard pdf.allowsDocumentChanges else {throw Problem("文档不允许裁剪页面。")}
        struct Edit {
            let page:PDFPage
            let shadow:PDFPage
            let before:CGRect
            let after:CGRect
            func set(_ value:CGRect) {
                page.setBounds(value,for:.cropBox)
                shadow.setBounds(value,for:.cropBox)
            }
        }
        var edits = [Edit]()
        for i in indices {
            guard let page = pdf.page(at:i),let other = pristine?.page(at:i),let g = PageGeometry(page) else {
                throw Problem("无法读取第 \(i+1) 页的尺寸。")
            }
            let after = try g.box(rect)
            let old = g.crop
            if abs(old.minX-after.minX)>0.001 || abs(old.minY-after.minY)>0.001 ||
                abs(old.maxX-after.maxX)>0.001 || abs(old.maxY-after.maxY)>0.001 {
                edits.append(Edit(page:page,shadow:other,before:old,after:after))
            }
        }
        guard !edits.isEmpty else {throw Problem("所选页面已是这个范围，请拖动裁剪框或调整边距。")}
        let title = rect == PageGeometry.full ? "恢复整页":"裁剪页面"
        return Change(title,target:indices.contains(current) ? current:indices[0],
                      previous:current,changed:edits.map{$0.page},resizing:true,
                      apply:{for e in edits {e.set(e.after)}},
                      reverse:{for e in edits {e.set(e.before)}})
    }
    func removing(_ indices:[Int], current:Int) throws -> Change {
        try checkPages(indices)
        guard indices.count < count else {throw Problem("至少需要保留一页。")}
        let pairs = indices.compactMap { i -> (Int,PDFPage,PDFPage)? in
            guard let page = pdf.page(at:i), let other = pristine?.page(at:i) else {return nil}
            return (i,page,other)
        }
        guard pairs.count == indices.count else {throw Problem("部分页面无法读取。")}
        return Change("删除页面",target:min(indices[0],count-indices.count-1),previous:current,structural:true,apply:{ [pdf,pristine] in
            for (i,_,_) in pairs.reversed() {pdf.removePage(at:i);pristine?.removePage(at:i)}
        },reverse:{ [pdf,pristine] in
            for (i,page,other) in pairs {pdf.insert(page,at:i);pristine?.insert(other,at:i)}
        })
    }
    func rotating(_ indices:[Int], by angle:Int, current:Int) throws -> Change {
        try checkPages(indices)
        let pairs = indices.compactMap { i -> (PDFPage,PDFPage,Int)? in
            guard let p = pdf.page(at:i),let other = pristine?.page(at:i) else {return nil}
            return (p,other,p.rotation)
        }
        guard pairs.count == indices.count else {throw Problem("无法读取所选页面。")}
        return Change("旋转页面",target:current,structural:true,apply:{
            for (page,other,old) in pairs {page.rotation = (old+angle+360)%360;other.rotation = page.rotation}
        },reverse:{ for (page,other,old) in pairs {page.rotation = old;other.rotation = old} })
    }
    func moving(_ i:Int, to j:Int) throws -> Change {
        try checkPages([i]); try checkPages([j])
        guard i != j, let page = pdf.page(at:i),let other = pristine?.page(at:i) else {throw Problem("请选择其他位置。")}
        return Change("移动页面",target:j,previous:i,structural:true,apply:{ [pdf,pristine] in
            pdf.removePage(at:i); pdf.insert(page,at:j);pristine?.removePage(at:i);pristine?.insert(other,at:j)
        },reverse:{ [pdf,pristine] in
            pdf.removePage(at:j); pdf.insert(page,at:i);pristine?.removePage(at:j);pristine?.insert(other,at:i)
        })
    }
    static func importedPages(_ urls:[URL]) throws -> ImportedPages {
        var pages = [PDFPage](), clean = [PDFPage]()
        for url in urls {
            guard let source = PDFDocument(url:url), source.pageCount>0, !source.isEncrypted,
                  source.allowsDocumentAssembly,let shadow = PDFDocument(url:url),shadow.pageCount == source.pageCount else {throw Problem("无法合并「\(url.lastPathComponent)」，请确认文件有效且未加密。")}
            for i in 0..<source.pageCount {
                guard let page = source.page(at:i)?.copy() as? PDFPage,let duplicate = shadow.page(at:i)?.copy() as? PDFPage else {throw Problem("读取第 \(i+1) 页失败。")}
                pages.append(page);clean.append(duplicate)
            }
        }
        return ImportedPages(display:pages,pristine:clean)
    }
    func inserting(_ batch:ImportedPages, at i:Int, current:Int) throws -> Change {
        let pages = batch.display
        guard canOrganize, (0...count).contains(i), !pages.isEmpty else {throw Problem("无法插入页面。")}
        return Change("合并 PDF",target:i,previous:current,structural:true,apply:{ [pdf,pristine] in
            for (n,page) in pages.enumerated() {pdf.insert(page,at:i+n);pristine?.insert(batch.pristine[n],at:i+n)}
        },reverse:{ [pdf,pristine] in
            for n in pages.indices.reversed() {pdf.removePage(at:i+n);pristine?.removePage(at:i+n)}
        })
    }
    func annotationChange(_ title:String, adding:[Mark] = [], deleting:[Mark] = [], focus:Int? = nil) throws -> Change {
        guard canAnnotate else {throw Problem("此文档为只读，无法添加或修改批注。")}
        let all = adding + deleting
        guard let first = all.first else {throw Problem("没有可以处理的批注。")}
        return Change(title,target:focus ?? pdf.index(for:first.page),changed:all.map{$0.page},apply:{
            for (p,a) in deleting {p.removeAnnotation(a)}
            for (p,a) in adding {p.addAnnotation(a)}
        },reverse:{
            for (p,a) in adding {p.removeAnnotation(a)}
            for (p,a) in deleting {p.addAnnotation(a)}
        })
    }
    func markup(_ selection:PDFSelection, color:Hue, underline:Bool = false, note:String? = nil) throws -> Change {
        var additions:[Mark] = []
        let split = selection.selectionsByLine()
        for page in selection.pages {
            let lines = split.filter{$0.pages.contains(page)}.map{$0.bounds(for:page)}.filter{!$0.isEmpty && !$0.isInfinite}
            guard !lines.isEmpty else {continue}
            let rect = lines.reduce(CGRect.null){$0.union($1)}
            let a = PDFAnnotation(bounds:rect, forType:underline ? .underline:.highlight, withProperties:nil)
            a.quadrilateralPoints = lines.flatMap { b -> [NSValue] in
                let x0 = b.minX-rect.minX, x1 = b.maxX-rect.minX, y0 = b.minY-rect.minY,y1 = b.maxY-rect.minY
                return [(x0,y1),(x1,y1),(x0,y0),(x1,y0)].map{NSValue(point:CGPoint(x:$0.0,y:$0.1))}
            }
            a.color = color.color
            a.userName = "Folio"
            a.contents = note
            a.shouldPrint = true
            additions.append((page,a))
        }
        return try annotationChange(note != nil ? "选文笔记":(underline ? "下划线":"高亮"),adding:additions)
    }
    func note(_ text:String, on i:Int, position:CGPoint? = nil) throws -> Change {
        guard let p = pdf.page(at:i), !text.trimmed.isEmpty else {throw Problem("请填写笔记。")}
        let b = p.bounds(for:.cropBox)
        let n = p.annotations.filter{$0.subtype == "Text"}.count
        let origin = position ?? CGPoint(x:b.maxX-36,y:b.maxY-44-CGFloat(n%max(1,Int(b.height/32)-2))*30)
        let rect = CGRect(x:max(b.minX,min(origin.x,b.maxX-24)),y:max(b.minY,min(origin.y,b.maxY-24)),width:24,height:24)
        let a = PDFAnnotation(bounds:rect,forType:.text,withProperties:nil)
        a.userName = "Folio"; a.contents = text; a.iconType = .comment; a.color = Hue.sun.color; a.shouldPrint = true
        return try annotationChange("添加笔记",adding:[(p,a)])
    }
    func update(_ a:PDFAnnotation, text:String) throws -> Change {
        guard canAnnotate, let p = a.page else {throw Problem("无法修改此笔记。")}
        let old = a.contents
        return Change("编辑笔记",target:pdf.index(for:p),changed:[p],apply:{a.contents = text},reverse:{a.contents = old})
    }
    func watermark(_ style:WatermarkStyle?, indices:[Int], current:Int) throws -> Change {
        var old:[Mark] = [], new:[Mark] = []
        for i in indices {
            guard let page = pdf.page(at:i) else {throw Problem("页码超出范围。")}
            for a in page.annotations where a.isWatermark {old.append((page,a))}
            if let s = style, !s.text.trimmed.isEmpty {
                let a = TextStamp(bounds:page.bounds(for:.cropBox),forType:.stamp,withProperties:nil)
                a.contents = s.text
                a.userName = TextStamp.author; a.style = s; a.shouldPrint = true
                new.append((page,a))
            }
        }
        return try annotationChange(new.isEmpty ? "移除水印":"添加水印", adding:new,deleting:old,focus:current)
    }
    func extract(_ indices:[Int]) throws -> PDFDocument {
        try checkPages(indices)
        guard pdf.allowsCopying else {throw Problem("此文档禁止复制。")}
        let result = PDFDocument()
        let clean = try exportDocument()
        for i in indices {
            guard let p = clean.page(at:i)?.copy() as? PDFPage else {throw Problem("提取页面失败。")}
            result.insert(p,at:result.pageCount)
        }
        return result
    }
    static func export(_ doc:PDFDocument, to url:URL, expected:FileRevision? = nil, validate:((PDFDocument) throws -> Void)? = nil) throws {
        guard !doc.isEncrypted, doc.pageCount > 0 else {throw Problem("无法导出加密文档或空文档。")}
        let temp = url.deletingLastPathComponent().appendingPathComponent(".Folio-\(UUID().uuidString).pdf")
        let fm = FileManager.default
        defer {if fm.fileExists(atPath:temp.path) {try? fm.removeItem(at:temp)}}
        guard doc.write(to:temp), let check = PDFDocument(url:temp), check.pageCount == doc.pageCount,
              check.page(at:check.pageCount-1) != nil else {throw Problem("写入校验失败，原文件未更改。")}
        try validate?(check)
        if let expected,FileRevision(url) != expected {
            throw Problem("写入期间原件已被其他应用更改。为避免覆盖，已停止保存。可用 ⇧⌘S 另存为。")
        }
        if fm.fileExists(atPath:url.path) {
            _ = try fm.replaceItemAt(url,withItemAt:temp)
        } else {try fm.moveItem(at:temp,to:url)}
    }
}
