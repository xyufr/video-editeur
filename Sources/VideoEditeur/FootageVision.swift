import AppKit
import AVFoundation
import CryptoKit
import NaturalLanguage
import SubtitleCore
import Vision

/// On-device frame analysis (Apple Vision) for footage search: classification labels, on-screen text and
/// face count about once per second of each source file. Results are cached per file in
/// `~/Library/Application Support/VideoEditeur/Vision/` and reused until the file changes.
final class FootageIndexer {
    static let shared=FootageIndexer()
    struct Progress { let path: String; let done: Int; let total: Int; let filesLeft: Int }

    private let queue=DispatchQueue(label:"footage.vision",qos:.utility)
    private let lock=NSLock()
    private var indexes: [String:FootageIndex]=[:]
    private var pending: [String]=[]
    private var running=false
    private var generation=0
    /// Called on the main thread while analysing (partial results are readable through `snapshot`) and when done (nil).
    var onProgress: ((Progress?)->Void)?

    /// Checks write their cache to a temporary folder instead of the real support folder.
    static var folderOverride: URL?
    static var folder: URL { folderOverride ?? supportDirectory.appendingPathComponent("Vision",isDirectory:true) }
    static let knownLabels: Set<String>={
        Set(((try? VNClassifyImageRequest().supportedIdentifiers()) ?? []))
    }()
    private static let knownLabelIndex: [String:[String]]={
        FootageLexicon.identifierIndex(for:knownLabels)
    }()
    private static let graySpace=CGColorSpaceCreateDeviceGray()
    private static let zhEmbedding: NLEmbedding?=NLEmbedding.wordEmbedding(for:.simplifiedChinese)
    private static let enEmbedding: NLEmbedding?=NLEmbedding.wordEmbedding(for:.english)
    private static let frEmbedding: NLEmbedding?=NLEmbedding.wordEmbedding(for:.french)

    func snapshot() -> [String:FootageIndex] { lock.lock(); defer { lock.unlock() }; return indexes }
    func isAnalyzing() -> Bool { lock.lock(); defer { lock.unlock() }; return running || !pending.isEmpty }

    private static func fileInfo(_ path: String) -> (Int64,Double)? {
        guard let a=try? FileManager.default.attributesOfItem(atPath:path),let size=(a[.size] as? NSNumber)?.int64Value,let date=a[.modificationDate] as? Date else { return nil }
        return (size,date.timeIntervalSince1970)
    }
    private static func cacheURL(_ path: String) -> URL {
        let digest=SHA256.hash(data:Data(path.utf8)).map { String(format:"%02x",$0) }.joined()
        return folder.appendingPathComponent(String(digest.prefix(32))+".json")
    }
    /// A complete cached analysis that still matches the file, if any.
    static func cached(_ path: String) -> FootageIndex? {
        guard let (size,modified)=fileInfo(path),let data=try? Data(contentsOf:cacheURL(path)),
              let index=try? JSONDecoder().decode(FootageIndex.self,from:data),
              index.version == FootageIndex.currentVersion,index.path == path,index.fileSize == size,abs(index.modified-modified)<1 else { return nil }
        return index
    }

    /// Loads cached analyses and queues the other files (all if `force`). Returns how many files need analysis.
    @discardableResult func prepare(paths: [String],force: Bool=false) -> Int {
        var queued=0
        lock.lock()
        for path in Set(paths).sorted() {
            if force { indexes[path]=nil; try? FileManager.default.removeItem(at:Self.cacheURL(path)) }
            if indexes[path] != nil { continue }
            if !force,let index=Self.cached(path) { indexes[path]=index; continue }
            if !pending.contains(path) { pending.append(path) }; queued+=1
        }
        let start = !running && !pending.isEmpty
        if start { running=true }
        let token=generation
        lock.unlock()
        if start { queue.async { [weak self] in self?.drain(token) } }
        return queued
    }
    /// Stops analysis (results so far are dropped unless complete) and forgets the in-memory indexes.
    func reset() {
        lock.lock(); generation+=1; pending.removeAll(); indexes.removeAll(); running=false; lock.unlock()
    }

