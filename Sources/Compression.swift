import Cocoa
import Quartz
import PDFKit

enum CompressionLevel:String,CaseIterable {
    case original = "原画质", balanced = "均衡", small = "更小"
    var detail:String {
        switch self {
        case .original:return "不降低图片分辨率，优先优化文字、矢量图和文件结构。"
        case .balanced:return "以 160 dpi 优化大图，适合屏幕阅读和日常分享。"
        case .small:return "以 100 dpi 优化大图，文件更小，图片细节可能变模糊。"
        }
    }
    fileprivate var options:[PDFDocumentWriteOption:Any] {
        guard self != .original else {return [:]}
        let image:[String:Any] = [
            "Compression Quality":self == .balanced ? 0.76:0.5,
            "ImageCompression":"ImageJPEGCompress",
            "ImageScaleSettings":["ImageResolution":self == .balanced ? 160:100,
                "ImageScaleInterpolate":true,"ImageSizeMax":self == .balanced ? 2400:1600,"ImageSizeMin":0] as [String:Any]
        ]
        let props:[String:Any] = ["Domains":["Applications":true],"FilterType":1,"Name":"Folio "+rawValue,
                                  "FilterData":["ColorSettings":["ImageSettings":image]]]
        if let filter = QuartzFilter(properties:props) {
            return [PDFDocumentWriteOption(rawValue:"QuartzFilter"):filter]
        }
        return [.saveImagesAsJPEGOption:true,.optimizeImagesForScreenOption:true]
    }
}

// A new private directory for each preview session. The output is independent
// of the user's document and is never installed until a save action is chosen.
final class CompressionFiles {
    let directory:URL
    let input:URL
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Folio-\(UUID().uuidString)",isDirectory:true)
        input = directory.appendingPathComponent("source.pdf")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    }
    deinit {try? FileManager.default.removeItem(at:directory)}
    func next()->URL {directory.appendingPathComponent(UUID().uuidString+".pdf")}
    func copyOriginal(_ url:URL,revision:FileRevision) throws {
        let fm = FileManager.default
        guard FileRevision(url) == revision else {throw Problem("原文件已更改，请重新打开后再压缩。")}
        try fm.copyItem(at:revision.target,to:input)
        guard FileRevision(url) == revision,FileRevision(input)?.size == revision.size else {
            throw Problem("准备压缩时原文件被修改，已停止。")
        }
    }
}
struct CompressionResult {
    let files:CompressionFiles
    let output:URL?
    let before:UInt64
    let after:UInt64
    let level:CompressionLevel
    let optimizedImages:Bool
    let copyOnly:Bool
    let pages:Int
    var savings:Double {before>0 ? (1-Double(after)/Double(before))*100:0}
    var savingsText:String {savings>0 && savings<0.1 ? "不到 0.1%":String(format:"%.1f%%",savings)}
    static func size(_ n:UInt64) -> String {
        let units:[(Double,String)] = [(1e9,"GB"),(1e6,"MB"),(1e3,"KB")]
        for (limit,name) in units where Double(n)>=limit {
            let value = Double(n)/limit
            return String(format:value>=100 ? "%.1f":"%.2f",value)+" "+name
        }
        return "\(n) B"
    }

    // Both export and explicit replacement use exactly the bytes the user
    // previewed. A nil expectation requires a genuinely new destination.
    func install(at url:URL,expected:FileRevision?) throws {
        guard let output,after<before,let src = FileRevision(output),src.size == after else {throw Problem("没有更小的可用文件。")}
        let fm = FileManager.default
        let staging = url.deletingLastPathComponent().appendingPathComponent(".Folio-\(UUID().uuidString).pdf")
        defer {try? fm.removeItem(at:staging)}
        try fm.copyItem(at:output,to:staging)
        guard FileRevision(staging)?.size == after,let proof = PDFDocument(url:staging),proof.pageCount==pages,
              proof.page(at:pages-1) != nil else {throw Problem("保存校验失败，目标文件未更改。")}
        guard FileRevision(url) == expected else {throw Problem("目标文件已被移动或修改。为避免覆盖，请选择其他位置。")}
        if expected != nil {
            guard fm.isWritableFile(atPath:url.path) else {throw Problem("无法写入该位置，请选择其他位置。")}
            _ = try fm.replaceItemAt(url,withItemAt:staging)
        } else {try fm.moveItem(at:staging,to:url)}
    }
}

