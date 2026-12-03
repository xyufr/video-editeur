import Foundation

/// Where burned-in subtitles are read from: a rectangle normalized to the video picture (0…1, y downwards
/// from the top edge, like the image). The default is the bottom 20%. Stored in settings, not in the project.
public struct PictureRegion: Codable, Equatable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x=x; self.y=y; self.width=width; self.height=height }
    public static let `default`=PictureRegion(x:0,y:0.8,width:1,height:0.2)
    /// Smallest side kept when drawing: a click without dragging does not make an empty region.
    public static let minimumSide=0.03

    /// Inside the picture and at least `minimumSide` on each side.
    public var clamped: PictureRegion {
        func finite(_ v: Double,_ fallback: Double) -> Double { v.isFinite ? v : fallback }
        let w=min(1,max(Self.minimumSide,finite(width,1))), h=min(1,max(Self.minimumSide,finite(height,0.2)))
        return PictureRegion(x:min(1-w,max(0,finite(x,0))),y:min(1-h,max(0,finite(y,0.8))),width:w,height:h)
    }
    /// Region spanning two corners, in either order.
    public static func corners(_ x1: Double,_ y1: Double,_ x2: Double,_ y2: Double) -> PictureRegion {
        PictureRegion(x:min(x1,x2),y:min(y1,y2),width:abs(x2-x1),height:abs(y2-y1)).clamped
    }
    /// Wide regions may hold corner logos and timestamps, so their off-centre lines are ignored; a narrow
    /// region was drawn around the subtitles themselves and keeps everything in it.
    public var filtersEdges: Bool { width >= 0.6 }
    /// Height above the bottom of the picture (0…1) of a point `t` (0…1, downwards) inside the region.
    public func fromBottom(_ t: Double) -> Double { 1-(y+t*height) }
    public var key: String { [x,y,width,height].map { String(format:"%.3f",$0) }.joined(separator:",") }

    /// "x,y,w,h" or a preset band (bottom20, bottom30, bottom40, top20); used by the check commands.
    public static func parse(_ text: String) throws -> PictureRegion {
        switch text {
        case "bottom20": return .default
        case "bottom30": return PictureRegion(x:0,y:0.7,width:1,height:0.3)
        case "bottom40": return PictureRegion(x:0,y:0.6,width:1,height:0.4)
        case "top20": return PictureRegion(x:0,y:0,width:1,height:0.2)
        default:
            let parts=text.split(separator:",").compactMap { Double($0) }
            guard parts.count == 4 else { throw SubtitleError.invalid("region: x,y,w,h or bottom20|bottom30|bottom40|top20") }
            return PictureRegion(x:parts[0],y:parts[1],width:parts[2],height:parts[3]).clamped
        }
    }
}

/// One text line found by OCR, with its box normalized to the scanned region (0…1, y downwards).
public struct OCRLine: Equatable {
    public var text: String
    public var left, top, right, bottom: Double
    public init(text: String, left: Double, top: Double, right: Double, bottom: Double) { self.text=text; self.left=left; self.top=top; self.right=right; self.bottom=bottom }
}

/// Burned-in subtitles: the app samples the chosen region of the main track, on-device text recognition reads
/// each sample, and identical consecutive lines become timed cues in the video language. They then go through
/// the same translation as transcribed speech. Same rules as the Windows edition.
public enum ScreenSubtitles {
    /// Sampling step in timeline time; three samples a second keep cue boundaries within ~⅓ s.
    public static let interval: Int64=333
    /// Widest region image handed to OCR; a short region is enlarged (up to 3×) towards about 80 px high.
    public static let maxWidth=1600.0, minHeight=80.0

    /// Region image size: the region's pixels, at most 1600 px wide, short regions enlarged up to 3× towards
    /// 80 px high, even sides, keeping the region's proportions.
    public static func frameSize(videoWidth: Double, videoHeight: Double, region: PictureRegion) -> (width: Int, height: Int) {
        let w=max(2,videoWidth)*region.width, h=max(2,videoHeight)*region.height
        let scale=min(maxWidth/w,min(3,max(1,minHeight/h)))
        return (max(2,Int((w*scale).rounded()) & ~1),max(2,Int((h*scale).rounded()) & ~1))
    }