    private func drain(_ token: Int) {
        while true {
            lock.lock()
            guard generation == token,!pending.isEmpty else { if generation == token { running=false }; lock.unlock(); break }
            let path=pending.removeFirst(); let left=pending.count
            lock.unlock()
            let finished=analyze(path,token:token,filesLeft:left)
            lock.lock()
            if generation == token,let finished { indexes[path]=finished }
            lock.unlock()
            if let finished,generation == token {
                try? FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true)
                if let data=try? JSONEncoder().encode(finished) { try? data.write(to:Self.cacheURL(path),options:.atomic) }
            }
        }
        DispatchQueue.main.async { [weak self] in self?.onProgress?(nil) }
    }

    private func analyze(_ path: String,token: Int,filesLeft: Int) -> FootageIndex? {
        guard let (size,modified)=Self.fileInfo(path) else { return nil }
        let asset=AVURLAsset(url:URL(fileURLWithPath:path))
        guard asset.tracks(withMediaType:.video).first != nil else { return nil }
        let duration=Int64((CMTimeGetSeconds(asset.duration)*1000).rounded())
        guard duration>0 else { return nil }
        let interval=FootageIndex.interval(for:duration)
        var index=FootageIndex(path:path,fileSize:size,modified:modified,sourceDuration:duration,interval:interval)
        let generator=AVAssetImageGenerator(asset:asset); generator.appliesPreferredTrackTransform=true
        generator.maximumSize=CGSize(width:720,height:720)
        let tolerance=CMTime(value:min(interval/4,150),timescale:1000)
        generator.requestedTimeToleranceBefore=tolerance; generator.requestedTimeToleranceAfter=tolerance
        let times=Array(stride(from:interval/2,to:duration,by:Int(interval)))
        for (i,t) in times.enumerated() {
            lock.lock(); let current=generation == token; lock.unlock()
            guard current else { return nil }
            autoreleasepool {
                guard let image=try? generator.copyCGImage(at:CMTime(value:t,timescale:1000),actualTime:nil) else { return }
                index.samples.append(Self.describe(image,at:t))
            }
            if i%5 == 0 || i == times.count-1 {
                lock.lock(); if generation == token { indexes[path]=index }; lock.unlock()
                let progress=Progress(path:path,done:i+1,total:times.count,filesLeft:filesLeft)
                DispatchQueue.main.async { [weak self] in self?.onProgress?(progress) }
            }
        }
        return index
    }

    /// Classification labels (confidence ≥ 0.15, at most 15), text lines and faces in one frame.
    static func describe(_ image: CGImage,at time: Int64) -> FootageSample {
        var sample=FootageSample(time:time)
        let classify=VNClassifyImageRequest()
        let text=VNRecognizeTextRequest(); text.recognitionLevel = .accurate; text.usesLanguageCorrection=false
        text.recognitionLanguages=["zh-Hans","fr-FR","en-US"]; text.minimumTextHeight=0.03
        let faces=VNDetectFaceRectanglesRequest()
        let saliency=VNGenerateObjectnessBasedSaliencyImageRequest()
        var requests: [VNRequest]=[classify,text,faces,saliency]
        var aestheticsRequest: AnyObject?
        if #available(macOS 15.0, *) {
            let req=VNCalculateImageAestheticsScoresRequest()
            aestheticsRequest=req
            requests.append(req)
        }
        let handler=VNImageRequestHandler(cgImage:image,options:[:])
        try? handler.perform(requests)
        if let box=(saliency.results?.first?.salientObjects ?? []).max(by:{ $0.confidence*Float($0.boundingBox.width*$0.boundingBox.height) < $1.confidence*Float($1.boundingBox.width*$1.boundingBox.height) })?.boundingBox {
            sample.subject=[Float(box.minX),Float(box.minY),Float(box.width),Float(box.height)]
        }
        sample.sharpness=sharpness(image)
        if #available(macOS 15.0, *),let req=aestheticsRequest as? VNCalculateImageAestheticsScoresRequest,let result=req.results?.first {
            // Utility pictures (screenshots, documents) are not "beautiful shots".
            sample.aesthetics=result.isUtility ? 0.2 : Float(min(1,max(0,(result.overallScore+1)/2)))
        }
        for o in (classify.results ?? []).filter({ $0.confidence>=0.15 }).sorted(by:{ $0.confidence>$1.confidence }).prefix(15) { sample.labels[o.identifier]=o.confidence }
        sample.text=(text.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence>=0.4 && $0.string.count>=2 }.map(\.string)
        sample.faces=faces.results?.count ?? 0
        return sample
    }

    /// Focus from the variance of the Laplacian on a 320 px grey copy, mapped from roughly 10 (blurred) … 2000 (crisp) to 0…1.
    static func sharpness(_ image: CGImage) -> Float {
        let width=320,height=max(2,Int(Double(image.height)*320/Double(max(1,image.width))))
        var pixels=[UInt8](repeating:0,count:width*height)
        let drawn=pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context=CGContext(data:buffer.baseAddress,width:width,height:height,bitsPerComponent:8,bytesPerRow:width,space:graySpace,bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium; context.draw(image,in:CGRect(x:0,y:0,width:width,height:height)); return true
        }
        guard drawn,height>2 else { return 0.5 }
        var sum: Int64=0, squares: Int64=0
        let count=(height-2)*(width-2)
        pixels.withUnsafeBufferPointer { buf in
            guard let p=buf.baseAddress else { return }
            for y in 1..<(height-1) {
                let row=y*width
                for x in 1..<(width-1) {
                    let i=row+x
                    let v=4*Int(p[i])-Int(p[i-1])-Int(p[i+1])-Int(p[i-width])-Int(p[i+width])
                    sum+=Int64(v); squares+=Int64(v*v)
                }
            }
        }
        let n=Double(count)
        let mean=Double(sum)/n
        let variance=Double(squares)/n-mean*mean
        return Float(min(1,max(0,(log10(max(0,variance)+1)-1)/2.3)))
    }
    @available(macOS 15.0, *)
    static func aestheticsScore(_ image: CGImage) -> Float? {
        let request=VNCalculateImageAestheticsScoresRequest()
        try? VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        guard let result=request.results?.first else { return nil }
        // Utility pictures (screenshots, documents) are not "beautiful shots".
        return result.isUtility ? 0.2 : Float(min(1,max(0,(result.overallScore+1)/2)))
    }

    /// Adds labels close in meaning to words the lexicon did not know: English words via the English word
    /// embedding straight to Vision labels; Chinese and French words via their own embedding to lexicon words.
    static func expand(_ query: inout FootageQuery) {
        let lexicon=FootageLexicon.entries
        var words=query.unmatched
        if query.text.unicodeScalars.contains(where:{ (0x3400...0x9FFF).contains($0.value) }) {
            let tokenizer=NLTokenizer(unit:.word); tokenizer.setLanguage(.simplifiedChinese); tokenizer.string=query.text
            words+=tokenizer.tokens(for:query.text.startIndex..<query.text.endIndex).map { String(query.text[$0]) }.filter { lexicon[$0] == nil && $0.count>=1 }
        }
        for word in Set(words) {
            let isChinese=word.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
            if isChinese {
                guard let e=zhEmbedding else { continue }
                for (neighbor,distance) in e.neighbors(for:word,maximumCount:25) where distance<0.95 {
                    for id in lexicon[neighbor] ?? [] { query.add(id,weight:max(0.4,1.2-Double(distance))) }
                }
                continue
            }
            if let e=enEmbedding {
                for (neighbor,distance) in e.neighbors(for:word,maximumCount:25) where distance<0.95 {
                    for id in FootageLexicon.identifiers(matching:neighbor,in:knownLabelIndex,known:knownLabels) { query.add(id,weight:max(0.4,1.2-Double(distance))) }
                }
            }
            if let e=frEmbedding {
                for (neighbor,distance) in e.neighbors(for:word,maximumCount:25) where distance<0.95 {
                    for id in lexicon[neighbor.folded] ?? [] { query.add(id,weight:max(0.4,1.2-Double(distance))) }
                }
            }
        }
    }
    static func query(_ text: String) -> FootageQuery {
        var q=FootageQuery(text,knownLabels:knownLabels); expand(&q); return q
    }
}
