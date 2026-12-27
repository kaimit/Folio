import SwiftUI
import PDFKit

struct Sheets:View {
    @ObservedObject var r:Reader
    let panel:Panel
    var body:some View {
        Group {
            switch panel {
            case .note: NoteSheet(r:r)
            case .mark: WatermarkSheet(r:r)
            case .organize: OrganizeSheet(r:r)
            case .merge: MergeSheet(r:r)
            case .settings: SettingsSheet(r:r,chat:r.chat)
            case .help: HelpSheet(r:r)
            case .ocr: OCRSheet(r:r)
            case .crop: CropSheet(r:r)
            case .compress: CompressionSheet(r:r)
            }
        }.padding(25).frame(width:panel == .crop ? 737:panel == .compress ? 755:486).background(.white).tint(Color.sea)
        .foregroundStyle(Color.ink).environment(\.colorScheme,.light).environment(\.locale,Locale(identifier:"zh_CN"))
    }
}
struct SheetHeader:View {
    let icon:String
    let title:String
    let detail:String
    init(_ icon:String,_ title:String,_ detail:String) {self.icon = icon;self.title = title;self.detail = detail}
    var body:some View {
        HStack(spacing:13){
            Image(systemName:icon).font(.system(size:20,weight:.medium)).foregroundStyle(Color.sea)
                .frame(width:43,height:43).background(Color.tide,in:RoundedRectangle(cornerRadius:12))
            VStack(alignment:.leading,spacing:4){
                Text(title).font(.system(size:18,weight:.semibold))
                Text(detail).font(.system(size:12)).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
        }
    }
}
struct SheetButtons:View {
    let r:Reader
    var title:String
    var disabled = false
    var destructive = false
    var cancelTitle = "取消"
    let action:()->Void
    var body:some View {
        HStack(spacing:9){
            Spacer()
            Button {r.panel = nil} label:{Text(cancelTitle).padding(.horizontal,18).frame(height:33)}
                .buttonStyle(HoverStyle(fill:.mist)).keyboardShortcut(.cancelAction)
            Button(action:action) {
                Text(title).fontWeight(.medium).foregroundStyle(.white).padding(.horizontal,19).frame(height:33)
            }.buttonStyle(HoverStyle(fill:destructive ? .danger:.sea)).disabled(disabled).keyboardShortcut(.defaultAction)
        }
    }
}
struct FieldTitle:View {
    let text:String
    init(_ text:String){self.text = text}
    var body:some View {Text(text).font(.system(size:12.5,weight:.medium))}
}
struct Failure:View {
    let text:String
    init(_ text:String){self.text = text}
    var body:some View {
        if !text.isEmpty {Text(text).foregroundStyle(Color.danger).font(.system(size:12)).fixedSize(horizontal:false,vertical:true)}
    }
}
struct SettingsSheet:View {
    let r:Reader
    @ObservedObject var chat:Conversation
    @State var edit = Profile()
    @State var key = ""
    @State var problem = ""
    var existing:Bool {edit.account == chat.profile.account && chat.hasKey}
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            SheetHeader("key","模型设置","使用自己的 API Key，费用由模型服务商收取。")
            VStack(alignment:.leading,spacing:7) {
                FieldTitle("服务商")
                Picker("",selection:$edit.provider){
                    ForEach(Provider.allCases){p in Text(p.rawValue).tag(p)}
                }.labelsHidden().controlSize(.large)
                    .onChange(of:edit.provider){old,p in
                        if edit.provider == chat.profile.provider && edit.base == chat.profile.base {return}
                        edit.base = p.base; edit.model = p.model; key = ""; edit.remember = false; problem = ""
                    }
            }
            VStack(alignment:.leading,spacing:6) {
                FieldTitle("接口地址 · Base URL")
                TextField("https://your-provider.example/v1",text:$edit.base).textFieldStyle(.plain).cardField()
                    .onChange(of:edit.base){_,_ in if !key.isEmpty {key = ""}}
                Text(edit.provider == .anthropic ? "使用 Messages 接口，自动补全 /messages":"使用 OpenAI 兼容接口，自动补全 /chat/completions")
                    .font(.system(size:11)).foregroundStyle(Color.dim)
            }
            VStack(alignment:.leading,spacing:6) {
                FieldTitle(edit.provider == .ark ? "模型名称或接入点 ID":"模型名称 · Model ID")
                TextField(edit.provider == .ark ? "ep-…":"请输入模型 ID",text:$edit.model).textFieldStyle(.plain).cardField()
            }
            VStack(alignment:.leading,spacing:6) {
                FieldTitle("API Key")
                SecureField(existing ? "已配置，留空沿用当前密钥":(edit.local ? "本机服务可留空":"输入服务商提供的密钥"),text:$key)
                    .textFieldStyle(.plain).cardField()
                HStack {
                    Toggle("在本机钥匙串中记住密钥",isOn:$edit.remember)
                    Spacer()
                    Toggle("流式输出",isOn:$edit.streaming)
                }.font(.system(size:12)).padding(.top,4)
            }
            Text("密钥只用于上述地址。未勾选时，退出应用即清除。发送问题时会附上所选文字和最近 4 轮问答，不上传 PDF 文件。更换接口会清除旧接口的密钥。")
                .font(.system(size:11.5)).lineSpacing(3).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
            Failure(problem)
            HStack(spacing:2){
                if chat.hasKey {
                    Button("清除密钥"){
                        do {try chat.forget();key = "";r.panel = nil;r.say("已清除密钥与对话")}
                        catch {problem = error.localizedDescription}
                    }.foregroundStyle(Color.danger).buttonStyle(.plain)
                }
                SheetButtons(r:r,title:"保存设置"){
                    do {
                        let changed = edit.account != chat.profile.account
                        try chat.save(edit,key:key.trimmed)
                        if changed && !chat.turns.isEmpty {
                            let prompt = chat.draft;chat.reset();chat.draft = prompt
                        }
                        key = "";r.panel = nil;r.say("设置已保存  ·  \(edit.model)")
                    } catch {problem = error.localizedDescription}
                }
            }
        }.onAppear{ edit = chat.profile }
    }
}
struct NoteSheet:View {
    let r:Reader
    @State var text = ""
    @State var problem = ""
    @FocusState var focus:Bool
    var quote:String { r.savedSelection?.string?.normalizedText ?? r.editingAnnotation?.quotedText ?? "" }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            SheetHeader("note.text",r.editingAnnotation == nil ? "添加笔记":"编辑批注","第 \(r.notePage+1) 页 · "+(quote.isEmpty ? "页面笔记":"选文笔记"))
            if !quote.isEmpty && r.pdf.allowsCopying {
                Text(String(quote.prefix(480))).lineLimit(4).font(.system(size:13)).foregroundStyle(Color.dim).lineSpacing(4)
                    .padding(12).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.mist,in:RoundedRectangle(cornerRadius:8))
            }
            TextEditor(text:$text).font(.system(size:14)).lineSpacing(4)
                .frame(height:126).padding(9).focused($focus)
                .overlay(RoundedRectangle(cornerRadius:8).stroke(focus ? Color.sea:Color.line))
            Failure(problem)
            Text(r.isSample ? "内置样刊需另存为。" : "完成后按 ⌘S，将批注和其他更改写入当前 PDF。")
                .font(.caption).foregroundStyle(Color.dim)
            HStack {
                if let a = r.editingAnnotation {
                    Button("删除批注"){r.deleteMark(a)}.foregroundStyle(Color.danger).buttonStyle(.plain)
                }
                SheetButtons(r:r,title:"保存笔记",disabled:text.trimmed.isEmpty || !r.volume.canAnnotate){
                    do {try r.finishNote(text)} catch {problem = error.localizedDescription}
                }
            }
        }.onAppear {text = r.editingAnnotation?.contents ?? r.noteText;focus = true}
    }
}
struct OrganizeSheet:View {
    let r:Reader
    @State var op:PageOperation = .rotate
    @State var range = ""
    @State var angle = 90
    @State var destination = ""
    @State var problem = ""
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            SheetHeader("square.grid.2x2","编辑页面","当前文档共 \(r.count) 页")
            Picker("",selection:$op){
                ForEach(PageOperation.allCases){o in Text(o.rawValue).tag(o)}
            }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                .onChange(of:op){_,_ in problem = ""}
            if op == .move {
                HStack{
                    Text("将第 \(r.targetedPage+1) 页移到第")
                    TextField("页码",text:$destination).textFieldStyle(.plain).frame(width:70).cardField()
                    Text("页")
                }
            } else {
                VStack(alignment:.leading,spacing:6) {
                    HStack {
                        FieldTitle("页码范围")
                        Spacer()
                        Button("当前页"){range = String(r.targetedPage+1)}.buttonStyle(.plain).foregroundStyle(Color.sea)
                        if op != .remove {Button("全部"){range = "1-\(r.count)"}.buttonStyle(.plain).foregroundStyle(Color.sea)}
                    }
                    TextField("例如 1, 3-5",text:$range).textFieldStyle(.plain).cardField()
                    Text("用逗号分隔多页，连续页用短横线连接，例如 1, 3-5。").font(.caption).foregroundStyle(Color.dim)
                }
                if op == .rotate {
                    Picker("旋转角度",selection:$angle) {
                        Text("顺时针 90°").tag(90)
                        Text("逆时针 90°").tag(-90)
                        Text("旋转 180°").tag(180)
                    }
                }
                if op == .remove {Text("将从当前文档中移除所选页。可用 ⌘Z 撤销。").foregroundStyle(Color.danger).font(.system(size:12))}
                if op == .extract {Text("将所选页面另存为独立的 PDF，当前文档保持不变。").font(.system(size:12)).foregroundStyle(Color.dim)}
            }
            Failure(problem)
            SheetButtons(r:r,title:op == .extract ? "导出 PDF…":"\(op.rawValue)页面",destructive:op == .remove) { apply() }
        }
        .onAppear{op = r.startingOperation;range = String(r.targetedPage+1);destination = String(min(r.targetedPage+2,r.count))}
    }
    func apply(){
        do {
            let v = r.volume
            let change:Change
            if op == .move {
                guard let target = Int(destination.trimmed), (1...r.count).contains(target) else {throw Problem("请输入有效的目标页码。")}
                change = try v.moving(r.targetedPage,to:target-1)
            } else {
                let indices = try pageIndices(range,count:r.count)
                switch op {
                case .extract:
                    let result = try v.extract(indices)
                    r.panel = nil
                    DispatchQueue.main.async { r.save(extracted:result) }
                    return
                case .rotate:change = try v.rotating(indices,by:angle,current:r.targetedPage)
                default:change = try v.removing(indices,current:r.current)
                }
            }
            r.panel = nil; r.commit(change)
        } catch {problem = error.localizedDescription}
    }
}
struct MergeSheet:View {
    @ObservedObject var r:Reader
    @State var whereTo = 0
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            SheetHeader("doc.on.doc","合并 PDF","按下方顺序插入当前 PDF。被插入的文件不会更改。")
            Picker("插入位置",selection:$whereTo){
                Text("文档末尾").tag(0);Text("第 \(r.current+1) 页之后").tag(1);Text("文档开头").tag(2)
            }
            ScrollView {
                VStack(spacing:4){
                    ForEach(r.mergeURLs.indices,id:\.self){i in
                        HStack(spacing:5){
                            Text(String(i+1)).font(.caption).foregroundStyle(Color.dim).frame(width:20)
                            Text(r.mergeURLs[i].lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Tool("chevron.up",hint:"上移"){r.mergeURLs.swapAt(i,i-1)}.disabled(i == 0)
                            Tool("chevron.down",hint:"下移"){r.mergeURLs.swapAt(i,i+1)}.disabled(i+1>=r.mergeURLs.count)
                            Tool("xmark",hint:"移除"){r.mergeURLs.remove(at:i)}
                        }.padding(5).background(Color.mist,in:RoundedRectangle(cornerRadius:7))
                    }
                }
            }.frame(height:175)
            HStack {
                Tool("plus","继续添加"){r.chooseMerge(append:true)}
                SheetButtons(r:r,title:"合并 \(r.mergeURLs.count) 份 PDF",disabled:r.mergeURLs.isEmpty){
                    r.merge(at:whereTo == 0 ? r.count:whereTo == 1 ? r.current+1:0)
                }
            }
        }
    }
}
struct StampPreview:NSViewRepresentable {
    let image:NSImage
    let pageBounds:CGRect
    let style:WatermarkStyle
    final class Preview:NSView {
        var input:StampPreview?
        override func draw(_ dirtyRect:NSRect) {
            guard let value = input,let cg = NSGraphicsContext.current?.cgContext else {return}
            let box = value.pageBounds
            let scale = min((bounds.width-16)/max(1,box.width),(bounds.height-16)/max(1,box.height))
            let x = (bounds.width-box.width*scale)/2,y = (bounds.height-box.height*scale)/2
            value.image.draw(in:CGRect(x:x,y:y,width:box.width*scale,height:box.height*scale))
            cg.saveGState()
            cg.translateBy(x:x,y:y);cg.scaleBy(x:scale,y:scale)
            let stamp = TextStamp(bounds:CGRect(origin:.zero,size:box.size),forType:.stamp,withProperties:nil)
            stamp.style = value.style
            stamp.draw(with:.cropBox,in:cg)
            cg.restoreGState()
        }
    }
    func makeNSView(context:Context)->Preview {Preview()}
    func updateNSView(_ view:Preview,context:Context) {view.input = self;view.needsDisplay = true}
}

