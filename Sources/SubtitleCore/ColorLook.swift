import Foundation

/// Looks generated in code (no bundled LUT files). Values are gamma-encoded Rec.709 / sRGB in 0…1.
public enum BuiltInLook: String, Codable, CaseIterable {
    case aiPolish, logRestore, tealOrange, warmFilm, coolBlue, vivid, fadedMatte, blackWhite
    public var title: String {
        switch self {
        case .aiPolish: return L("AI 视频润色")
        case .logRestore: return L("平淡/Log 素材还原（航拍）")
        case .tealOrange: return L("青橙电影")
        case .warmFilm: return L("暖调胶片")
        case .coolBlue: return L("清冷蓝调")
        case .vivid: return L("鲜艳")
        case .fadedMatte: return L("褪色哑光")
        case .blackWhite: return L("黑白")
        }
    }
    static func luma(_ c: SIMD3<Double>) -> Double { 0.2126*c.x+0.7152*c.y+0.0722*c.z }
    static func saturate(_ c: SIMD3<Double>,_ amount: Double) -> SIMD3<Double> { let l=luma(c); return SIMD3(repeating:l)+(c-SIMD3(repeating:l))*amount }
    /// Blend towards a smoothstep S-curve; negative amounts flatten.
    static func curve(_ x: Double,_ amount: Double) -> Double { let s=x*x*(3-2*x); return x+amount*(s-x) }
    static func curve(_ c: SIMD3<Double>,_ amount: Double) -> SIMD3<Double> { SIMD3(curve(c.x,amount),curve(c.y,amount),curve(c.z,amount)) }
    static func lift(_ c: SIMD3<Double>,black: Double,white: Double) -> SIMD3<Double> { SIMD3(repeating:black)+c*(white-black) }
    public func map(_ input: SIMD3<Double>) -> SIMD3<Double> {
        var c=input
        switch self {
        case .aiPolish:
            // Gentle contrast, a little warmth and softer highlights to reduce the plastic look.
            c=Self.curve(c,0.25); c=Self.saturate(c,1.08); c*=SIMD3(1.02,1.0,0.97)
            c=SIMD3(c.x>0.85 ? 0.85+(c.x-0.85)*0.7 : c.x,c.y>0.85 ? 0.85+(c.y-0.85)*0.7 : c.y,c.z>0.85 ? 0.85+(c.z-0.85)*0.7 : c.z)
        case .logRestore:
            // Generic contrast and saturation restore for flat profiles; not a camera-specific conversion.
            c=SIMD3(pow(max(0,c.x),1.15),pow(max(0,c.y),1.15),pow(max(0,c.z),1.15))
            c=Self.curve(c,0.75); c=Self.saturate(c,1.4)
        case .tealOrange:
            let l=Self.luma(c)
            c+=SIMD3(-0.06,0.01,0.07)*(1-l)+SIMD3(0.07,0.015,-0.06)*l
            c=Self.curve(c,0.3); c=Self.saturate(c,1.1)
        case .warmFilm:
            c*=SIMD3(1.05,1.0,0.9); c=Self.curve(c,0.3); c=Self.saturate(c,0.9); c=Self.lift(c,black:0.04,white:0.97)
        case .coolBlue:
            c*=SIMD3(0.93,1.0,1.07); c=Self.curve(c,0.2); c=Self.saturate(c,0.95)
        case .vivid:
            c=Self.curve(c,0.35); c=Self.saturate(c,1.35)
        case .fadedMatte:
            c=Self.curve(c,0.15); c=Self.saturate(c,0.8); c=Self.lift(c,black:0.09,white:0.92)
        case .blackWhite:
            c=SIMD3(repeating:Self.curve(Self.luma(c),0.3))
        }
        return SIMD3(min(1,max(0,c.x)),min(1,max(0,c.y)),min(1,max(0,c.z)))
    }
}

