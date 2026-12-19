import AppKit
import AVFoundation
import CoreText
import VideoToolbox
import SubtitleCore

extension RGBA {
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    init(_ color: NSColor) { let c = color.usingColorSpace(.sRGB) ?? .white; self.init(c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent) }
}
/// Both preview and export draw in bottom-left video coordinates with this renderer.
enum SubtitleRenderer {
    private static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let cacheLock = NSLock()
    private struct FaceKey: Hashable {
        let font: String
        let sizeBits: UInt64
        let bold: Bool
        let italic: Bool
        let coverageText: String
    }
    private struct BoxKey: Hashable {
        let text: String
        let style: SubtitleStyle
        let widthBits: UInt64
        let heightBits: UInt64
    }
    private struct CachedBox {
        let attributed: NSAttributedString
        let anchor: CGRect
        let pad: CGFloat
        var backgroundOffsetRect: CGRect?
        var textLines: [CGRect]?
    }
    private static var faceCache: [FaceKey: (NSFont, Bool, Bool)] = [:]
    private static var boxCache: [BoxKey: CachedBox] = [:]

    static func box(cue: Cue, project: Project, size: CGSize) -> (NSAttributedString, CGRect, CGFloat) {
        box(cue: cue, style: project.style(for: cue), size: size)
    }
    private static func cachedBox(text rawText: String, style s: SubtitleStyle, size: CGSize) -> (BoxKey, CachedBox) {
        let key = BoxKey(text: rawText, style: s, widthBits: Double(size.width).bitPattern, heightBits: Double(size.height).bitPattern)
        cacheLock.lock()
        if let hit = boxCache[key] {
            cacheLock.unlock()
            return (key, hit)
        }
        cacheLock.unlock()

        let scale = size.height / 1080
        let (font, syntheticBold, oblique) = face(style: s, size: s.size*scale, text: rawText)
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = s.textAlignment == .left ? .left : (s.textAlignment == .right ? .right : .center); paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key:Any] = [.font:font,.foregroundColor:s.color.ns,.paragraphStyle:paragraph,
            .strokeColor:s.outline.ns,.strokeWidth: -s.outlineWidth / max(s.size,1) * 100]
        if s.enhancesReadability {
            let light=(0.2126*s.color.r+0.7152*s.color.g+0.0722*s.color.b)>0.5
            let contrast: NSColor=light ? .black : .white
            attributes[.strokeColor]=contrast
            attributes[.strokeWidth] = -max(3,s.outlineWidth) / max(s.size,1) * 100
            let shadow=NSShadow(); shadow.shadowColor=contrast.withAlphaComponent(0.85)
            shadow.shadowBlurRadius=4*scale; shadow.shadowOffset=NSSize(width:0,height:-2*scale)
            attributes[.shadow]=shadow
        }
        if oblique { attributes[.obliqueness]=0.2 }
        // A discretionary ligature such as "fi" must not reveal two letters at once.
        if s.effect == .typewriter { attributes[.ligature]=0 }
        if syntheticBold {
            // No bold face: widen the outline by the extra weight; `draw` paints the thickened fill over it.
            let outline=attributes[.strokeWidth] as? Double ?? 0
            attributes[.strokeWidth]=outline - Self.syntheticBoldWidth
            if outline == 0 { attributes[.strokeColor]=s.color.ns }
            attributes[Self.syntheticBoldKey]=true
            attributes[.kern]=font.pointSize*0.02
        }
        let text=NSAttributedString(string:rawText,attributes:attributes)
        let pad = 10*scale, maxWidth = max(1,size.width*(s.width ?? 0.90) - pad*2)
        let bounds = text.boundingRect(with: CGSize(width: maxWidth, height: size.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let w = s.width.map { size.width*$0 } ?? min(size.width, ceil(bounds.width)+pad*2), h = min(size.height, ceil(bounds.height)+pad*1.2)
        let anchor = VideoGeometry.anchoredBox(size: CGSize(width:w,height:h), video:size, x:s.x, y:s.y)
        let entry = CachedBox(attributed: text, anchor: anchor, pad: pad, backgroundOffsetRect: nil, textLines: nil)
        cacheLock.lock()
        if boxCache.count >= 256 { boxCache.removeAll(keepingCapacity: true) }
        boxCache[key] = entry
        cacheLock.unlock()
        return (key, entry)
    }
    static func box(cue: Cue, style s: SubtitleStyle, size: CGSize) -> (NSAttributedString, CGRect, CGFloat) {
        let (_, entry) = cachedBox(text: cue.text, style: s, size: size)
        return (entry.attributed, entry.anchor, entry.pad)
    }
    /// Stroke width (percent of the font size) that thickens glyphs of fonts without a bold face.
    static let syntheticBoldWidth=3.0
    static let syntheticBoldKey=NSAttributedString.Key("VideoEditeurSyntheticBold")
    /// The style's font with bold/italic; flags say when the font has no such face and drawing must fake it.
    static func face(style s: SubtitleStyle, size: CGFloat, text: String = "") -> (NSFont, syntheticBold: Bool, oblique: Bool) {
        let key = FaceKey(font: s.font, sizeBits: Double(size).bitPattern, bold: s.isBold, italic: s.isItalic, coverageText: s.isItalic ? text : "")
        cacheLock.lock()
        if let hit = faceCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        var font = NSFont(name: s.font, size: size) ?? NSFont.systemFont(ofSize: size, weight: .semibold)
        let manager=NSFontManager.shared
        var syntheticBold=false, oblique=false
        if s.isBold && !manager.traits(of:font).contains(.boldFontMask) {
            let bold=manager.convert(font,toHaveTrait:.boldFontMask)
            if manager.traits(of:bold).contains(.boldFontMask) { font=bold } else { syntheticBold=true }
        }
        if s.isItalic && !manager.traits(of:font).contains(.italicFontMask) {
            let italic=manager.convert(font,toHaveTrait:.italicFontMask)
            // Glyphs the italic face lacks (Chinese in Arial) fall back upright, so slant everything instead.
            if manager.traits(of:italic).contains(.italicFontMask) && covers(italic,text) { font=italic } else { oblique=true }
        }
        let result = (font, syntheticBold, oblique)
        cacheLock.lock()
        if faceCache.count >= 256 { faceCache.removeAll(keepingCapacity: true) }
        faceCache[key] = result
        cacheLock.unlock()
        return result
    }
    static func covers(_ font: NSFont, _ text: String) -> Bool {
        let characters=Array(text.filter { !$0.isWhitespace }.utf16)
        guard !characters.isEmpty else { return true }
        var glyphs=[CGGlyph](repeating:0,count:characters.count)
        return CTFontGetGlyphsForCharacters(font as CTFont,characters,&glyphs,characters.count)
    }
    static func isSyntheticBold(_ text: NSAttributedString) -> Bool {
        text.length > 0 && text.attribute(syntheticBoldKey,at:0,effectiveRange:nil) != nil
    }
    /// A copy of the text in one colour for an effect layer; a negative width fills and strokes.
    static func layer(_ text: NSAttributedString, fill: NSColor, stroke: NSColor, width: Double, shadow: NSShadow? = nil) -> NSAttributedString {
        let copy=NSMutableAttributedString(attributedString:text)
        let range=NSRange(location:0,length:copy.length)
        copy.removeAttribute(.shadow,range:range)
        copy.addAttributes([.foregroundColor:fill,.strokeColor:stroke,.strokeWidth:width],range:range)
        if let shadow { copy.addAttribute(.shadow,value:shadow,range:range) }
        return copy
    }
    private static func textStorage(_ text: NSAttributedString, width: CGFloat) -> NSTextStorage {
        let storage=NSTextStorage(attributedString:text), layout=NSLayoutManager()
        // Fallback fonts can round line heights differently from boundingRect. A fixed
        // container height can discard the last visible line of mixed-script text.
        let container=NSTextContainer(size:CGSize(width:width,height:CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding=0
        layout.addTextContainer(container); storage.addLayoutManager(layout)
        return storage
    }
    /// TextKit reports line fragments from the top. Convert each occupied line to video
    /// coordinates so the effect follows alignment and wrapping, even in a wide text box.
    static func lines(_ text: NSAttributedString, in rect: CGRect) -> [CGRect] {
        let storage=textStorage(text,width:rect.width)
        // The layout manager does not retain its text storage.
        defer { withExtendedLifetime(storage) {} }
        guard let layout=storage.layoutManagers.first,let container=layout.textContainers.first else { return [] }
        var result: [CGRect]=[]
        layout.enumerateLineFragments(forGlyphRange:layout.glyphRange(for:container)) { _,used,_,_,_ in
            guard used.minY<rect.height,used.width>0,used.height>0 else { return }
            result.append(CGRect(x:rect.minX+used.minX,y:rect.maxY-used.maxY,width:used.width,height:used.height))
        }
        return result
    }

    /// Lay out the complete cue, then draw only the revealed glyphs. This keeps
    /// centered and wrapped lines still and hides even full-color emoji and shadows.
    static func drawTypewriter(_ text: NSAttributedString, prefix: Substring, in rect: CGRect,
                               style: SubtitleStyle, fontSize: CGFloat, context: CGContext) {
        let storage=textStorage(text,width:rect.width)
        defer { withExtendedLifetime(storage) {} }
        guard let layout=storage.layoutManagers.first,let container=layout.textContainers.first else { return }
        layout.ensureLayout(for:container)
        let characters=NSRange(location:0,length:prefix.utf16.count)
        let glyphs=layout.glyphRange(forCharacterRange:characters,actualCharacterRange:nil)
        guard glyphs.length>0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.translateBy(x:rect.minX,y:rect.maxY)
        context.scaleBy(x:1,y:-1)
        NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:true)
        let margin=fontSize*0.2
        context.clip(to:CGRect(origin:.zero,size:rect.size).insetBy(dx:-margin,dy:-margin))
        layout.drawGlyphs(forGlyphRange:glyphs,at:.zero)
        if style.enhancesReadability || isSyntheticBold(text) {
            let width=isSyntheticBold(text) ? -syntheticBoldWidth : 0
            storage.setAttributedString(layer(text,fill:style.color.ns,stroke:style.color.ns,width:width))
            layout.drawGlyphs(forGlyphRange:glyphs,at:.zero)
        }
        if style.showsTypewriterCursor && characters.length < text.length {
            let last=NSMaxRange(glyphs)-1
            let line=layout.lineFragmentUsedRect(forGlyphAt:last,effectiveRange:nil)
            let bounds=layout.boundingRect(forGlyphRange:NSRange(location:last,length:1),in:container)
            let width=max(1,fontSize*0.08)
            let x=min(rect.width,bounds.maxX+width*0.5)
            context.setFillColor(style.effectTint.ns.cgColor)
            context.fill(CGRect(x:x,y:line.midY-fontSize*0.45,width:width,height:fontSize*0.9))
        }
    }
    /// Cue-relative timing makes a seek, a cover frame and a sequential export agree.
    static func phase(_ effect: SubtitleEffect?, cue: Cue, at ms: Int64) -> CGFloat {
        guard effect?.isAnimated == true else { return 0 }
        let elapsed=CGFloat(max(0,ms-cue.start)), duration=CGFloat(max(1,cue.end-cue.start))
        switch effect {
        case .bounce: return min(1,elapsed/min(620,duration*0.8))
        case .karaoke: return min(1,elapsed/(duration*0.95))
        default:
            let period=min(duration,1800)
            return elapsed.truncatingRemainder(dividingBy:period)/period
        }
    }

    /// Effect layers drawn under the text (glow, extrusion, shadow, outer outline).
    static func drawEffectBehind(_ effect: SubtitleEffect, text: NSAttributedString, in rect: CGRect, style: SubtitleStyle, fontSize: CGFloat, phase: CGFloat, precomputedLines: [CGRect]? = nil) {
        let tint=style.effectTint.ns
        guard text.length > 0 else { return }
        let outline=abs(text.attribute(.strokeWidth,at:0,effectiveRange:nil) as? Double ?? 0)
        let options: NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        switch effect {
        case .gradient, .chrome, .duotone, .rainbow, .sheen, .karaoke, .typewriter: return
        case .bounce:
            let d=fontSize*0.07
            layer(text,fill:tint,stroke:tint,width:-(outline+9)).draw(with:rect.offsetBy(dx:d,dy:-d),options:options)
        case .chromatic:
            let shift=fontSize*0.075
            let cyan=RGBA(0.03,0.87,1,style.effectTint.a).ns
            layer(text,fill:cyan,stroke:cyan,width:-(outline+1)).draw(with:rect.offsetBy(dx:-shift,dy:shift*0.25),options:options)
            layer(text,fill:tint,stroke:tint,width:-(outline+1)).draw(with:rect.offsetBy(dx:shift,dy:-shift*0.25),options:options)
        case .sticker:
            let edge=NSColor.white.withAlphaComponent(style.effectTint.a)
            let d=fontSize*0.065
            layer(text,fill:tint,stroke:tint,width:-(outline+20)).draw(with:rect.offsetBy(dx:d,dy:-d),options:options)
            layer(text,fill:edge,stroke:edge,width:-(outline+14)).draw(with:rect,options:options)
        case .echo, .floatTrail:
            for i in [3,2,1] {
                let d=fontSize*0.085*CGFloat(i)
                let ink=tint.withAlphaComponent(tint.alphaComponent*[1.0,0.60,0.30][i-1])
                let angle=phase*2*CGFloat.pi
                let dx=effect == .floatTrail ? -d*sin(angle) : -d
                let dy=effect == .floatTrail ? -d*(0.6+0.45*cos(angle)) : -d*0.6
                layer(text,fill:ink,stroke:ink,width:-max(1,outline)).draw(with:rect.offsetBy(dx:dx,dy:dy),options:options)
            }
        case .marker:
            tint.setFill()
            for line in precomputedLines ?? lines(text,in:rect) {
                let d=fontSize*0.08, y=line.minY+line.height*0.12
                let band=NSBezierPath()
                band.move(to:CGPoint(x:line.minX-d,y:y))
                band.line(to:CGPoint(x:line.maxX,y:y+d*0.25))
                band.line(to:CGPoint(x:line.maxX+d,y:y+line.height*0.4))
                band.line(to:CGPoint(x:line.minX,y:y+line.height*0.36))
                band.close(); band.fill()
            }
        case .neon, .pulse:
            let strength=effect == .pulse ? 0.18+0.82*pow(sin(.pi*phase),2) : 1
            let glow=NSShadow(); glow.shadowColor=tint; glow.shadowOffset = .zero; glow.shadowBlurRadius=fontSize*0.3*strength
            let halo=layer(text,fill:tint,stroke:tint,width:-(outline+5*strength),shadow:glow)
            halo.draw(with:rect,options:options); halo.draw(with:rect,options:options)
        case .extrude:
            let depth=fontSize*0.1, steps=min(12,max(3,Int(depth.rounded())))
            let side=layer(text,fill:tint,stroke:tint,width:-max(outline,1))
            for step in stride(from:steps,through:1,by:-1) {
                let d=depth*CGFloat(step)/CGFloat(steps)
                side.draw(with:rect.offsetBy(dx:d,dy:-d),options:options)
            }
        case .doubleOutline:
            layer(text,fill:tint,stroke:tint,width:-(outline+14)).draw(with:rect,options:options)
        case .hardShadow:
            let d=fontSize*0.09
            layer(text,fill:tint,stroke:tint,width:-max(outline,1)).draw(with:rect.offsetBy(dx:d,dy:-d),options:options)
        }
    }
    /// Composite a gradient through the glyph alpha, leaving the outline and background intact.
    static func drawFill(_ text: NSAttributedString, in rect: CGRect, style: SubtitleStyle, phase: CGFloat, context: CGContext, precomputedLines: [CGRect]? = nil) {
        let colors: [RGBA], stops: [CGFloat]
        let tint=style.effectTint
        switch style.effect {
        case .gradient:
            colors=[style.color,tint]; stops=[0,1]
        case .sheen:
            colors=[tint,style.color,RGBA(1,1,1,tint.a),style.color,tint]
            stops=[0,0.42,0.5,0.58,1]
        case .karaoke:
            colors=[tint,style.color]; stops=[0,1]
        case .chrome:
            let shade=RGBA(tint.r*0.38,tint.g*0.38,tint.b*0.38,tint.a)
            let shine=RGBA(1,1,1,tint.a)
            colors=[shade,tint,shine,style.color,shade,tint,shine,tint]
            stops=[0,0.23,0.38,0.47,0.49,0.64,0.79,1]
        case .duotone:
            colors=[style.color,style.color,tint,tint]; stops=[0,0.49,0.51,1]
        case .rainbow:
            colors=[tint,tint,RGBA(1,0.52,0,tint.a),RGBA(1,0.91,0.08,tint.a),RGBA(0.08,0.87,0.48,tint.a),
                    RGBA(0,0.73,1,tint.a),RGBA(0.44,0.32,1,tint.a),tint,tint]
            stops=[0,0.08,0.22,0.36,0.5,0.64,0.78,0.92,1]
        default:
            guard style.enhancesReadability || isSyntheticBold(text) else { return }
            colors=[]; stops=[]
        }
        let width=isSyntheticBold(text) ? -syntheticBoldWidth : 0
        let fill=layer(text,fill:style.color.ns,stroke:style.color.ns,width:width)
        let options: NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        guard !colors.isEmpty,
              let gradient=CGGradient(colorsSpace:sRGBSpace,colors:colors.map { $0.ns.cgColor } as CFArray,locations:stops) else {
            fill.draw(with:rect,options:options); return
        }
        let bands=style.effect == .gradient ? [rect] : (precomputedLines ?? lines(text,in:rect))
        context.saveGState()
        if style.effect?.isAnimated == true { context.clip(to:rect.insetBy(dx:-rect.height*0.2,dy:-rect.height*0.2)) }
        context.beginTransparencyLayer(auxiliaryInfo:nil)
        fill.draw(with:rect,options:options)
        context.setBlendMode(.sourceIn)
        for (index,band) in bands.enumerated() {
            context.saveGState()
            if bands.count>1 { context.clip(to:CGRect(x:rect.minX,y:band.minY,width:rect.width,height:band.height)) }
            let start: CGPoint, end: CGPoint
            switch style.effect {
            case .sheen:
                let radius=min(band.width*0.38,band.height*1.6)
                let x=band.minX-radius+(band.width+2*radius)*phase
                start=CGPoint(x:x-radius,y:band.midY+radius*0.25)
                end=CGPoint(x:x+radius,y:band.midY-radius*0.25)
            case .karaoke:
                // Finish each line before starting the next, preserving the original layout.
                let fraction=phase*CGFloat(bands.count)-CGFloat(index)
                let edge=max(1,band.height*0.06)
                let x=band.minX-edge+fraction*(band.width+2*edge)
                start=CGPoint(x:x-edge,y:band.midY)
                end=CGPoint(x:x+edge,y:band.midY)
            case .rainbow:
                start=CGPoint(x:band.minX,y:band.midY)
                end=CGPoint(x:band.maxX,y:band.midY)
            default:
                start=CGPoint(x:band.midX,y:band.maxY)
                end=CGPoint(x:band.midX,y:band.minY)
            }
            context.drawLinearGradient(gradient,start:start,end:end,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
            context.restoreGState()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }
    /// The edit box controls wrapping; the background hugs the rendered text.
    static func backgroundRect(text: NSAttributedString, rect: CGRect, pad: CGFloat) -> CGRect {
        let paragraph=(text.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        let alignment=paragraph.alignment
        let bounds: CGRect
        if alignment == .left {
            bounds=text.boundingRect(with:rect.insetBy(dx:pad,dy:pad*0.6).size,options:[.usesLineFragmentOrigin,.usesFontLeading])
        } else {
            let measured=NSMutableAttributedString(attributedString:text)
            paragraph.alignment = .left
            measured.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:measured.length))
            bounds=measured.boundingRect(with:rect.insetBy(dx:pad,dy:pad*0.6).size,options:[.usesLineFragmentOrigin,.usesFontLeading])
        }
        let width=min(rect.width,ceil(bounds.width)+pad*2)
        let x=alignment == .left ? rect.minX : (alignment == .right ? rect.maxX-width : rect.midX-width/2)
        return CGRect(x:x,y:rect.minY,width:width,height:rect.height)
    }
    private static func cachedBackgroundRect(key: BoxKey, entry: CachedBox) -> CGRect {
        if let cached = entry.backgroundOffsetRect { return cached }
        let computed = backgroundRect(text: entry.attributed, rect: entry.anchor, pad: entry.pad)
        cacheLock.lock()
        if var existing = boxCache[key] {
            existing.backgroundOffsetRect = computed
            boxCache[key] = existing
        }
        cacheLock.unlock()
        return computed
    }
    private static func cachedLines(key: BoxKey, entry: CachedBox) -> [CGRect] {
        if let cached = entry.textLines { return cached }
        let textRect = entry.anchor.insetBy(dx: entry.pad, dy: entry.pad*0.6)
        let computed = lines(entry.attributed, in: textRect)
        cacheLock.lock()
        if var existing = boxCache[key] {
            existing.textLines = computed
            boxCache[key] = existing
        }
        cacheLock.unlock()
        return computed
    }
    private static func verticalOffset(effect: SubtitleEffect?, fontSize: CGFloat, progress: CGFloat, anchor: CGRect, canvasHeight: CGFloat) -> CGFloat {
        let raw: CGFloat
        switch effect {
        case .bounce: raw = -0.46*fontSize*pow(1-progress,3)*cos(progress*4 * .pi)
        case .floatTrail: raw = fontSize*0.13*sin(progress*2 * .pi)
        default: raw = 0
        }
        return min(canvasHeight-anchor.maxY,max(-anchor.minY,raw))
    }
    /// Conservative canvas sub-rect covering all cues, backgrounds, halos, shadows and offsets.
    static func dirtyBounds(cues: [Cue], styles: [SubtitleStyle], at ms: Int64, size: CGSize) -> CGRect {
        guard !cues.isEmpty, size.width > 0, size.height > 0 else { return .zero }
        let canvas = CGRect(origin: .zero, size: size)
        let scale = size.height / 1080
        var union = CGRect.null
        for (cue, style) in zip(cues, styles) {
            let (_, entry) = cachedBox(text: cue.text, style: style, size: size)
            let progress = phase(style.effect, cue: cue, at: ms)
            let fontSize = style.size * scale
            let dy = verticalOffset(effect: style.effect, fontSize: fontSize, progress: progress, anchor: entry.anchor, canvasHeight: size.height)
            let margin = ceil(fontSize * 1.15 + style.outlineWidth * scale + 24 * scale)
            let padded = entry.anchor.offsetBy(dx: 0, dy: dy).insetBy(dx: -margin, dy: -margin)
            union = union.union(padded)
        }
        let clipped = union.intersection(canvas).integral
        return clipped.isNull || clipped.isEmpty ? .zero : clipped
    }
    @discardableResult static func draw(project: Project, at ms: Int64, size: CGSize, context: CGContext) -> [(UUID,CGRect)] {
        draw(cues: project.active(at: ms), project: project, at: ms, size: size, context: context)
    }
    @discardableResult static func draw(cues: [Cue], project: Project, at ms: Int64, size: CGSize, context: CGContext) -> [(UUID,CGRect)] {
        guard !cues.isEmpty else { return [] }
        var hit: [(UUID,CGRect)] = []
        hit.reserveCapacity(cues.count)
        context.saveGState()
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=graphics
        let cornerRadius = 6*size.height/1080
        for cue in cues {
            let style = project.style(for: cue)
            let (key, entry) = cachedBox(text: cue.text, style: style, size: size)
            let text = entry.attributed, anchor = entry.anchor, pad = entry.pad
            let progress=phase(style.effect,cue:cue,at:ms)
            let fontSize=style.size*size.height/1080
            let dy=verticalOffset(effect:style.effect,fontSize:fontSize,progress:progress,anchor:anchor,canvasHeight:size.height)
            let rect=anchor.offsetBy(dx:0,dy:dy)
            if style.background.a > 0 {
                style.background.ns.setFill()
                let bg = cachedBackgroundRect(key: key, entry: entry).offsetBy(dx: 0, dy: dy)
                NSBezierPath(roundedRect:bg,xRadius:cornerRadius,yRadius:cornerRadius).fill()
            }
            let textRect=rect.insetBy(dx:pad,dy:pad*0.6)
            hit.append((cue.id,rect))
            if style.effect == .typewriter {
                drawTypewriter(text,prefix:cue.typewriterPrefix(at:ms),in:textRect,style:style,fontSize:fontSize,context:context)
                continue
            }
            let needsLines: Bool
            switch style.effect {
            case .marker, .sheen, .karaoke, .chrome, .duotone, .rainbow: needsLines = true
            default: needsLines = false
            }
            let precomputedLines: [CGRect]? = needsLines ? cachedLines(key: key, entry: entry).map { dy == 0 ? $0 : $0.offsetBy(dx: 0, dy: dy) } : nil
            if let effect=style.effect { drawEffectBehind(effect,text:text,in:textRect,style:style,fontSize:fontSize,phase:progress,precomputedLines:precomputedLines) }
            text.draw(with:textRect,options:[.usesLineFragmentOrigin,.usesFontLeading])
            // Paint the fill last so outlines never swallow thin/small glyphs (and to thicken or colour it).
            drawFill(text,in:textRect,style:style,phase:progress,context:context,precomputedLines:precomputedLines)
        }
        NSGraphicsContext.restoreGraphicsState(); context.restoreGState(); return hit
    }
}
final class VideoExporter {
    private let lock=NSLock()
    private var cancelled=false
    private var reader: AVAssetReader?
    private var writer: AVAssetWriter?
    func cancel() { lock.lock(); cancelled=true; let r=reader; let w=writer; lock.unlock(); r?.cancelReading(); w?.cancelWriting() }
    private var isCancelled: Bool { lock.lock(); defer {lock.unlock()}; return cancelled }
    /// Follows the sources' bitrate (see `ExportBitRate`) instead of a fixed rate per pixel.
    static func videoBitRate(project: Project,size: CGSize,color: VideoColor) -> Int {
        var rates: [String:Double]=[:]
        func rate(_ path: String) -> Double {
            if let known=rates[path] { return known }
            let value=(try? MediaProbe(path).estimatedDataRate) ?? 0
            rates[path]=value; return value
        }
        let spans=project.renderPlacements.map { (start:$0.start,end:project.visibleEnd(of:$0),rate:rate($0.clip.path)) }
        return ExportBitRate.target(width:Int(size.width),height:Int(size.height),hdr:color != .sdr,sourceRate:ExportBitRate.peakSourceRate(spans),stillPicture:project.cover?.replacementImagePath != nil)
    }
    /// Keyframes at most every 5 s: VideoToolbox otherwise inserts one per second, and on grainy still
    /// pictures those keyframes were most of the file (25.8 → 16.9 MB on a 2:16 still-image music video).
    static func compression(bitRate: Int,color: VideoColor,stillPicture: Bool=false) -> [String:Any] {
        [AVVideoAverageBitRateKey:bitRate,AVVideoMaxKeyFrameIntervalDurationKey:ExportBitRate.keyFrameInterval(stillPicture:stillPicture),
         AVVideoProfileLevelKey:color == .sdr ? AVVideoProfileLevelH264HighAutoLevel : kVTProfileLevel_HEVC_Main10_AutoLevel as String]
    }
    func run(project: Project, destination: URL, color: VideoColor = .sdr, progress: @escaping (Double)->Void) throws {
        try project.validate()
        guard !(project.allClips.map(\.path)+project.music.map(\.path)).contains(where:{URL(fileURLWithPath:$0).resolvingSymlinksInPath().standardizedFileURL == destination.resolvingSymlinksInPath().standardizedFileURL}) else { throw SubtitleError.invalid(L("不能覆盖源视频")) }
        let supported=try MediaProbe.formats(project).0
        guard supported.contains(color) else { throw SubtitleError.invalid(L("素材色彩格式不一致，无法保真导出所选 HDR 格式")) }
        let cover=try CoverArt.jpeg(project:project)
        let edited=try EditedAsset(project:project,color:color,subtitles:true,applySpeed:true)
        let asset=edited.asset, composition=edited.video,size=edited.size
        let temporary=destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at:temporary) }
        let reader=try AVAssetReader(asset:asset), writer=try AVAssetWriter(outputURL:temporary,fileType:cover == nil ? .mp4 : .m4v)
        lock.lock(); self.reader=reader; self.writer=writer; lock.unlock()
        defer { lock.lock(); self.reader=nil; self.writer=nil; lock.unlock() }
        let output=AVAssetReaderVideoCompositionOutput(videoTracks:asset.tracks(withMediaType:.video),videoSettings:[kCVPixelBufferPixelFormatTypeKey as String:color == .sdr ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]); output.videoComposition=composition; output.alwaysCopiesSampleData=false
        let settings: [String:Any]=[AVVideoCodecKey:color == .sdr ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,AVVideoWidthKey:Int(size.width),AVVideoHeightKey:Int(size.height),AVVideoColorPropertiesKey:color.properties,AVVideoCompressionPropertiesKey:Self.compression(bitRate:Self.videoBitRate(project:project,size:size,color:color),color:color,stillPicture:project.cover?.replacementImagePath != nil)]
        guard writer.canApply(outputSettings:settings,forMediaType:.video) else { throw SubtitleError.invalid(L("此 Mac 不支持所选视频编码格式，请选择 SDR 或更换设备")) }
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:settings); input.expectsMediaDataInRealTime=false
        guard reader.canAdd(output),writer.canAdd(input) else { throw SubtitleError.invalid(L("视频编码设置不受支持")) }
        reader.add(output); writer.add(input)
        if let cover { writer.metadata=[CoverArt.metadata(cover)] }
        var audioOutput: AVAssetReaderAudioMixOutput?, audioInput: AVAssetWriterInput?
        if !asset.tracks(withMediaType:.audio).isEmpty {
            let ao=AVAssetReaderAudioMixOutput(audioTracks:asset.tracks(withMediaType:.audio),audioSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,AVNumberOfChannelsKey:2]); ao.audioMix=edited.audio; ao.alwaysCopiesSampleData=false
            let ai=AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:48000,AVNumberOfChannelsKey:2,AVEncoderBitRateKey:192000]); ai.expectsMediaDataInRealTime=false
            guard reader.canAdd(ao),writer.canAdd(ai) else { throw SubtitleError.invalid(L("音频编码设置不受支持")) }
            reader.add(ao); writer.add(ai); audioOutput=ao; audioInput=ai
        }
        guard !isCancelled else { throw SubtitleError.invalid(L("导出已取消")) }
        guard writer.startWriting(),reader.startReading() else { throw writer.error ?? reader.error ?? SubtitleError.invalid(L("无法开始导出")) }
        writer.startSession(atSourceTime:.zero)
        let group=DispatchGroup()
        let videoQueue=DispatchQueue(label:"studio.export.video")
        let audioQueue=DispatchQueue(label:"studio.export.audio")
        let duration=max(0.001,CMTimeGetSeconds(asset.duration))
        let errorLock=NSLock()
        var pipelineError: Error?
        func getPipelineError() -> Error? { errorLock.lock(); defer { errorLock.unlock() }; return pipelineError }
        func setPipelineError(_ error: Error) { errorLock.lock(); if pipelineError == nil { pipelineError=error }; errorLock.unlock() }
        func pump(_ input: AVAssetWriterInput, _ output: AVAssetReaderOutput, on queue: DispatchQueue, isVideo: Bool) {
            group.enter(); var finished=false
            input.requestMediaDataWhenReady(on:queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    if self.isCancelled || getPipelineError() != nil || reader.status == .failed || writer.status == .failed {
                        finished=true; input.markAsFinished(); group.leave(); return
                    }
                    let cont: Bool = autoreleasepool {
                        guard let sample=output.copyNextSampleBuffer() else { finished=true; input.markAsFinished(); group.leave(); return false }
                        guard input.append(sample) else { setPipelineError(writer.error ?? SubtitleError.invalid(L("写入视频失败"))); finished=true; input.markAsFinished(); group.leave(); return false }
                        if isVideo { progress(min(0.99,CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))/duration)) }
                        return true
                    }
                    if !cont { return }
                }
            }
        }
        pump(input,output,on:videoQueue,isVideo:true)
        if let ai=audioInput,let ao=audioOutput { pump(ai,ao,on:audioQueue,isVideo:false) }
        // Timed polling also breaks out when cancellation makes an input stop requesting data.
        while group.wait(timeout:.now()+0.2) == .timedOut {
            if isCancelled { reader.cancelReading(); writer.cancelWriting(); throw SubtitleError.invalid(L("导出已取消")) }
            if reader.status == .failed || writer.status == .failed { throw reader.error ?? writer.error ?? SubtitleError.invalid(L("导出失败")) }
        }
        if isCancelled { throw SubtitleError.invalid(L("导出已取消")) }
        if let error=getPipelineError() ?? reader.error ?? writer.error { writer.cancelWriting(); throw error }
        let done=DispatchSemaphore(value:0); writer.finishWriting { done.signal() }; done.wait()
        guard !isCancelled,writer.status == .completed else { throw writer.error ?? SubtitleError.invalid(L("导出已取消或未完成")) }
        if cover != nil { try CoverArt.markAsMP4(temporary) }
        if FileManager.default.fileExists(atPath:destination.path) { _ = try FileManager.default.replaceItemAt(destination,withItemAt:temporary) }
        else { try FileManager.default.moveItem(at:temporary,to:destination) }
        progress(1)
    }
}
