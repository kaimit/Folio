import SwiftUI
import PDFKit

private struct ProofKey:Equatable {
    let url:URL
    let page:Int
}

private struct CompressionPreview:View {
    let source:URL?
    let output:URL?
    @Binding var page:Int
    let count:Int
    @State private var original = false
    @State private var zoom = false
    @State private var offset = CGSize.zero
    @GestureState private var translation = CGSize.zero
    @State private var image:NSImage?
    @State private var number = ""
    @FocusState private var focus:Bool
    private var key:ProofKey? {
        guard let target = (original ? source:output ?? source) else {return nil}
        return ProofKey(url:target,page:page)
    }
    var body:some View {
        VStack(spacing:9) {
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(Color(hex:0xeaf0f1))
                if let image {
                    GeometryReader { geo in
                        let w = geo.size.width,h = geo.size.height
                        let factor = min((w-40)/image.size.width,(h-34)/image.size.height)*(zoom ? 2.6:1)
                        let iw = image.size.width*factor,ih = image.size.height*factor
                        let dx = max(0,(iw-w)/2),dy = max(0,(ih-h)/2)
                        Image(nsImage:image).resizable().interpolation(.high).frame(width:iw,height:ih)
                            .background(.white).shadow(color:Color.black.opacity(0.15),radius:5,y:2)
                            .position(x:w/2+max(-dx,min(dx,offset.width+translation.width)),
                                      y:h/2+max(-dy,min(dy,offset.height+translation.height)))
                            .gesture(DragGesture(minimumDistance:2).updating($translation){d,state,_ in
                                if zoom {state = d.translation}
                            }.onEnded {d in
                                offset = CGSize(width:max(-dx,min(dx,offset.width+d.translation.width)),
                                                height:max(-dy,min(dy,offset.height+d.translation.height)))
                            })
                            .onTapGesture(count:2){zoom.toggle();offset = .zero}
                    }.clipShape(RoundedRectangle(cornerRadius:12))
                } else if source == nil {ProgressView().controlSize(.small)}
                else {Text("无法显示本页预览").font(.caption).foregroundStyle(Color.dim)}
            }.frame(height:310)
            HStack(spacing:4) {
                Tool("chevron.left",hint:"上一页"){page -= 1}.disabled(page<=0)
                TextField("",text:$number).textFieldStyle(.plain).multilineTextAlignment(.center)
                    .font(.system(size:12)).monospacedDigit().frame(width:count>=1000 ? 38:28,height:24)
                    .background(Color.mist,in:RoundedRectangle(cornerRadius:5)).focused($focus)
                    .onSubmit {
                        if let n = Int(number.trimmed),(1...count).contains(n) {page = n-1}
                        number = String(page+1);focus = false
                    }.onChange(of:focus) {_,yes in if !yes {number = String(page+1)}}
                Text("/ \(count)").foregroundStyle(Color.dim).font(.system(size:12)).monospacedDigit()
                Tool("chevron.right",hint:"下一页"){page += 1}.disabled(page+1>=count)
                Spacer()
                Picker("",selection:Binding(get:{output==nil || original},set:{original = $0})) {
                    Text("压缩前").tag(true);Text("压缩后").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width:142).disabled(output == nil)
                Tool(zoom ? "minus.magnifyingglass":"plus.magnifyingglass",hint:zoom ? "恢复预览":"放大预览，可拖动查看细节") {
                    zoom.toggle();offset = .zero
                }
            }
        }.onAppear{number = String(page+1)}
        .onChange(of:page) {_,p in offset = .zero;number = String(p+1)}
        .onChange(of:output){_,_ in original = false}
        .task(id:key) {
            guard let key else {image = nil;return}
            let value = await Task.detached(priority:.userInitiated) { ()->CGImage? in
                guard let doc = PDFDocument(url:key.url),let p = doc.page(at:key.page) else {return nil}
                return p.thumbnail(of:NSSize(width:1600,height:1600),for:.cropBox).cgImage(forProposedRect:nil,context:nil,hints:nil)
            }.value
            if !Task.isCancelled {image = value.map{NSImage(cgImage:$0,size:.zero)}}
        }
    }
}