struct WatermarkSheet:View {
    let r:Reader
    @State var style = WatermarkStyle()
    @State var range = ""
    @State var mode = 0
    @State var removing = false
    @State var problem = ""
    @State var preview:NSImage?
    let colors = [0x415971,0xab2f26,0x07685d,0x1b418d,0x161a1d]
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            SheetHeader("drop","文字水印","可在其他 PDF 阅读器中显示，也可在 Folio 中移除。")
            Picker("",selection:$removing){Text("添加或替换").tag(false);Text("移除已有水印").tag(true)}.pickerStyle(.segmented).labelsHidden().controlSize(.large)
            if !removing {
                TextField("水印文字",text:$style.text).textFieldStyle(.plain).cardField()
                HStack(spacing:15){
                    if let preview {
                        StampPreview(image:preview,pageBounds:r.pdf.page(at:r.current)?.bounds(for:.cropBox) ?? .zero,style:style)
                            .frame(width:148,height:184).background(Color.mist,in:RoundedRectangle(cornerRadius:8))
                    } else {
                        Color.mist.frame(width:148,height:184)
                    }
                    VStack(alignment:.leading,spacing:8) {
                        HStack(spacing:11){
                            ForEach(colors,id:\.self){color in
                                Button {style.color = color} label:{
                                    Circle().fill(Color(hex:color)).frame(width:18,height:18).padding(2)
                                        .overlay(Circle().stroke(style.color == color ? Color.sea:Color.clear,lineWidth:1.5))
                                }.buttonStyle(.plain)
                            }
                            Spacer()
                            Toggle("平铺",isOn:$style.tiled)
                        }
                        slider("字号",$style.size,14...110,1,"\(Int(style.size))")
                        slider("不透明度",$style.opacity,0.05...0.9,0.01,"\(Int((style.opacity*100).rounded()))%")
                        slider("倾斜角度",$style.angle,-75...75,5,"\(Int(style.angle))°")
                    }.font(.system(size:12))
                }
            }
            Picker("应用范围",selection:$mode){
                Text("全部 \(r.count) 页").tag(0);Text("第 \(r.current+1) 页").tag(1);Text("指定页").tag(2)
            }
            if mode == 2 {TextField("例如 1, 3-5",text:$range).textFieldStyle(.plain).cardField()}
            Text(removing ? "仅移除 Folio 添加的水印。":"预览为示意效果。水印是一种批注，可被移除，不适用于遮盖敏感信息。")
                .font(.system(size:11.5)).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
            Failure(problem)
            SheetButtons(r:r,title:removing ? "移除水印":"应用水印",disabled:!removing && style.text.trimmed.isEmpty,destructive:removing) {
                do {
                    let indices = try mode == 0 ? Array(0..<r.count):mode == 1 ? [r.current]:pageIndices(range,count:r.count)
                    let c = try r.volume.watermark(removing ? nil:style,indices:indices,current:r.current)
                    r.panel = nil;r.commit(c)
                } catch {problem = error.localizedDescription}
            }
        }.task{ await Task.yield();preview = r.pdf.page(at:r.current)?.thumbnail(of:NSSize(width:304,height:400),for:.cropBox)}
    }
    func slider(_ label:String,_ binding:Binding<Double>,_ limits:ClosedRange<Double>,_ step:Double,_ value:String)->some View {
        VStack(spacing:1) {
            HStack {Text(label);Spacer();Text(value).monospacedDigit().foregroundStyle(Color.dim)}
            Slider(value:Binding(get:{binding.wrappedValue},set:{binding.wrappedValue = ($0/step).rounded()*step}),in:limits).controlSize(.small)
        }
    }
}
struct HelpSheet:View {
    let r:Reader
    var body:some View {
        VStack(alignment:.leading,spacing:15){
            SheetHeader("book","使用 Folio","在 Mac 上本地阅读、标记与编辑 PDF。")
            ForEach(["打开文件|⌘O","保存当前文档|⌘S","另存为|⇧⌘S","压缩 PDF|⌥⌘S","裁剪页面|⇧⌘K","查找|⌘F","放大或缩小|⌘+  /  ⌘−","适合宽度|⌘0","添加高亮|⇧⌘H","添加笔记|⇧⌘N","显示或隐藏 Copilot|⌘J","撤销或重做|⌘Z  /  ⇧⌘Z"],id:\.self){row in
                let columns = row.components(separatedBy:"|")
                HStack{Text(columns[0]);Spacer();Text(columns[1]).foregroundStyle(Color.dim)}
            }
            Rule()
            Text("拖选文字后可以直接高亮、记笔记或提问。右键点缩略图可编辑页面。⌘S 会直接更新当前 PDF，内置样刊需另存为。对话仅保留在当前会话，更换文档或调整页码后会清空。").font(.system(size:12)).foregroundStyle(Color.dim).lineSpacing(4)
            HStack{Spacer();Button("知道了"){r.panel = nil}.keyboardShortcut(.defaultAction)}
        }
    }
}
