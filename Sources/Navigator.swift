import SwiftUI
import PDFKit

struct Navigator:View {
    @ObservedObject var r:Reader
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                ForEach(Pane.allCases,id:\.self) {t in
                    Button {r.showPane(t)} label:{
                        Text(t.rawValue).font(.system(size:12.5,weight:t == r.pane ? .semibold:.regular))
                            .foregroundStyle(t == r.pane ? Color.sea:Color.dim)
                            .frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                            .overlay(alignment:.bottom){if t == r.pane {Capsule().fill(Color.sea).frame(width:27,height:2.5)}}
                    }.buttonStyle(HoverStyle())
                }
            }.padding(.horizontal,7).frame(height:46).background(Color.white)
            Rule()
            switch r.pane {
            case .pages:pages
            case .outline:contents
            case .notes:notes
            }
            Rule()
            HStack {
                if r.pane == .notes {
                    Tool("plus","添加笔记"){r.newNote()}
                } else {
                    Tool("doc.badge.plus","合并 PDF"){r.chooseMerge()}
                }
            }.frame(maxWidth:.infinity).frame(height:44).background(.white)
        }.background(Color(hex:0xf6f8f9))
    }
    var pages:some View {
        ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(spacing:12) {
                    ForEach(0..<r.count,id:\.self) {i in
                        PageThumbnail(reader:r,index:i,active:r.current == i,revision:r.revision).id(i)
                    }
                }.padding(.horizontal,12).padding(.vertical,17)
            }
            .onChange(of:r.current) {_,i in proxy.scrollTo(i)}
            .onAppear {DispatchQueue.main.async{proxy.scrollTo(r.current)}}
        }
    }
    var contents:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:4) {
                if r.outline.isEmpty {placeholder("list.bullet.indent","文档没有目录")}
                ForEach(r.outline){item in
                    Button {r.releasePageAnchor();r.canvas.go(to:item.destination)} label:{
                        HStack(alignment:.firstTextBaseline,spacing:3){
                            Text(item.title).lineLimit(3).multilineTextAlignment(.leading).font(.system(size:12.5))
                            Spacer(minLength:1)
                            Text(String(item.page+1)).foregroundStyle(Color.dim).font(.caption)
                        }.padding(.leading,CGFloat(min(item.level,4))*9).padding(9)
                    }.buttonStyle(HoverStyle(fill:item.page == r.current ? .tide:.clear))
                }
            }.padding(9)
        }
    }
    var notes:some View {
        ScrollView {
            LazyVStack(spacing:9){
                if r.notes.isEmpty && !r.scanning {
                    placeholder("highlighter","还没有批注")
                    Text("拖选文字进行高亮，或为当前页添加笔记。").font(.system(size:12)).foregroundStyle(Color.dim).lineSpacing(3).padding(.horizontal,8)
                }
                ForEach(r.notes){item in
                    VStack(alignment:.leading,spacing:7){
                        HStack(spacing:5){
                            Circle().fill(Color(nsColor:item.mark.color)).frame(width:8,height:8)
                            Text("第 \(item.index+1) 页").font(.system(size:11,weight:.medium)).foregroundStyle(Color.dim)
                            Spacer()
                            Menu {
                                Button("编辑笔记"){r.editNote(item.mark)}
                                Button("删除批注",role:.destructive){r.deleteMark(item.mark)}
                            } label:{Image(systemName:"ellipsis").frame(width:18,height:20)}.flatMenu()
                        }
                        Button {r.jump(item)} label:{
                            VStack(alignment:.leading,spacing:6){
                                if !item.quote.isEmpty {Text(item.quote).font(.system(size:12)).lineLimit(4).foregroundStyle(Color.dim)}
                                if let t = item.mark.contents,!t.isEmpty {Text(t).lineLimit(6).font(.system(size:12.5,weight:.medium))}
                                else if item.quote.isEmpty {Text(item.mark.kindTitle)}
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle()).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain)
                        Button {r.editNote(item.mark)} label:{
                            Text(item.mark.contents?.isEmpty == false ? "查看与编辑":"添加笔记").font(.system(size:11)).foregroundStyle(Color.sea)
                        }.buttonStyle(.plain)
                    }.padding(10).background(.white,in:RoundedRectangle(cornerRadius:9))
                        .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.line))
                }
                if r.scanning {ProgressView().controlSize(.small)}
            }.padding(10)
        }
    }
    func placeholder(_ symbol:String,_ title:String)->some View {
        VStack(spacing:10) {
            Image(systemName:symbol).font(.system(size:25,weight:.light)).foregroundStyle(Color.faint)
            Text(title).font(.system(size:13,weight:.medium))
        }.frame(maxWidth:.infinity).padding(.top,44).padding(.bottom,3)
    }
}

struct PageThumbnail:View {
    let reader:Reader
    let index:Int
    let active:Bool
    let revision:Int
    @State private var image:NSImage?
    @State private var task:DispatchWorkItem?
    @State private var generation = UUID()
    @State private var over = false
    var body:some View {
        Button {reader.go(index)} label:{
            VStack(spacing:8) {
                ZStack{
                    if let image {
                        Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                            .background(.white)
                            .overlay(Rectangle().stroke(Color.black.opacity(0.13),lineWidth:0.6))
                            .shadow(color:Color.black.opacity(0.075),radius:2,y:1)
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius:5).stroke(active ? Color.sea:over ? Color.faint:Color.clear,lineWidth:active ? 2:1))
                    } else {
                        Rectangle().fill(Color.white).frame(width:101,height:137)
                            .overlay(RoundedRectangle(cornerRadius:4).stroke(active ? Color.sea:Color.line))
                    }
                }.frame(width:114,height:146)
                Text("\(index+1)").monospacedDigit().font(.system(size:11.5,weight:active ? .semibold:.medium))
                    .foregroundStyle(active ? Color.white:Color.dim).padding(.horizontal,9).frame(height:19)
                    .background(active ? Color.sea:.clear,in:Capsule())
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{over = $0}
        .contextMenu {
            Button("转到第 \(index+1) 页"){reader.go(index)}
            Button("顺时针旋转 90°"){
                do {try reader.commit(reader.volume.rotating([index],by:90,current:index))}
                catch {reader.say(error.localizedDescription)}
            }
            Button("裁剪页面…"){reader.showCrop(at:index)}
            Button("移动页面…"){reader.organize(.move,at:index)}
            Button("提取页面…"){reader.organize(.extract,at:index)}
            Divider()
            Button("删除此页…",role:.destructive){reader.organize(.remove,at:index)}
        }
        .onAppear {load()}
        .onChange(of:revision){_,_ in load()}
        .onDisappear {task?.cancel();task = nil;generation = UUID(); image = nil}
        .accessibilityLabel("第 \(index+1) 页")
    }
    func load(){
        task?.cancel()
        let token = UUID();generation = token
        if let cached = reader.thumbs.cache.object(forKey:index as NSNumber) {image = cached;return}
        guard index<reader.count, let p = reader.pdf.page(at:index) else {return}
        let original = !reader.volume.hasChangedPages && !reader.volume.edited.contains(ObjectIdentifier(p)) && !reader.pdf.isEncrypted
        task = reader.thumbs.thumbnail(index:index,original:original,page:p) {newImage in if token == generation {image = newImage}}
    }
}