    /// How subtitle pixels are told apart from the picture before OCR (dark text on a light page).
    public enum Ink: Int, CaseIterable {
        /// White or yellow text: 255 − min(R, G). Plain gray misreads white text over yellow or cyan areas.
        case light
        /// Yellow text without an outline: 255 − 2·(min(R, G) − B). Keeps saturated yellow apart from beige,
        /// skin and warm backgrounds, which `light` turns into the same gray as the text.
        case yellow
    }

    /// Fills `gray` (one byte a pixel) from RGBA pixels (`stride` bytes a pixel, R first) for the given ink.
    public static func prepare(_ pixels: UnsafePointer<UInt8>, count: Int, stride: Int = 4, into gray: UnsafeMutablePointer<UInt8>, ink: Ink) {
        var p=0
        if ink == .yellow {
            for i in 0..<count {
                let r=Int(pixels[p]), g=Int(pixels[p+1]), b=Int(pixels[p+2]), light=r < g ? r : g
                let v=2*(light-b)
                gray[i]=UInt8(255-(v <= 0 ? 0 : (v >= 255 ? 255 : v)))
                p+=stride
            }
        } else {
            for i in 0..<count {
                let r=pixels[p], g=pixels[p+1]
                gray[i]=255 &- (r < g ? r : g)
                p+=stride
            }
        }
    }

    /// Reads each changed frame with both inks and keeps the more word-like reading. Once one ink has clearly won
    /// (≥ 85% of 20 readings) only that one runs; the other is tried again when it finds nothing.
    public final class InkChoice {
        private var wins=[0,0]
        public init() {}
        public var settled: Ink? {
            let total=wins[0]+wins[1]
            guard total >= 20 else { return nil }
            let best: Ink=wins[1] > wins[0] ? .yellow : .light
            return Double(wins[best.rawValue]) >= Double(total)*0.85 ? best : nil
        }
        public func read(_ language: Language,_ read: (Ink) -> (text: String, top: Double?)) -> (text: String, top: Double?) {
            if let settled {
                let only=read(settled)
                if !only.text.isEmpty { return only }
                let other=read(settled == .light ? .yellow : .light)
                return other.text.isEmpty ? only : other
            }
            let light=read(.light), yellow=read(.yellow)
            let a=score(light.text,language), b=score(yellow.text,language)
            let pick: Ink=a > b ? .light : b > a ? .yellow : (wins[1] > wins[0] ? .yellow : .light)
            if a != b { wins[pick.rawValue] += 1 }
            return pick == .light ? light : yellow
        }
    }

