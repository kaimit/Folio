import SwiftUI
import PDFKit
import Cocoa

let startedAt = CFAbsoluteTimeGetCurrent()
final class Command:NSMenuItem {
    var block:(()->Void)?
    init(_ title:String,_ key:String,_ mods:NSEvent.ModifierFlags,_ block:@escaping()->Void) {
        self.block = block
        super.init(title:title,action:#selector(run),keyEquivalent:key)
        keyEquivalentModifierMask = mods
        target = self
    }
    required init(coder:NSCoder) {fatalError()}
    @objc func run(){
        // A modal preview owns a stable document revision until it is dismissed.
        if let reader = (NSApp.delegate as? AppDelegate)?.reader,
           reader.panel == .compress || reader.panel == .crop {
            if let input = NSApp.keyWindow?.firstResponder as? NSTextView, input.isEditable, keyEquivalent == "z" {
                if keyEquivalentModifierMask.contains(.shift) {input.undoManager?.redo()} else {input.undoManager?.undo()}
            }
            return
        }
        block?()
    }
}
extension NSMenu {
    func cmd(_ title:String,_ key:String = "",_ mods:NSEvent.ModifierFlags = .command,_ call:@escaping()->Void) {
        addItem(Command(title,key,mods,call))
    }
    func separator(){addItem(.separator())}
    func group(_ title:String) -> NSMenu {
        let item = NSMenuItem(); item.title = title
        let menu = NSMenu(title:title);item.submenu = menu;addItem(item);return menu
    }
}
final class AppDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    var window:NSWindow!
    var reader:Reader!
    var startURL:URL?
    var quitting = false
    func application(_ application:NSApplication,open urls:[URL]) {
        guard let url = urls.first else {return}
        if reader != nil {reader.open(url);window.makeKeyAndOrderFront(nil)}
        else {startURL = url}
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.appearance = NSAppearance(named:.aqua)
        NSWindow.allowsAutomaticWindowTabbing = false
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1400,height:900)
        let width = min(1470,screen.width-26)
        let height = min(958,screen.height-22)
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),
                          styleMask:[.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden;window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width:900,height:590)
        window.backgroundColor = .white
        window.delegate = self
        window.setFrameOrigin(NSPoint(x:screen.midX-width/2,y:screen.midY-height/2))
        let r = Reader(); reader = r; r.window = window
        let host = NSHostingView(rootView:Workspace(r:r).ignoresSafeArea())
        host.sizingOptions = []
        window.contentView = host
        installMenus(r)
        window.makeKeyAndOrderFront(nil)
        alignControls()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1){[weak self] in self?.alignControls()}
        NSApp.activate(ignoringOtherApps:true)
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["FOLIO_BENCH"] {
            let timer = Timing(r,directory:folder)
            r.firstVisible = {timer.start()}
        }
        if let output = ProcessInfo.processInfo.environment["FOLIO_QA"] {
            let suite = AppChecks(r,folder:output)
            r.firstVisible = {suite.start()}
        }
        #endif
        let arg = CommandLine.arguments.dropFirst().first(where:{$0.lowercased().hasSuffix(".pdf")}).map{URL(fileURLWithPath:$0)}
        r.open(startURL ?? arg ?? Reader.demo)
    }
    func alignControls() {
        guard let w = window,!w.styleMask.contains(.fullScreen),
              let container = w.standardWindowButton(.closeButton)?.superview,let outer = container.superview else {return}
        var f = outer.frame
        f.size.height = 54
        f.origin.y = w.frame.height - 54
        outer.frame = f
        for (i,type) in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].enumerated() {
            if let b = w.standardWindowButton(type) {
                b.setFrameOrigin(NSPoint(x:CGFloat(15 + 20*i),y:round((container.frame.height-b.frame.height)/2)))
            }
        }
    }
    func windowDidResize(_ notification:Notification) {
        alignControls()
        if reader?.floatPoint != nil {reader?.floatPoint = nil}
    }
    func windowDidExitFullScreen(_ notification:Notification) {alignControls()}
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        guard reader.panel == nil, reader.promptSave() else {return false}
        quitting = true
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if quitting || reader == nil {return .terminateNow}
        return reader.panel == nil && reader.promptSave() ? .terminateNow:.terminateCancel
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        window?.makeKeyAndOrderFront(nil);return true
    }
    func installMenus(_ r:Reader) {
        let main = NSMenu()
        let app = main.group("Folio")
        app.cmd("关于 Folio"){NSApp.orderFrontStandardAboutPanel(nil)}
        app.cmd("模型设置…",","){r.panel = .settings}
        app.separator()
        app.addItem(withTitle:"隐藏 Folio",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出 Folio",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = main.group("文件")
        file.cmd("打开 PDF…","o"){r.openPanel()}
        file.cmd("打开阅读样刊"){r.open(Reader.demo)}
        file.separator()
        file.cmd("保存","s"){r.save()}
        file.cmd("另存为…","s",[.shift,.command]){r.save(asCopy:true)}
        file.cmd("压缩 PDF…","s",[.option,.command]){r.showCompression()}
        file.cmd("打印…","p"){r.canvas.print(with:NSPrintInfo.shared,autoRotate:true)}
        file.separator()
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = main.group("编辑")
        edit.cmd("撤销","z"){
            if let text = NSApp.keyWindow?.firstResponder as? NSTextView,text.isEditable {text.undoManager?.undo()}else{r.undo()}
        }
        edit.cmd("重做","z",[.shift,.command]){
            if let text = NSApp.keyWindow?.firstResponder as? NSTextView,text.isEditable {text.undoManager?.redo()}else{r.redo()}
        }
        edit.separator()
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        edit.separator()
        edit.cmd("查找…","f"){r.finding = true}
        edit.cmd("查找下一项","g"){r.showMatch(r.matchIndex+1)}
        edit.cmd("添加高亮","h",[.shift,.command]){r.highlight()}
        edit.cmd("添加下划线","u",[.shift,.command]){r.highlight(underline:true)}
        edit.cmd("添加笔记…","n",[.shift,.command]){r.newNote()}
        edit.cmd("本页文字识别（OCR）…"){r.panel = .ocr}
        edit.cmd("讨论所选文字","j",[.shift,.command]){r.askSelection()}
        let pages = main.group("页面")
        pages.cmd("合并多个 PDF…","m",[.shift,.command]){r.chooseMerge()}
        pages.cmd("裁剪页面…","k",[.shift,.command]){r.showCrop()}
        pages.cmd("文字水印…"){r.panel = .mark}
        pages.separator()
        for op in PageOperation.allCases {pages.cmd(op.rawValue+"页面…"){r.organize(op)}}
        let view = main.group("显示")
        view.cmd("切换导航栏","1"){r.left.toggle();r.refreshPane()}
        view.cmd("目录","2"){r.showPane(.outline)}
        view.cmd("批注列表","3"){r.showPane(.notes)}
        view.cmd("切换 Copilot","j"){r.right.toggle()}
        view.separator()
        view.cmd("放大","="){r.zoom(1.18)}
        view.cmd("缩小","-"){r.zoom(1/1.18)}
        view.cmd("适合宽度","0"){r.adjust(.width)}
        view.cmd("适合整页","0",[.shift,.command]){r.adjust(.page)}
        view.cmd("切换单页与连续滚动"){r.toggleSingle()}
        view.separator()
        view.cmd("上一页",String(Character(UnicodeScalar(NSPageUpFunctionKey)!)),[]){r.go(r.current-1)}
        view.cmd("下一页",String(Character(UnicodeScalar(NSPageDownFunctionKey)!)),[]){r.go(r.current+1)}
        let win = main.group("窗口")
        win.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        win.cmd("切换全屏","f",[.command,.control]){r.window?.toggleFullScreen(nil)}
        main.group("帮助").cmd("快捷键与使用说明"){r.panel = .help}
        NSApp.mainMenu = main
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
let delegate = AppDelegate()
application.delegate = delegate
application.run()
