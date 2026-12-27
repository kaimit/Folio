import Cocoa
import CoreText
import PDFKit

let dest = URL(fileURLWithPath: CommandLine.arguments[1])
let iconDest = URL(fileURLWithPath: CommandLine.arguments[2])
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat((rgb >> 8)&255)/255, blue: CGFloat(rgb&255)/255, alpha: alpha)
}
var c: CGContext!
let ink = 0x102f38, teal = 0x0c7779, faded = 0x566e75, coral = 0xe26848, paper = 0xfffefa
func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x:x,y:y) }
func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rgb: Int, _ a: CGFloat = 1, _ r:CGFloat = 0) {
    c.setFillColor(color(rgb,a))
    c.addPath(CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil))
    c.fillPath()
}
func gradient(_ w:CGFloat,_ h:CGFloat,_ colors: [Int]) {
    let g = CGGradient(colorsSpace:CGColorSpace(name: CGColorSpace.sRGB),colors:colors.map{color($0)} as CFArray,locations:nil)!
    c.drawLinearGradient(g,start: .zero,end:point(0,h),options:[.drawsAfterEndLocation])
}
func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ rgb:Int,_ alpha:CGFloat = 1){
    c.setFillColor(color(rgb,alpha)); c.fillEllipse(in:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
}
func path(_ coords:[CGFloat],_ rgb:Int, _ line:CGFloat = 0, _ alpha:CGFloat = 1) {
    c.beginPath(); c.move(to:point(coords[0],coords[1]))
    for i in stride(from:2,to:coords.count,by:2){ c.addLine(to:point(coords[i],coords[i+1])) }
    if line > 0 {c.setLineWidth(line); c.setStrokeColor(color(rgb,alpha)); c.strokePath()}
    else {c.closePath(); c.setFillColor(color(rgb,alpha)); c.fillPath()}
}
func label(_ str:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ rgb:Int = ink,_ face:String = "PingFangSC-Regular",_ spacing:CGFloat = 0) {
    c.saveGState()
    c.translateBy(x:x,y:y); c.scaleBy(x:1,y:-1); c.textMatrix = .identity; c.textPosition = .zero
    let font = CTFontCreateWithName(face as CFString,size,nil)
    let a = NSAttributedString(string:str,attributes:[.font:font, .foregroundColor:NSColor(cgColor:color(rgb))!, .kern:spacing])
    CTLineDraw(CTLineCreateWithAttributedString(a),c); c.restoreGState()
}
func sea(_ variant:Int) {
    c.saveGState()
    c.clip(to:CGRect(x:0,y:0,width:504,height:260))
    gradient(504,164,variant == 1 ? [0x8dcacb,0xd9e7d9,0xffe7bf] : [0xf1ad93,0xffd4aa,0xffeace])
    let sun:CGFloat = variant == 1 ? 157:258
    dot(sun,85,35,0xfff0c6,0.28); dot(sun,85,30,variant == 1 ? 0xff8854:0xfffaf0)
    path([0,56,37,56,59,50,79,53,88,58,107,61,0,61],0xffffec,0,0.6)
    path([192,73,278,73,292,68,313,68,338,61,361,69,365,73,389,76,192,76],0xffffe3,0,0.6)
    path([340,43,433,43,447,38,460,39,480,35,513,38,513,46],0xffffe6,0,0.65)
    path([0,80,41,92,49,91,81,110,95,109,117,117,150,122,168,128,236,138,0,140],0x80b1ab)
    path([180,140,208,132,220,127,236,129,270,115,290,116,304,112,327,106,351,110,402,95,458,72,510,54,510,142],0x89bdb5)
    path([0,95,26,105,42,106,79,121,118,128,135,135,197,142,0,140],0x4f9395)
    path([252,140,277,131,295,132,308,126,327,121,349,120,385,107,439,99,494,75,510,78,510,142],0x43868e)
    path([0,118,19,122,31,129,51,132,74,140,0,142],0x216379)
    c.saveGState(); c.translateBy(x:0,y:139); gradient(504,120,[0x51b7b6,0x108e9d,0x065269]); c.restoreGState()
    var seed:Int = 457
    func rnd() -> CGFloat {seed = (seed * 16807)%2147483647; return CGFloat(seed)/2147483647}
    for _ in 0..<300 {
        let x = rnd()*504, y = rnd()*122
        rect(x,139+y,rnd()*31+3,rnd()*1.1+0.28,rnd()>0.28 ? 0xc5ffed:0x003b52,0.14+rnd()*0.38)
    }
    for _ in 0..<85 {
        let y = rnd()*116, x = sun+(rnd()-0.5)*(40+y*0.65)
        rect(x-8,139+y,rnd()*16+3,rnd()*1.3+0.4,0xffebac,0.35+rnd()*0.65)
    }
    path([0,214,43,209,58,214,82,215,139,225,188,222,215,224,263,221,300,208,363,196,342,220,287,231,252,234,156,230,132,233,101,229,0,242],0x5ed3c7,0,0.58)
    path([280,173,295,163,318,156,330,139,365,125,383,120,401,119,440,110,458,115,488,109,510,99,510,235,460,219,380,198,358,188],0x153f4c)
    path([290,168,304,155,324,151,337,132,365,122,376,114,403,113,439,106,460,110,490,101,510,99,509,125,438,122,387,140,346,145],0x538457)
    path([307,154,330,141,335,131,368,120,376,113,403,111,446,105,461,108,504,94,510,107,465,115,434,112,383,119,356,133],0xc6bf71)
    path([289,174,316,157,352,140,332,169,319,173],0x2a656d)
    path([367,148,400,134,389,155,362,181,341,176],0x326472)
    path([403,171,446,122,438,154,427,179],0x29606a)
    path([0,152,7,151,24,155,45,158,61,165,86,167,78,173,59,176,42,183,15,186,0,189],0x226775)
    path([0,172,22,176,62,171,50,180,7,190,0,188],0x134857)
    for (x,y,k) in [(385.0,113.0,1.0),(417.0,109.0,0.74)] {
        rect(x,y-11*k,21*k,11*k,0xffedc4)
        path([x-2*k,y-10*k,x+5*k,y-17*k,x+17*k,y-17*k,x+23*k,y-10*k],0xc64e32)
        rect(x+6*k,y-7*k,4*k,7*k,ink)
    }
    path([367,115,374,57,387,57,394,115],0xfff5d1)
    path([384,58,387,58,394,115,385,115],0xe3cab0)
    path([371.7,76,373,65,388,65,389,76],0xd64d31)
    path([369,97,370,86,390.5,86,392,97],0xd64d31)
    rect(378,104,5,11,ink); rect(379,79,3,5,ink)
    rect(370,55,21,4,ink); rect(373,43,15,12,ink)
    rect(375,45,5,8,0xffdd80); rect(382,45,4,8,0xffdd80)
    path([370,44,380.5,35,391,44],0xc44932)
    path([380.5,36,380.5,29],ink,1); dot(380.5,31,1.5,ink)
    path([367,55,367,50,394,50,394,55],ink,0.9)
    for (x,y,s) in [(238.0,60.0,1.0),(259,47,0.68),(265,66,0.5),(79,75,0.36)] {
        path([x-10*s,y-5*s,x-4*s,y-4*s,x,y-1*s,x+5*s,y-6*s,x+11*s,y-7*s,x+5*s,y-4*s,x,y+1.5*s,x-5*s,y-3*s],ink)
    }
    path([94,194,132,194,124,200,101,200],ink)
    path([114,157,114,196],ink,1)
    path([112,160,112,191,96,191],0xfff7dd)
    path([116,169,129,191,116,191],0xffb45d)
    rect(91,201,44,1.4,0xf6fff2,0.84)
    path([0,219,20,216,34,222,59,223,96,239,140,244,184,260,0,260],0x0b434a)
    path([221,260,266,243,305,237,320,224,353,217,395,194,440,169,472,159,511,155,510,264],0x174b4c)
    path([294,260,356,220,413,197,450,184,510,167,510,273],0x0a363e)
    for i in 0...45 {
        let x = CGFloat(i)*11
        if x<130 || x>327 {
            let y = x<130 ? 218+x*0.33:235-(x-327)*0.38
            for _ in 0..<3 { dot(x+rnd()*12,y+rnd()*24,4+rnd()*13,rnd()>0.55 ? 0x30644e:0x0c4142) }
        }
    }
    for _ in 0..<80 {
        let x = rnd()>0.45 ? 392+rnd()*110:rnd()*88, y = x<100 ? 224+x*0.2+rnd()*24:218-(x-392)*0.21+rnd()*60
        dot(x,y,rnd()*2.2+0.7,rnd()>0.53 ? 0xff8450:0xacc172)
    }
    c.restoreGState()
}
let pdf = dest.appendingPathComponent("Coast.pdf")
var box = CGRect(x:0,y:0,width:612,height:820)
let info = [kCGPDFContextTitle as String:"潮汐之间",kCGPDFContextAuthor as String:"Folio"] as CFDictionary
c = CGContext(pdf as CFURL,mediaBox:&box,info)!
let sans = "AvenirNext-DemiBold", serif = "STSongti-SC-Bold", bold = "PingFangSC-Semibold"
let headings = ["潮汐之间","追着光走","把声音画下来","给未来的明信片"]
let english = ["Between Tides","Following the Light","A Map of Sound","A Letter to Tomorrow"]
let notes = [
    ["沿着岬角，去看一天里最慢的风景","离开车站往东走，穿过最后一排白色小屋，就能看见海。这里的路没有","编号，灯塔是最醒目的路标。我们给这段海岸留了一整天，只记下三个","时刻：清晨的光、午后的潮声，以及傍晚归航的船。","海岸笔记","从白沙湾出发，经过松林和旧码头，最后抵达北岬灯塔。"],
    ["清晨六点，白沙湾","我们到达时，天边只有一条浅金色的线。沙滩上的脚印像一排断开的","逗号，在第一道浪花里慢慢消失。岸边的船还没醒，桅杆却已接住了","今天的第一束光。","观察练习","找一块不动的石头，给它画三次影子，每次间隔十分钟。"],
    ["午后两点，松林小径","在松林里闭上眼睛，先听见风扫过针叶，再听见很远的汽笛。潮水在","礁石下方来回推移，发出轻轻的、捻碎纸张一般的响声。我们在地图","上添了一些线，标记那些看不见的方向。","观察练习","把自己画在纸的中心。用线条的长短和粗细记录远近与强弱。"],
    ["傍晚六点，北岬灯塔","回头时，小镇的窗户一扇接一扇亮起来。渔船收起白帆，缓慢地驶入","港湾。今天没有走多远，却好像认识了几片不同的海。明信片上只写了","一句话：下次再来，我们从另一头出发。","留给明天","记下一件今天才注意到的小事，寄给一年后的自己。"]]
for i in 0..<4 {
    c.beginPDFPage(nil); c.translateBy(x:0,y:820); c.scaleBy(x:1,y:-1)
    rect(0,0,612,820,paper)
    label("C O A S T   /   海 岸 手 记",54,49,11,teal,sans)
    label("FIELD  NOTES     ·     0\(i+1)  /  04",428,49,10,faded,sans,0.7)
    rect(54,64,504,0.75,0xbecfcc)
    let y:CGFloat = (i == 1 || i == 2) ? 304:0
    label(headings[i],52,131,45,ink,serif,2.0)
    label(english[i],56,163,21,teal,"Baskerville-Italic",0.45)
    c.saveGState(); c.translateBy(x:54,y:191+y)
    if i == 1 || i == 2 {c.translateBy(x:504,y:0);c.scaleBy(x:-1,y:1)}
    sea(i == 0 || i == 2 ? 1:2); c.restoreGState()
    let base:CGFloat = 499-y*0.94
    label(notes[i][0],54,base,22,ink,serif,0.15)
    for n in 1...3 {label(notes[i][n],54,base+11+CGFloat(n)*28,14.4,0x334c52,"PingFangSC-Regular",0.43)}
    rect(54,base+129,504,85,0xe9f3ee,1,3); rect(54,base+129,3,85,teal)
    label(notes[i][4],74,base+159,13,teal,bold,1)
    label(notes[i][5],74,base+190,13,ink)
    rect(54,770,504,0.6,0xbecfcc)
    label("Folio   /   阅读样刊",54,791,10,faded,sans,0.45);label("0\(i+1)",539,791,12,teal,sans,1)
    c.endPDFPage()
}
c.closePDF()
let doc = PDFDocument(url:pdf)!
let root = PDFOutline()
for i in 0..<4 {
    let item = PDFOutline()
    item.label = headings[i]
    item.destination = PDFDestination(page:doc.page(at:i)!,at:point(0,820))
    root.insertChild(item,at:i)
}
doc.outlineRoot = root
// Force PDFKit to serialize the new outline even on incremental-write systems.
doc.insert(PDFPage(),at:doc.pageCount)
doc.removePage(at:doc.pageCount-1)
try doc.dataRepresentation()!.write(to:pdf,options:.atomic)
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let s = n*scale
        c = CGContext(data:nil,width:s,height:s,bitsPerComponent:8,bytesPerRow:s*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x:0,y:CGFloat(s)); c.scaleBy(x:CGFloat(s)/100,y:-CGFloat(s)/100)
        c.saveGState()
        c.setShadow(offset:CGSize(width:0,height:-CGFloat(s)*0.02),blur:CGFloat(s)*0.036,color:color(0x071a26,0.33))
        rect(9,9,82,82,0x035e60,1,19); c.restoreGState()
        c.addPath(CGPath(roundedRect:CGRect(x:9,y:9,width:82,height:82),cornerWidth:19,cornerHeight:19,transform:nil));c.clip()
        gradient(100,95,[0x25b9a6,0x079384,0x035459])
        path([24,32,46,38,46,74,24,68],0xc7f4df)
        path([51,38,75,29,75,66,51,74],0xffffff)
        path([29,24,46,35,46,69,29,57],0xffffff)
        path([58,35,58,53,64,47,69,49,69,31],0xff9459)
        let rep = NSBitmapImageRep(cgImage:c.makeImage()!)
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x":"") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:iconDest.appendingPathComponent(name))
    }
}

func u32(_ i:Int) -> Data { var v = UInt32(i).bigEndian; return Data(bytes:&v,count:4) }
var chunks = Data()
for (tag,file) in [("icp4","16x16"),("ic11","16x16@2x"),("icp5","32x32"),("ic12","32x32@2x"),("ic07","128x128"),("ic13","128x128@2x"),("ic08","256x256"),("ic14","256x256@2x"),("ic09","512x512"),("ic10","512x512@2x")] {
    let bytes = try Data(contentsOf: iconDest.appendingPathComponent("icon_\(file).png"))
    chunks += Data(tag.utf8) + u32(bytes.count+8) + bytes
}
try (Data("icns".utf8) + u32(chunks.count+8) + chunks).write(to:dest.appendingPathComponent("Folio.icns"))
