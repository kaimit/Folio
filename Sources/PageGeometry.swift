import Cocoa
import PDFKit

// User-facing margins are measured from the top left of the rotated sheet.
// A unit rectangle lets a batch use the same visible proportions on mixed pages.
struct PageGeometry {
    static let full = CGRect(x:0,y:0,width:1,height:1)
    let media:CGRect
    let crop:CGRect
    let rotation:Int
    let size:CGSize
    let transform:CGAffineTransform
    init?(_ page:PDFPage) {
        let media = page.bounds(for:.mediaBox)
        let box = page.bounds(for:.cropBox).intersection(media)
        let t = page.transform(for:.mediaBox)
        let displayed = media.applying(t)
        guard !media.isEmpty, !displayed.isEmpty, !box.isEmpty,
              displayed.width.isFinite, displayed.height.isFinite, media.origin.x.isFinite,
              media.origin.y.isFinite, page.rotation % 90 == 0 else {return nil}
        self.media = media
        crop = box
        rotation = (page.rotation%360+360)%360
        size = displayed.size
        transform = t.concatenating(.init(translationX:-displayed.minX,y:-displayed.minY))
    }
    var visible:CGRect {
        let r = crop.applying(transform)
        return CGRect(x:r.minX/size.width,y:1-r.maxY/size.height,
                      width:r.width/size.width,height:r.height/size.height).intersection(Self.full)
    }
    func box(_ rect:CGRect) throws -> CGRect {
        guard rect.width.isFinite,rect.height.isFinite,rect.minX.isFinite,rect.minY.isFinite,
              rect.size.width>0,rect.size.height>0,Self.full.insetBy(dx:-0.000001,dy:-0.000001).contains(rect) else {
            throw Problem("裁剪框超出页面，请检查四边的数值。")
        }
        let view = CGRect(x:rect.minX*size.width,y:(1-rect.maxY)*size.height,
                          width:rect.width*size.width,height:rect.height*size.height)
        guard view.width >= min(1,size.width), view.height >= min(1,size.height) else {
            throw Problem("保留的页面过小，请减小裁剪边距。")
        }
        return view.applying(transform.inverted()).intersection(media)
    }
    func matches(_ page:PDFPage) -> Bool {
        guard let other = PageGeometry(page), rotation == other.rotation else {return false}
        // Some writers rebase the media origin to (0,0). Compare visible margins
        // in points, not absolute coordinates or arbitrary page labels.
        let a = crop.offsetBy(dx:-media.minX,dy:-media.minY)
        let b = other.crop.offsetBy(dx:-other.media.minX,dy:-other.media.minY)
        return abs(media.width-other.media.width)<0.1 && abs(media.height-other.media.height)<0.1 &&
            abs(a.minX-b.minX)<0.1 && abs(a.minY-b.minY)<0.1 &&
            abs(a.maxX-b.maxX)<0.1 && abs(a.maxY-b.maxY)<0.1
    }
}

extension PDFPage {
    // PDFKit's text layout is shared by page copies and can outlive a change
    // of CropBox. Populate it on demand for the whole sheet so expanding the
    // crop later doesn't require reloading the document or losing undo history.
    func prepareVisibleText() {
        let media = bounds(for:.mediaBox)
        guard !bounds(for:.cropBox).contains(media), document?.allowsCopying == true,
              let sheet = copy() as? PDFPage else {return}
        sheet.setBounds(media,for:.cropBox)
        _ = sheet.numberOfCharacters
    }
    var visibleText:String {
        let crop = bounds(for:.cropBox)
        if crop.contains(bounds(for:.mediaBox)) {return string?.normalizedText ?? ""}
        prepareVisibleText()
        return selection(for:crop)?.string?.normalizedText ?? ""
    }
}

extension PDFSelection {
    // Rectangular crops can cut through a line. Intersect character ranges
    // so a multi-page selection never acquires text outside the selection.
    var insideCrop:Bool {
        pages.allSatisfy { page in
            let box = page.bounds(for:.cropBox)
            return box.contains(page.bounds(for:.mediaBox)) || box.insetBy(dx:-0.1,dy:-0.1).contains(bounds(for:page))
        }
    }
    func clipped(to document:PDFDocument) -> PDFSelection? {
        guard !insideCrop else {return self}
        let result = PDFSelection(document:document)
        for page in pages where page.document === document {
            let box = page.bounds(for:.cropBox)
            guard box.intersects(bounds(for:page)),let visible = page.selection(for:box) else {continue}
            var i = 0,j = 0
            let left = numberOfTextRanges(on:page),right = visible.numberOfTextRanges(on:page)
            while i<left && j<right {
                let a = range(at:i,on:page),b = visible.range(at:j,on:page)
                let overlap = NSIntersectionRange(a,b)
                if overlap.length>0,let part = page.selection(for:overlap) {result.add(part)}
                if NSMaxRange(a)<=NSMaxRange(b) {i += 1} else {j += 1}
            }
        }
        return result.pages.isEmpty ? nil:result
    }
}
