import SwiftUI
import PDFKit
import UniformTypeIdentifiers

// Quartz may finish a page rewrite after its caller cancelled. Serialize
// these CPU-heavy jobs so changing presets quickly doesn't run several at once.
private actor CompressionWorker {
    static let shared = CompressionWorker()
    func run(_ storage:CompressionFiles,level:CompressionLevel,progress:@escaping PDFCompression.Progress) throws -> CompressionResult {
        try Task.checkCancellation()
        return try PDFCompression.run(storage,level:level,progress:progress)
    }
}

extension Reader {
    func showCompression() {
        guard loading.isEmpty,count>0,panel == nil else {return}
        guard !pdf.isEncrypted,pdf.allowsDocumentChanges else {say("此 PDF 不允许压缩");return}
        floatPoint = nil
        panel = .compress
    }
    // The compressed bytes must become the new baseline. Otherwise the next
    // annotation save could silently write the old, full-resolution images back.
    func useCompressedFile(_ url:URL) throws {
        guard let doc = PDFDocument(url:url),doc.pageCount==count,
              let stamp = FileRevision(url) else {throw Problem("文件已写入，请重新打开 PDF。")}
        let index = current
        switching = true;scanID = UUID()
        closeSearch();clearSelection()
        savedSelection = nil;editingAnnotation = nil
        pdf.delegate = nil;canvas.document = nil
        volume = Volume(doc);doc.delegate = self
        fileRevision = stamp;dirty = false
        thumbs = Thumbnails(url);revision += 1
        outline = [];notes = [];scanning = false
        doc.page(at:index)?.prepareVisibleText()
        canvas.document = doc
        switching = false
        adjust();go(index);refreshPane()
    }
}

@MainActor final class CompressionSession:ObservableObject {
    @Published var level:CompressionLevel = .balanced
    @Published private(set) var working = false
    @Published private(set) var preparing = false
    @Published private(set) var saving = false
    @Published private(set) var progress = 0.0
    @Published private(set) var status = ""
    @Published private(set) var problem = ""
    @Published private(set) var result:CompressionResult?
    @Published private(set) var source:CompressionFiles?
    private var cache:[CompressionLevel:CompressionResult] = [:]
    private var job:Task<Void,Never>?
    private var generation = UUID()
    private var snapshot:UUID?
    private var original:URL?
    private var revision:FileRevision?
    var canSave:Bool {result?.output != nil && !working && !saving && !preparing && result?.level==level}
    func start(_ reader:Reader) {
        guard !preparing && !saving else {return}
        stop()
        result = nil;problem = "";progress = 0
        let id = generation
        let requested = level
        if let available = cache[requested] {result = available;return}
        working = true
        status = "正在准备文档"
        job = Task { [weak self] in
            guard let self else {return}
            defer {
                if self.generation == id {self.working = false;self.job = nil}
            }
            do {
                try Task.checkCancellation()
                if self.source == nil {
                    guard let url = reader.fileURL,let revision = reader.fileRevision else {throw Problem("无法读取源文件，请重新打开。")}
                    self.original = url;self.revision = revision;self.snapshot = reader.volume.state
                    let storage = try CompressionFiles()
                    self.preparing = true
                    defer {self.preparing = false}
                    let plan = reader.dirty ? try reader.volume.prepareWrite():nil
                    // The modal sheet prevents document changes until the export
                    // writer releases the independent, non-rendered instance.
                    try await Task.detached(priority:.userInitiated) {
                        if let plan {try plan.write(to:storage.input)}
                        else {try storage.copyOriginal(url,revision:revision)}
                    }.value
                    guard self.generation == id else {return}
                    self.source = storage
                }
                guard let storage = self.source else {return}
                let task = Task.detached(priority:.userInitiated) { [weak self] in
                    try await CompressionWorker.shared.run(storage,level:requested) { [weak self] fraction,detail in
                        Task { @MainActor [weak self] in
                            guard let self,self.generation == id,self.working else {return}
                            self.progress = fraction;self.status = detail
                        }
                    }
                }
                let value = try await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
                guard self.generation == id else {return}
                self.result = value
                self.cache[requested] = value
            } catch {
                if self.generation == id && !Task.isCancelled {self.problem = error.localizedDescription}
            }
        }
    }
    func stop() {
        generation = UUID()
        job?.cancel();job = nil
        working = false
    }
    func exportPanel(_ reader:Reader) -> NSSavePanel {
        let dialog = NSSavePanel()
        dialog.canCreateDirectories = true
        dialog.allowedContentTypes = [.pdf]
        dialog.nameFieldStringValue = (reader.title as NSString).deletingPathExtension + " - 压缩版.pdf"
        dialog.title = "另存压缩版";dialog.prompt = "导出"
        if !reader.isSample {dialog.directoryURL = reader.fileURL?.deletingLastPathComponent()}
        return dialog
    }
    func chooseExport(_ reader:Reader) {
        guard canSave else {return}
        let dialog = exportPanel(reader)
        guard dialog.runModal() == .OK,let chosen = dialog.url else {return}
        export(reader,to:chosen)
    }
    func export(_ reader:Reader,to chosen:URL) {
        let expected = FileRevision(chosen)
        Task {await save(reader,to:chosen,replacing:false,expected:expected)}
    }
    func replaceOriginal(_ reader:Reader) {
        guard let url = original else {return}
        Task {await save(reader,to:url,replacing:true,expected:revision)}
    }
    func save(_ reader:Reader,to chosen:URL,replacing:Bool,expected:FileRevision?) async {
        guard canSave,let value = result else {return}
        saving = true;problem = ""
        defer {saving = false}
        do {
            guard reader.fileURL==original,reader.volume.state == snapshot,let original,let revision else {
                throw Problem("文档已变化，请重新压缩。")
            }
            let destination = chosen.resolvingSymlinksInPath()
            let same = destination == original.resolvingSymlinksInPath()
            if replacing {
                guard !reader.isSample,!value.copyOnly,reader.pdf.documentRef?.hasSignatureFlags != true,same,expected == revision,
                      FileRevision(original)==revision else {throw Problem("原件已变化或不支持替换，请另存压缩版。")}
            } else {
                guard !same,destination != Reader.demo.resolvingSymlinksInPath(),
                      !revision.identifies(expected),expected?.identifies(FileRevision(Reader.demo)) != true else {
                    throw Problem("请选择新文件名。如需更新原件，请使用“替换原件”。")
                }
            }
            try await Task.detached(priority:.userInitiated) {
                try value.install(at:destination,expected:expected)
            }.value
            if replacing {try reader.useCompressedFile(original)}
            #if DEBUG
            if ProcessInfo.processInfo.environment["FOLIO_QA"] == nil {NSDocumentController.shared.noteNewRecentDocumentURL(chosen)}
            #else
            NSDocumentController.shared.noteNewRecentDocumentURL(chosen)
            #endif
            reader.panel = nil
            reader.say((replacing ? "已替换原件":"已导出压缩版")+"  ·  缩小 "+value.savingsText)
        } catch {problem = error.localizedDescription}
    }
}
