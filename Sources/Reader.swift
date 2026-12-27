import SwiftUI
import PDFKit
import UniformTypeIdentifiers

enum Pane:String,CaseIterable {
    case pages = "页面", outline = "目录", notes = "批注"
}
enum Fit {case width, page, manual, reading}
enum Panel:Int,Identifiable {
    case note, mark, settings, organize, merge, help, ocr, crop, compress
    var id:Int {rawValue}
}
struct OutlineItem:Identifiable {
    let id = UUID()
    let title:String
    let page:Int
    let level:Int
    let destination:PDFDestination
}
struct NoteItem:Identifiable {
    let id = UUID()
    let index:Int
    let mark: PDFAnnotation
    let quote:String
}
class PageCanvas: PDFView {
    weak var owner:Reader?
    var readableSelection:PDFSelection? {
        guard let document else {return nil}
        return currentSelection?.clipped(to:document)
    }
    override func copy(_ sender:Any?) {
        if let selection = currentSelection,!selection.insideCrop {
            guard let visible = readableSelection else {return}
            setCurrentSelection(visible,animate:false)
        }
        super.copy(sender)
    }
    override func setFrameSize(_ newSize:NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed {owner?.queueFit()}
    }
}
struct CanvasHost:NSViewRepresentable {
    let reader: Reader
    func makeNSView(context:Context) -> PageCanvas {reader.canvas}
    func updateNSView(_ nsView:PageCanvas,context:Context) {}
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:PageCanvas,context:Context) -> CGSize? {
        guard let w = proposal.width, let h = proposal.height else {return nil}
        return CGSize(width:w,height:h)
    }
}
final class Thumbnails {
    let cache = NSCache<NSNumber,NSImage>()
    private let queue = DispatchQueue(label:"folio.thumbs",qos:.utility)
    private var source:PDFDocument?
    let url:URL
    init(_ url:URL) {
        self.url = url
        cache.totalCostLimit = 20*1024*1024; cache.countLimit = 75
    }
    func thumbnail(index:Int, original:Bool, page:PDFPage, done:@escaping(NSImage)->Void) -> DispatchWorkItem {
        let size = NSSize(width:264,height:310)
        let work = DispatchWorkItem { [weak self] in
            guard let self else {return}
            autoreleasepool {
                let p:PDFPage?
                if original {
                    if self.source == nil {self.source = PDFDocument(url:self.url)}
                    p = self.source?.page(at:index)
                } else { p = page }
                guard let image = p?.thumbnail(of:size,for:.cropBox) else {return}
                DispatchQueue.main.async {
                    self.cache.setObject(image,forKey:index as NSNumber,cost:330000)
                    done(image)
                }
            }
        }
        if original {queue.async(execute:work)}
        else { DispatchQueue.main.async(execute:work) }
        return work
    }
}
final class Reader:NSObject,ObservableObject, PDFDocumentDelegate {
    let canvas = PageCanvas(frame:NSRect(x:0,y:0,width:680,height:700))
    var volume = Volume(PDFDocument())
    var pdf:PDFDocument {volume.pdf}
    var fileURL:URL?
    var isSample = false
    var fileRevision:FileRevision?
    #if DEBUG
    weak var compressionCheck:CompressionSession?
    #endif
    var thumbs = Thumbnails(URL(fileURLWithPath:"/"))
    weak var window:NSWindow?
    let chat = Conversation()
    @Published var title = "Folio"
    @Published var count = 0
    @Published var current = 0
    @Published var scale = 100
    @Published var fit:Fit = .width
    @Published var left = true
    @Published var right = true
    @Published var pane:Pane = .pages
    @Published var hue = Hue.sun
    @Published var panel:Panel?
    @Published var finding = false
    @Published var query = ""
    @Published var found = 0
    @Published var matchIndex = 0
    @Published var searching = false
    @Published var dirty = false
    @Published var revision = 0
    @Published var outline:[OutlineItem] = []
    @Published var notes:[NoteItem] = []
    @Published var scanning = false
    @Published var editingAnnotation:PDFAnnotation?
    @Published var loading = ""
    @Published var banner = ""
    @Published var floatPoint:CGPoint?
    @Published var mergeURLs:[URL] = []
    @Published var startingOperation:PageOperation = .rotate
    @Published var targetedPage = 0
    @Published var single = false
    var savedSelection:PDFSelection?
    var notePage = 0
    var noteText = ""
    var tempQuote = false
    var positionKey:String?
    var switching = false

