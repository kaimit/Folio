import SwiftUI
import PDFKit
import Vision

// Only invoked by the page recognition command. The bitmap never goes to a model.
enum LocalRecognition {
    static func bitmap(_ page:PDFPage) throws -> CGImage {
        let b = page.bounds(for:.cropBox)
        guard b.width>0,b.height>0 else {throw Problem("页面尺寸不正确。")}
        let factor = min(3.2,2380/max(b.width,b.height))
        let size = NSSize(width:floor(b.width*factor),height:floor(b.height*factor))
        let image = page.thumbnail(of:size,for:.cropBox)
        guard let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else {throw Problem("页面无法转成图像。")}
        return cg
    }
    static func recognize(_ image:CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans","en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage:image).perform([request])
        let text = (request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n").trimmed
        guard !text.isEmpty else {throw Problem("没有识别到文字，请试试其他页面。")}
        return text
    }
}
struct OCRSheet:View {
    let r:Reader
    @State private var text = ""
    @State private var progress = true
    @State private var error = ""
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            SheetHeader("text.viewfinder","本机文字识别","第 \(r.current+1) 页 · 识别简体中文与英文，可直接修改识别结果。")
            ZStack {
                if progress {
                    VStack(spacing:13) {ProgressView().controlSize(.small); Text("正在本机识别…").foregroundStyle(Color.dim)}
                } else if !error.isEmpty {
                    Failure(error)
                } else {
                    TextEditor(text:$text).font(.system(size:13.5)).lineSpacing(4).padding(10)
                }
            }.frame(maxWidth:.infinity).frame(height:244).overlay(RoundedRectangle(cornerRadius:9).stroke(Color.line))
            Text("只把上方文字放入引用框。核对后再提问，页面图像不会发给模型。").font(.system(size:11.5)).foregroundStyle(Color.dim)
            HStack{
                Button("复制文字") {
                    NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)
                }.buttonStyle(.plain).foregroundStyle(Color.sea).disabled(text.isEmpty)
                SheetButtons(r:r,title:"引用并讨论",disabled:text.trimmed.isEmpty) {
                    r.clearSelection()
                    r.chat.quote = Passage(label:"OCR · 第 \(r.current+1) 页",text:text.trimmed,pages:[r.current])
                    r.chat.scope = .selection; r.chat.warning = ""; r.tempQuote = false
                    r.panel = nil; r.right = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { r.chat.focusCount += 1 }
                }
            }
        }.task {
            do {
                guard r.pdf.allowsCopying,let page = r.pdf.page(at:r.current) else {throw Problem("无法提取此页文字。")}
                let image = try LocalRecognition.bitmap(page)
                let result = try await Task.detached(priority:.userInitiated) {try LocalRecognition.recognize(image)}.value
                try Task.checkCancellation()
                text = result
            } catch {self.error = error.localizedDescription}
            progress = false
        }
    }
}
