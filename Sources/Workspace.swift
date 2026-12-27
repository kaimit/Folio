import SwiftUI
import PDFKit
import UniformTypeIdentifiers

extension Color {
    init(hex:Int) {self.init(nsColor:NSColor(rgb:hex))}
    static let ink = Color(hex:0x202e36)
    static let dim = Color(hex:0x62727c)
    static let faint = Color(hex:0x88979e)
    static let line = Color(hex:0xdde4e6)
    static let mist = Color(hex:0xf5f8f9)
    static let sea = Color(hex:0x087c71)
    static let tide = Color(hex:0xe4f4f0)
    static let danger = Color(hex:0xbc483e)
}
struct HoverStyle:ButtonStyle {
    var fill:Color = .clear
    var hover:Color = Color.black.opacity(0.055)
    var radius:CGFloat = 7
    func makeBody(configuration:Configuration) -> some View {
        HoverBody(configuration:configuration,fill:fill,hover:hover,radius:radius)
    }
    struct HoverBody:View {
        let configuration:Configuration
        let fill:Color, hover:Color, radius:CGFloat
        @State private var over = false
        @Environment(\.isEnabled) var active
        var body:some View {
            configuration.label.contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius:radius,style:.continuous).fill(fill))
                .background(RoundedRectangle(cornerRadius:radius,style:.continuous).fill(over && active ? hover:Color.clear))
                .overlay(RoundedRectangle(cornerRadius:radius).fill(configuration.isPressed ? Color.black.opacity(0.07):Color.clear).allowsHitTesting(false))
                .onHover{over = $0}.opacity(active ? 1:0.35)
        }
    }
}
struct Tool:View {
    let symbol:String
    let text:String
    let hint:String
    var active:Bool
    var action:()->Void
    init(_ symbol:String,_ text:String = "",hint:String = "",active:Bool = false,action:@escaping()->Void){
        self.symbol = symbol;self.text = text;self.hint = hint;self.active = active;self.action = action
    }
    var body:some View {
        Button(action:action) {
            HStack(spacing:5) {
                Image(systemName:symbol).font(.system(size:14,weight:.medium)).frame(width:18)
                if !text.isEmpty {Text(text).font(.system(size:12.5,weight:.medium)).fixedSize()}
            }.padding(.horizontal,text.isEmpty ? 6:9).frame(height:30).foregroundStyle(active ? Color.sea:Color.ink)
        }.buttonStyle(HoverStyle(fill:active ? .tide:.clear)).help(hint.isEmpty ? text:hint)
        .accessibilityLabel(hint.isEmpty ? text:hint)
    }
}
struct VRule:View {
    var body:some View {Rectangle().fill(Color.line).frame(width:1,height:18).padding(.horizontal,5)}
}
struct Rule:View {
    var body:some View {Rectangle().fill(Color.line).frame(height:1)}
}
struct MenuLabel:View {
    var symbol = ""
    var title:String
    var arrow = true
    @State private var hover = false
    var body:some View {
        HStack(spacing:5) {
            if !symbol.isEmpty {Image(systemName:symbol).font(.system(size:14,weight:.medium))}
            if !title.isEmpty {Text(title).font(.system(size:12.5,weight:.medium)).monospacedDigit().fixedSize()}
            if arrow {Image(systemName:"chevron.down").font(.system(size:8.5,weight:.semibold)).foregroundStyle(Color.dim)}
        }.padding(.horizontal,6).frame(height:30).contentShape(Rectangle()).background(hover ? Color.mist:.clear,in:RoundedRectangle(cornerRadius:6)).onHover{hover = $0}
    }
}
extension View {
    func flatMenu() -> some View {
        self.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
    func cardField(_ radius:CGFloat = 7) -> some View {
        self.padding(.horizontal,10).frame(height:34).background(.white,in:RoundedRectangle(cornerRadius:radius))
            .overlay(RoundedRectangle(cornerRadius:radius).stroke(Color.line,lineWidth:1))
    }
}
struct Brand:View {
    var body:some View {
        HStack(spacing:6){
            Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:32,height:32)
            Text("Folio").font(.custom("AvenirNext-Bold",size:21)).tracking(-0.7).foregroundStyle(Color.ink)
        }
    }
}
struct WindowDrag:NSViewRepresentable {
    final class Drag:NSView {
        override var mouseDownCanMoveWindow:Bool {true}
        override func mouseDown(with event:NSEvent) {
            if event.clickCount == 2 {window?.zoom(nil)}
            else {window?.performDrag(with:event)}
        }
    }
    func makeNSView(context:Context)->Drag {Drag()}
    func updateNSView(_ view:Drag,context:Context){}
}
struct Workspace:View {
    @ObservedObject var r:Reader
    @State private var dropping = false
    @State private var sidebar:CGFloat = 316
    @State private var initialWidth:CGFloat?
    var body:some View {
        GeometryReader { area in
            let w = area.size.width
            let leftWidth:CGFloat = w < 1140 ? 156:182
            let available = w - (r.left ? leftWidth + 1 : 0)
            let maxSidebar = max(270, min(w*0.55, available - 401))
            let rightWidth = max(270,min(sidebar, maxSidebar))
            let documentWidth = available - (r.right ? rightWidth + 1 : 0)
            VStack(spacing:0) {
                WindowBar(r:r,width:w).frame(height:54)
                Rule()
                HStack(spacing:0) {
                    if r.left {
                        Navigator(r:r).frame(width:leftWidth)
                        Rectangle().fill(Color.line).frame(width:1)
                    }
                    VStack(spacing:0) {
                        ReadingBar(r:r).frame(height:46)
                        Rule()
                        if r.finding {FindBar(r:r);Rule()}
                        ZStack(alignment:.topLeading) {
                            CanvasHost(reader:r).frame(maxWidth:.infinity,maxHeight:.infinity)
                            if let pt = r.floatPoint {
                                SelectionBar(r:r).fixedSize().position(pt)
                            }
                            if !r.banner.isEmpty {
                                VStack {
                                    Spacer()
                                    Text(r.banner).font(.system(size:12.5,weight:.medium))
                                        .foregroundStyle(.white).padding(.horizontal,17).padding(.vertical,9)
                                        .background(Color.ink.opacity(0.93),in:Capsule())
                                        .shadow(color:.black.opacity(0.15),radius:8,y:2)
                                        .padding(.bottom,24).frame(maxWidth:.infinity)
                                }.allowsHitTesting(false)
                            }
                        }.clipped()
                    }.frame(width:max(1,documentWidth))
                    if r.right {
                        Rectangle().fill(Color.line).frame(width:1)
                            .overlay(Rectangle().fill(Color.clear).frame(width:10).contentShape(Rectangle())
                            .onHover{ inside in if inside {NSCursor.resizeLeftRight.push()} else {NSCursor.pop()} }
                            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{d in
                                if initialWidth == nil {
                                    initialWidth = rightWidth
                                    r.sidebarResized()
                                }
                                sidebar = max(270,min(maxSidebar,(initialWidth ?? rightWidth)-d.translation.width))
                            }.onEnded{_ in
                                initialWidth = nil
                                r.sidebarResized()
                            })).zIndex(3)
                        Copilot(r:r,chat:r.chat).frame(width:rightWidth)
                    }
                }.frame(maxHeight:.infinity)
            }
            .onChange(of:r.right) {_,_ in r.sidebarResized()}
            .onChange(of:documentWidth) {_,_ in r.queueFit()}
            .background(.white)
            .overlay {
                if !r.loading.isEmpty {
                    ZStack {
                        Color.white.opacity(0.58)
                        HStack(spacing:12) {ProgressView().controlSize(.small);Text(r.loading)}
                            .padding(18).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14)).shadow(color:.black.opacity(0.08),radius:12)
                    }
                }
                if dropping {
                    ZStack {
                        RoundedRectangle(cornerRadius:16).fill(Color.tide.opacity(0.95))
                        RoundedRectangle(cornerRadius:16).strokeBorder(Color.sea,style:.init(lineWidth:2,dash:[9,8]))
                        Label("松开以打开 PDF",systemImage:"doc.badge.plus").font(.title2.bold()).foregroundStyle(Color.sea)
                    }.padding(12).allowsHitTesting(false)
                }
            }
        }
        .onDrop(of:[UTType.fileURL],isTargeted:$dropping){ providers in
            guard let first = providers.first else {return false}
            _ = first.loadObject(ofClass:URL.self) {url,_ in
                DispatchQueue.main.async { if let url { r.open(url) } }
            }
            return true
        }
        .sheet(item:$r.panel) { panel in Sheets(r:r,panel:panel) }
        .foregroundStyle(Color.ink)
        .tint(Color.sea)
        .font(.system(size:13))
        .environment(\.colorScheme,.light)
        .environment(\.locale,Locale(identifier:"zh_CN"))
    }
}
struct WindowBar:View {
    @ObservedObject var r:Reader
    let width:CGFloat
    var body:some View {
        ZStack {
            WindowDrag()
            HStack(spacing:6) {
                Color.clear.frame(width:72,height:2)
                Brand()
                VRule()
                Tool("folder","打开",hint:"打开 PDF  ⌘O"){r.openPanel()}
                Menu {
                    let recent = NSDocumentController.shared.recentDocumentURLs
                    if recent.isEmpty {Text("还没有最近文件")}
                    ForEach(recent.prefix(10),id:\.self) {u in Button(u.lastPathComponent){r.open(u)}}
                    Divider()
                    Button("打开阅读样刊"){r.open(Reader.demo)}
                    Button("清空最近记录"){NSDocumentController.shared.clearRecentDocuments(nil)}
                } label: {Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold)).frame(width:14,height:26)}.flatMenu().help("最近打开")
                Spacer()
                Tool("arrow.uturn.backward",hint:"撤销  ⌘Z"){r.undo()}.disabled(r.volume.undoName == nil)
                Tool("arrow.uturn.forward",hint:"重做  ⇧⌘Z"){r.redo()}.disabled(r.volume.redoName == nil)
                VRule()
                if width>1040 {
                    Tool("arrow.down.doc",width>1160 ? "压缩":"",hint:"压缩 PDF  ⌥⌘S"){r.showCompression()}.disabled(r.count==0)
                }
                Tool("square.and.arrow.down",width > 1000 ? "保存":"",hint:r.isSample ? "另存样刊  ⌘S":"将更改写入当前 PDF  ⌘S"){r.save()}.disabled(r.count == 0)
                Menu {
                    Button("压缩 PDF…"){r.showCompression()}
                    Button("另存为…"){r.save(asCopy:true)}
                    Button("打印…"){r.canvas.print(with:NSPrintInfo.shared,autoRotate:true)}
                    Divider()
                    Button("模型设置…"){r.panel = .settings}
                    Button("快捷键与使用说明"){r.panel = .help}
                } label:{Image(systemName:"ellipsis").frame(width:24,height:28)}.flatMenu().help("更多选项")
                Button {r.right.toggle(); r.floatPoint = nil} label:{
                    HStack(spacing:6){
                        Image(systemName:"sparkles").font(.system(size:15,weight:.semibold))
                        Text("Copilot").font(.system(size:13,weight:.semibold))
                    }.padding(.horizontal,12).frame(height:32).foregroundStyle(r.right ? Color.white:Color.sea)
                }.buttonStyle(HoverStyle(fill:r.right ? .sea:.tide,radius:9)).help("显示或隐藏阅读助手  ⌘J")
            }.padding(.horizontal,16)
            HStack(spacing:8) {
                Image(systemName:"doc.text").font(.system(size:14,weight:.medium)).foregroundStyle(Color.dim)
                Text(r.title).font(.system(size:13.5,weight:.semibold)).truncationMode(.middle).lineLimit(1)
                if r.isSample {Text("样刊").font(.system(size:10.5,weight:.medium)).foregroundStyle(Color.dim).padding(.horizontal,6).padding(.vertical,3).background(Color.mist,in:RoundedRectangle(cornerRadius:5))}
                if r.dirty {Circle().fill(Color(hex:0xe68646)).frame(width:6,height:6)}
            }.frame(maxWidth:max(128,width-650)).allowsHitTesting(false)
        }
    }
}
struct ReadingBar:View {
    @ObservedObject var r:Reader
    @State private var number = ""
    @FocusState private var focused:Bool
    var body:some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            HStack(spacing:1){
                Tool("sidebar.left",hint:"缩略图、目录与批注  ⌘1",active:r.left){r.left.toggle();r.floatPoint = nil;r.refreshPane()}
                Tool("magnifyingglass",hint:"查找  ⌘F",active:r.finding){if r.finding {r.closeSearch()} else {r.finding = true}}
                Spacer(minLength:1)
                if width>495 {Tool("chevron.left",hint:"上一页"){r.go(r.current-1)}.disabled(r.current<=0)}
                TextField("",text:$number)
                    .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit()
                    .focused($focused).frame(width:r.count>999 ? 43:32,height:24).background(Color.mist,in:RoundedRectangle(cornerRadius:5))
                    .overlay(RoundedRectangle(cornerRadius:5).stroke(focused ? Color.sea:Color.line))
                    .onSubmit{
                        if let n = Int(number.trimmed),n>0,n<=r.count {r.go(n-1)}
                        else {r.say("请输入 1 至 \(r.count) 之间的页码")}
                        number = String(r.current+1); focused = false
                    }.onAppear{number = String(r.current+1)}
                    .onChange(of:r.current){_,i in number = String(i+1)}
                    .onChange(of:focused){_,v in if !v {number = String(r.current+1)}}
                    .help("输入页码后按回车")
                Text("/  \(r.count)").monospacedDigit().foregroundStyle(Color.dim).padding(.horizontal,5).fixedSize()
                if width>495 {Tool("chevron.right",hint:"下一页"){r.go(r.current+1)}.disabled(r.current+1>=r.count)}
                VRule()
                if width>540 {Tool("minus",hint:"缩小  ⌘−"){r.zoom(1/1.18)}}
                Menu {
                    Button("适合宽度"){r.adjust(.width)}
                    Button("适合整页"){r.adjust(.page)}
                    Divider()
                    ForEach([50,75,100,125,150,200,300,400],id:\.self){z in Button("\(z)%"){r.zoom(CGFloat(z)/100,exact:true)}}
                    Divider()
                    Button(r.single ? "切换到连续滚动":"切换到单页模式"){r.toggleSingle()}
                } label:{MenuLabel(title:"\(r.scale)%")}.flatMenu()
                if width>540 {Tool("plus",hint:"放大  ⌘+"){r.zoom(1.18)}}
                if width>610 { Tool(r.fit == .width ? "arrow.up.left.and.arrow.down.right":"arrow.left.and.right",hint:r.fit == .width ? "适合整页":"适合宽度"){r.adjust(r.fit == .width ? .page:.width)} }
                Spacer(minLength:1)
                HStack(spacing:0){
                    Button {r.highlight()} label:{
                        VStack(spacing:2){
                            Image(systemName:"highlighter").font(.system(size:16,weight:.medium))
                            Capsule().fill(Color(nsColor:r.hue.color)).frame(width:18,height:3)
                        }.frame(width:27,height:30)
                    }.buttonStyle(HoverStyle()).help("高亮选文  ⇧⌘H")
                    Menu {
                        ForEach(Hue.allCases) { h in
                            Button {r.hue = h;if r.canvas.currentSelection != nil {r.highlight()}} label:{
                                Label(h.title,systemImage:h == r.hue ? "checkmark.circle.fill":"circle.fill")
                            }
                        }
                        Divider()
                        Button("添加下划线"){r.highlight(underline:true)}
                    } label:{Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold)).frame(width:14,height:26)}.flatMenu()
                }
                Tool("note.text.badge.plus",width>735 ? "笔记":"",hint:"添加页面或选文笔记  ⇧⌘N"){r.newNote()}
                if width>715 {Tool("crop",width>900 ? "裁剪":"",hint:"裁剪页面  ⇧⌘K"){r.showCrop()}}
                if width>655 {Tool("drop",width>810 ? "水印":"",hint:"添加或移除文字水印"){r.panel = .mark}}
                VRule()
                Menu {
                    Button("裁剪页面…"){r.showCrop()}
                    Button("压缩 PDF…"){r.showCompression()}
                    Button("合并 PDF…"){r.chooseMerge()}
                    Button("添加或移除水印…"){r.panel = .mark}
                    Divider()
                    ForEach(PageOperation.allCases) {op in Button("\(op.rawValue)页面…"){r.organize(op)}}
                } label:{MenuLabel(symbol:"square.grid.2x2",title:width > 575 ? "编辑":"")}.flatMenu().help("编辑页面与合并 PDF")
            }.padding(.horizontal,width>535 ? 12:6).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
}
struct FindBar:View {
    @ObservedObject var r:Reader
    @FocusState var focus:Bool
    var body:some View {
        HStack(spacing:5) {
            Image(systemName:"magnifyingglass").foregroundStyle(Color.dim)
            TextField("在 PDF 中查找",text:$r.query).textFieldStyle(.plain).focused($focus)
                .onSubmit{if !r.matches.isEmpty {r.showMatch(r.matchIndex+1)}else{r.find()}}
                .onChange(of:r.query){_,_ in
                    if r.pdf.isFinding {r.pdf.cancelFindString()}
                    r.matches.removeAll();r.found = 0;r.matchIndex = 0
                }
            if r.searching {ProgressView().controlSize(.mini)}
            Text(r.found>0 ? "\(r.matchIndex+1) / \(r.found)":"回车搜索").font(.caption).foregroundStyle(Color.dim)
            Tool("chevron.up",hint:"上一项"){r.showMatch(r.matchIndex-1)}
            Tool("chevron.down",hint:"下一项"){r.showMatch(r.matchIndex+1)}
            Tool("xmark",hint:"关闭查找"){r.closeSearch()}
        }.frame(height:40).padding(.horizontal,15).background(Color.mist).onAppear{focus = true}
    }
}
struct SelectionBar:View {
    @ObservedObject var r:Reader
    var body:some View {
        HStack(spacing:4) {
            ForEach(Hue.allCases) {h in
                Button {r.hue = h;r.highlight()} label:{
                    Circle().fill(Color(nsColor:h.color)).frame(width:16,height:16).padding(3)
                }.buttonStyle(HoverStyle()).help(h.title+"高亮")
            }
            VRule()
            Tool("underline",hint:"下划线"){r.highlight(underline:true)}
            Tool("note.text.badge.plus",hint:"写笔记"){r.newNote()}
            Tool("doc.on.doc",hint:"复制"){r.copySelection()}
            Button {r.askSelection()} label:{
                Label("讨论",systemImage:"sparkles").font(.system(size:12,weight:.semibold)).foregroundStyle(.white).padding(.horizontal,9).frame(height:28)
            }.buttonStyle(HoverStyle(fill:.sea))
        }.padding(.horizontal,8).padding(.vertical,5).background(.white,in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).stroke(Color.line.opacity(0.6)))
            .shadow(color:.black.opacity(0.19),radius:9,y:4)
    }
}