struct CompressionSheet:View {
    let r:Reader
    @StateObject private var model = CompressionSession()
    @State private var page:Int
    @State private var confirm = false
    init(r:Reader) {
        self.r = r
        _page = State(initialValue:r.current)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                SheetHeader("arrow.down.doc","压缩 PDF","在本机处理，可放大对比压缩前后的细节。")
                Text(r.title).font(.system(size:12)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(Color.dim).frame(maxWidth:275,alignment:.trailing).help(r.title)
            }
            HStack(alignment:.top,spacing:22) {
                CompressionPreview(source:model.source?.input,output:model.result?.output,page:$page,count:r.count)
                    .frame(width:350)
                VStack(alignment:.leading,spacing:13) {
                    FieldTitle("压缩方式")
                    Picker("",selection:$model.level) {
                        ForEach(CompressionLevel.allCases,id:\.self){v in Text(v.rawValue).tag(v)}
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                        .disabled(model.preparing || model.saving)
                    Text(model.level.detail).font(.system(size:12)).lineSpacing(3).foregroundStyle(Color.dim)
                        .fixedSize(horizontal:false,vertical:true).frame(minHeight:32,alignment:.topLeading)
                    summary.frame(maxWidth:.infinity).frame(height:166)
                        .background(Color.mist,in:RoundedRectangle(cornerRadius:12))
                    if !model.problem.isEmpty {
                        Text(model.problem).lineLimit(3).font(.system(size:12)).foregroundStyle(Color.danger)
                            .fixedSize(horizontal:false,vertical:true)
                    } else {
                        Text(hint).lineSpacing(3).font(.system(size:11.5)).foregroundStyle(Color.dim)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                }.frame(width:333,height:349,alignment:.topLeading)
            }
            Rule()
            HStack(spacing:10) {
                if !r.isSample,model.result?.copyOnly != true,r.pdf.documentRef?.hasSignatureFlags != true {
                    Button("替换原件…"){confirm = true}
                        .foregroundStyle(Color.sea).buttonStyle(.plain).disabled(!model.canSave)
                        .opacity(model.canSave ? 1:0.45)
                }
                Spacer()
                Button {
                    model.stop();r.panel = nil
                } label:{Text(model.working ? "取消压缩":"关闭").padding(.horizontal,18).frame(height:33)}
                    .buttonStyle(HoverStyle(fill:.mist)).keyboardShortcut(.cancelAction).disabled(model.preparing || model.saving)
                Button {model.chooseExport(r)} label:{
                    Text(model.saving ? "保存中…":"另存压缩版…")
                        .fontWeight(.medium).foregroundStyle(.white).padding(.horizontal,19).frame(height:33)
                }.buttonStyle(HoverStyle(fill:.sea)).disabled(!model.canSave).keyboardShortcut(.defaultAction)
            }
        }
        .interactiveDismissDisabled(model.preparing || model.saving)
        .onAppear {
            #if DEBUG
            r.compressionCheck = model
            #endif
            model.start(r)
        }
        .onDisappear {model.stop()}
        .onChange(of:model.level){_,_ in model.start(r)}
        .alert("用压缩版替换“\(r.title)”？",isPresented:$confirm) {
            Button("取消",role:.cancel){}
            Button("替换原件",role:.destructive){model.replaceOriginal(r)}
        } message:{
            Text("当前编辑会一起写入。替换后无法撤销，图片细节可能损失，数字签名可能失效。要保留原件，请另存压缩版。")
        }
    }
    private var hint:String {
        if let result = model.result {
            if result.output == nil {
                return model.level == .small ? "当前文档已经很紧凑。Folio 不会生成更大的副本。":"可试试“更小”。如果压缩没有减少体积，原文件会保持不变。"
            }
            if result.copyOnly || r.pdf.documentRef?.hasSignatureFlags == true {return "检测到签名字段，仅可另存。重写 PDF 可能导致数字签名失效。"}
            if r.dirty {return "已包含尚未保存的编辑。压缩前大小按当前编辑版本计算，另存后仍继续阅读原文档。"}
            if !result.optimizedImages && model.level != .original {return "已优先保留原画质。进一步处理图片不会明显减小文件。"}
        }
        return "文字、批注和裁剪区域会在保存前校验。建议先另存压缩版，保留原件。"
    }
    @ViewBuilder private var summary:some View {
        if model.working {
            VStack(spacing:15) {
                ProgressView(value:model.progress).progressViewStyle(.linear)
                Text(model.status).font(.system(size:12)).monospacedDigit().foregroundStyle(Color.dim)
            }.padding(.horizontal,22)
        } else if let value = model.result {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(value.output == nil ? "没有进一步缩小":"缩小 "+value.savingsText)
                        .font(.system(size:20,weight:.semibold)).monospacedDigit().foregroundStyle(Color.sea)
                    Spacer()
                    if value.output != nil {
                        Text("节省 "+CompressionResult.size(value.before-value.after)).font(.system(size:11.5))
                            .foregroundStyle(Color.dim)
                    }
                }
                bar("压缩前",value.before,1,Color(hex:0xbac8cc))
                bar("压缩后",value.after,Double(value.after)/Double(value.before),Color.sea)
            }.padding(17)
        } else {
            VStack(spacing:10) {
                Image(systemName:"exclamationmark.circle").font(.system(size:19)).foregroundStyle(Color.dim)
                Button("重试"){model.start(r)}.buttonStyle(.plain).foregroundStyle(Color.sea)
            }
        }
    }
    private func bar(_ label:String,_ bytes:UInt64,_ ratio:Double,_ color:Color)->some View {
        VStack(spacing:6) {
            HStack {
                Text(label).foregroundStyle(Color.dim)
                Spacer()
                Text(CompressionResult.size(bytes)).fontWeight(.medium).monospacedDigit().help("\(bytes) 字节")
            }.font(.system(size:12))
            GeometryReader { g in
                Capsule().fill(color).frame(width:max(3,g.size.width*ratio))
            }.frame(height:7)
        }
    }
}
