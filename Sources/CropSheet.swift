import SwiftUI
import PDFKit

extension Reader {
    func showCrop(at page:Int? = nil) {
        guard panel == nil,loading.isEmpty,count>0 else {return}
        guard volume.canOrganize,pdf.allowsDocumentChanges else {say("此 PDF 不允许裁剪页面");return}
        targetedPage = page ?? current
        floatPoint = nil
        panel = .crop
    }
}

private enum MarginUnit:String,CaseIterable {
    case mm = "毫米", point = "点", percent = "%"
    func scale(_ pts:CGFloat)->CGFloat {
        switch self {
        case .mm:return pts*25.4/72
        case .point:return pts
        case .percent:return 100
        }
    }
}

struct CropSheet:View {
    let r:Reader
    @State private var page:Int
    @State private var image:NSImage?
    @State private var geometry:PageGeometry?
    @State private var rect = PageGeometry.full
    @State private var scope = 0
    @State private var spec = ""
    @State private var selection:[Int] = []
    @State private var unit:MarginUnit = .mm
    @State private var inputs:[Int:String] = [:]
    @State private var problem = ""
    @State private var inputError = ""
    @State private var rangeError = ""
    @State private var expanding = false
    @FocusState private var focused:Int?
    init(r:Reader) {
        self.r = r
        _page = State(initialValue:r.targetedPage)
        _selection = State(initialValue:[r.targetedPage])
        _spec = State(initialValue:String(r.targetedPage+1))
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            SheetHeader("crop","裁剪页面","拖动选框的边或角调整范围。拖动框内可移动，按住 Option 拖动可重新框选。")
            HStack(alignment:.top,spacing:22) {
                VStack(spacing:10) {
                    ZStack {
                        RoundedRectangle(cornerRadius:12).fill(Color(hex:0xeaf0f1))
                        if let image,let geometry {
                            CropSurface(image:image,size:geometry.size,crop:rect,update:setRect)
                        } else if problem.isEmpty {
                            ProgressView().controlSize(.small)
                        } else {Image(systemName:"doc.badge.ellipsis").font(.title2).foregroundStyle(Color.dim)}
                    }.frame(height:338)
                    HStack(spacing:8) {
                        Tool("chevron.left",hint:"预览上一页"){step(-1)}.disabled(!canStep(-1))
                        Text("第 \(page+1) 页").font(.system(size:12,weight:.medium)).monospacedDigit()
                        Tool("chevron.right",hint:"预览下一页"){step(1)}.disabled(!canStep(1))
                        Spacer()
                        if let g = geometry {
                            Text("保留 \(measure(g.size.width*rect.width)) × \(measure(g.size.height*rect.height)) 毫米")
                                .font(.system(size:11.5)).monospacedDigit().foregroundStyle(Color.dim)
                        }
                    }
                }.frame(width:405)
                VStack(alignment:.leading,spacing:14) {
                    VStack(alignment:.leading,spacing:8) {
                        FieldTitle("应用范围")
                        Picker("",selection:$scope) {
                            Text("当前页").tag(0)
                            Text("全部").tag(1)
                            Text("指定页").tag(2)
                        }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                        if scope == 2 {
                            TextField("例如 1, 3-5",text:$spec).textFieldStyle(.plain).cardField()
                        } else {
                            Text(scope == 0 ? "仅第 \(page+1) 页，翻页可更换目标。":"全部 \(r.count) 页，按相同比例裁剪。")
                                .foregroundStyle(Color.dim).font(.system(size:12)).frame(height:27)
                        }
                    }
                    Rule()
                    HStack {
                        FieldTitle("裁去的边距")
                        Spacer()
                        Picker("",selection:$unit) {
                            ForEach(MarginUnit.allCases,id:\.self){u in Text(u.rawValue).tag(u)}
                        }.labelsHidden().frame(width:79).controlSize(.small)
                    }
                    Grid(horizontalSpacing:12,verticalSpacing:9) {
                        GridRow { margin(0,"上");margin(1,"下") }
                        GridRow { margin(2,"左");margin(3,"右") }
                    }
                    HStack(spacing:8) {
                        Button {trim()} label:{Label("自动去白边",systemImage:"wand.and.stars")
                            .frame(maxWidth:.infinity).frame(height:31)}
                            .buttonStyle(HoverStyle(fill:.tide)).foregroundStyle(Color.sea)
                            .help("根据预览页检测白边，应用前可手动调整").disabled(image == nil)
                        Button {setRect(PageGeometry.full)} label:{Text("恢复整页").frame(maxWidth:.infinity).frame(height:31)}
                            .buttonStyle(HoverStyle(fill:.mist))
                    }.font(.system(size:12,weight:.medium))
                    Text("只改变可见区域。框外的文字和图像仍保留在 PDF 中，不能用于删除敏感信息。")
                        .font(.system(size:11.5)).lineSpacing(3).foregroundStyle(Color.dim).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                }.frame(width:260,height:378,alignment:.top)
            }
            Rule()
            HStack(spacing:12) {
                Button("重置") {if let geometry {setRect(geometry.visible)}}
                    .buttonStyle(.plain).foregroundStyle(Color.sea).help("恢复预览页原有范围")
                Text(message).font(.system(size:11.5)).foregroundStyle(hasError ? Color.danger:Color.dim)
                    .lineLimit(2).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                SheetButtons(r:r,title:rect == PageGeometry.full && geometry?.visible != rect ? "恢复整页":"应用裁剪",disabled:geometry == nil || !inputError.isEmpty || !rangeError.isEmpty || selection.isEmpty) {apply()}
                    .fixedSize()
            }.frame(height:35)
        }
        .onAppear{load(page,keep:false)}
        .onChange(of:unit){_,_ in setRect(rect)}
        .onChange(of:scope){_,_ in selectPages()}
        .onChange(of:spec){_,_ in if scope == 2 {selectPages()}}
        .alert("同时扩大其他页面的可见范围？",isPresented:$expanding) {
            Button("取消",role:.cancel){}
            Button("应用到所选页面"){apply(confirmed:true)}
        } message:{
            Text("部分页面已有裁剪。应用当前选框后，这些页面原来隐藏的内容可能重新出现。可以先翻页预览，或改为只裁剪当前页。")
        }
    }

    private var hasError:Bool {!rangeError.isEmpty || !inputError.isEmpty || !problem.isEmpty}
    private var message:String {
        if !rangeError.isEmpty {return rangeError}
        if !inputError.isEmpty {return inputError}
        if !problem.isEmpty {return problem}
        return selection.count>1 ? "将按比例应用到 \(selection.count) 页，可用 ⌘Z 撤销。" : "应用后可用 ⌘Z 撤销，⌘S 保存。"
    }
    private func measure(_ n:CGFloat)->String {String(format:"%.1f",n*25.4/72)}
    private func margin(_ i:Int,_ name:String)->some View {
        HStack(spacing:8) {
            Text(name).foregroundStyle(Color.dim)
            TextField("0",text:Binding(get:{inputs[i] ?? marginString(i)},set:{change(i,$0)}))
                .accessibilityLabel("\(name)边距，\(unit.rawValue)")
                .textFieldStyle(.plain).monospacedDigit().multilineTextAlignment(.trailing)
                .focused($focused,equals:i).cardField()
        }
    }
    private func scale(_ i:Int)->CGFloat {
        guard let g = geometry else {return 1}
        return unit.scale(i<2 ? g.size.height:g.size.width)
    }
    private var insets:[CGFloat] {[rect.minY,1-rect.maxY,rect.minX,1-rect.maxX]}
    private func marginString(_ i:Int)->String {
        let n = max(0,insets[i]*scale(i))
        return String(format:"%.2f",n).replacingOccurrences(of:"\\.?0+$",with:"",options:.regularExpression)
    }
    private func change(_ i:Int,_ value:String) {
        inputs[i] = value
        var edges = insets
        problem = ""
        for (index,entry) in inputs {
            let str = entry.trimmed.replacingOccurrences(of:",",with:".").replacingOccurrences(of:"。",with:".")
            guard let n = Double(str), n.isFinite,n>=0 else {inputError = "边距需为大于或等于 0 的数字。";return}
            edges[index] = n/scale(index)
        }
        let w = 1-edges[2]-edges[3],h = 1-edges[0]-edges[1]
        let candidate = CGRect(x:edges[2],y:edges[0],width:w,height:h)
        guard w>0,h>0,let g = geometry,(try? g.box(candidate)) != nil else {
            inputError = "边距太大，请保留一部分页面。";return
        }
        inputError = ""
        rect = candidate
    }
    private func setRect(_ new:CGRect) {
        focused = nil
        inputs.removeAll()
        rect = new
        inputError = "";problem = ""
    }
    private func trim() {
        guard let image else {return}
        guard let content = MarginDetector.content(in:image) else {problem = "未找到清晰内容，请手动框选。";return}
        let result = content.intersection(geometry?.visible ?? PageGeometry.full)
        guard !result.isEmpty else {problem = "未找到清晰内容，请手动框选。";return}
        setRect(result)
        if result == geometry?.visible {problem = "未检测到可裁去的白边。"}
    }
    private func load(_ index:Int,keep:Bool) {
        guard let p = r.pdf.page(at:index), let g = PageGeometry(p) else {
            geometry = nil;image = nil;problem = "无法预览第 \(index+1) 页。";return
        }
        page = index
        geometry = g
        setRect(keep ? rect:g.visible)
        image = p.thumbnail(of:NSSize(width:1000,height:1000),for:.mediaBox)
    }
    private func selectPages() {
        problem = "";rangeError = ""
        do {
            selection = try scope == 0 ? [page]:scope == 1 ? Array(0..<r.count):pageIndices(spec,count:r.count)
            if let first = selection.first,!selection.contains(page) {load(first,keep:true)}
        } catch {selection = [];rangeError = error.localizedDescription}
    }
    private func next(_ delta:Int)->Int? {
        if scope == 0 {return (0..<r.count).contains(page+delta) ? page+delta:nil}
        guard let i = selection.firstIndex(of:page),selection.indices.contains(i+delta) else {return nil}
        return selection[i+delta]
    }
    private func canStep(_ delta:Int)->Bool {next(delta) != nil}
    private func step(_ delta:Int) {
        guard let index = next(delta) else {return}
        load(index,keep:scope != 0)
        if scope == 0 {selection = [index]}
    }
    private func apply(confirmed:Bool = false) {
        do {
            if !confirmed,selection.count>1 {
                // A preview of one sheet cannot show which portions of other
                // sheets have already been hidden by prior edits.
                for i in selection where i != page {
                    guard let target = r.pdf.page(at:i),let g = PageGeometry(target) else {continue}
                    if !g.crop.insetBy(dx:-0.01,dy:-0.01).contains(try g.box(rect)) {
                        expanding = true
                        return
                    }
                }
            }
            let c = try r.volume.cropping(selection,to:rect,current:r.current)
            r.panel = nil
            r.commit(c)
        } catch {problem = error.localizedDescription}
    }
}