    var matches:[PDFSelection] = []
    // In continuous mode PDFView picks the page occupying the most space.
    // Keep an explicitly selected short sheet active while it is fully visible.
    private weak var anchoredPage:PDFPage?
    private var fitQueued = false
    var pendingBanner:DispatchWorkItem?
    var scanID = UUID()
    var loadID = UUID()
    var monitor:Any?
    var firstVisible: (() -> Void)?
    static let demo = Bundle.main.url(forResource:"Coast",withExtension:"pdf")!

    override init() {
        super.init()
        canvas.owner = self
        canvas.displayMode = .singlePageContinuous
        canvas.displayDirection = .vertical
        canvas.displayBox = .cropBox
        canvas.pageBreakMargins = NSEdgeInsets(top:10,left:10,bottom:10,right:10)
        canvas.backgroundColor = NSColor(rgb:0xe6ebee)
        canvas.displaysPageBreaks = true
        canvas.autoScales = false; canvas.minScaleFactor = 0.05; canvas.maxScaleFactor = 10
        canvas.acceptsDraggedFiles = false
        canvas.enableDataDetectors = false
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(updatePage),name:.PDFViewPageChanged,object:canvas)
        nc.addObserver(self,selector:#selector(updateScale),name:.PDFViewScaleChanged,object:canvas)
        nc.addObserver(self,selector:#selector(finishedFind(_:)),name:.PDFDocumentDidEndFind,object:nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.scrollWheel,.magnify,.keyDown]) { [weak self] event in
            self?.event(event)
        }
    }
    deinit {
        if let monitor {NSEvent.removeMonitor(monitor)}
        NotificationCenter.default.removeObserver(self)
    }
    func event(_ event:NSEvent) -> NSEvent? {
        guard event.window === window, panel == nil, count>0, !switching, loading.isEmpty else {return event}
        if event.type == .keyDown {
            if event.keyCode == 53 {
                if floatPoint != nil { clearSelection(); return nil }
                if finding { closeSearch(); return nil }
            }
            if !(window?.firstResponder is NSTextView),event.modifierFlags.intersection([.control,.command,.option,.shift]).isEmpty {
                switch event.keyCode {
                case 123: go(current-1);return nil
                case 124: go(current+1);return nil
                default: break
                }
            }
            return event
        }
        let pt = canvas.convert(event.locationInWindow,from:nil)
        guard canvas.bounds.contains(pt) else {return event}
        if event.type == .scrollWheel || event.type == .magnify {
            if floatPoint != nil {floatPoint = nil}
            if event.type == .magnify { fit = .manual }
            if anchoredPage != nil,event.type == .scrollWheel {
                releasePageAnchor()
            }
        }
        if let anchor = floatPoint {
            let top = canvas.isFlipped ? pt.y:canvas.bounds.height-pt.y
            if abs(pt.x-anchor.x)<=166 && abs(top-anchor.y)<=23 {return event}
        }
        if let container = window?.contentView {
            let hit = container.hitTest(container.convert(event.locationInWindow,from:nil))
            if hit !== canvas && hit?.isDescendant(of:canvas) != true {return event}
        }
        #if DEBUG
        if event.type == .leftMouseDown || event.type == .leftMouseUp {print("PDF mouse",event.type.rawValue,pt)}
        #endif
        if event.type == .leftMouseDown {
            floatPoint = nil
            if anchoredPage != nil,canvas.page(for:pt,nearest:false) !== anchoredPage {releasePageAnchor()}
            if let page = canvas.page(for:pt,nearest:false) {
                page.prepareVisibleText()
                let p = canvas.convert(pt,to:page)
                if let mark = page.annotations.reversed().first(where:{$0.subtype == "Text" && $0.bounds.contains(p)}) {
                    editNote(mark)
                    return nil
                }
            }
        }
        if event.type == .leftMouseUp {
            DispatchQueue.main.async { [weak self] in self?.inspectSelection(show:true) }
        }
        return event
    }
    func inspectSelection(show:Bool) {
        guard let s = canvas.readableSelection, let text = s.string?.normalizedText, !text.isEmpty else {
            floatPoint = nil
            if tempQuote {unquote()}
            return
        }
        if pdf.allowsCopying && (chat.scope == .page || chat.scope == .selection) {
            chat.quote = passage(s); chat.scope = .selection; tempQuote = true
        }
        guard show, let p = s.pages.last else {return}
        let b = canvas.convert(s.bounds(for:p),from:p)
        let y = canvas.isFlipped ? b.minY:canvas.bounds.height-b.maxY
        let x = max(166,min(canvas.bounds.width-166,b.midX))
        let top = y > 58 ? y-31 : min(canvas.bounds.height-28,y+b.height+32)
        floatPoint = CGPoint(x:x,y:max(26,top))
    }
    func unquote() {
        tempQuote = false; chat.quote = nil
        if chat.scope == .selection {chat.scope = .page}
    }
    func clearSelection() {
        floatPoint = nil; canvas.clearSelection()
        if tempQuote {unquote()}
    }
    func copySelection() {
        guard pdf.allowsCopying else {say("此文档不允许复制");return}
        canvas.copy(nil); floatPoint = nil; say("已复制选文")
    }
    func releasePageAnchor() {
        guard anchoredPage != nil else {return}
        anchoredPage = nil
        DispatchQueue.main.async {[weak self] in self?.updatePage()}
    }
    @objc func updatePage() {
        guard !switching, let p = canvas.currentPage else {return}
        if let page = anchoredPage,page.document === pdf,canvas.document === pdf,page !== p {
            let b = canvas.convert(page.bounds(for:.cropBox),from:page)
            if b.minY >= -2 && b.maxY <= canvas.bounds.height+2 {return}
            anchoredPage = nil
        }
        let i = pdf.index(for:p)
        guard i>=0 && i<count && current != i else {return}
        current = i; floatPoint = nil
        if let key = positionKey { UserDefaults.standard.set(i,forKey:key) }
        if single {queueFit()}
    }
    @objc func updateScale() {
        guard !switching else {return}
        let n = Int((canvas.scaleFactor*100).rounded())
        if scale != n {scale = n}
    }
    func sidebarResized() {
        // Respect explicit full-page mode. Fixed zoom and the sample's opening
        // zoom switch to fit-width as soon as the reader divider is moved.
        if fit == .manual || fit == .reading {fit = .width}
        if floatPoint != nil {floatPoint = nil}
        queueFit()
    }
    func queueFit() {
        guard count>0, !switching, fit != .manual, !fitQueued else {return}
        // Coalesce layout callbacks for this run loop without waiting for drag end.
        fitQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            self.fitQueued = false
            self.adjust()
        }
    }
    func adjust(_ mode:Fit? = nil) {
        if let mode {fit = mode;floatPoint = nil}
        guard fit != .manual, canvas.bounds.width>80, canvas.bounds.height>80, let p = pdf.page(at:current) else{return}
        let b = p.bounds(for:.cropBox)
        let rotated = abs(p.rotation)%180 != 0
        let w = rotated ? b.height:b.width, h = rotated ? b.width:b.height
        guard w>0 && h>0 else {return}
        let width = (canvas.bounds.width-48)/w, height = (canvas.bounds.height-32)/h
        let option = fit == .reading ? min(width,1.16) : (fit == .width ? width:min(width,height))
        let factor = max(0.05,min(10,option))
        if abs(factor-canvas.scaleFactor)>0.001 {
            // Anchor the top of the visible page. PDFView normally zooms around
            // the center, which pushes the first visible line out of the viewport.
            let point = CGPoint(x:canvas.bounds.midX,y:canvas.isFlipped ? 0:canvas.bounds.height)
            let anchor = canvas.convert(point,to:p)
            let preserve = canvas.currentPage === p && fit == .width
            canvas.scaleFactor = factor
            if preserve,let view = canvas.documentView,let scroller = view.enclosingScrollView {
                canvas.layoutSubtreeIfNeeded()
                let clip = scroller.contentView
                let from = view.convert(point,from:canvas)
                let to = view.convert(canvas.convert(anchor,from:p),from:canvas)
                var target = clip.bounds
                target.origin.y += to.y - from.y
                if abs(to.y-from.y)>0.5 {
                    clip.scroll(to:clip.constrainBoundsRect(target).origin)
                    scroller.reflectScrolledClipView(clip)
                }
            }
        }
        updateScale()
    }
    func zoom(_ multiplier:CGFloat, exact:Bool = false) {
        fit = .manual; floatPoint = nil
        canvas.scaleFactor = min(10,max(0.05,exact ? multiplier:canvas.scaleFactor*multiplier))
        updateScale()
    }
    func toggleSingle() {
        let index = current; single.toggle()
        switching = true
        canvas.displayMode = single ? .singlePage:.singlePageContinuous
        switching = false; current = index; adjust(); go(index,top:true)
    }
    func go(_ i:Int,top:Bool = true) {
        guard (0..<count).contains(i),let page = pdf.page(at:i) else {return}
        floatPoint = nil
        anchoredPage = nil
        let wasSwitching = switching
        switching = true
        if current != i {current = i;adjust()}
        let b = page.bounds(for:.cropBox)
        if top && page.rotation%360 == 0 {
            canvas.go(to:PDFDestination(page:page,at:NSPoint(x:b.minX-24/max(0.1,canvas.scaleFactor),y:b.maxY+16/max(0.1,canvas.scaleFactor))))
        } else {canvas.go(to:page)}
        if !single,canvas.convert(b,from:page).height <= canvas.bounds.height*0.6 {anchoredPage = page}
        switching = wasSwitching
        updateScale()
        if let key = positionKey {UserDefaults.standard.set(i,forKey:key)}
        if single {adjust()}
    }
    func say(_ message:String) {
        pendingBanner?.cancel(); banner = message
        let job = DispatchWorkItem { [weak self] in self?.banner = "" }
        pendingBanner = job; DispatchQueue.main.asyncAfter(deadline:.now()+2.6,execute:job)
    }
    func alert(_ message:String, _ description:String = "") {
        let a = NSAlert(); a.messageText = message; a.informativeText = description; a.addButton(withTitle:"知道了")
        a.runModal()
    }
    func promptSave() -> Bool {
        if !loading.isEmpty {return false}
        guard dirty else {return true}
        let a = NSAlert(); a.messageText = "保存对“\(title)”的更改？"
        a.informativeText = "未保存的页面编辑、笔记和高亮将丢失。"
        a.addButton(withTitle:isSample ? "另存为…":"保存")
        a.addButton(withTitle:"取消")
        a.addButton(withTitle:"放弃更改").hasDestructiveAction = true
        switch a.runModal() {
        case .alertFirstButtonReturn:return save()
        case .alertThirdButtonReturn:return true
        default:return false
        }
    }
    func openPanel() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.pdf]; p.allowsMultipleSelection = false; p.prompt = "打开"
        if p.runModal() == .OK, let u = p.url {open(u)}
    }
    func open(_ url:URL) {
        if !loading.isEmpty && count == 0 {loading = "";loadID = UUID()}
        guard loading.isEmpty, panel == nil, promptSave() else {return}
        guard url.isFileURL else {alert("请选择本地 PDF 文件");return}
        let token = UUID(); loadID = token
        loading = "正在打开…"
        DispatchQueue.global(qos:.userInitiated).async {
            let openedRevision = FileRevision(url)
            let doc = PDFDocument(url:url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadID == token else {return}
                self.loading = ""
                guard let doc else {self.openError(url);return}
                if doc.isLocked {
                    let dialog = NSAlert(); dialog.messageText = "此 PDF 需要密码"
                    let input = NSSecureTextField(frame:NSRect(x:0,y:0,width:300,height:26))
                    dialog.accessoryView = input; dialog.window.initialFirstResponder = input
                    dialog.addButton(withTitle:"打开");dialog.addButton(withTitle:"取消")
                    while doc.isLocked {
                        guard dialog.runModal() == .alertFirstButtonReturn else {self.fallback();return}
                        if !doc.unlock(withPassword:input.stringValue) {dialog.informativeText = "密码不正确，请重试。"}
                    }
                }
                guard doc.pageCount>0, doc.page(at:0) != nil else {self.openError(url);return}
                self.install(doc,url:url,openedRevision:openedRevision)
            }
        }
    }
    func fallback() {if count == 0 && fileURL == nil {open(Self.demo)}}
    func openError(_ url: URL) {
        alert("无法打开“\(url.lastPathComponent)”","请检查文件是否有效、是否有读取权限。")
        if url != Self.demo {fallback()}
    }
    func install(_ doc:PDFDocument,url:URL,openedRevision:FileRevision? = nil) {
        switching = true
        anchoredPage = nil
        scanID = UUID()
        closeSearch(); clearSelection(); chat.reset()
        pdf.delegate = nil; canvas.document = nil
        volume = Volume(doc); doc.delegate = self
        fileURL = url
        fileRevision = openedRevision ?? FileRevision(url)
        isSample = url.resolvingSymlinksInPath() == Self.demo.resolvingSymlinksInPath()
        #if DEBUG
        if !isSample && ProcessInfo.processInfo.environment["FOLIO_BENCH"] == nil && ProcessInfo.processInfo.environment["FOLIO_QA"] == nil {NSDocumentController.shared.noteNewRecentDocumentURL(url)}
        #else
        if !isSample { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        #endif
        title = isSample ? "潮汐之间.pdf":url.lastPathComponent
        window?.title = title
        positionKey = isSample ? nil:Self.readingKey(url)
        count = volume.count; current = min(count-1,max(0,positionKey.map{UserDefaults.standard.integer(forKey:$0)} ?? 0))
        dirty = false; revision += 1; thumbs = Thumbnails(url)
        pane = .pages; notes = []; outline = []; scanning = false
        single = count > 800
        canvas.displayMode = single ? .singlePage:.singlePageContinuous
        doc.page(at:current)?.prepareVisibleText()
        canvas.document = doc
        fit = isSample ? .reading:.width
        let index = current
        switching = false
        adjust()
        go(index)
        window?.makeFirstResponder(canvas)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pdf === doc else {return}
            self.adjust()
            self.go(index)
            self.firstVisible?()
            if doc.isEncrypted {self.say("已解锁 · 加密文件以只读方式打开")}
            else if self.single {self.say("长文档已启用单页模式，可在缩放菜单切换")}
        }
    }
    static func readingKey(_ u:URL) -> String {
        let hash = u.path.utf8.reduce(UInt64(14695981039346656037)){($0 ^ UInt64($1)) &* 1099511628211}
        return "folio.page.\(hash)"
    }
    @discardableResult func save(asCopy:Bool = false, extracted:PDFDocument? = nil) -> Bool {
        guard count>0,loading.isEmpty else {return false}
        if pdf.isEncrypted {alert("加密 PDF 以只读方式打开","为避免解除原文档保护，Folio 不导出加密文件。");return false}
        let direct = !asCopy && extracted == nil && !isSample
        let u:URL
        if direct {
            guard let currentURL = fileURL else {return false}
            guard dirty else {say("没有未保存的更改");return true}
            guard let revision = fileRevision, FileRevision(currentURL) == revision else {
                return offerCopy("原件在打开后被移走或修改了。为避免覆盖其他更改，可以将当前内容另存为。")
            }
            guard FileManager.default.isWritableFile(atPath:revision.target.path) else {
                return offerCopy("当前文件不可写。可以将标注和页面更改另存为。")
            }
            u = currentURL
        } else {
            let p = NSSavePanel(); p.allowedContentTypes = [.pdf]; p.canCreateDirectories = true
            let name = (title as NSString).deletingPathExtension
            p.nameFieldStringValue = name + (extracted == nil ? " - 副本.pdf":" - 提取.pdf")
            p.prompt = "保存"; p.title = extracted == nil ? "保存 PDF 副本":"导出所选页面"
            if !isSample {p.directoryURL = fileURL?.deletingLastPathComponent()}
            guard p.runModal() == .OK,let destination = p.url else {return false}
            let resolved = destination.resolvingSymlinksInPath()
            let existing = FileRevision(resolved)
            guard resolved != fileURL?.resolvingSymlinksInPath(), resolved != Self.demo.resolvingSymlinksInPath(),
                  fileRevision?.identifies(existing) != true,existing?.identifies(FileRevision(Self.demo)) != true else {
                alert("请选择其他文件名","另存为和提取页面需要选择新位置。更新当前文档请用 ⌘S。");return false
            }
            u = destination
        }
        do {
            if let extracted {try Volume.export(extracted,to:u)}
            else {try volume.write(to:u.resolvingSymlinksInPath(),expected:direct ? fileRevision:nil)}
            if extracted == nil {
                fileURL = u; fileRevision = FileRevision(u)
                volume.markSaved(); dirty = false
                title = u.lastPathComponent; window?.title = title; isSample = false
                positionKey = Self.readingKey(u); UserDefaults.standard.set(current,forKey:positionKey!)
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["FOLIO_QA"] == nil {NSDocumentController.shared.noteNewRecentDocumentURL(u)}
            #else
            NSDocumentController.shared.noteNewRecentDocumentURL(u)
            #endif
            say("已保存  ·  \(u.lastPathComponent)")
            return true
        } catch {
            if direct {return offerCopy(error.localizedDescription)}
            alert("未能保存 PDF",error.localizedDescription);return false
        }
    }
    private func offerCopy(_ reason:String) -> Bool {
        let a = NSAlert()
        a.messageText = "无法安全更新当前 PDF"
        a.informativeText = reason
        a.addButton(withTitle:"另存为…")
        a.addButton(withTitle:"取消")
        return a.runModal() == .alertFirstButtonReturn && save(asCopy:true)
    }
}
