import Foundation
import zlib

// Conservative, lossless pass for simple PDF content streams. Never try to
// recover a PDF from delimiters inside binary data. Trust only a complete,
// single classic xref whose offsets, headers and lengths all agree. Other
// layouts (xref streams, incremental revisions, encryption) are left to PDFKit.
enum StreamPacking {
    private struct Entry {
        let number:Int
        let offset:Int
    }
    private struct Table {
        let start:Int
        let records:Int
        let end:Int
        let entries:[Entry]
    }
    private static let pattern = try! NSRegularExpression(pattern:
        #"^([0-9]+) 0 obj\s*<<\s*(/Filter\s*/FlateDecode\s*)?/Length\s+([0-9]+)\s*(/Filter\s*/FlateDecode\s*)?>>\s*stream\r?\n"#)

    private static func table(_ bytes:Data) throws -> Table? {
        guard bytes.count>80,bytes.count<10_000_000_000,bytes.starts(with:"%PDF-".utf8),
              !String(decoding:bytes.prefix(1024),as:UTF8.self).contains("/Linearized"),
              let marker = bytes.range(of:Data("startxref".utf8),options:.backwards,in:bytes.count-80..<bytes.count)
        else {return nil}
        let tail = String(decoding:bytes[marker.upperBound...],as:UTF8.self).split(whereSeparator:{$0.isWhitespace})
        guard tail.count == 2,tail[1]=="%%EOF",let start = Int(tail[0]), start>0,start<marker.lowerBound,
              let newline = bytes[start...].firstIndex(of:10),newline-start<=5,
              String(decoding:bytes[start..<newline],as:UTF8.self).trimmed=="xref",
              let headerEnd = bytes[(newline+1)...].firstIndex(of:10),headerEnd-newline<32 else {return nil}
        let header = String(decoding:bytes[(newline+1)..<headerEnd],as:UTF8.self).split(whereSeparator:{$0.isWhitespace})
        let records = headerEnd+1
        guard header.count==2,header[0]=="0",let total = Int(header[1]),total>1,
              total <= (marker.lowerBound-records)/20, total<=1_000_000 else {return nil}
        let end = records+20*total
        guard end<marker.lowerBound,marker.lowerBound-end<32768 else {return nil}
        let trailer = String(decoding:bytes[end..<marker.lowerBound],as:UTF8.self)
        guard trailer.hasPrefix("trailer"),trailer.contains("/Root"),
              !["/Prev","/XRefStm","/Encrypt","#"].contains(where:trailer.contains) else {return nil}
        var entries = [Entry]()
        entries.reserveCapacity(total-1)
        for i in 1..<total {
            if i%4096 == 0 {try Task.checkCancellation()}
            let q = records+20*i
            if bytes[q+17]==102 {continue}
            guard bytes[q+17]==110,bytes[q+19]==10,bytes[(q+11)..<(q+16)].allSatisfy({$0==48}) else {return nil}
            var offset = 0
            for digit in bytes[q..<(q+10)] {
                guard (48...57).contains(digit) else {return nil}
                offset = offset*10+Int(digit)-48
            }
            // Quartz reserves unused IDs with zero offsets. Keep those records unchanged.
            if offset==0 {continue}
            guard offset<start,bytes[offset...].starts(with:"\(i) 0 obj".utf8) else {return nil}
            entries.append(Entry(number:i,offset:offset))
        }
        return Table(start:start,records:records,end:end,entries:entries.sorted{$0.offset<$1.offset})
    }

    // Bound peak memory per stream. Very large or unsupported streams stay
    // byte-identical. Image resizing is handled separately by Quartz.
    private static func unpack(_ bytes:Data)->Data? {
        var capacity = max(16384,bytes.count*3)
        let limit = 16*1024*1024
        while capacity<=limit {
            var written = uLong(capacity),consumed = uLong(bytes.count)
            var output = Data(count:capacity)
            let status = output.withUnsafeMutableBytes { out in
                bytes.withUnsafeBytes { input in
                    uncompress2(out.bindMemory(to:UInt8.self).baseAddress,&written,input.bindMemory(to:UInt8.self).baseAddress,&consumed)
                }
            }
            if status == Z_OK, consumed == bytes.count {
                output.count = Int(written)
                return output
            }
            guard status == Z_BUF_ERROR, capacity<limit else {return nil}
            capacity = min(capacity*2,limit)
        }
        return nil
    }
    private static func repack(_ object:Data)->Data? {
        guard object.count>130,object.count<=5_000_000 else {return nil}
        let prefix = String(decoding:object.prefix(128),as:UTF8.self)
        guard prefix.contains("stream"), let match = pattern.firstMatch(in:prefix,range:NSRange(prefix.startIndex...,in:prefix)),
              let range = Range(match.range(at:3),in:prefix),let length = Int(prefix[range]),
              length>64,length<object.count, match.range(at:2).length == 0 || match.range(at:4).length == 0 else {return nil}
        let start = object.startIndex+match.range.length,end = start+length
        guard object.prefix(match.range.length).allSatisfy({$0<128}),end<=object.endIndex,object.endIndex-end<=40 else {return nil}
        let suffix = String(decoding:object[end...],as:UTF8.self).split(whereSeparator:{$0.isWhitespace})
        guard suffix == ["endstream","endobj"] else {return nil}
        let compressed = match.range(at:2).length>0 || match.range(at:4).length>0
        let bytes = object[start..<end]
        guard let plain = compressed ? unpack(bytes):bytes,!plain.isEmpty else {return nil}
        var count = uLong(length)
        var data = Data(count:length)
        let status = data.withUnsafeMutableBytes {out in
            plain.withUnsafeBytes {input in
                compress2(out.bindMemory(to:UInt8.self).baseAddress,&count,input.bindMemory(to:UInt8.self).baseAddress,uLong(plain.count),Z_BEST_COMPRESSION)
            }
        }
        guard status == Z_OK, count < length,let number = Range(match.range(at:1),in:prefix) else {return nil}
        var new = Data("\(prefix[number]) 0 obj\n<< /Length \(count) /Filter /FlateDecode >>\nstream\n".utf8)
        new.append(data.prefix(Int(count)))
        new.append(contentsOf:"\nendstream\nendobj\n".utf8)
        return new.count<object.count ? new:nil
    }

    static func write(from input:URL,to url:URL) throws -> Bool {
        let bytes = try Data(contentsOf:input,options:.mappedIfSafe)
        guard let t = try table(bytes),!t.entries.isEmpty else {return false}
        try Data().write(to:url,options:.withoutOverwriting)
        let out = try FileHandle(forWritingTo:url)
        var complete = false
        defer {if !complete {try? out.close();try? FileManager.default.removeItem(at:url)}}
        var kept = 0,shrinkage = 0
        var table = Data(bytes[t.start..<t.end])
        for (i,entry) in t.entries.enumerated() {
            if i%64 == 0 {try Task.checkCancellation()}
            let next = i+1<t.entries.count ? t.entries[i+1].offset:t.start
            guard next>entry.offset else {return false}
            let object = bytes[entry.offset..<next]
            if shrinkage != 0 {
                let offset = t.records-t.start+20*entry.number
                let digits = String(format:"%010lld",Int64(entry.offset-shrinkage))
                table.replaceSubrange(offset..<(offset+10),with:digits.utf8)
            }
            guard let packed = repack(object) else {continue}
            if kept<entry.offset {try out.write(contentsOf:bytes[kept..<entry.offset])}
            try out.write(contentsOf:packed)
            shrinkage += object.count-packed.count
            kept = next
        }
        guard shrinkage>0 else {return false}
        try out.write(contentsOf:bytes[kept..<t.start])
        try out.write(contentsOf:table)
        guard let marker = bytes.range(of:Data("startxref".utf8),options:.backwards,in:t.end..<bytes.count) else {return false}
        try out.write(contentsOf:bytes[t.end..<marker.lowerBound])
        try out.write(contentsOf:Data("startxref\n\(t.start-shrinkage)\n%%EOF\n".utf8))
        try out.close()
        complete = true
        return true
    }
}
