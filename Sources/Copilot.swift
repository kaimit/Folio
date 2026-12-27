import SwiftUI
import PDFKit

struct AssistantArt:View {
    var body:some View {
        ZStack {
            Ellipse().fill(LinearGradient(colors:[Color.tide,Color(hex:0xeef8f9).opacity(0.3)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .frame(width:100,height:65).rotationEffect(.degrees(-16))
            RoundedRectangle(cornerRadius:7).fill(Color(hex:0x76c5ae)).frame(width:43,height:54).rotationEffect(.degrees(-16)).offset(x:-9,y:0)
            ZStack(alignment:.topLeading) {
                RoundedRectangle(cornerRadius:7).fill(.white).shadow(color:Color.sea.opacity(0.17),radius:5,y:2)
                VStack(alignment:.leading,spacing:6) {
                    Capsule().fill(Color.sea).frame(width:19,height:3)
                    Capsule().fill(Color(hex:0x93ccc2)).frame(width:26,height:2.5)
                    Capsule().fill(Color(hex:0x93ccc2)).frame(width:21,height:2.5)
                }.padding(.top,12).padding(.leading,9)
            }.frame(width:43,height:54).rotationEffect(.degrees(9)).offset(x:5,y:0)
            Image(systemName:"sparkles").font(.system(size:33,weight:.medium)).foregroundStyle(Color.sea).offset(x:26,y:13)
            Image(systemName:"sparkle").font(.system(size:13,weight:.medium)).foregroundStyle(Color(hex:0xe7974e)).offset(x:-43,y:-19)
            Image(systemName:"sparkle").font(.system(size:10)).foregroundStyle(Color(hex:0x67bda3)).offset(x:44,y:-26)
        }.frame(width:116,height:82)
    }
}

struct Copilot:View {
    @ObservedObject var r:Reader
    @ObservedObject var chat:Conversation
    @FocusState var typing:Bool
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:4){
                Image(systemName:"sparkles").font(.system(size:16,weight:.semibold)).foregroundStyle(Color.sea)
                Text("阅读助手").font(.system(size:14,weight:.semibold)).padding(.leading,2)
                Spacer()
                Tool("plus.bubble",hint:"清空对话，开始新讨论"){chat.reset()}
                Tool("slider.horizontal.3",hint:"模型与 API Key 设置"){r.panel = .settings}
                Tool("xmark",hint:"关闭侧栏"){r.right = false}
            }.frame(height:46).padding(.leading,18).padding(.trailing,10)
            Rule()
            if chat.turns.isEmpty {starter} else {thread}
            composer
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.white)
        .onChange(of:chat.focusCount){_,_ in typing = true}
        .onAppear{if chat.quote != nil {typing = true}}
        .onChange(of:chat.scope){_,_ in chat.warning = ""}
    }
    var starter:some View {
        GeometryReader {g in
            ScrollView {
                VStack(spacing:0){
                    if g.size.height>325 {AssistantArt().padding(.top,g.size.height<425 ? 9:max(12,min(64,g.size.height*0.11)))}
                    Text(chat.scope == .selection ? "一起读懂这段话":"从这里开始阅读")
                        .font(.system(size:19,weight:.semibold)).padding(.top,13)
                    Text(chat.scope == .selection ? "选文已附在下方，可以直接提问。":"选中正文中的一段文字，\n或从下方选择一个问题。")
                        .font(.system(size:13)).foregroundStyle(Color.dim).lineSpacing(4).multilineTextAlignment(.center)
                        .padding(.top,9).padding(.bottom,24)
                    VStack(spacing:9){
                        if chat.scope == .selection {
                            suggestion("lightbulb","解释这段话","请用通俗的语言解释这段话，说明其中最重要的概念。")
                            suggestion("character.book.closed","翻译这段话","请将选文翻译成中文。如果选文已经是中文，请译成英文。")
                            suggestion("text.quote","提炼核心观点","请用一句话概括选文的核心观点，然后列出它的依据。")
                        } else {
                            suggestion("text.alignleft","总结\(chat.scope.rawValue)","请概括主要内容，并用三个要点总结，附上页码。")
                            suggestion("list.bullet.rectangle","提取关键信息","请按主题提取关键信息，并标出对应的原文和页码。")
                            suggestion("questionmark.bubble","提出延伸问题","请提出三个值得继续思考的问题，解释为什么值得追问。")
                        }
                    }
                }.padding(.horizontal,18).frame(maxWidth:.infinity)
            }
        }
    }
    func suggestion(_ symbol:String,_ title:String,_ prompt:String)->some View {
        Button {chat.draft = prompt;typing = true} label:{
            HStack(spacing:11){
                Image(systemName:symbol).font(.system(size:14,weight:.medium)).foregroundStyle(Color.sea).frame(width:18)
                Text(title).font(.system(size:13,weight:.medium)).lineLimit(1)
                Spacer()
                Image(systemName:"arrow.up.left").font(.system(size:11,weight:.medium)).foregroundStyle(Color.faint)
            }.padding(.horizontal,13).frame(height:42)
                .overlay(RoundedRectangle(cornerRadius:10).stroke(Color.line))
        }.buttonStyle(HoverStyle(hover:.tide,radius:10))
    }
    var thread:some View {
        ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:24) {
                    ForEach(chat.turns) {turn in
                        ConversationRow(turn:turn,busy:chat.busy && turn.id == chat.turns.last?.id,reader:r)
                    }
                    Color.clear.frame(height:2).id("end")
                }.padding(.horizontal,17).padding(.top,17)
            }
            .onChange(of:chat.turns.count){_,_ in proxy.scrollTo("end",anchor:.bottom)}
            .onChange(of:chat.turns.last?.answer){_,_ in proxy.scrollTo("end",anchor:.bottom)}
            .onAppear{proxy.scrollTo("end",anchor:.bottom)}
        }
    }
    var composer:some View {
        VStack(alignment:.leading,spacing:9) {
            if !chat.warning.isEmpty {
                HStack {
                    Text(chat.warning).font(.system(size:12)).foregroundStyle(Color.danger).fixedSize(horizontal:false,vertical:true)
                    Spacer()
                    Button {chat.warning = ""} label:{Image(systemName:"xmark").font(.caption)}.buttonStyle(.plain)
                }
            }
            if let q = chat.quote,chat.scope == .selection {
                VStack(alignment:.leading,spacing:5) {
                    HStack {
                        Image(systemName:"text.quote")
                        Text(q.label).lineLimit(1)
                        Spacer()
                        Button {r.unquote();r.clearSelection()} label:{Image(systemName:"xmark")}.buttonStyle(.plain)
                    }.font(.system(size:11.5,weight:.medium)).foregroundStyle(Color.sea)
                    Text(String(q.text.prefix(300))).font(.system(size:12)).lineLimit(2).lineSpacing(3)
                }.padding(10).background(Color.tide,in:RoundedRectangle(cornerRadius:9))
            }
            if let progress = chat.progress {
                HStack(spacing:8) {
                    ProgressView(value:Double(progress.done),total:Double(max(1,progress.total)))
                    Text("读取中 · \(progress.done) / \(progress.total) 页").monospacedDigit().fixedSize()
                }.font(.caption).foregroundStyle(Color.dim)
            }
            if chat.scope == .custom {
                TextField("页码，例如 1, 3-5",text:$chat.pageSpec).textFieldStyle(.plain).cardField()
            }
            VStack(alignment:.leading,spacing:10){
                Menu {
                    ForEach(ReadingScope.allCases) {scope in
                        Button {chat.scope = scope;r.tempQuote = false} label:{
                            if scope == chat.scope {Label(scope.rawValue,systemImage:"checkmark")}
                            else {Text(scope.rawValue)}
                        }.disabled(scope == .selection && chat.quote == nil)
                    }
                    Divider()
                    Button("本页文字识别（OCR）…"){r.panel = .ocr}.disabled(!r.pdf.allowsCopying)
                } label:{
                    HStack(spacing:5){
                        Image(systemName:chat.scope == .selection ? "text.quote":"doc.text")
                        Text(chat.scope == .page ? "当前页 · 第 \(r.current+1) 页":chat.scope.rawValue)
                        Image(systemName:"chevron.down").font(.system(size:8,weight:.semibold))
                    }.font(.system(size:11.5,weight:.medium)).foregroundStyle(Color.sea)
                    .padding(.horizontal,8).frame(height:24).background(Color.tide,in:RoundedRectangle(cornerRadius:6))
                }.flatMenu().help("选择要发给模型的 PDF 内容")
                TextField("询问这份 PDF…",text:$chat.draft,axis:.vertical).textFieldStyle(.plain)
                    .lineLimit(2...6).font(.system(size:13.5)).focused($typing).padding(.horizontal,3)
                    .onKeyPress(.return,phases:.down){press in
                        if press.modifiers.contains(.shift) {return .ignored}
                        r.send();return .handled
                    }
                HStack(spacing:6){
                    Button {r.panel = .settings} label:{
                        HStack(spacing:5) {
                            Image(systemName:chat.ready ? "cpu":"key").font(.system(size:12))
                            Text(chat.ready ? chat.profile.model:"配置 API Key")
                                .font(.system(size:12,weight:.medium)).lineLimit(1).truncationMode(.middle)
                            Image(systemName:"chevron.down").font(.system(size:8,weight:.medium))
                        }.foregroundStyle(chat.ready ? Color.dim:Color.sea).frame(height:26).padding(.horizontal,4)
                    }.buttonStyle(HoverStyle()).help("模型设置 · 使用自己的 API Key")
                    Spacer(minLength:4)
                    Button {r.panel = .ocr} label:{
                        Image(systemName:"text.viewfinder").font(.system(size:15)).foregroundStyle(Color.dim).frame(width:24,height:28)
                    }.buttonStyle(HoverStyle()).help("本机识别扫描页文字（OCR）").disabled(!r.pdf.allowsCopying)
                    Button {
                        if chat.busy || chat.preparing {chat.stop()} else {r.send()}
                    } label:{
                        Image(systemName:chat.busy || chat.preparing ? "stop.fill":"arrow.up")
                            .font(.system(size:chat.busy ? 12:16,weight:.bold)).foregroundStyle(Color.white).frame(width:32,height:32)
                    }.buttonStyle(HoverStyle(fill:.sea,radius:10))
                        .disabled(chat.draft.trimmed.isEmpty && !chat.busy && !chat.preparing).help(chat.preparing ? "停止读取":(chat.busy ? "停止生成":"发送  ↵"))
                }
            }.padding(11).background(.white,in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).stroke(typing ? Color.sea:Color(hex:0xcdd9da),lineWidth:1.1))
                .shadow(color:Color.ink.opacity(0.045),radius:6,y:2)
            HStack(spacing:4){
                Image(systemName:"lock").font(.system(size:10))
                Text(chat.turns.isEmpty ? "发送时仅附上所选范围的文字":"附上所选文字及最近 4 轮问答")
                    .font(.system(size:10.5)).lineLimit(1)
            }.foregroundStyle(Color.dim).frame(maxWidth:.infinity)
        }.padding(.horizontal,15).padding(.bottom,13).padding(.top,7)
    }
}