/// Per-clip colour look: a built-in look or a 3D/1D `.cube` file, mixed with the original at `intensity`.
/// Optional on `VideoClip`; older projects have no look.
public struct ColorLook: Codable, Equatable {
    public var builtIn: BuiltInLook?
    public var path: String?
    public var intensity: Double
    public init(builtIn: BuiltInLook, intensity: Double = 1) { self.builtIn=builtIn; path=nil; self.intensity=intensity }
    public init(path: String, intensity: Double = 1) { builtIn=nil; self.path=path; self.intensity=intensity }
    public var isValid: Bool {
        intensity.isFinite && (0...1).contains(intensity) && ((builtIn != nil) != (path.map { !$0.isEmpty } ?? false))
    }
    public var title: String { builtIn?.title ?? URL(fileURLWithPath:path ?? "").deletingPathExtension().lastPathComponent }
}

/// A colour cube in Core Image layout: RGBA floats, red changing fastest, then green, then blue
/// (the same order as rows in a `.cube` file).
public struct CubeLUT: Equatable {
    public let size: Int
    public let data: [Float]
    public init(size: Int, data: [Float]) { self.size=size; self.data=data }
    public static let maximumSize=64

    public static func bake(_ look: BuiltInLook, size: Int = 33) -> CubeLUT {
        var data=[Float](); data.reserveCapacity(size*size*size*4)
        let scale=Double(size-1)
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            let c=look.map(SIMD3(Double(r)/scale,Double(g)/scale,Double(b)/scale))
            data += [Float(c.x),Float(c.y),Float(c.z),1]
        } } }
        return CubeLUT(size:size,data:data)
    }

    /// Adobe/Resolve `.cube`: `LUT_3D_SIZE` (2…256) or `LUT_1D_SIZE`, optional `TITLE`, and a 0…1 domain.
    /// 1D tables are expanded to a 33³ cube; cubes above 64 are resampled to 33³ for Core Image.
    public static func parse(_ text: String) throws -> CubeLUT {
        var size3: Int?,size1: Int?,rows: [SIMD3<Double>]=[]
        func bad(_ detail: String) -> SubtitleError { SubtitleError.invalid(L("无法读取 LUT 文件：{0}",[detail])) }
        for raw in text.split(whereSeparator:\.isNewline) {
            let uncommented = raw.firstIndex(of:"#").map { raw[..<$0] } ?? raw
            let line = uncommented.drop(while:{ $0 == " " || $0 == "\t" })
            if line.isEmpty { continue }
            var trimmed = line
            while let last = trimmed.last, last == " " || last == "\t" { trimmed = trimmed.dropLast() }
            if trimmed.isEmpty { continue }
            // Fast path for the tens/hundreds of thousands of numeric RGB rows.
            if let first = trimmed.first, first.isNumber || first == "-" || first == "+" || first == "." {
                var p0: Substring?, p1: Substring?, p2: Substring?
                var extra = false
                var idx = trimmed.startIndex
                while idx < trimmed.endIndex {
                    while idx < trimmed.endIndex && (trimmed[idx] == " " || trimmed[idx] == "\t") { idx = trimmed.index(after: idx) }
                    if idx == trimmed.endIndex { break }
                    let start = idx
                    while idx < trimmed.endIndex && trimmed[idx] != " " && trimmed[idx] != "\t" { idx = trimmed.index(after: idx) }
                    let token = trimmed[start..<idx]
                    if p0 == nil { p0 = token }
                    else if p1 == nil { p1 = token }
                    else if p2 == nil { p2 = token }
                    else { extra = true; break }
                }
                guard !extra, let s0 = p0, let s1 = p1, let s2 = p2,
                      let v0 = Double(s0), let v1 = Double(s1), let v2 = Double(s2),
                      v0.isFinite, v1.isFinite, v2.isFinite, abs(v0)<1e6, abs(v1)<1e6, abs(v2)<1e6 else {
                    throw bad(L("无法识别的行：{0}",[String(trimmed.prefix(40))]))
                }
                rows.append(SIMD3(v0,v1,v2))
                continue
            }
            let parts=trimmed.split(whereSeparator:{ $0 == " " || $0 == "\t" })
            switch parts[0].uppercased() {
            case "TITLE","LUT_3D_INPUT_RANGE","LUT_1D_INPUT_RANGE": continue
            case "LUT_3D_SIZE":
                guard parts.count == 2,let n=Int(parts[1]),(2...256).contains(n) else { throw bad("LUT_3D_SIZE") }
                size3=n; rows.reserveCapacity(n*n*n)
            case "LUT_1D_SIZE":
                guard parts.count == 2,let n=Int(parts[1]),(2...65536).contains(n) else { throw bad("LUT_1D_SIZE") }
                size1=n; rows.reserveCapacity(n)
            case "DOMAIN_MIN","DOMAIN_MAX":
                let expected=parts[0].uppercased() == "DOMAIN_MIN" ? 0.0 : 1.0
                guard parts.count == 4,parts[1...].allSatisfy({ Double($0).map { abs($0-expected)<1e-6 } ?? false }) else { throw bad(L("仅支持 0–1 的 DOMAIN")) }
            default:
                throw bad(L("无法识别的行：{0}",[String(trimmed.prefix(40))]))
            }
        }
        if let n=size3 {
            guard size1 == nil,rows.count == n*n*n else { throw bad(L("数据行数应为 {0}",[String(n*n*n)])) }
            var data=[Float](); data.reserveCapacity(rows.count*4)
            for row in rows { data.append(Float(row.x)); data.append(Float(row.y)); data.append(Float(row.z)); data.append(1) }
            let lut=CubeLUT(size:n,data:data)
            return n>maximumSize ? lut.resampled(to:33) : lut
        }
        if let n=size1 {
            guard rows.count == n else { throw bad(L("数据行数应为 {0}",[String(n)])) }
            func lookup(_ x: Double,_ channel: KeyPath<SIMD3<Double>,Double>) -> Double {
                let p=x*Double(n-1),i=min(n-2,Int(p)),f=p-Double(i)
                return rows[i][keyPath:channel]*(1-f)+rows[i+1][keyPath:channel]*f
            }
            let size=33,scale=Double(size-1)
            let rTab=(0..<size).map { Float(lookup(Double($0)/scale,\.x)) }
            let gTab=(0..<size).map { Float(lookup(Double($0)/scale,\.y)) }
            let bTab=(0..<size).map { Float(lookup(Double($0)/scale,\.z)) }
            var data=[Float](); data.reserveCapacity(size*size*size*4)
            for b in 0..<size { let bv=bTab[b]; for g in 0..<size { let gv=gTab[g]; for r in 0..<size {
                data.append(rTab[r]); data.append(gv); data.append(bv); data.append(1)
            } } }
            return CubeLUT(size:size,data:data)
        }
        throw bad(L("缺少 LUT_3D_SIZE"))
    }

    /// Trilinear sample at normalized coordinates.
    public func sample(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let s=Double(size-1)
        func axis(_ v: Double) -> (Int,Int,Double) { let p=min(1,max(0,v))*s,i=min(size-2,Int(p)); return (i,i+1,p-Double(i)) }
        let (r0,r1,fr)=axis(c.x),(g0,g1,fg)=axis(c.y),(b0,b1,fb)=axis(c.z)
        func at(_ r: Int,_ g: Int,_ b: Int) -> SIMD3<Double> { let i=((b*size+g)*size+r)*4; return SIMD3(Double(data[i]),Double(data[i+1]),Double(data[i+2])) }
        func mix(_ a: SIMD3<Double>,_ b: SIMD3<Double>,_ t: Double) -> SIMD3<Double> { a+(b-a)*t }
        let c00=mix(at(r0,g0,b0),at(r1,g0,b0),fr),c10=mix(at(r0,g1,b0),at(r1,g1,b0),fr)
        let c01=mix(at(r0,g0,b1),at(r1,g0,b1),fr),c11=mix(at(r0,g1,b1),at(r1,g1,b1),fr)
        return mix(mix(c00,c10,fg),mix(c01,c11,fg),fb)
    }
    public func resampled(to n: Int) -> CubeLUT {
        let scale=Double(n-1); var data=[Float](); data.reserveCapacity(n*n*n*4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c=sample(SIMD3(Double(r)/scale,Double(g)/scale,Double(b)/scale)); data += [Float(c.x),Float(c.y),Float(c.z),1]
        } } }
        return CubeLUT(size:n,data:data)
    }
}