enum PDFCompression {
    typealias Progress = (Double,String)->Void
    private static func marks(_ page:PDFPage)->[String] {
        page.annotations.compactMap { a -> String? in
            let kind = a.subtype
            if kind == "Popup" {return nil}
            if kind == "Widget" {return [kind,a.fieldName ?? "",a.widgetStringValue ?? ""].joined(separator:"\n")}
            if kind == "Link" {return kind+"\n"+(a.url?.absoluteString ?? "")}
            return kind+"\n"+(a.contents ?? "").normalizedText
        }.sorted()
    }
    // Use fresh read-only instances for extraction. PDFKit must not draw or
    // search the writer's font resources before serialization.
    private static func validate(input:URL,output:URL,progress:Progress) throws -> Bool {
        guard let a = PDFDocument(url:input),let b = PDFDocument(url:output),a.pageCount>0,
              !b.isEncrypted,a.pageCount == b.pageCount,
              (a.outlineRoot?.numberOfChildren ?? 0) == (b.outlineRoot?.numberOfChildren ?? 0) else {
            throw Problem("压缩后页数或目录不一致，已保留原件。")
        }
        var copyOnly = a.documentRef?.hasSignatureFlags == true
        var lastTick = Date.distantPast
        for i in 0..<a.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let old = a.page(at:i),let new = b.page(at:i),let g = PageGeometry(old),g.matches(new) else {
                    throw Problem("第 \(i+1) 页尺寸发生变化，已保留原件。")
                }
                guard marks(old) == marks(new) else {throw Problem("第 \(i+1) 页批注、链接或表单变化，已保留原件。")}
                if old.annotations.contains(where:{$0.subtype == "Widget" && $0.widgetFieldType == .signature}) {copyOnly = true}
                if a.allowsCopying {
                    // Compare the entire sheet, including text that a reversible
                    // crop could reveal. Only the disposable validators change.
                    if !g.crop.contains(g.media) {
                        old.setBounds(g.media,for:.cropBox)
                        new.setBounds(new.bounds(for:.mediaBox),for:.cropBox)
                    }
                    let x = (old.string ?? "").normalizedText
                    let y = (new.string ?? "").normalizedText
                    guard x==y || x.singleLine==y.singleLine else {throw Problem("第 \(i+1) 页文字校验失败，已保留原件。")}
                }
            }
            if Date().timeIntervalSince(lastTick)>0.08 || i==a.pageCount-1 {
                lastTick = Date()
                progress(0.64+0.35*Double(i+1)/Double(a.pageCount),"校验第 \(i+1) / \(a.pageCount) 页")
            }
        }
        return copyOnly
    }

    private static func rewrite(_ input:URL,to target:URL,level:CompressionLevel,progress:@escaping Progress) throws {
        guard let doc = PDFDocument(url:input),!doc.isEncrypted,doc.pageCount>0 else {throw Problem("无法加载待压缩的 PDF。")}
        let total = doc.pageCount
        // Trigger a full export, otherwise macOS may skip the image filter.
        doc.insert(PDFPage(),at:total)
        doc.removePage(at:total)
        let nc = NotificationCenter.default
        let observer = nc.addObserver(forName:.PDFDocumentDidEndPageWrite,object:doc,queue:nil) { note in
            if let page = (note.userInfo?[PDFDocumentPageIndexKey] as? NSNumber)?.intValue,
               page % max(1,total/80)==0 {
                let i = min(total,page+1)
                progress(0.12+0.42*Double(i)/Double(total),"优化第 \(i) / \(total) 页")
            }
        }
        defer {nc.removeObserver(observer)}
        guard doc.write(to:target,withOptions:level.options) else {throw Problem("无法生成压缩预览，请检查磁盘空间。")}
    }

    static func run(_ files:CompressionFiles,level:CompressionLevel,progress:@escaping Progress = {_,_ in}) throws -> CompressionResult {
        let input = files.input
        guard let original = FileRevision(input),let doc = PDFDocument(url:input),doc.pageCount>0,
              !doc.isEncrypted,doc.allowsDocumentChanges,let cg = CGPDFDocument(input as CFURL) else {
            throw Problem("无法压缩加密、受保护或损坏的 PDF。")
        }
        let before = original.size
        var generated = [URL]()
        var saved:URL?
        defer {for x in generated where x != saved {try? FileManager.default.removeItem(at:x)}}
        func fresh()->URL {let u = files.next();generated.append(u);return u}
        struct Candidate {
            let url:URL
            let bytes:UInt64
            let images:Bool
        }
        var options = [Candidate]()
        func add(_ url:URL,images:Bool) {
            if let bytes = FileRevision(url)?.size,bytes>0,bytes<before {
                options.append(Candidate(url:url,bytes:bytes,images:images))
            }
        }
        try Task.checkCancellation()
        progress(0.08,"优化文字与矢量数据")
        let packed = fresh()
        if try StreamPacking.write(from:input,to:packed) {add(packed,images:false)}
        try Task.checkCancellation()
        // Embedded files cannot be safely recreated with a Quartz page rewrite.
        let nativeAllowed = cg.catalog != nil && !cg.containsAttachments
        var failure:Error?
        if nativeAllowed && (level != .original || options.isEmpty) {
            progress(0.12,level == .original ? "整理 PDF 结构":"优化页面图片")
            let rewritten = fresh()
            do {
                try autoreleasepool {try rewrite(input,to:rewritten,level:level,progress:progress)}
                try Task.checkCancellation()
                progress(0.55,"整理页面数据")
                let compacted = fresh()
                if try StreamPacking.write(from:rewritten,to:compacted) {add(compacted,images:level != .original)}
                add(rewritten,images:level != .original)
            } catch is CancellationError {throw CancellationError()}
              catch {failure = error}
        }
        // Prefer an intact image stream when a lossy pass saves less than 1% more.
        let cheapest = options.map{$0.bytes}.min() ?? before
        options.sort{$0.bytes<$1.bytes}
        if let k = options.firstIndex(where:{!$0.images && $0.bytes-cheapest <= before/100}) {
            options.insert(options.remove(at:k),at:0)
        }
        for candidate in options {
            try Task.checkCancellation()
            do {
                let copyOnly = try validate(input:input,output:candidate.url,progress:progress)
                saved = candidate.url
                return CompressionResult(files:files,output:candidate.url,before:before,after:candidate.bytes,
                    level:level,optimizedImages:candidate.images,copyOnly:copyOnly,pages:doc.pageCount)
            } catch is CancellationError {throw CancellationError()}
              catch {failure = error}
        }
        if let failure {throw failure}
        if !nativeAllowed {throw Problem("文件含嵌入附件，保留附件后无法继续缩小。")}
        return CompressionResult(files:files,output:nil,before:before,after:before,
                                 level:level,optimizedImages:false,copyOnly:true,pages:doc.pageCount)
    }
}