struct ConversationRow:View {
    let turn:Turn
    let busy:Bool
    let reader:Reader
    var formatted:AttributedString {
        var text = (try? AttributedString(markdown:turn.answer, options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(turn.answer)
        text.link = nil
        let displayed = String(text.characters)
        if let regex = try? NSRegularExpression(pattern:#"[\[【]\s*第\s*(\d+)\s*页\s*[\]】]"#) {
            for match in regex.matches(in:displayed,range:NSRange(displayed.startIndex...,in:displayed)) {
                guard let digits = Range(match.range(at:1),in:displayed),let n = Int(displayed[digits]),n>0,
                      turn.source.pages.contains(n-1),let range = Range(match.range,in:text) else {continue}
                text[range].link = URL(string:"folio://page/\(n)")
                text[range].foregroundColor = Color.sea
                text[range].underlineStyle = .single
            }
        }
        return text
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.trailing,spacing:5) {
                Text(turn.source.label).font(.system(size:11)).lineLimit(1).foregroundStyle(Color.dim)
                Text(turn.question).font(.system(size:13.5)).textSelection(.enabled).lineSpacing(4)
                    .padding(.horizontal,13).padding(.vertical,10).background(Color.tide,in:RoundedRectangle(cornerRadius:12))
            }.frame(maxWidth:.infinity,alignment:.trailing).padding(.leading,20)
            Label("Copilot",systemImage:"sparkles").font(.system(size:13,weight:.semibold)).foregroundStyle(Color.sea)
            if !turn.answer.isEmpty {
                Text(formatted).font(.system(size:13.5)).textSelection(.enabled).lineSpacing(4.5).fixedSize(horizontal:false,vertical:true)
                    .environment(\.openURL,OpenURLAction {url in
                        guard url.scheme == "folio",url.host == "page",let n = Int(url.lastPathComponent),
                              n>0,turn.source.pages.contains(n-1) else {return .discarded}
                        reader.go(n-1);return .handled
                    })
            }
            if busy {ProgressView().controlSize(.small)}
            if let e = turn.error {Text(e).font(.system(size:12)).foregroundStyle(Color.danger)}
            if turn.partial {Text("已停止生成").font(.caption).foregroundStyle(Color.dim)}
            if !busy {
                HStack(spacing:5){
                    if !turn.answer.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents();NSPasteboard.general.setString(turn.answer,forType:.string)
                            reader.say("已复制回答")
                        } label:{Image(systemName:"doc.on.doc")}.buttonStyle(.plain).help("复制回答")
                        Button {reader.noteFromAnswer(turn)} label:{
                            Label("存为笔记",systemImage:"note.text.badge.plus").padding(.horizontal,4)
                        }.buttonStyle(.plain).help("将问题和回答保存到 PDF")
                    }
                    if (turn.error != nil || turn.partial) && turn.answer.isEmpty {
                        Button("重新提问"){reader.chat.draft = turn.question; reader.chat.quote = turn.source; reader.chat.scope = .selection}
                            .buttonStyle(.plain).foregroundStyle(Color.sea)
                    }
                    Spacer()
                    if !turn.source.pages.isEmpty {
                        SourcePages(pages:turn.source.pages,reader:reader)
                    }
                }.font(.system(size:11.5)).foregroundStyle(Color.dim)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}


// Keep the list out of the chat layout and create only visible page links.
private struct SourcePages:View {
    let pages:[Int]
    let reader:Reader
    @State private var showing = false
    @State private var filter = ""
    private var matches:[Int] {
        let digits = filter.trimmed
        return digits.isEmpty ? pages : pages.filter{String($0+1).hasPrefix(digits)}
    }
    var body:some View {
        Button {filter = "";showing.toggle()} label:{
            Label("来源 · \(pages.count) 页",systemImage:"doc.text.magnifyingglass")
        }.buttonStyle(.plain).popover(isPresented:$showing) {
            VStack(spacing:7) {
                if pages.count>10 {
                    TextField("查找引用页码",text:$filter).textFieldStyle(.roundedBorder)
                }
                let visible = matches
                if visible.isEmpty {Text("没有匹配的引用页").foregroundStyle(Color.dim).padding(.vertical,8)}
                else {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(visible,id:\.self) {i in
                                Button {showing = false;reader.go(i)} label:{
                                    HStack {
                                        Text("第 \(i+1) 页").monospacedDigit()
                                        Spacer()
                                        if i == reader.current {Image(systemName:"checkmark").foregroundStyle(Color.sea)}
                                    }.padding(.horizontal,8).frame(height:28).contentShape(Rectangle())
                                }.buttonStyle(HoverStyle())
                            }
                        }
                    }.frame(height:CGFloat(min(visible.count,10))*28).id(filter)
                }
            }.frame(width:158).padding(10)
        }
    }
}