    static let trimmed=CharacterSet(charactersIn:".,!?;:«»…()-–—'’")
    /// How much a reading looks like real text: letters in word-like tokens, minus misreads such as a capital
    /// inside a word ("nrC'est"), digits or symbols inside words, and stray quotes or bullets.
    public static func score(_ text: String,_ language: Language) -> Double {
        var score=0.0
        for word in text.split(separator:" ") {
            let core=Array(String(word).trimmingCharacters(in:trimmed))
            if core.isEmpty { continue }
            if core.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) { score += Double(core.filter(\.isNumber).count); continue }
            // Letters broken off a word ("C ille", "to t"); only a few words are a single letter.
            if core.count == 1, language != .zh, !"aàyôoiAÀYÔOI".contains(core[0]) { score -= 2; continue }
            var bad=0
            for (i,c) in core.enumerated() {
                if c.isLetter {
                    if i > 0, c.isUppercase, core[i-1].isLowercase { bad += 1 }
                    else { score += language == .zh && (c.unicodeScalars.first?.value ?? 0) >= 0x3400 ? 2 : 1 }
                } else if c != "'" && c != "’" && c != "-" && !(language == .zh && c.isPunctuation) { bad += 1 }
            }
            score -= 3*Double(bad)
        }
        return score
    }

    static let punctuationWords: Set<String>=["!","?","?!","!?",":",";","-","–","—","…","...","«","»"]
    /// Single spaces; stand-alone symbols that OCR reads from outlines or noise (•, *, ", |) are dropped,
    /// sentence punctuation stays. Trailing stray quotes and bullets on a word are trimmed too.
    static func collapse(_ text: String) -> String {
        text.split(whereSeparator:{ $0.isWhitespace }).map(String.init).map { word -> String in
            guard word.contains(where:{ $0.isLetter || $0.isNumber }) else { return word }
            var w=word
            while let last=w.last, "\"•*|·_~^".contains(last) { w.removeLast() }
            return w
        }.filter { word in word.contains(where:{ $0.isLetter || $0.isNumber }) || punctuationWords.contains(word) }.joined(separator:" ")
    }

    /// Keeps subtitle-like lines: centred horizontally, mostly letters; joined top to bottom
    /// (no space for Chinese). `top` is the highest kept line's top edge within the region. Off-centre lines are
    /// dropped only when `edges` is set (wide regions); a region drawn around the subtitles keeps them.
    public static func clean(_ lines: [OCRLine],_ language: Language, edges: Bool = true) -> (text: String, top: Double?) {
        var kept: [OCRLine]=[]
        for line in lines {
            let text=collapse(line.text)
            let center=(line.left+line.right)/2
            if edges && (center < 0.15 || center > 0.85) { continue } // corner logos, channel names, timestamps
            let visible=text.filter { !$0.isWhitespace }.count, letters=text.filter(\.isLetter).count
            if letters < 2 || Double(letters) < Double(visible)*0.5 { continue }
            var l=line; l.text=text; kept.append(l)
        }
        guard !kept.isEmpty else { return ("",nil) }
        kept.sort { $0.top < $1.top }
        return (kept.map(\.text).joined(separator:language == .zh ? "" : " "),kept[0].top)
    }

    /// Consecutive samples with the same (or nearly the same) text become one cue; a single missed sample
    /// does not split it, one-sample flashes are dropped, and each cue shows its most frequent reading.
    public static func group(_ samples: [(time: Int64, text: String)], interval: Int64 = interval, language: Language, duration: Int64) -> [Cue] {
        struct Run {
            var start: Int64
            var last: Int64
            var texts: [String]
            var counts: [String: (count: Int, longest: String)]
            var bestKey: String
            var bestCount: Int
            var bestText: String
            init(time: Int64, text: String) {
                start=time; last=time; texts=[text]
                let k=ScreenSubtitles.key(text)
                counts=[k:(1,text)]; bestKey=k; bestCount=1; bestText=text
            }
            mutating func append(time: Int64, text: String) {
                last=time; texts.append(text)
                let k=ScreenSubtitles.key(text)
                var entry=counts[k] ?? (0,text)
                entry.count+=1
                if text.count > entry.longest.count { entry.longest=text }
                counts[k]=entry
                if entry.count > bestCount || (entry.count == bestCount && (k == bestKey || k.count > bestKey.count)) {
                    bestKey=k; bestCount=entry.count; bestText=entry.longest
                }
            }
            mutating func merge(_ other: Run) {
                last=other.last; texts+=other.texts
                for (k,v) in other.counts {
                    var entry=counts[k] ?? (0,v.longest)
                    entry.count+=v.count
                    if v.longest.count > entry.longest.count { entry.longest=v.longest }
                    counts[k]=entry
                    if entry.count > bestCount || (entry.count == bestCount && (k == bestKey || k.count > bestKey.count)) {
                        bestKey=k; bestCount=entry.count; bestText=entry.longest
                    }
                }
            }
        }
        var runs: [Run]=[], current: Run?, misses=0
        func close() { if let c=current { runs.append(c) }; current=nil; misses=0 }
        for (time,raw) in samples {
            let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if text.isEmpty {
                if current != nil { misses += 1; if misses > 1 { close() } }
                continue
            }
            if var c=current, time-c.last <= interval*2+interval/2, similar(c.bestText,text) {
                c.append(time:time,text:text); current=c; misses=0; continue
            }
            close(); current=Run(time:time,text:text)
        }
        close()
        // A flicker of other text between two readings of the same line joins them again.
        var merged: [Run]=[]
        for run in runs where run.texts.count > 1 || interval >= 500 {
            if let last=merged.last, run.start-last.last <= interval*3, similar(last.bestText,run.bestText) {
                merged[merged.count-1].merge(run)
            } else { merged.append(run) }
        }
        var cues: [Cue]=[]
        for (i,run) in merged.enumerated() {
            let start=max(0,run.start)
            var end=min(run.last+interval,duration)
            if i+1 < merged.count { end=min(end,merged[i+1].start) }
            if end-start < 300 { continue }
            cues.append(Cue(language:language,start:start,end:end,text:run.bestText))
        }
        return cues
    }

    /// The most frequent reading (by its letters), the longest among equally frequent ones.
    static func representative(_ texts: [String]) -> String {
        let groups=Dictionary(grouping:texts,by:key)
        let best=groups.max { a,b in a.value.count != b.value.count ? a.value.count < b.value.count : a.key.count < b.key.count }!
        return best.value.max { $0.count < $1.count }!
    }
    static func key(_ text: String) -> String {
        String(text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && !CharacterSet.nonBaseCharacters.contains($0) }.map(Character.init))
    }
    /// Same line read twice: edit distance within a quarter of the length, or one reading containing a large part of the other.
    public static func similar(_ a: String,_ b: String) -> Bool {
        let x=key(a), y=key(b)
        if x.isEmpty || y.isEmpty { return x == y }
        if x == y { return true }
        let (shorter,longer)=x.count <= y.count ? (x,y) : (y,x)
        if longer.contains(shorter), Double(shorter.count) >= Double(longer.count)*0.6 { return true }
        return Double(distance(Array(x),Array(y))) <= Double(max(x.count,y.count))/4
    }
    static func distance(_ a: [Character],_ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var row=Array(0...b.count)
        for i in 1...a.count {
            var diagonal=row[0]; row[0]=i
            for j in 1...b.count {
                let above=row[j]
                row[j]=min(row[j]+1,row[j-1]+1,diagonal+(a[i-1] == b[j-1] ? 0 : 1))
                diagonal=above
            }
        }
        return row[b.count]
    }

    /// The higher readings (90th percentile) of the text's top edge (above the picture bottom) cover two-line
    /// subtitles; a stray high line cannot move it.
    public static func textTop(_ tops: [Double]) -> Double? {
        guard !tops.isEmpty else { return nil }
        let sorted=tops.sorted()
        return sorted[min(sorted.count-1,Int(Double(sorted.count)*0.9))]
    }
    /// Translation position just above the burned-in text: style y is the box centre, measured upwards, so half
    /// a line (~3% of the height) plus a small gap clears the text's top edge.
    public static func translationY(textTop: Double) -> Double { min(0.92,max(0.05,textTop+0.06)) }

    /// Prompt note for translating OCR output.
    public static let translationNote="The source text was read from the picture by OCR: read it as the intended words, silently correcting misread letters (i for j, 0 for O, stray quotes or symbols), and use neighbouring items for context."

    /// Languages and area of a `recognize_screen_subtitles` call; `saved` is the area last framed in Generate Subtitles.
    public static func request(_ args: [String: Any], saved: PictureRegion?) throws -> (languages: GenerationLanguages, region: PictureRegion) {
        let source=(args["source_language"] as? String) ?? "fr", target=(args["target_language"] as? String) ?? "zh"
        guard ["fr","en"].contains(source), let from=Language(rawValue:source) else { throw SubtitleError.invalid(L("参数无效：{0}",["source_language"])) }
        guard let to=Language(rawValue:target) else { throw SubtitleError.invalid(L("参数无效：{0}",["target_language"])) }
        var region=saved ?? .default
        if let r=args["region"] as? [String: Any] {
            func part(_ key: String) throws -> Double {
                guard let v=(r[key] as? NSNumber)?.doubleValue, v >= 0, v <= 1 else { throw SubtitleError.invalid(L("参数无效：{0}",["region."+key])) }
                return v
            }
            region=PictureRegion(x:try part("x"),y:try part("y"),width:try part("width"),height:try part("height"))
            guard region.width >= PictureRegion.minimumSide, region.height >= PictureRegion.minimumSide else { throw SubtitleError.invalid(L("参数无效：{0}",["region"])) }
            region=region.clamped
        } else if let other=args["region"], !(other is NSNull) { throw SubtitleError.invalid(L("参数无效：{0}",["region"])) }
        return (GenerationLanguages(source:from,target:to),region)
    }
}

public extension Project {
    /// After on-screen subtitles were recognised and translated: the original is already in the picture, so its
    /// row is hidden, and a translation language that had no subtitles before is placed just above the text.
    mutating func placeScreenTranslation(_ languages: GenerationLanguages, textTop: Double?, hadTarget: Bool) {
        guard languages.source != languages.target else { return }
        setVisible(false,for:languages.source)
        guard !hadTarget, let textTop else { return }
        var style=style(for:Cue(language:languages.target,start:0,end:1,text:""))
        style.y=ScreenSubtitles.translationY(textTop:textTop)
        applyStyle(style,to:languages.target)
    }
}
