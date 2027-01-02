import Foundation
import CoreGraphics
import SubtitleCore
var failures=0, passed=0
func check(_ name: String,_ body: () throws -> Bool) {
    do { if try body() { passed+=1; print("PASS \(name)") } else { failures+=1; print("FAIL \(name)") } }
    catch { failures+=1; print("FAIL \(name): \(error)") }
}
func rejects(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
check("New subtitle defaults and saved styles remain independent") {
    var q=Project()
    guard q.frenchStyle.size == 70, q.chineseStyle.size == 60,
          q.frenchStyle.width == 0.98, q.chineseStyle.width == 0.98 else { return false }
    q.frenchStyle.size=60; q.chineseStyle.size=54
    q.frenchStyle.width=nil; q.chineseStyle.width=0.75
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    return restored == q
}
let fr="1\r\n00:00:00,000 --> 00:00:01,500\r\nBonjour\r\n\r\n2\r\n00:00:01,500 --> 00:00:03,000\r\nUne histoire\r\n"
let cues=try SRT.parse(fr,language:.fr)
check("SRT CRLF and touching boundaries") { cues.count == 2 && cues[1].start == 1500 }
check("SRT round trip") { let decoded=try SRT.parse(SRT.encode(cues),language:.fr); return decoded.map(\.text) == cues.map(\.text) && decoded.map(\.end) == cues.map(\.end) }
check("BOM and Chinese single line") { let c=try SRT.parse("\u{FEFF}1\n00:00:00,000 --> 00:00:01,000\n你好\n世界\n",language:.zh); return c[0].text == "你好，世界" }
check("Reject malformed time") { rejects { _ = try SRT.time("00:61:00,000") } }
check("Reject overlapping SRT") { rejects { _ = try SRT.parse(fr.replacingOccurrences(of:"00:00:01,500 -->",with:"00:00:01,000 -->"),language:.fr) } }
check("Reject reversed interval") { rejects { _ = try SRT.parse("1\n00:00:02,000 --> 00:00:01,000\nX",language:.fr) } }
check("SRT hour formatting") { SRT.timestamp(3_661_007) == "01:01:01,007" }
check("LRC keeps minutes past an hour and truncates to centiseconds") { LRC.timestamp(3_661_007) == "[61:01.00]" && LRC.timestamp(1_239) == "[00:01.23]" }
check("LRC blank line only at gaps") {
    let text=LRC.encode([Cue(language:.fr,start:0,end:1500,text:"Bonjour\nmonde"),Cue(language:.fr,start:1500,end:2000,text:"Une"),Cue(language:.fr,start:3000,end:4000,text:"Deux")],title:"Song",length:65_000)
    return text == "[ti:Song]\n[length:01:05]\n[00:00.00]Bonjour monde\n[00:01.50]Une\n[00:02.00]\n[00:03.00]Deux\n[00:04.00]\n"
}
check("Audio-only timeline length follows audio and keeps lyrics valid") {
    var q=Project(); q.videoClips=[]; q.backgroundMusic=[BackgroundMusic(path:"song.mp3",duration:10_000)]
    q=q.syncingAudioOnlyDuration(); q.cues=[Cue(language:.fr,start:1000,end:9500,text:"la")]
    guard q.isAudioOnly, q.duration == 10_000 else { return false }
    try q.validate()
    var cut=try q.cuttingMusic(q.music[0].id,at:5000,removeBefore:false).syncingAudioOnlyDuration()
    guard cut.duration == 5000, cut.cues.first?.end == 5000 else { return false }
    try cut.validate()
    cut.backgroundMusic=[]; cut=cut.syncingAudioOnlyDuration()
    var video=Project(); video.duration=4000; video.videoPath="v.mp4"
    return cut.duration == 0 && cut.cues.isEmpty && video.syncingAudioOnlyDuration() == video
}
check("Lyric text lines drop blanks and LRC tags") { LyricAligner.lines(fromText:"\u{FEFF}[ti:x]\n[00:01.00]Bonjour  \n\n  Ça va\r\n") == ["Bonjour","Ça va"] }
check("Lyric lines follow transcription times despite recognition errors") {
    let heard=[Cue(language:.fr,start:10_000,end:14_000,text:"Même si c'est tentant de fuir"),Cue(language:.fr,start:20_000,end:22_000,text:"s'il te plait"),Cue(language:.fr,start:30_000,end:33_000,text:"ouvre les yeux")]
    let placed=LyricAligner.align(lines:["Même si c'est tentant","De fuir","Un vers jamais chanté","S'il te plaît,","Ouvre les yeux"],transcription:heard,language:.fr,lower:0,upper:40_000)
    guard placed.count == 5,placed.map(\.text)[3] == "S'il te plaît," else { return false }
    let sorted=zip(placed,placed.dropFirst()).allSatisfy { $0.end <= $1.start }
    return sorted && placed[0].start == 10_000 && placed[1].end == 14_000 && placed[2].start == 14_000 && placed[2].end == 20_000
        && placed[3].start == 20_000 && placed[3].end == 22_000 && placed[4].start == 30_000 && placed[4].end == 33_000
}
check("Chinese lyrics align per character and unmatched tail fills to the end") {
    let placed=LyricAligner.align(lines:["你好世界","再见"],transcription:[Cue(language:.zh,start:1000,end:3000,text:"你好，世界")],language:.zh,upper:5000)
    var p=Project(); p.duration=5000; p.cues=placed; try p.validate()
    return placed.map(\.start) == [1000,3000] && placed.map(\.end) == [3000,5000]
}
check("Unmatched lyric lines without room are left out") {
    let heard=[Cue(language:.en,start:90_000,end:97_750,text:"now I'm saving all my loving for someone who's loving me"),Cue(language:.en,start:97_900,end:101_000,text:"go now go walk out the door")]
    let placed=LyricAligner.align(lines:["Now I'm saving all my loving for someone who's loving me","You might also like","9 to 5","Dolly Parton","Go now go, walk out the door"],transcription:heard,language:.en,upper:120_000)
    return placed.map(\.text) == ["Now I'm saving all my loving for someone who's loving me","Go now go, walk out the door"]
}
check("Lyrics without transcription spread over the range") {
    let placed=LyricAligner.align(lines:["aa","bb"],transcription:[],language:.en,lower:1000,upper:3000)
    return placed.map(\.start) == [1000,2000] && placed.last?.end == 3000
}
check("LRC follows trimmed audio range") {
    let c=LRC.clipped([Cue(language:.en,start:500,end:1500,text:"a"),Cue(language:.en,start:2000,end:3000,text:"b"),Cue(language:.en,start:5000,end:6000,text:"c")],start:1000,end:5000)
    return c.map(\.start) == [0,1000] && c.map(\.end) == [500,2000]
}
var p=Project(); p.duration=5000; p.cues=cues
check("Active end is exclusive") { p.active(at:1500).count == 1 && p.active(at:1500)[0].text == "Une histoire" }
check("Add clipped at video end") { let c=try p.newCue(language:.zh,at:4500); return c.end == 5000 }
check("Add clips to next subtitle") { var q=p; q.cues=[Cue(language:.zh,start:1000,end:2000,text:"已有")]; return try q.newCue(language:.zh,at:500).end == 1000 }
check("Reject add in occupied interval") { rejects { _ = try p.newCue(language:.fr,at:1000) } }
check("Reject add at end") { rejects { _ = try p.newCue(language:.zh,at:5000) } }
check("Track edit range") { p.allowedRange(for:cues[1]) == 1500...5000 }
check("Language visibility") { var q=p; q.showFrench=false; return q.active(at:500).isEmpty }
check("Project detects duplicate IDs") { var q=p; q.cues.append(cues[0]); return rejects { try q.validate() } }
check("Project rejects unsupported version") { var q=p; q.version=99; return rejects { try q.validate() } }
check("Project rejects off-video cue") { var q=p; q.cues[1].end=6000; return rejects { try q.validate() } }
check("Project style override and round trip") {
    var q=p; var s=SubtitleStyle.standard(.zh); s.font="Helvetica"; s.x=0.3; s.color=RGBA(0.2,0.4,0.6); q.cues[0].style=s
    let url=FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).frzh"); defer { try? FileManager.default.removeItem(at:url) }
    try q.write(url); let loaded=try Project.read(url); return loaded == q && loaded.style(for:loaded.cues[0]) == s
}
check("Translation reorders by ID preserving times") {
    let result=try Translator.merge([Translation(id:cues[1].id,text:"一个故事"),Translation(id:cues[0].id,text:"你好\n朋友")],source:cues)
    return result[0].text == "你好，朋友" && result[1].start == 1500 && result.allSatisfy{$0.language == .zh}
}
check("Translation rejects missing IDs") { rejects { _ = try Translator.merge([Translation(id:cues[0].id,text:"你好")],source:cues) } }
check("Translation rejects duplicate IDs") { rejects { _ = try Translator.merge([Translation(id:cues[0].id,text:"你好"),Translation(id:cues[0].id,text:"你好")],source:cues) } }
check("Lenient translation keeps names and skips empty or missing items") {
    let source=[Cue(language:.fr,start:0,end:1000,text:"Nébécé, El Cabré."),Cue(language:.fr,start:1000,end:2000,text:"Bonjour"),Cue(language:.fr,start:2000,end:3000,text:"Merci"),Cue(language:.fr,start:3000,end:4000,text:"Oui")]
    let replies=[Translation(id:source[0].id,text:"Nébécé, El Cabré。"),Translation(id:source[1].id,text:"  \n "),Translation(id:source[3].id,text:"是\n的"),Translation(id:source[3].id,text:"重复"),Translation(id:UUID(),text:"多余")]
    guard rejects({ _ = try Translator.merge(replies,source:source) }) else { return false }
    let result=Translator.mergeSkippingEmpty(replies,source:source)
    return result.skipped==2 && result.cues.map(\.text)==["Nébécé, El Cabré。","是，的"] && result.cues.map(\.start)==[0,3000] && result.cues.allSatisfy { $0.language == .zh }
}
check("Translation rejects untranslated French") { rejects { _ = try Translator.merge(cues.map { Translation(id:$0.id,text:$0.text) },source:cues) } }
check("Punctuation cue does not reject a translated batch") {
    let source=[Cue(language:.fr,start:0,end:1000,text:"Bonjour"),Cue(language:.fr,start:1000,end:1500,text:"?")]
    let result=try Translator.merge([Translation(id:source[0].id,text:"你好"),Translation(id:source[1].id,text:"？")],source:source)
    return result.count == 2 && result[1].text == "？" && result[1].start == 1000 && result[1].end == 1500
}
check("Numeric cue allows equivalent full-width digits") {
    let cue=Cue(language:.fr,start:0,end:1000,text:"2026")
    return try Translator.merge([Translation(id:cue.id,text:"２０２６")],source:[cue])[0].text == "２０２６"
}
check("Numeric cue rejects changed digits") {
    let cue=Cue(language:.fr,start:0,end:1000,text:"2026")
    return rejects { _=try Translator.merge([Translation(id:cue.id,text:"2025")],source:[cue]) }
}
check("French ellipsis accepts Chinese ellipsis without allowing missing translations") {
    let cue=Cue(language:.fr,start:200179,end:205639,text:"...")
    let translated=try Translator.merge([Translation(id:cue.id,text:"……")],source:[cue])
    return translated[0].text == "……" && translated[0].start == 200179 && translated[0].end == 205639
        && rejects { _=try Translator.merge([Translation(id:cue.id,text:"？")],source:[cue]) }
}
check("French words cannot be replaced with punctuation") {
    return rejects { _=try Translator.merge(cues.map{Translation(id:$0.id,text:"？")},source:cues) }
}
check("Punctuation source still rejects blank output") {
    let cue=Cue(language:.fr,start:0,end:1000,text:"?")
    return rejects { _=try Translator.merge([Translation(id:cue.id,text:" \n ")],source:[cue]) }
}
check("Nonverbal normalization preserves multiline cue punctuation") {
    let cue=Cue(language:.fr,start:0,end:1000,text:"?\n!")
    return try Translator.merge([Translation(id:cue.id,text:"？！")],source:[cue]).count == 1
}
check("Language switches filter both displayed and active cues") {
    var q=Project(); q.duration=3000
    q.cues=[Cue(language:.zh,start:0,end:1000,text:"你好"),Cue(language:.fr,start:0,end:1000,text:"Bonjour")]
    for (fr,zh,expected) in [(true,false,[Language.fr]),(false,true,[Language.zh]),(true,true,[Language.fr,.zh]),(false,false,[])] {
        q.showFrench=fr; q.showChinese=zh
        if q.displayedCues.map(\.language) != expected || q.active(at:500).map(\.language) != expected { return false }
    }
    return true
}
check("Playback following changes only at cue boundaries and clears gaps") {
    var q=Project(); q.duration=3000
    q.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour"),Cue(language:.zh,start:0,end:1000,text:"你好"),Cue(language:.zh,start:1500,end:2500,text:"再见")]
    return q.active(at:999).count == 2 && q.active(at:1000).isEmpty && q.active(at:1499).isEmpty && q.active(at:1500).map(\.text) == ["再见"] && q.active(at:2500).isEmpty
}
check("Track style applies to every cue and clears old overrides") {
    var q=Project(); q.duration=5000
    var old=SubtitleStyle.standard(.fr); old.size=80
    q.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour",style:old),Cue(language:.fr,start:1000,end:2000,text:"Merci"),Cue(language:.zh,start:0,end:2000,text:"你好",style:.standard(.zh))]
    let originals=q.cues, chinese=q.cues[2], oldChineseStyle=q.chineseStyle
    var updated=old; updated.size=64; updated.x=0.2; updated.y=0.6; updated.font="Helvetica"; updated.color=RGBA(1,0,0)
    q.applyStyle(updated,to:.fr)
    return q.cues.prefix(2).allSatisfy{$0.style == nil && q.style(for:$0) == updated} && q.cues[2] == chinese && q.chineseStyle == oldChineseStyle && q.cues.map(\.text) == originals.map(\.text) && q.cues.map(\.start) == originals.map(\.start) && q.cues.map(\.end) == originals.map(\.end) && q.cues.map(\.id) == originals.map(\.id)
}
check("New subtitles inherit edited language style") {
    var q=Project(); q.duration=5000; var style=SubtitleStyle.standard(.zh); style.size=71; style.y=0.3
    q.applyStyle(style,to:.zh)
    let cue=try q.newCue(language:.zh,at:1000)
    return q.style(for:cue) == style
}
check("Corner resizing grows and shrinks consistently at all four corners") {
    let center=CGPoint(x:200,y:150)
    for (dx,dy) in [(-100.0,-20.0),(100,-20),(-100,20),(100,20)] {
        let handle=CGPoint(x:center.x+dx,y:center.y+dy)
        let large=CGPoint(x:center.x+dx*1.5,y:center.y+dy*1.5)
        let small=CGPoint(x:center.x+dx*0.5,y:center.y+dy*0.5)
        if abs(VideoGeometry.resizedFontSize(initial:40,anchor:center,handle:handle,pointer:large)-60)>0.001 { return false }
        if abs(VideoGeometry.resizedFontSize(initial:40,anchor:center,handle:handle,pointer:small)-20)>0.001 { return false }
    }
    return true
}
check("Corner resizing clamps font size and handles degenerate geometry") {
    let center=CGPoint.zero,handle=CGPoint(x:10,y:10)
    return VideoGeometry.resizedFontSize(initial:40,anchor:center,handle:handle,pointer:CGPoint(x:1000,y:1000)) == 200 && VideoGeometry.resizedFontSize(initial:40,anchor:center,handle:handle,pointer:CGPoint(x:-10,y:-10)) == 8 && VideoGeometry.resizedFontSize(initial:40,anchor:center,handle:center,pointer:handle) == 40
}
check("Width drag fixes the opposite edge and allows expansion") {
    let box=CGRect(x:200,y:30,width:400,height:80)
    let left=VideoGeometry.resizedTextBox(box,delta:-100,leftEdge:true,videoWidth:1000)
    let right=VideoGeometry.resizedTextBox(box,delta:100,leftEdge:false,videoWidth:1000)
    return left.minX == 100 && left.maxX == 600 && right.minX == 200 && right.maxX == 700 && left.height == box.height
}
check("Width drag clamps to video bounds and a minimum width") {
    let box=CGRect(x:200,y:30,width:400,height:80)
    return VideoGeometry.resizedTextBox(box,delta:-9999,leftEdge:true,videoWidth:1000).minX == 0 && VideoGeometry.resizedTextBox(box,delta:9999,leftEdge:false,videoWidth:1000).maxX == 1000 && VideoGeometry.resizedTextBox(box,delta:9999,leftEdge:true,videoWidth:1000).width == 100
}
check("Old style JSON without width still decodes") {
    var legacy=SubtitleStyle.standard(.fr); legacy.size=44
    let data=try JSONEncoder().encode(legacy)
    var object=try JSONSerialization.jsonObject(with:data) as! [String:Any]; object.removeValue(forKey:"width")
    let restored=try JSONDecoder().decode(SubtitleStyle.self,from:JSONSerialization.data(withJSONObject:object))
    return restored.width == nil && restored.size == 44
}
check("Width persists and propagates without changing font size") {
    var q=Project(); q.duration=3000; q.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour"),Cue(language:.fr,start:1000,end:2000,text:"Merci")]
    var style=q.frenchStyle; style.width=0.97; q.applyStyle(style,to:.fr)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q)); try restored.validate()
    return restored.cues.allSatisfy{restored.style(for:$0).width == 0.97 && restored.style(for:$0).size == style.size}
}
check("Invalid persisted subtitle width is rejected") {
    var q=Project(); q.duration=1000; q.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour")]; q.frenchStyle.width=1.1
    return rejects { try q.validate() }
}
check("Portrait aspect fit") { VideoGeometry.aspectFit(video:CGSize(width:1080,height:1920),container:CGRect(x:0,y:0,width:800,height:600)) == CGRect(x:231.25,y:0,width:337.5,height:600) }
check("Landscape letterboxing") { VideoGeometry.aspectFit(video:CGSize(width:1920,height:1080),container:CGRect(x:0,y:0,width:800,height:600)) == CGRect(x:0,y:75,width:800,height:450) }
check("Subtitle box clamps to visible video") { VideoGeometry.anchoredBox(size:CGSize(width:300,height:100),video:CGSize(width:1080,height:1920),x:1,y:0) == CGRect(x:780,y:0,width:300,height:100) }
if CommandLine.arguments.count == 3 {
    check("Actual cached translation batch") {
        let source=try JSONDecoder().decode([Cue].self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
        let batch=try JSONDecoder().decode(TranslationBatch.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2])))
        let ids=Set(batch.translations.map(\.id))
        let result=try Translator.merge(batch.translations,source:source.filter{ids.contains($0.id)})
        return result.count == batch.translations.count
    }
}
check("Legacy project without text tracks decodes") {
    let data=try JSONEncoder().encode(p)
    var json=try JSONSerialization.jsonObject(with:data) as! [String:Any]; json.removeValue(forKey:"textTracks")
    let loaded=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:json))
    try loaded.validate(); return loaded.tracks.isEmpty
}
check("Text tracks overlap languages but not their own clips") {
    var q=p; let t=TextTrack(name:"说明"); q.textTracks=[t]
    let c=try q.newCue(language:.zh,at:0,trackID:t.id); q.cues.append(c)
    try q.validate()
    return rejects { _=try q.newCue(language:.zh,at:500,trackID:t.id) } && q.allowedRange(for:c) == 0...5000
}
check("Independent text tracks remain visible without subtitles") {
    var q=p; let a=TextTrack(name:"标题"),b=TextTrack(name:"说明"); q.textTracks=[a,b]
    q.cues.append(try q.newCue(language:.zh,at:0,trackID:a.id)); q.cues.append(try q.newCue(language:.zh,at:0,trackID:b.id))
    q.showFrench=false; q.showChinese=false; try q.validate()
    return q.active(at:0).count == 2 && q.active(at:2000).isEmpty
}
check("Text style is isolated and persists with track IDs") {
    var q=p; let t=TextTrack(name:"说明"); q.textTracks=[t]
    let c=try q.newCue(language:.zh,at:0,trackID:t.id); q.cues.append(c)
    var style=SubtitleStyle(); style.size=72; style.y=0.7
    q.applyStyle(style,for:c)
    q.applyStyle(SubtitleStyle.standard(.zh),to:.zh)
    let decoded=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q)); try decoded.validate()
    return decoded == q && decoded.style(for:c) == style && decoded.frenchStyle == p.frenchStyle
}
check("Text clip boundary and missing track validation") {
    var q=p; let t=TextTrack(name:"说明"); q.textTracks=[t]
    let c=try q.newCue(language:.zh,at:4500,trackID:t.id); q.cues.append(c)
    q.textTracks=[]
    return c.end == 5000 && rejects { try q.validate() }
}
check("Readability defaults protect light text, preserve dark backed text") {
    SubtitleStyle.standard(.fr).enhancesReadability && !SubtitleStyle.standard(.zh).enhancesReadability
}
check("Readability preference persists and can be disabled") {
    var style=SubtitleStyle.standard(.fr); style.readability=false
    let loaded=try JSONDecoder().decode(SubtitleStyle.self,from:JSONEncoder().encode(style))
    return !loaded.enhancesReadability && loaded == style
}
check("Bold/italic/effect stay out of the JSON when unset and round-trip when set") {
    let plain=try JSONSerialization.jsonObject(with:JSONEncoder().encode(SubtitleStyle.standard(.fr))) as! [String:Any]
    guard ["bold","italic","effect","effectColor"].allSatisfy({ plain[$0] == nil }) else { return false }
    var style=SubtitleStyle.standard(.zh); style.bold=true; style.italic=true; style.effect = .doubleOutline; style.effectColor=RGBA(0.1,0.2,0.3)
    let loaded=try JSONDecoder().decode(SubtitleStyle.self,from:JSONEncoder().encode(style))
    var unset=SubtitleStyle(); unset.effect = .neon
    return loaded == style && loaded.isBold && loaded.isItalic && loaded.effectTint == RGBA(0.1,0.2,0.3) && unset.effectTint == SubtitleEffect.neon.defaultColor
}
check("Track effects preserve defaults and custom tints across project round trips") {
    var p=Project(); p.duration=2000
    p.cues=[Cue(language:.fr,start:0,end:800,text:"Matin"),Cue(language:.fr,start:900,end:1800,text:"Soir")]
    for effect in SubtitleEffect.allCases {
        var style=SubtitleStyle.standard(.fr); style.effect=effect
        for color in [nil,RGBA(0.4,0.25,0.9,0.8)] {
            style.effectColor=color; p.applyStyle(style,for:p.cues[0]); try p.validate()
            let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
            let other=restored.style(for:restored.cues[1])
            guard other.effect == effect,other.effectTint == (color ?? effect.defaultColor),
                  other.effectColor == color,restored.chineseStyle.effect == nil else { return false }
        }
    }
    return true
}
check("Typewriter respects graphemes, whitespace, cue timing and backward seeks") {
    let cue=Cue(language:.zh,start:700,end:1700,text:"你 e\u{301}\n👩🏽‍💻好！")
    let times:[Int64]=[699,700,899,900,1100,1300,1500,1699,700]
    let expected=["","你","你","你 é","你 é\n👩🏽‍💻","你 é\n👩🏽‍💻好",cue.text,cue.text,"你"]
    let single=Cue(language:.fr,start:0,end:1,text:"🇫🇷")
    return times.map { String(cue.typewriterPrefix(at:$0)) } == expected && single.typewriterPrefix(at:0) == "🇫🇷"
}
check("Typewriter caret defaults to visible and persists per track") {
    let legacy=try JSONDecoder().decode(SubtitleStyle.self,from:JSONEncoder().encode(SubtitleStyle()))
    guard legacy.showsTypewriterCursor,legacy.showTypewriterCursor == nil else { return false }
    var p=Project(); p.duration=2000
    let cue=Cue(language:.zh,start:0,end:1500,text:"你好")
    p.cues=[cue]
    var style=legacy
    style.effect = .typewriter; style.showTypewriterCursor=false
    p.applyStyle(style,for:cue)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    let loaded=restored.style(for:restored.cues[0])
    return !loaded.showsTypewriterCursor && restored.frenchStyle.showsTypewriterCursor
}
check("Out-of-range effect colour is rejected") {
    var q=Project(); q.duration=1000; q.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour")]
    try q.validate()
    q.frenchStyle.effect = .neon; q.frenchStyle.effectColor=RGBA(2,0,0)
    return rejects { try q.validate() }
}

check("Legacy video becomes one non-destructive clip") {
    var p=Project(); p.videoPath="/video.mp4"; p.duration=4000
    return p.clips.count == 1 && p.clips[0].duration == 4000 && p.placements[0].start == 0
}
check("Append, trim and reorder carry captions with source") {
    var p=Project(); p.videoPath="/a.mp4"; p.duration=4000
    p.cues=[Cue(language:.zh,start:1500,end:2500,text:"原字幕")]
    var a=p.clips[0]; a.sourceStart=1000
    let b=VideoClip(path:"/b.mp4",duration:3000)
    let trimmed=try p.replacingClips([a,b])
    let reordered=try trimmed.replacingClips([b,a])
    return trimmed.duration == 6000 && trimmed.cues[0].start == 500 && reordered.cues[0].start == 3500
}
check("Split preserves source boundaries and splits crossing caption IDs") {
    var p=Project(); p.videoPath="/a.mp4"; p.duration=4000
    p.cues=[Cue(language:.fr,start:1000,end:3000,text:"Bonjour")]
    let q=try p.splittingClip(p.clips[0].id,at:2000)
    return q.duration == 4000 && q.clips.count == 2 && q.clips[1].sourceStart == 2000 && q.cues.count == 2 && Set(q.cues.map(\.id)).count == 2 && q.cues.map{$0.end-$0.start}.reduce(0,+) == 2000
}
check("Dissolve shortens timeline without overlapping captions") {
    var p=Project(); p.videoPath="/a.mp4"; p.duration=4000
    let a=p.clips[0]; var b=VideoClip(path:"/b.mp4",duration:4000)
    p=try p.replacingClips([a,b]); p.cues=[Cue(language:.zh,start:0,end:4000,text:"一"),Cue(language:.zh,start:4000,end:8000,text:"二")]
    b.transition=1000; let q=try p.replacingClips([a,b]); try q.validate()
    return q.duration == 7000 && q.cues[0].end == 3500 && q.cues[1].start == 3500
}
check("Clip edits reject invalid source bounds and excessive transitions") {
    var p=Project(); var c=VideoClip(path:"a.mp4",duration:4000); c.sourceEnd=5000
    let bounds=rejects{_ = try p.replacingClips([c])}
    c.sourceEnd=4000; c.transition=1000
    let first=rejects{_ = try p.replacingClips([c])}
    c.transition=0; c.effects.contrast = .nan
    return bounds && first && rejects{_ = try p.replacingClips([c])}
}
check("Clip effects and source trims persist; old JSON remains readable") {
    var p=Project(); var c=VideoClip(path:"含 空格.mp4",duration:4000); c.sourceStart=1000; c.effects.saturation=0.5
    p=try p.replacingClips([c]); let q=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p)); try q.validate()
    return q == p && q.clips[0].sourceStart == 1000
}
check("Removing a clip removes its captions and ripples remaining material") {
    var p=Project(); p.videoPath="a.mp4"; p.duration=2000; let a=p.clips[0],b=VideoClip(path:"b.mp4",duration:2000)
    p=try p.replacingClips([a,b]); p.cues=[Cue(language:.zh,start:500,end:1000,text:"一"),Cue(language:.zh,start:2500,end:3000,text:"二")]
    let q=try p.replacingClips([b]); return q.duration == 2000 && q.cues.count == 1 && q.cues[0].text == "二" && q.cues[0].start == 500
}
check("Trim-left button maps source in-point and carries captions") {
    var p=Project(); p.videoPath="a.mp4"; p.duration=4000
    p.cues=[Cue(language:.zh,start:1000,end:3000,text:"中间")]
    let q=try p.trimmingClip(p.clips[0].id,at:2000,removeBefore:true)
    return q.duration == 2000 && q.clips[0].sourceStart == 2000 && q.cues[0].start == 0 && q.cues[0].end == 1000
}
check("Trim-right button clips captions and ripples following video") {
    var p=Project(); p.videoPath="a.mp4"; p.duration=4000
    let a=p.clips[0],b=VideoClip(path:"b.mp4",duration:2000)
    p=try p.replacingClips([a,b]); p.cues=[Cue(language:.fr,start:1000,end:3000,text:"Un"),Cue(language:.fr,start:4500,end:5000,text:"Deux")]
    let q=try p.trimmingClip(a.id,at:2000,removeBefore:false)
    return q.duration == 4000 && q.cues[0].end == 2000 && q.cues[1].start == 2500 && q.placements[1].start == 2000
}
check("Trim buttons reject boundaries and wrong clip IDs") {
    var p=Project(); p.videoPath="a.mp4"; p.duration=4000
    return rejects{_ = try p.trimmingClip(p.clips[0].id,at:0,removeBefore:true)} && rejects{_ = try p.trimmingClip(p.clips[0].id,at:4000,removeBefore:false)} && rejects{_ = try p.trimmingClip(UUID(),at:1000,removeBefore:true)}
}
check("Erase regions persist and survive source-based split") {
    var p=Project(); var clip=VideoClip(path:"a.mp4",duration:4000)
    let region=VideoEraseRegion(x:0.1,y:0.1,width:0.7,height:0.2,sourceStart:500,sourceEnd:3500)
    clip.eraseRegions=[region]; p=try p.replacingClips([clip])
    let split=try p.splittingClip(clip.id,at:2000)
    let decoded=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(split)); try decoded.validate()
    return decoded.clips.count == 2 && decoded.clips.allSatisfy{$0.eraseRegions == [region]}
}
check("Erase regions reject invalid rectangles, colors and times") {
    var p=Project(); var clip=VideoClip(path:"a.mp4",duration:4000)
    clip.eraseRegions=[VideoEraseRegion(x:0.9,y:0,width:0.2,height:0.2,sourceStart:0,sourceEnd:4000)]
    let outside=rejects{_ = try p.replacingClips([clip])}
    clip.eraseRegions=[VideoEraseRegion(x:0,y:0,width:0.2,height:0.2,sourceStart:4000,sourceEnd:4000)]
    let emptyTime=rejects{_ = try p.replacingClips([clip])}
    clip.eraseRegions=[VideoEraseRegion(x:0,y:0,width:0.2,height:0.2,sourceStart:0,sourceEnd:4000,color:RGBA(.nan,0,0))]
    return outside && emptyTime && rejects{_ = try p.replacingClips([clip])}
}
check("Legacy styles default to centered alignment") {
    let data=try JSONEncoder().encode(SubtitleStyle())
    var json=try JSONSerialization.jsonObject(with:data) as! [String:Any]
    json.removeValue(forKey:"alignment")
    return try JSONDecoder().decode(SubtitleStyle.self,from:JSONSerialization.data(withJSONObject:json)).textAlignment == .center
}
check("Alignment survives project persistence and applies only to selected track") {
    var q=p; var style=SubtitleStyle(); style.alignment = .right
    q.applyStyle(style,for:q.cues[0])
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    return restored.cues.allSatisfy { restored.style(for:$0).textAlignment == .right } && restored.style(for:Cue(language:.zh,start:0,end:1000,text:"测试")).textAlignment == .center
}
check("UI localization renders both languages without altering arguments") {
    let payload="字幕 {1} / 中文.mp4"
    return UILocalization.text("导出完成：{0}",arguments:[payload],language:.en) == "Export complete: \(payload)"
        && UILocalization.text("导出完成：{0}",arguments:[payload],language:.zh) == "导出完成：\(payload)"
        && UILocalization.text("unknown",language:.en) == "unknown"
}
check("Every English translation preserves placeholder indices") {
    let regex=try NSRegularExpression(pattern:"\\{[0-9]+\\}")
    func tokens(_ s:String)->Set<String> { let ns=s as NSString; return Set(regex.matches(in:s,range:NSRange(location:0,length:ns.length)).map{ns.substring(with:$0.range)}) }
    return UILocalization.english.allSatisfy { tokens($0.key) == tokens($0.value) && !$0.value.isEmpty }
}
check("Live language switch maps UI strings both ways and leaves user text alone") {
    // Every English text maps back to a Chinese key that renders to that same English text.
    let roundTrip=UILocalization.english.values.allSatisfy { en in
        UILocalization.counterpart(en,in:.zh).map { UILocalization.english[$0] == en } ?? false
    }
    return roundTrip
        && UILocalization.counterpart("导出",in:.en) == "Export" && UILocalization.counterpart("Export",in:.zh) == "导出"
        && UILocalization.counterpart("巴黎 vacances.mp4",in:.en) == nil && UILocalization.counterpart("Bonjour à tous",in:.zh) == nil
        && UILocalization.counterpart("",in:.en) == nil
}
check("Codex model catalog lists picker models by priority and keeps a saved model") {
    let json=#"log line\n{"models":[{"slug":"b","display_name":"B","visibility":"list","priority":2},{"slug":"hidden","visibility":"hide","priority":0},{"slug":"a","display_name":"A","visibility":"list","priority":1},{"slug":"a","display_name":"A again","visibility":"list","priority":3},{"slug":"c","priority":5}]}"#
    let catalog=CodexCatalog.parse(Data(json.utf8))
    let menu=CodexCatalog.menu(catalog,saved:"old-model")
    return catalog.map(\.slug) == ["a","b","c"] && catalog.first?.name == "A" && catalog.last?.name == "c"
        && menu.map(\.slug) == ["","a","b","c","old-model"] && CodexCatalog.menu(catalog,saved:"b").map(\.slug) == ["","a","b","c"]
        && CodexCatalog.parse(Data("not json".utf8)).isEmpty
}
check("Arrow-key nudge moves one picture pixel, ten with Shift, y upwards, inside the picture") {
    var style=SubtitleStyle(); style.x=0.5; style.y=0.17
    let right=SubtitleNudge.moved(style,.right,pictureWidth:1920,pictureHeight:1080,coarse:false)
    let up=SubtitleNudge.moved(style,.up,pictureWidth:1920,pictureHeight:1080,coarse:true)
    var edge=style; edge.x=0; edge.y=1
    let clamped=SubtitleNudge.moved(SubtitleNudge.moved(edge,.left,pictureWidth:1920,pictureHeight:1080,coarse:true),.up,pictureWidth:1920,pictureHeight:1080,coarse:true)
    return abs(right.x-(0.5+1.0/1920)) < 1e-12 && right.y == style.y && abs(up.y-(0.17+10.0/1080)) < 1e-12 && up.x == style.x
        && clamped.x == 0 && clamped.y == 1 && right.size == style.size
        && SubtitleNudge.direction(keyCode:123) == .left && SubtitleNudge.direction(keyCode:126) == .up && SubtitleNudge.direction(keyCode:49) == nil
}
check("Background music and original-audio mute persist") {
    var q=Project(); q.duration=2000; var m=BackgroundMusic(path:"中文 音乐.mp3",duration:4000); m.start=500; m.sourceStart=100; m.sourceEnd=1600; m.volume=0.4
    q.backgroundMusic=[m]; q.muteVideoAudio=true; try q.validate()
    let copy=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    return copy.music == [m] && copy.isVideoMuted && Project().music.isEmpty && !Project().isVideoMuted
}
check("Music validation rejects reversed ranges, invalid volume and duplicate IDs") {
    var q=Project(); var m=BackgroundMusic(path:"a.mp3",duration:2000); m.sourceEnd=0; q.backgroundMusic=[m]
    let reversed=rejects{try q.validate()}; m.sourceEnd=2000; m.volume = .nan; q.backgroundMusic=[m]
    let volume=rejects{try q.validate()}; m.volume=1; q.backgroundMusic=[m,m]
    return reversed && volume && rejects{try q.validate()}
}
check("Music split keeps source continuity, gain, video and captions") {
    var q=p; var m=BackgroundMusic(path:"music.mp3",duration:8000); m.start=1000; m.sourceStart=2000; m.sourceEnd=5000; m.volume=0.25; q.backgroundMusic=[m]
    let result=try q.cuttingMusic(m.id,at:2500)
    return result.music.count==2 && result.music[0].id==m.id && result.music[1].id != m.id && result.music[0].sourceEnd==3500 && result.music[1].sourceStart==3500 && result.music[1].start==2500 && result.music[1].sourceEnd==5000 && result.music[1].volume==0.25 && result.cues==q.cues && result.clips==q.clips && result.duration==q.duration
}
check("Music trim left and right preserve absolute timeline and source positions") {
    var q=p; var m=BackgroundMusic(path:"music.mp3",duration:8000); m.start=1000; m.sourceStart=2000; m.sourceEnd=5000; q.backgroundMusic=[m]
    let left=try q.cuttingMusic(m.id,at:2500,removeBefore:true).music[0]
    let right=try q.cuttingMusic(m.id,at:2500,removeBefore:false).music[0]
    return left.start==2500 && left.sourceStart==3500 && left.sourceEnd==5000 && right.start==1000 && right.sourceStart==2000 && right.sourceEnd==3500
}
check("Music cuts reject endpoints, missing selection and playhead beyond video") {
    var q=Project(); q.duration=2000; let m=BackgroundMusic(path:"music.mp3",duration:8000); q.backgroundMusic=[m]
    return rejects{_ = try q.cuttingMusic(m.id,at:0)} && rejects{_ = try q.cuttingMusic(m.id,at:2000)} && rejects{_ = try q.cuttingMusic(m.id,at:3000)} && rejects{_ = try q.cuttingMusic(UUID(),at:1000)}
}
check("Long music retains full source range without extending video export duration") {
    var q=Project(); q.duration=41000; var m=BackgroundMusic(path:"two minutes.mp3",duration:120000); m.start=5000; q.backgroundMusic=[m]
    try q.validate()
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    return restored.music[0].sourceEnd==120000 && restored.music[0].duration==120000 && restored.timelineExtent==125000 && restored.duration==41000
}
check("Video track flags preserve legacy defaults and round trip independently") {
    var p=Project()
    let legacy=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    guard !legacy.isVideoLocked && !legacy.isVideoHidden && !legacy.isVideoMuted else { return false }
    p.lockVideoTrack=true; p.hideVideoTrack=true; p.muteVideoAudio=false
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    return restored.isVideoLocked && restored.isVideoHidden && !restored.isVideoMuted
}
check("Project speed preserves editing times and round trips") {
    var p=Project(); p.duration=10000
    guard p.speed==1 && p.exportDuration==10000 else { return false }
    p.playbackRate=2
    let q=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    guard q.speed==2 && q.exportDuration==5000 && q.duration==10000 else { return false }
    p.playbackRate=0.25
    return p.exportDuration==40000
}
check("Reject invalid project speed") {
    [0.0,0.1,3,Double.infinity,Double.nan].allSatisfy { speed in
        var p=Project(); p.playbackRate=speed; return rejects { try p.validate() }
    }
}
check("Media insertion duplicates range with fresh ID and ripples existing subtitles") {
    var p=Project(); var a=VideoClip(path:"a.mp4",duration:4000); a.sourceStart=1000
    let b=VideoClip(path:"b.mp4",duration:2000)
    p=try p.replacingClips([a,b]); p.cues=[Cue(language:.fr,start:3500,end:4000,text:"B")]
    let q=try p.insertingCopy(of:a.id,at:1)
    return q.clips.count==3 && q.clips[1].id != a.id && q.clips[1].sourceStart==1000 && q.duration==8000 && q.cues.count==1 && q.cues[0].start==6500 && p.duration==5000
}
check("Media insertion accepts endpoints and rejects locked or invalid drops") {
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    let id=p.clips[0].id
    guard try p.insertingCopy(of:id,at:0).duration==4000,try p.insertingCopy(of:id,at:1).duration==4000 else { return false }
    guard rejects({ _ = try p.insertingCopy(of:id,at:2) }),rejects({ _ = try p.insertingCopy(of:UUID(),at:0) }) else { return false }
    p.lockVideoTrack=true
    return rejects { _ = try p.insertingCopy(of:id,at:0) }
}
check("PiP tracks retain absolute time and extend duration without moving main captions") {
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    p.cues=[Cue(language:.fr,start:0,end:1000,text:"Main")]
    let q=try p.addingLayer(from:p.clips[0].id,at:1500)
    guard q.duration==3500,q.clips==p.clips,q.cues==p.cues,q.layers[0].id != p.clips[0].id else { return false }
    var layers=q.layers; layers[0].start=500
    let r=try q.replacingLayers(layers)
    let removed=try r.replacingLayers([])
    return r.duration==2500 && r.cues==p.cues && removed.duration==2000
}
check("Dropped files on the new-track zone form one new track without changing the main video") {
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    p=try p.addingLayer(from:p.clips[0].id,at:0)
    var gapped=VideoClip(path:"c.mp4",duration:500); gapped.timelineGap=300
    let q=try p.addingLayerTrack([VideoClip(path:"b.mp4",duration:1000),gapped],at:1500)
    let track=q.layerTracks[0]
    guard q.clips==p.clips,q.layerTracks.count==2,track.count==2,track.map(\.start)==[1500,2500],
          track.allSatisfy({ $0.trackIdentifier==track[0].id && $0.clip.timelineGap==nil }),q.duration==3000 else { return false }
    return rejects({ _ = try p.addingLayerTrack([],at:0) })
}
check("PiP stacking and project persistence preserve independent position and visibility") {
    let p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    let q=try p.addingLayer(from:p.clips[0].id,at:0)
    var r=try q.addingLayer(from:p.clips[0].id,at:100)
    r.videoLayers![0].x=0.3; r.videoLayers![0].scale=0.6; r.videoLayers![0].muted=true
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(r))
    try restored.validate()
    return restored==r && restored.renderPlacements.last?.clip.id==r.layers[0].id && p.layers.isEmpty
}
check("Split layouts give non-overlapping cells in reading order") {
    let column=SplitLayout.column.cells(3), row=SplitLayout.row.cells(3), grid=SplitLayout.grid.cells(4)
    guard SplitLayout.grid.cells(3).isEmpty, SplitLayout.row.cells(5).isEmpty, SplitLayout.column.cells(1).first == VideoFrame(x:0,y:0,width:1,height:1) else { return false }
    // Column: the first video is on top (Y grows upward); row: the first is on the left.
    guard column.map(\.y) == column.map(\.y).sorted(by:>), abs(column[0].y-2.0/3) < 1e-9, row.map(\.x) == row.map(\.x).sorted(), abs(row[2].x-2.0/3) < 1e-9 else { return false }
    guard grid[0] == VideoFrame(x:0,y:0.5,width:0.5,height:0.5), grid[3] == VideoFrame(x:0.5,y:0,width:0.5,height:0.5) else { return false }
    let portrait=CanvasAspect.portrait.size(source:CGSize(width:1920,height:1080)), square=CanvasAspect.square.size(source:CGSize(width:1281,height:721))
    return portrait == CGSize(width:1080,height:1920) && square == CGSize(width:1282,height:1282) && (column+row+grid).allSatisfy(\.isValid)
}
check("Split screen without a main video uses the first as main and starts all at zero") {
    let videos=(0..<3).map { VideoClip(path:"v\($0).mp4",duration:Int64(1000*($0+2))) }
    let p=try Project().addingSplitScreen(videos,layout:.column,canvas:.portrait,at:5000)
    guard p.clips.map(\.id) == [videos[0].id], p.layerTracks.count == 2, p.layers.allSatisfy({ $0.start == 0 }) else { return false }
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    return restored == p && restored.canvas == .portrait && restored.clips[0].frame == SplitLayout.column.cells(3)[0] && p.duration == 4000
}
check("Split screen on an existing project adds separate tracks at the playhead and keeps the main video") {
    var base=try Project().replacingClips([VideoClip(path:"main.mp4",duration:10000)])
    base.cues=[Cue(language:.fr,start:0,end:1000,text:"Main")]
    let videos=(0..<4).map { _ in VideoClip(path:"g.mp4",duration:2000) }
    let p=try base.addingSplitScreen(videos,layout:.grid,canvas:.source,at:3000)
    guard p.clips == base.clips, p.cues == base.cues, p.layerTracks.count == 4, p.layers.allSatisfy({ $0.start == 3000 && $0.clip.frame != nil }), p.canvasAspect == nil else { return false }
    guard rejects({ _ = try base.addingSplitScreen(Array(videos.prefix(3)),layout:.grid,canvas:.source,at:0) }), rejects({ _ = try base.addingSplitScreen([],layout:.row,canvas:.source,at:0) }) else { return false }
    // Reusing a split clip from the media library starts full-canvas again; cutting keeps the cell.
    let copy=try p.addingLayer(from:p.layers[0].id,at:0)
    let cut=try p.cuttingLayer(p.layers[0].id,at:4000)
    guard copy.layers.first(where:{ !p.layers.map(\.id).contains($0.id) })?.clip.frame == nil, cut.layers.filter({ $0.trackIdentifier == p.layers[0].trackIdentifier }).allSatisfy({ $0.clip.frame == p.layers[0].clip.frame }) else { return false }
    var bad=p.layers; bad[0].clip.frame=VideoFrame(x:0.8,y:0,width:0.5,height:1)
    return rejects({ _ = try p.replacingLayers(bad) })
}
check("Crop keeps the inner picture and rejects ranges that leave too little") {
    let crop=VideoCrop(top:0.1,bottom:0.2,left:0,right:0.05)
    guard crop.keptRect(in:CGSize(width:200,height:100)) == CGRect(x:0,y:20,width:190,height:70), crop.isValid, VideoCrop().isEmpty else { return false }
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:1000)])
    var clips=p.clips; clips[0].crop=crop; p=try p.replacingClips(clips)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    guard restored.clips[0].crop == crop else { return false }
    return [VideoCrop(top:0.5),VideoCrop(left:0.45,right:0.46),VideoCrop(bottom:-0.01),VideoCrop(top:.nan)].allSatisfy { bad in
        var c=clips; c[0].crop=bad; return rejects({ _ = try p.replacingClips(c) })
    }
}
check("Auto canvas fits each video whole: column heights and row widths follow the pictures") {
    // 16:9 over 4:3 in a column: equal widths, canvas ratio 1 / (9/16 + 3/4).
    guard let column=SplitLayout.column.fittedCells(aspects:[16.0/9,4.0/3]) else { return false }
    let ratio=1/(9.0/16+3.0/4)
    guard abs(column.canvasRatio-ratio)<1e-9,abs(column.cells[0].y+column.cells[0].height-1)<1e-9,abs(column.cells[1].y)<1e-9 else { return false }
    // Each cell's shape on the canvas equals its video's ratio.
    for (cell,aspect) in zip(column.cells,[16.0/9,4.0/3]) where abs(cell.width*ratio/cell.height-aspect)>1e-9 { return false }
    guard let row=SplitLayout.row.fittedCells(aspects:[16.0/9,9.0/16,1]) else { return false }
    for (cell,aspect) in zip(row.cells,[16.0/9,9.0/16,1]) where abs(cell.width*row.canvasRatio/cell.height-aspect)>1e-9 { return false }
    guard SplitLayout.grid.fittedCells(aspects:[1,1,1]) == nil,SplitLayout.row.fittedCells(aspects:[0]) == nil else { return false }
    let videos=[VideoClip(path:"a.mp4",duration:1000),VideoClip(path:"b.mp4",duration:1000)]
    let p=try Project().addingSplitScreen(videos,layout:.column,canvas:.fitVideos,at:0,aspects:[16.0/9,16.0/9])
    let size=CanvasAspect.fitVideos.size(source:CGSize(width:1920,height:1080),ratio:p.canvasRatio)
    guard p.canvas == .fitVideos,abs(p.canvasRatio!-8.0/9)<1e-9,size == CGSize(width:1706,height:1920) else { return false }
    guard rejects({ _ = try Project().addingSplitScreen(videos,layout:.column,canvas:.fitVideos,at:0) }) else { return false }
    var bad=p; bad.canvasRatio = .infinity
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    return rejects({ try bad.validate() }) && restored == p
}
check("A shorter split cell holds its last frame until the project ends") {
    let p=try Project().addingSplitScreen([VideoClip(path:"short.mp4",duration:2000),VideoClip(path:"long.mp4",duration:6000)],layout:.column,canvas:.portrait,at:0)
    let short=p.renderPlacements.first { $0.clip.duration == 2000 }!,long=p.renderPlacements.first { $0.clip.duration == 6000 }!
    guard p.duration == 6000,p.visibleEnd(of:short) == 6000,p.visibleEnd(of:long) == 6000,p.splitDividers(at:4000).count == 1 else { return false }
    // An earlier piece of a cut track ends at its own end; only the track's last piece holds.
    let cut=try p.cuttingLayer(p.layers.first { $0.clip.duration == 6000 }?.id ?? p.clips[0].id,at:3000)
    let pieces=cut.renderPlacements.filter { $0.clip.path == "long.mp4" }.sorted { $0.start<$1.start }
    let plain=try Project().replacingClips([VideoClip(path:"a",duration:1000)])
    return pieces.count == 2 && cut.visibleEnd(of:pieces[0]) == 3000 && cut.visibleEnd(of:pieces[1]) == 6000 && plain.visibleEnd(of:plain.placements[0]) == 1000
}
check("Split dividers move the shared edge, keep minimum sizes and follow cut pieces") {
    let videos=(0..<2).map { _ in VideoClip(path:"v.mp4",duration:4000) }
    var p=try Project().addingSplitScreen(videos,layout:.column,canvas:.portrait,at:0)
    p=try p.cuttingLayer(p.layers[0].id,at:2000)
    let dividers=p.splitDividers(at:1000)
    guard dividers.count == 1,let d=dividers.first,!d.vertical,abs(d.position-0.5)<1e-9,d.before.count == 1,d.after == [p.clips[0].id] else { return false }
    let moved=try p.movingSplitDivider(d,to:0.3)
    // Top (main) cell grows down to 0.3; both pieces of the cut bottom track shrink together.
    guard moved.clips[0].frame == VideoFrame(x:0,y:0.3,width:1,height:0.7),moved.layers.count == 2,
          moved.layers.allSatisfy({ $0.clip.frame == VideoFrame(x:0,y:0,width:1,height:0.3) }) else { return false }
    let clamped=try p.movingSplitDivider(d,to:-1)
    guard abs(clamped.clips[0].frame!.y-0.05)<1e-9,clamped.splitDividers(at:3000).count == 1 else { return false }
    // 2 × 2: one vertical and one horizontal line, each spanning both rows/columns.
    let grid=try Project().addingSplitScreen((0..<4).map { _ in VideoClip(path:"g.mp4",duration:1000) },layout:.grid,canvas:.source,at:0)
    let lines=grid.splitDividers(at:0)
    guard lines.count == 2,lines.allSatisfy({ $0.before.count == 2 && $0.after.count == 2 && $0.from == 0 && $0.to == 1 }) else { return false }
    let wide=try grid.movingSplitDivider(lines.first { $0.vertical }!,to:0.6)
    guard wide.allClips.filter({ $0.frame!.x == 0 }).allSatisfy({ abs($0.frame!.width-0.6)<1e-9 }) else { return false }
    // Hidden tracks and times without split clips have no dividers.
    var hidden=p; for i in hidden.videoLayers!.indices { hidden.videoLayers![i].hidden=true }
    let plain=try Project().replacingClips([VideoClip(path:"a",duration:1)])
    return hidden.splitDividers(at:1000).isEmpty && p.splitDividers(at:5000).isEmpty && plain.splitDividers(at:0).isEmpty
}
check("Ending together trims longer split videos to the shortest without moving other clips") {
    // Main 6 s with a following main clip, split layers of 4 s and 9 s starting at 0.
    var p=try Project().replacingClips([VideoClip(path:"main.mp4",duration:6000),VideoClip(path:"after.mp4",duration:2000)])
    var cells=p.clips; cells[0].frame=SplitLayout.row.cells(3)[0]; p=try p.replacingClips(cells)
    p.cues=[Cue(language:.fr,start:6500,end:7000,text:"After")]
    var short=VideoLayer(clip:VideoClip(path:"s.mp4",duration:4000),start:0); short.clip.frame=SplitLayout.row.cells(3)[1]
    var long=VideoLayer(clip:VideoClip(path:"l.mp4",duration:9000),start:0); long.clip.frame=SplitLayout.row.cells(3)[2]; long.clip.effects.fadeOut=3000
    p=try p.replacingLayers([short,long])
    guard p.splitGroup(containing:short.id).count == 3 else { return false }
    let q=try p.endingTogether(with:long.id)
    guard q.clips[0].duration == 4000,q.placements[1].start == 6000,q.placements[1].clip.gap == 2000,q.cues == p.cues,
          q.layers.first(where:{ $0.id == long.id })?.end == 4000,q.layers.first(where:{ $0.id == long.id })?.clip.effects.fadeOut == 3000,
          q.layers.first(where:{ $0.id == short.id })?.end == 4000 else { return false }
    // A cut track counts by its last piece; a lone or locked video is rejected.
    let cut=try p.cuttingLayer(long.id,at:2000)
    guard cut.splitGroup(containing:short.id).count == 3,(try cut.endingTogether(with:short.id)).layers.map(\.end).max() == 4000 else { return false }
    var locked=p; for i in locked.videoLayers!.indices { locked.videoLayers![i].locked=true }
    let lone=try Project().replacingClips([VideoClip(path:"a.mp4",duration:1000)])
    return rejects({ _ = try locked.endingTogether(with:short.id) }) && rejects({ _ = try lone.endingTogether(with:lone.clips[0].id) })
}
check("Deleting a subtitle file removes that language's cues and row, keeps others, text tracks and styles") {
    var p=Project(); p.duration=10000; p.generationLanguages=GenerationLanguages(source:.fr,target:.zh)
    var track=TextTrack(name:"Title"); track.style.size=40; p.textTracks=[track]
    p.cues=[Cue(language:.fr,start:0,end:1000,text:"Bonjour"),Cue(language:.zh,start:0,end:1000,text:"你好"),Cue(language:.zh,start:2000,end:3000,text:"标题",trackID:track.id)]
    var style=p.chineseStyle; style.size=48; p.applyStyle(style,to:.zh)
    let q=p.removingSubtitleLanguage(.zh)
    guard q.subtitleLanguages == [.fr],q.cues.map(\.text) == ["Bonjour","标题"],q.chineseStyle.size == 48,q.tracks == p.tracks else { return false }
    let none=q.removingSubtitleLanguage(.fr)
    guard none.subtitleLanguages.isEmpty,none.cues.map(\.text) == ["标题"] else { return false }
    // A cue of a deleted language (e.g. pasted or generated) shows its row again; generation restores the pair.
    var back=none; back.cues.append(Cue(language:.zh,start:4000,end:5000,text:"回来"))
    var regenerated=none; regenerated.restoreSubtitleLanguages([.fr,.zh])
    guard back.subtitleLanguages == [.zh],regenerated.subtitleLanguages == [.fr,.zh],regenerated.removedSubtitleLanguages == nil else { return false }
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(none))
    var legacy=try JSONSerialization.jsonObject(with:JSONEncoder().encode(p)) as! [String:Any]; legacy.removeValue(forKey:"removedSubtitleLanguages")
    let old=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:legacy))
    return restored == none && old.subtitleLanguages == [.fr,.zh]
}
check("Adding text where the track is busy creates another track so several texts show at once") {
    var p=Project(); p.duration=10000
    // No track yet: the first text creates one.
    let (first,a)=try p.addingText(at:1000,trackID:nil)
    guard first.tracks.count == 1,a.trackID == first.tracks[0].id else { return false }
    p=first; p.textTracks![0].style.size=44; p.textTracks![0].style.font="Georgia"
    // Same time, same track: a second track copies the look at a different height.
    let (second,b)=try p.addingText(at:1500,trackID:p.tracks[0].id)
    let newTrack=second.tracks.first { $0.id == b.trackID }!
    guard second.tracks.count == 2,newTrack.style.size == 44,newTrack.style.font == "Georgia",abs(newTrack.style.y-p.tracks[0].style.y)>=0.1,
          second.active(at:1600).count == 2 else { return false }
    let (third,c)=try second.addingText(at:1600,trackID:newTrack.id)
    let heights=third.tracks.map(\.style.y)
    guard third.tracks.count == 3,Set(heights.map { Int($0*100) }).count == 3,third.active(at:1700).count == 3 else { return false }
    // A free moment on the chosen track reuses it.
    let (later,d)=try third.addingText(at:5000,trackID:p.tracks[0].id)
    guard later.tracks.count == 3,d.trackID == p.tracks[0].id,c.trackID != nil else { return false }
    return rejects({ _ = try p.addingText(at:10000,trackID:nil) })
}
check("Projects saved before split screen decode with full-canvas clips and source canvas") {
    var legacy=try Project().replacingClips([VideoClip(path:"a.mp4",duration:1000)])
    legacy=try legacy.addingLayer(from:legacy.clips[0].id,at:0)
    var json=try JSONSerialization.jsonObject(with:JSONEncoder().encode(legacy)) as! [String:Any]
    json.removeValue(forKey:"canvasAspect")
    let restored=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:json))
    return restored.canvas == .source && restored.allClips.allSatisfy { $0.frame == nil && $0.crop == nil }
}
check("PiP rejects invalid geometry and IDs, survives deleting main video") {
    let p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    let q=try p.addingLayer(from:p.clips[0].id,at:1000)
    var bad=q.layers; bad[0].scale=0
    guard rejects({ _ = try q.replacingLayers(bad) }) else { return false }
    bad=q.layers; bad[0].clip.id=p.clips[0].id
    guard rejects({ _ = try q.replacingLayers(bad) }) else { return false }
    let r=try q.replacingClips([])
    return r.duration==3000 && r.clips.isEmpty && r.allClips.count==1 && !r.videoPath.isEmpty
}
check("PiP lock defaults off in legacy projects and persists independently") {
    var layer=VideoLayer(clip:VideoClip(path:"a.mp4",duration:2000),start:0)
    let legacy=try JSONDecoder().decode(VideoLayer.self,from:JSONEncoder().encode(layer))
    guard !legacy.isLocked else { return false }
    layer.locked=true; layer.hidden=true; layer.muted=true
    let restored=try JSONDecoder().decode(VideoLayer.self,from:JSONEncoder().encode(layer))
    return restored.isLocked && restored.hidden && restored.muted && restored==layer
}
check("Multiple clips share a track and splitting preserves its row and timing") {
    let base=try Project().replacingClips([VideoClip(path:"main.mp4",duration:5000)])
    let p=try base.addingLayer(from:base.clips[0].id,at:1000)
    let split=try p.cuttingLayer(p.layers[0].id,at:3000)
    guard split.layerTracks.count==1,split.layerTracks[0].count==2,split.layers[1].clip.sourceStart==2000,split.duration==6000 else { return false }
    let appended=try split.addingLayer(from:base.clips[0].id,at:6000,trackID:split.layers[0].trackIdentifier)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(appended)); try restored.validate()
    let deleted=try restored.replacingLayers(Array(restored.layers.dropFirst()))
    return deleted.layerTracks.count==1 && deleted.layerTracks[0].count==2 && restored==appended
}
check("Same-track collisions and locked destinations reject edits without moving captions") {
    var base=try Project().replacingClips([VideoClip(path:"main.mp4",duration:5000)])
    base.cues=[Cue(language:.zh,start:1000,end:2000,text:"字幕")]
    let p=try base.addingLayer(from:base.clips[0].id,at:0)
    let id=p.layers[0].trackIdentifier
    guard rejects({ _ = try p.addingLayer(from:base.clips[0].id,at:4000,trackID:id) }) else { return false }
    var locked=p; locked.videoLayers?[0].locked=true
    guard rejects({ _ = try locked.addingLayer(from:base.clips[0].id,at:5000,trackID:id) }) else { return false }
    let split=try p.cuttingLayer(p.layers[0].id,at:2000)
    var collision=split.layers[1]; collision.start=1000
    return rejects({ _ = try split.replacingLayer(collision) }) && split.cues==base.cues
}
check("Moving between video tracks preserves destination order and inherited controls") {
    let base=try Project().replacingClips([VideoClip(path:"main.mp4",duration:2000)])
    let first=try base.addingLayer(from:base.clips[0].id,at:0)
    let p=try first.addingLayer(from:base.clips[0].id,at:4000)
    var moved=p.layers[0]; moved.trackID=p.layers[1].trackIdentifier; moved.start=2000
    let q=try p.replacingLayer(moved)
    return q.layerTracks.count==1 && q.layerTracks[0].count==2 && q.layerTracks[0][1].id==moved.id && q.layers.allSatisfy{$0.scale==1 && $0.x==0.5 && $0.y==0.5}
}
check("Main video can start at five seconds with captions and persistence") {
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    p.cues=[Cue(language:.fr,start:200,end:900,text:"Caption")]
    let q=try p.movingMainClip(p.clips[0].id,to:5000)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q)); try restored.validate()
    let split=try q.splittingClip(q.clips[0].id,at:6000)
    return q.placements[0].start==5000 && q.duration==7000 && q.cues[0].start==5200 && restored==q && split.placements.map(\.start)==[5000,6000] && split.duration==7000
}
check("Main movement keeps other video and music positions and rejects collision or lock") {
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000),VideoClip(path:"b.mp4",duration:2000)])
    let a=p.clips[0].id,b=p.clips[1].id
    p.backgroundMusic=[BackgroundMusic(path:"music.mp3",duration:10000)]
    guard rejects({ _ = try p.movingMainClip(a,to:1000) }) else { return false }
    let q=try p.movingMainClip(a,to:5000)
    guard q.placements.first(where:{$0.clip.id==b})?.start==2000,q.placements.first(where:{$0.clip.id==a})?.start==5000,q.music==p.music else { return false }
    let layer=try q.addingLayer(from:a,at:0)
    guard layer.layers[0].clip.gap==0 else { return false }
    var locked=p; locked.lockVideoTrack=true
    return rejects { _ = try locked.movingMainClip(a,to:5000) }
}
check("Timeline transfer moves original clip to new track without rippling others") {
    var p=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000),VideoClip(path:"b.mp4",duration:2000)])
    p.cues=[Cue(language:.fr,start:2500,end:3000,text:"Caption")]
    let id=p.clips[0].id,other=p.clips[1].id
    let q=try p.transferringClip(id,to:.newTrack,at:5000)
    guard q.layers.count==1,q.layers[0].id==id,q.layers[0].start==5000,q.placements[0].clip.id==other,q.placements[0].start==2000,q.cues==p.cues else { return false }
    let r=try q.transferringClip(id,to:.main,at:0)
    return r.layers.isEmpty && r.placements.map(\.start)==[0,2000] && r.clips.map(\.id)==p.clips.map(\.id)
}
check("Transfer into existing track inherits controls and rejects occupied or locked destinations") {
    let base=try Project().replacingClips([VideoClip(path:"a.mp4",duration:2000)])
    var p=try base.addingLayer(from:base.clips[0].id,at:0)
    p.videoLayers?[0].muted=true
    let track=p.layers[0].trackIdentifier,id=p.clips[0].id
    guard rejects({ _ = try p.transferringClip(id,to:.track(track),at:1000) }) else { return false }
    let q=try p.transferringClip(id,to:.track(track),at:2000)
    guard q.clips.isEmpty,q.layerTracks.count==1,q.layerTracks[0].count==2,q.layers.allSatisfy({$0.muted}) else { return false }
    var locked=p; locked.videoLayers?[0].locked=true
    return rejects { _ = try locked.transferringClip(id,to:.track(track),at:2000) }
}
check("Moving one split clip to a new track preserves the original track and locked main") {
    let base=try Project().replacingClips([VideoClip(path:"a.mp4",duration:4000)])
    let p=try base.addingLayer(from:base.clips[0].id,at:0)
    var split=try p.cuttingLayer(p.layers[0].id,at:2000); split.lockVideoTrack=true
    let q=try split.transferringClip(split.layers[0].id,to:.newTrack,at:0)
    return q.layerTracks.count==2 && q.layerTracks[0][0].id==split.layers[0].id && q.layerTracks[0][0].trackIdentifier != split.layerTracks[0][0].trackIdentifier && q.clips==split.clips
}
check("Multilingual project persists English style visibility and language pair") {
    var q=Project(); q.duration=1000; q.generationLanguages=GenerationLanguages(source:.en,target:.fr)
    q.cues=[Cue(language:.en,start:0,end:1000,text:"Hello"),Cue(language:.fr,start:0,end:1000,text:"Bonjour")]
    var style=SubtitleStyle.standard(.en); style.size=80; q.applyStyle(style,to:.en); q.setVisible(false,for:.en)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    try restored.validate()
    return restored == q && restored.subtitleLanguages == [.en,.fr] && restored.displayedCues.count == 1 && restored.style(for:q.cues[0]).size == 80
}
check("English and French translation retain punctuation timing and reject missing IDs") {
    let source=[Cue(language:.fr,start:100,end:900,text:"Bonjour")]
    let en=try Translator.merge([Translation(id:source[0].id,text:"Hello,\nworld!")],source:source,target:.en)
    let fr=try Translator.merge([Translation(id:source[0].id,text:"C’est vrai !")],source:source,target:.fr)
    return en[0].text == "Hello, world!" && en[0].language == .en && en[0].start == 100 && fr[0].language == .fr && rejects { _ = try Translator.merge([],source:source,target:.en) }
}
check("Legacy project and same-language generation keep compatible track counts") {
    var q=Project(); q.generationLanguages=GenerationLanguages(source:.en,target:.en)
    guard q.subtitleLanguages == [.en] else { return false }
    var json=try JSONSerialization.jsonObject(with:JSONEncoder().encode(q)) as! [String:Any]
    json.removeValue(forKey:"generationLanguages"); json.removeValue(forKey:"englishStyle"); json.removeValue(forKey:"showEnglish")
    let old=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:json))
    return old.subtitleLanguages == [.fr,.zh] && old.visible(.en)
}
check("Locked and hidden text tracks and locked languages survive saving; older projects decode unlocked") {
    var q=p; var track=TextTrack(name:"T"); track.locked=true; track.hidden=true; q.textTracks=[track]
    q.cues.append(Cue(language:.zh,start:0,end:1000,text:"文字",trackID:track.id)); q.setLocked(true,for:.fr)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    var legacy=try JSONSerialization.jsonObject(with:JSONEncoder().encode(q)) as! [String:Any]
    legacy.removeValue(forKey:"lockedSubtitleLanguages")
    legacy["textTracks"]=(legacy["textTracks"] as! [[String:Any]]).map { var t=$0; t.removeValue(forKey:"locked"); t.removeValue(forKey:"hidden"); return t }
    let old=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:legacy))
    return restored == q && restored.isLocked(.fr) && !restored.isLocked(.zh) && restored.isLocked(q.cues.last!)
        && !restored.visible(q.cues.last!) && restored.active(at:500).allSatisfy { $0.trackID == nil }
        && !old.isLocked(.fr) && !old.tracks[0].isLocked && old.visible(q.cues.last!)
}
check("Locked rows reject cue, style and delete changes but allow lock toggles and other rows") {
    var q=p; let track=TextTrack(name:"T"); q.textTracks=[track]
    q.cues.append(Cue(language:.zh,start:0,end:1000,text:"文字",trackID:track.id))
    q.setLocked(true,for:.fr); q.textTracks![0].locked=true
    var moved=q; moved.cues[0].start=100
    var styled=q; styled.frenchStyle.size=40
    var trackStyled=q; trackStyled.textTracks![0].style.size=40
    var hidden=q; hidden.textTracks![0].hidden=true
    var unlocked=q; unlocked.setLocked(false,for:.fr)
    var other=q; other.cues.append(Cue(language:.zh,start:0,end:1000,text:"中"))
    return q.lockedRowChanged(in:moved) && q.lockedRowChanged(in:styled) && q.lockedRowChanged(in:trackStyled)
        && q.lockedRowChanged(in:q.removingSubtitleLanguage(.fr)) && !q.lockedRowChanged(in:hidden)
        && !q.lockedRowChanged(in:unlocked) && !q.lockedRowChanged(in:other) && !q.lockedRowChanged(in:q.removingSubtitleLanguage(.zh))
}
check("MP4 cover persists, stays optional for old projects and never points past a trimmed end") {
    var p=Project(); p.duration=5000; p.cover=VideoCover(time:4800)
    let restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    var legacy=try JSONSerialization.jsonObject(with:JSONEncoder().encode(p)) as! [String:Any]; legacy.removeValue(forKey:"cover")
    let old=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:legacy))
    return restored.cover == VideoCover(time:4800) && old.cover == nil
        && VideoCover(time:4800).frameTime(duration:3000) == 2999 && VideoCover(time:-5).frameTime(duration:3000) == 0
        && VideoCover(imagePath:"").isEmpty && !VideoCover(imagePath:"/a.png").isEmpty
}
check("Only an image cover with the switch on replaces the picture; older covers keep the video") {
    let on=VideoCover(imagePath:"/a.png",replacesPicture:true)
    let legacy=try JSONDecoder().decode(VideoCover.self,from:Data(#"{"imagePath":"/a.png"}"#.utf8))
    return on.replacementImagePath == "/a.png" && legacy.replacementImagePath == nil
        && VideoCover(time:1000,replacesPicture:true).replacementImagePath == nil && VideoCover(imagePath:"",replacesPicture:true).replacementImagePath == nil
}
check("Export bitrate follows the sources between a floor and the former per-pixel ceiling") {
    let still=ExportBitRate.target(width:1024,height:1024,hdr:false,sourceRate:400_000)
    let busy=ExportBitRate.target(width:1920,height:1080,hdr:false,sourceRate:30_000_000)
    let typical=ExportBitRate.target(width:1920,height:1080,hdr:false,sourceRate:5_000_000)
    // Two 4 Mbps cells side by side from 0–5 s, a third clip later alone.
    let peak=ExportBitRate.peakSourceRate([(0,5000,4_000_000),(0,5000,4_000_000),(5000,9000,3_000_000)])
    return still == 800_000 && busy == 1920*1080*6 && typical == 7_500_000 && peak == 8_000_000
        && ExportBitRate.target(width:1920,height:1080,hdr:false,sourceRate:0) == 1920*1080*6
        && ExportBitRate.target(width:1920,height:1080,hdr:false,sourceRate:20_000_000,stillPicture:true) == 518_400
        && ExportBitRate.target(width:1024,height:1024,hdr:false,sourceRate:0,stillPicture:true) == 300_000
        && ExportBitRate.keyFrameInterval(stillPicture:true) == 30 && ExportBitRate.keyFrameInterval(stillPicture:false) == 5
        && ExportBitRate.target(width:3840,height:2160,hdr:true,sourceRate:1_000_000) == Int(3840.0*2160*1.2)
}
check("Exported subtitle files: one per language with cues, export speed applied, text tracks and removed rows left out") {
    var p=Project(); p.duration=10000; p.playbackRate=2
    let track=TextTrack(name:"T")
    p.textTracks=[track]
    p.cues=[Cue(language:.fr,start:2000,end:4000,text:"B"),Cue(language:.fr,start:0,end:1000,text:"A"),Cue(language:.zh,start:9000,end:12000,text:"尾"),
            Cue(language:.zh,start:12000,end:13000,text:"超出"),Cue(language:.en,start:0,end:1000,text:"Title",trackID:track.id)]
    let files=p.subtitleFiles()
    guard files.map(\.language) == [.fr,.zh],files[0].cues.map(\.text) == ["A","B"],files[0].cues[1].start == 1000,files[0].cues[1].end == 2000,
          files[1].cues.count == 1,files[1].cues[0].end == 5000 else { return false }
    return p.removingSubtitleLanguage(.zh).subtitleFiles().map(\.language) == [.fr]
}
check("Active cue lookup matches displayedCues ordering and hidden-track filtering") {
    var q=Project(); q.duration=100_000
    var visibleTrack=TextTrack(name:"Visible"), hiddenTrack=TextTrack(name:"Hidden"); hiddenTrack.hidden=true
    q.textTracks=[visibleTrack,hiddenTrack]
    var cues: [Cue]=[]
    for i in 0..<200 {
        let start=Int64(i*400), end=start+350
        cues.append(Cue(language:.zh,start:start,end:end,text:"中\(i)"))
        cues.append(Cue(language:.fr,start:start,end:end,text:"Fr \(i)"))
        cues.append(Cue(language:.en,start:start,end:end,text:"En \(i)"))
    }
    cues.append(Cue(language:.zh,start:2000,end:2350,text:"Track",trackID:visibleTrack.id))
    cues.append(Cue(language:.zh,start:2000,end:2350,text:"Hidden",trackID:hiddenTrack.id))
    q.cues=cues; q.showEnglish=false
    try q.validate()
    let active=q.active(at:2100)
    let expected=q.displayedCues.filter { $0.start <= 2100 && 2100 < $0.end }
    var dupTrack=q; dupTrack.textTracks=[visibleTrack,visibleTrack]
    var missingTrack=q; missingTrack.cues.append(Cue(language:.zh,start:90_000,end:91_000,text:"Bad",trackID:UUID()))
    return active == expected && active.count == 3 && active.map(\.language) == [.fr,.zh,.zh]
        && rejects { try dupTrack.validate() } && rejects { try missingTrack.validate() }
}

check("Beat detector finds a 120 BPM click track and its beat times") {
    let rate=22050.0; var samples=[Float](repeating:0,count:Int(rate*12))
    var seed: UInt32=7
    for i in samples.indices { seed=seed &* 1664525 &+ 1013904223; samples[i]=Float(Int(seed>>16)%2000-1000)/40000 }
    var clicks: [Int64]=[]
    for k in 0..<24 {
        let start=Int((0.25+Double(k)*0.5)*rate); clicks.append(Int64((0.25+Double(k)*0.5)*1000))
        for j in 0..<Int(rate*0.03) where start+j<samples.count { samples[start+j]+=Float(sin(Double(j)*0.9))*Float(exp(-Double(j)/200)) }
    }
    guard let result=BeatDetector.analyze(samples:samples,sampleRate:rate),abs(result.bpm-120)<2 else { return false }
    let matched=result.beats.filter { beat in clicks.contains { abs($0-beat)<=40 } }.count
    return matched>=20 && result.beats.count<=26
}
check("Silence has no beats") { BeatDetector.analyze(samples:[Float](repeating:0,count:22050*4),sampleRate:22050) == nil }
check("Auto cut to beat lands cuts on beats, keeps captions with clips and respects locks") {
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:5300),VideoClip(path:"/b.mov",duration:2100),VideoClip(path:"/c.mov",duration:700)])
    q.cues=[Cue(language:.fr,start:5400,end:6000,text:"b")]
    let points=Project.cutPoints(beats:stride(from:Int64(0),to:20_000,by:500).map{$0},every:2)
    guard points.prefix(3) == [0,1000,2000] else { return false }
    let (cut,aligned)=try q.cuttingToBeat(points)
    let ends=cut.placements.map(\.end)
    // c (700 ms) cannot reach the next beat and keeps its length.
    guard aligned == 2,ends == [5000,7000,7700],cut.clips[1].sourceStart == 0,cut.cues.first?.start == 5100 else { return false }
    let (montage,_)=try q.cuttingToBeat(points,maxPointsPerClip:1)
    var locked=q; locked.lockVideoTrack=true
    return montage.placements.map(\.end) == [1000,2000,2700] && rejects { _ = try locked.cuttingToBeat(points) }
}
check("Cube LUT parser reads 3D and 1D tables, rejects bad files and resamples large cubes") {
    var text="TITLE \"t\"\n# comment\nLUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
    for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { text+="\(1-r) \(g) \(b)\n" } } }
    let lut=try CubeLUT.parse(text)
    guard lut.size == 2,lut.data.count == 32,lut.data[0] == 1,lut.data[4] == 0,abs(lut.sample(SIMD3(0.25,0.5,1)).x-0.75)<1e-9 else { return false }
    let oneD=try CubeLUT.parse("LUT_1D_SIZE 2\n0 0 0\n0.5 1 1\n")
    guard oneD.size == 33,abs(oneD.sample(SIMD3(1,0.5,0)).x-0.5)<1e-6,abs(oneD.sample(SIMD3(1,0.5,0)).y-0.5)<1e-6 else { return false }
    var big="LUT_3D_SIZE 65\n"; for b in 0..<65 { for g in 0..<65 { for r in 0..<65 { big+="\(Double(r)/64) \(Double(g)/64) \(Double(b)/64)\n" } } }
    let resampled=try CubeLUT.parse(big)
    return resampled.size == 33 && abs(resampled.sample(SIMD3(0.3,0.6,0.9)).z-0.9)<1e-3
        && rejects { _ = try CubeLUT.parse("LUT_3D_SIZE 2\n0 0 0\n") } && rejects { _ = try CubeLUT.parse("LUT_3D_SIZE 2\nDOMAIN_MAX 2 2 2\n") }
}
check("Built-in looks stay in range and black-and-white has no colour") {
    BuiltInLook.allCases.allSatisfy { look in
        let lut=CubeLUT.bake(look,size:9); return lut.data.allSatisfy { $0>=0 && $0<=1 }
    } && { let c=BuiltInLook.blackWhite.map(SIMD3(0.9,0.2,0.1)); return c.x == c.y && c.y == c.z }()
}
check("Clip looks persist, copy through splits and old projects decode without one") {
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:4000)])
    var clips=q.clips; clips[0].look=ColorLook(builtIn:.tealOrange,intensity:0.6); q=try q.replacingClips(clips)
    let split=try q.splittingClip(q.clips[0].id,at:2000)
    var bad=q; bad.videoClips![0].look=ColorLook(builtIn:.vivid,intensity:1.5)
    var data=try JSONSerialization.jsonObject(with:JSONEncoder().encode(q)) as! [String:Any]
    var list=data["videoClips"] as! [[String:Any]]; list[0].removeValue(forKey:"look"); data["videoClips"]=list
    let legacy=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:data))
    return try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q)) == q && split.clips.allSatisfy { $0.look == q.clips[0].look }
        && legacy.clips[0].look == nil && rejects { try bad.validate() }
}
check("Agent tools edit through validated project operations") {
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:4000),VideoClip(path:"/b.mov",duration:3000)])
    q.cues=[Cue(language:.fr,start:4500,end:5000,text:"Salut")]
    let a=q.clips[0].id.uuidString,b=q.clips[1].id.uuidString
    q=try AgentTools.apply("add_subtitle",["language":"zh","start_ms":100,"end_ms":900,"text":"你好\n世界"],to:q).project
    guard q.cues.contains(where:{ $0.text == "你好，世界" }) else { return false }
    q=try AgentTools.apply("set_look",["clip_ids":["all"],"look":"warmFilm","intensity":0.5],to:q).project
    guard q.clips.allSatisfy({ $0.look == ColorLook(builtIn:.warmFilm,intensity:0.5) }) else { return false }
    q=try AgentTools.apply("move_clip",["clip_id":b,"index":0],to:q).project
    guard q.clips.first?.id.uuidString == b,q.cues.first(where:{ $0.language == .fr })?.start == 500 else { return false }
    q=try AgentTools.apply("delete_clip",["clip_id":a],to:q).project
    let summary=AgentTools.summary(q,playhead:10)
    return q.duration == 3000 && (summary["main_track"] as? [Any])?.count == 1
        && rejects { _ = try AgentTools.apply("add_subtitle",["language":"fr","start_ms":400,"end_ms":800,"text":"x"],to:q) }
        && rejects { _ = try AgentTools.apply("set_look",["clip_ids":["all"],"look":"/etc/passwd"],to:q) }
        && rejects { _ = try AgentTools.apply("rm_rf",[:],to:q) }
        && JSONSerialization.isValidJSONObject(["tools":AgentTools.definitions]) && JSONSerialization.isValidJSONObject(summary)
}

check("Clip speed changes timeline length and carries captions and later clips") {
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:4000),VideoClip(path:"/b.mov",duration:2000)])
    q.cues=[Cue(language:.fr,start:2000,end:3000,text:"a"),Cue(language:.fr,start:4500,end:5000,text:"b")]
    var clips=q.clips; clips[0]=clips[0].withSpeed(2); let fast=try q.replacingClips(clips)
    clips=q.clips; clips[0]=clips[0].withSpeed(0.5); let slow=try q.replacingClips(clips)
    guard fast.duration == 4000,fast.cues.map(\.start) == [1000,2500],fast.cues.map(\.end) == [1500,3000],
          slow.duration == 10000,slow.cues.map(\.start) == [4000,8500] else { return false }
    // Split and trim at the playhead keep the speed and land on the right source frame.
    let split=try fast.splittingClip(fast.clips[0].id,at:500)
    let trimmed=try fast.trimmingClip(fast.clips[0].id,at:1000,removeBefore:true)
    var bad=q; bad.videoClips![0].speed=20
    return split.clips[0].sourceEnd == 1000 && split.clips[1].speed == 2 && split.duration == 4000
        && trimmed.clips[0].sourceStart == 2000 && trimmed.cues.first?.start == 0 && rejects { try bad.validate() }
}
check("Speed ramp maps source and timeline consistently and survives splits") {
    let base=VideoClip(path:"/a.mov",duration:6000)
    var all=true
    for preset in SpeedRampPreset.allCases {
        let clip=base.withRamp(preset.points(sourceStart:0,sourceEnd:6000))
        guard clip.isSpeedValid,clip.duration == clip.speedSegments.reduce(0,{ $0+$1.duration }) else { return false }
        for o in stride(from:Int64(0),to:clip.duration,by:97) where abs(clip.timelineOffset(ofSource:clip.sourceTime(atOffset:o))-o)>3 { all=false }
    }
    let hero=base.withRamp(SpeedRampPreset.hero.points(sourceStart:0,sourceEnd:6000))
    guard all,hero.duration>4000,hero.speed(atSource:3000) == 0.25 else { return false }
    var q=try Project().replacingClips([hero])
    q.cues=[Cue(language:.fr,start:1000,end:2000,text:"x")]
    let split=try q.splittingClip(hero.id,at:hero.duration/2)
    var unsorted=hero; unsorted.speedRamp=[SpeedPoint(time:3000,speed:1),SpeedPoint(time:1000,speed:2)]
    var layered=try Project().replacingClips([VideoClip(path:"/m.mov",duration:20000)]).replacingLayers([VideoLayer(clip:hero,start:1000)])
    layered=try layered.cuttingLayer(hero.id,at:1000+hero.duration/3)
    return abs(split.duration-q.duration)<=3 && split.clips.allSatisfy { $0.speedRamp == hero.speedRamp } && split.cues.first?.start == 1000
        && !unsorted.isSpeedValid && layered.layers.count == 2 && layered.layers[1].start == layered.layers[0].end
}
check("Old projects without speed fields keep their timing") {
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:3000)])
    var data=try JSONSerialization.jsonObject(with:JSONEncoder().encode(q)) as! [String:Any]
    var list=data["videoClips"] as! [[String:Any]]; list[0].removeValue(forKey:"speed"); list[0].removeValue(forKey:"speedRamp"); data["videoClips"]=list
    let legacy=try JSONDecoder().decode(Project.self,from:JSONSerialization.data(withJSONObject:data))
    q.videoClips![0]=q.clips[0].withSpeed(1.5)
    let saved=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(q))
    return legacy.clips[0].speed == nil && legacy.duration == 3000 && !legacy.clips[0].hasSpeedChange && saved.clips[0].speed == 1.5
}
check("Agent speed tools set constant speed and ramps") {
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:4000)])
    let id=q.clips[0].id.uuidString
    q=try AgentTools.apply("set_speed",["clip_ids":[id],"speed":2],to:q).project
    guard q.duration == 2000 else { return false }
    q=try AgentTools.apply("set_speed_ramp",["clip_id":id,"preset":"bulletTime"],to:q).project
    guard q.clips[0].speed == nil,q.clips[0].speedRamp?.count == 6 else { return false }
    q=try AgentTools.apply("set_speed_ramp",["clip_id":id,"points":[["source_ms":0,"speed":1],["source_ms":4000,"speed":4]]],to:q).project
    let ramped=q.clips[0]
    q=try AgentTools.apply("set_speed_ramp",["clip_id":id,"remove":true],to:q).project
    return ramped.speed(atSource:2000) == 2.5 && q.duration == 4000
        && rejects { _ = try AgentTools.apply("set_speed",["clip_ids":[id],"speed":50],to:q) }
}

check("Footage queries map Chinese, French and English words to vision labels") {
    let known: Set<String>=["dog","canine","sky","blue_sky","night_sky","beach","sunset_sunrise","car"]
    let zh=FootageQuery("海边的日落",knownLabels:known),fr=FootageQuery("un chien sur la plage",knownLabels:known)
    let en=FootageQuery("blue skies and the dogs",knownLabels:known),odd=FootageQuery("puppy",knownLabels:known)
    let small=FootageQuery("小狗",knownLabels:known)
    return zh.concepts["beach"] == 1 && zh.concepts["sunset_sunrise"] == 1 && zh.concepts["dog"] == nil
        && fr.concepts["dog"] == 1 && fr.concepts["beach"] == 1 && fr.unmatched.isEmpty
        && en.concepts["sky"] == 1 && en.concepts["blue_sky"] == 1 && en.concepts["night_sky"] == 1 && en.concepts["dog"] == 1 && en.concepts["tea_drink"] == nil
        && odd.concepts["dog"] == 1 && small.concepts["dog"] == 1 && FootageQuery("chat noir").concepts["cat"] == 1 && FootageQuery("chatter").concepts["cat"] == nil
}
check("Footage search maps source samples through trims and speed, groups runs and finds text and subtitles") {
    var index=FootageIndex(path:"/a.mov",fileSize:1,modified:0,sourceDuration:20000,interval:1000)
    index.samples=(0..<20).map { i in
        var s=FootageSample(time:Int64(i)*1000)
        if (4...7).contains(i) || i == 15 { s.labels=["dog":0.9,"animal":0.95] }
        if i == 6 { s.labels["dog"]=0.2 }   // below the confidence floor: the run breaks there
        if i == 9 { s.text=["BONJOUR Paris"] }
        if i == 12 { s.faces=2 }
        return s
    }
    var clip=VideoClip(path:"/a.mov",duration:20000); clip.sourceStart=2000; clip.sourceEnd=14000
    var q=try Project().replacingClips([clip.withSpeed(2)])
    q.cues=[Cue(language:.zh,start:100,end:900,text:"这只狗很可爱")]
    let dogs=FootageSearch.search(FootageQuery("狗"),project:q,indexes:["/a.mov":index])
    let visual=dogs.filter { $0.kind == .visual },speech=dogs.filter { $0.kind == .speech }
    // Samples stand for ±500 ms: source 3.5…5.5 s and 6.5…7.5 s, shown at 2× from source 2 s; sample 15 is outside the used range.
    guard visual.count == 2,visual[0].start == 750,visual[0].end == 1750,visual[1].start == 2250,visual[1].end == 2750,
          visual.allSatisfy({ $0.clipID == q.clips[0].id }),speech.count == 1,speech[0].start == 100 else { return false }
    let text=FootageSearch.search(FootageQuery("bonjour paris"),project:q,indexes:["/a.mov":index])
    let faces=FootageSearch.search(FootageQuery("人"),project:q,indexes:["/a.mov":index])
    let none=FootageSearch.search(FootageQuery("狗"),project:q,indexes:[:])
    let roundTrip=try JSONDecoder().decode(FootageIndex.self,from:JSONEncoder().encode(index)) == index
    let summary=FootageSearch.summary(project:q,indexes:["/a.mov":index])
    return text.count == 1 && text[0].kind == .onScreenText && text[0].start == 3250 && text[0].end == 3750 && text[0].detail == "BONJOUR Paris"
        && faces.count == 1 && faces[0].start == 4750 && none.count == 1 && roundTrip
        && summary.count == 1 && (summary[0]["moments"] as? [[String:Any]])?.isEmpty == false
}

check("Highlights pick the sharpest, well-framed run of the subject and build a beat-synced reel") {
    func index(_ path: String,_ build: (Int) -> FootageSample) -> FootageIndex {
        var i=FootageIndex(path:path,fileSize:1,modified:0,sourceDuration:12000,interval:1000); i.samples=(0..<12).map(build); return i
    }
    // a: tower at 2…9 s, blurred at 2…4, cut off at the edge at 8…9, sharp and framed at 5…7.
    let a=index("/a.mov") { i in
        var s=FootageSample(time:Int64(i)*1000+500,sharpness:0.8,aesthetics:0.6,subject:[0.3,0.2,0.4,0.6])
        if (2...9).contains(i) { s.labels=["tower":0.9,"structure":0.8] }
        if (2...4).contains(i) { s.sharpness=0.1 }
        if (8...9).contains(i) { s.subject=[0.0,0.2,0.5,0.6] }
        return s
    }
    let b=index("/b.mov") { i in FootageSample(time:Int64(i)*1000+500,labels:["dog":0.9],sharpness:0.9) }   // no tower
    let c=index("/c.mov") { i in FootageSample(time:Int64(i)*1000+500,labels:i>=6 ? ["tower":0.7] : [:],sharpness:0.7,subject:[0.2,0.2,0.5,0.5]) }
    var q=try Project().replacingClips([VideoClip(path:"/a.mov",duration:12000),VideoClip(path:"/b.mov",duration:12000),VideoClip(path:"/c.mov",duration:12000)])
    q.cues=[Cue(language:.fr,start:5500,end:6500,text:"la tour")]
    let indexes=["/a.mov":a,"/b.mov":b,"/c.mov":c]
    let found=FootageHighlights.candidates(FootageQuery("塔"),project:q,indexes:indexes,length:3000)
    guard let bestA=found[q.clips[0].id]?.first,found[q.clips[1].id] == nil,let bestC=found[q.clips[2].id]?.first,
          bestA.offset>=4500,bestA.offset<=5000,bestA.sharpness>0.7,bestA.bestFrame>=5000,bestA.bestFrame<=8000,bestC.offset>=6000 else { return false }
    let loose=FootageHighlights.candidates(FootageQuery("tower"),project:q,indexes:indexes,length:3000,requireComplete:false)
    guard (loose[q.clips[0].id]?.count ?? 0)>=2 else { return false }
    // 100 BPM: beats every 600 ms, so 3 s is 5 beats; a cursor drift still lands on the next beat.
    let beats=stride(from:Int64(0),to:40000,by:600).map { $0 }
    let (reel,aligned)=try q.highlightReel([bestA,bestC],beats:beats,length:3000)
    let (plain,_)=try q.highlightReel([bestA,bestC],length:2500)
    var locked=q; locked.lockVideoTrack=true
    return reel.clips.count == 2 && reel.clips.allSatisfy { $0.duration == 3000 } && aligned == 2 && reel.placements[1].start == 3000
        && reel.clips[0].sourceStart>=4500 && reel.clips[0].sourceEnd<=9000 && reel.cues.count == 1 && reel.cues[0].start<3000
        && plain.clips.map(\.duration) == [2500,2500] && rejects { _ = try locked.highlightReel([bestA],length:3000) }
        && rejects { _ = try q.highlightReel([],length:3000) }
}
check("Highlight pieces follow beat spacing and clip speed, and grow into the source when the beat is later") {
    var i=FootageIndex(path:"/a.mov",fileSize:1,modified:0,sourceDuration:20000,interval:1000)
    i.samples=(0..<20).map { FootageSample(time:Int64($0)*1000+500,labels:["sky":0.9],sharpness:0.9,subject:[0.1,0.1,0.5,0.5]) }
    var clip=VideoClip(path:"/a.mov",duration:20000); clip.sourceStart=4000; clip.sourceEnd=7000
    let q=try Project().replacingClips([clip.withSpeed(2)])   // 1.5 s on the timeline
    let picks=FootageHighlights.candidates(FootageQuery("sky"),project:q,indexes:["/a.mov":i],length:3000)
    guard let pick=picks[q.clips[0].id]?.first,pick.length == 1500 else { return false }
    // 72 BPM → beats every 833 ms; nearest to 3 s is 3332 ms, longer than the clip: it grows into the file at 2×.
    let beats=stride(from:Int64(0),to:20000,by:833).map { $0 }
    let (reel,aligned)=try q.highlightReel([pick],beats:beats,length:3000)
    return aligned == 1 && reel.clips[0].duration == 3332 && reel.clips[0].speed == 2 && reel.clips[0].sourceLength>=6660
}

// Burned-in subtitles read by on-device OCR: samples → cues (same rules as the Windows edition).
do {
    let step=ScreenSubtitles.interval
    func samples(_ texts: String...) -> [(time: Int64, text: String)] { texts.enumerated().map { (Int64($0.offset)*step,$0.element) } }
    check("Screen subtitles: misreadings and a missed sample stay in one cue, the next line starts a new one, flashes are dropped") {
        let cues=ScreenSubtitles.group(samples("Bonjour à tous","Bonjour à tous","Bonjour a tou5","","Bonjour à tous","Merci beaucoup","Merci beaucoup","Merci beaucoup","xq","","",""),language:.fr,duration:60000)
        return cues.count == 2 && cues[0].text == "Bonjour à tous" && cues[0].start == 0 && cues[0].end == 5*step
            && cues[1].text == "Merci beaucoup" && cues[1].start == 5*step && cues[1].end == 8*step
    }
    check("Screen subtitles: a flicker joins two readings, cues end at the project end, no text gives no cues") {
        let flicker=ScreenSubtitles.group(samples("On y va","On y va","##","On y va","On y va"),language:.fr,duration:60000)
        let clipped=ScreenSubtitles.group(samples("Fin","Fin","Fin"),language:.fr,duration:2*step)
        return flicker.count == 1 && flicker[0].end == 5*step && clipped.count == 1 && clipped[0].end == 2*step
            && ScreenSubtitles.group(samples("","",""),language:.fr,duration:60000).isEmpty
    }
    check("Screen subtitles: centred lines only, top to bottom; Chinese without spaces; stray OCR symbols dropped") {
        let fr=ScreenSubtitles.clean([OCRLine(text:"C'est parti",left:0.3,top:0.55,right:0.7,bottom:0.75),OCRLine(text:"Allez",left:0.4,top:0.2,right:0.6,bottom:0.4),
                                      OCRLine(text:"TF1",left:0.9,top:0.1,right:0.98,bottom:0.2),OCRLine(text:"|| -- ||",left:0.4,top:0.8,right:0.6,bottom:0.9)],.fr)
        let zh=ScreenSubtitles.clean([OCRLine(text:"你好",left:0.3,top:0.1,right:0.5,bottom:0.3),OCRLine(text:"世界",left:0.3,top:0.5,right:0.5,bottom:0.7)],.zh)
        let noise=ScreenSubtitles.clean([OCRLine(text:"la tour Eiffel\" • et le * musée ! « oui »",left:0.2,top:0.1,right:0.8,bottom:0.3)],.fr)
        return fr.text == "Allez C'est parti" && fr.top == 0.2 && zh.text == "你好世界" && noise.text == "la tour Eiffel et le musée ! « oui »"
    }
    check("Screen subtitles: a narrow drawn region keeps off-centre text, a wide one ignores corners") {
        let line=[OCRLine(text:"Bonjour à tous",left:0,top:0.1,right:0.25,bottom:0.8)]
        return ScreenSubtitles.clean(line,.fr,edges:false).text == "Bonjour à tous" && ScreenSubtitles.clean(line,.fr).text.isEmpty
    }
    check("Screen subtitles: similarity ignores case, accents and punctuation") {
        ScreenSubtitles.similar("Bonjour à tous !","bonjour a tous") && !ScreenSubtitles.similar("Bonjour","Merci beaucoup")
    }
    check("Screen subtitles: region image keeps proportions, at most 1600 px wide, even sides; a one-line region is enlarged") {
        let a=ScreenSubtitles.frameSize(videoWidth:3840,videoHeight:2160,region:.default)
        let b=ScreenSubtitles.frameSize(videoWidth:1080,videoHeight:1920,region:try PictureRegion.parse("bottom30"))
        let c=ScreenSubtitles.frameSize(videoWidth:1280,videoHeight:720,region:PictureRegion(x:0.25,y:0.88,width:0.5,height:0.05))
        let d=ScreenSubtitles.frameSize(videoWidth:1280,videoHeight:720,region:PictureRegion(x:0.45,y:0.9,width:0.1,height:0.01).clamped)
        return a == (1600,180) && b == (1080,576) && c == (1422,80) && d.height <= 3*22+1 && d.width%2 == 0 && d.height%2 == 0
    }
    check("Screen subtitles: region from two corners in any direction, kept inside the picture, top measured from the bottom") {
        let drawn=PictureRegion.corners(0.9,0.95,0.3,0.85), outside=PictureRegion(x:0.9,y:0.99,width:0.5,height:0.001).clamped
        let saved=try JSONDecoder().decode(PictureRegion.self,from:JSONEncoder().encode(drawn))
        return abs(drawn.x-0.3)<1e-9 && abs(drawn.y-0.85)<1e-9 && abs(drawn.width-0.6)<1e-9 && abs(drawn.height-0.1)<1e-9
            && outside.x+outside.width <= 1+1e-9 && outside.y+outside.height <= 1+1e-9 && outside.height >= PictureRegion.minimumSide
            && abs(drawn.fromBottom(0)-0.15)<1e-9 && abs(PictureRegion.default.fromBottom(0.5)-0.1)<1e-9 && saved == drawn
    }
    check("Screen subtitles: translation sits above the text, inside the picture; the 90th percentile ignores one stray high line") {
        let tops=[0.12,0.12,0.13,0.12,0.12,0.12,0.13,0.12,0.12,0.12,0.12,0.12,0.13,0.12,0.12,0.12,0.12,0.12,0.12,0.6]
        return abs(ScreenSubtitles.translationY(textTop:0.12)-0.18)<1e-9 && ScreenSubtitles.translationY(textTop:0.95) == 0.92
            && ScreenSubtitles.textTop(tops) == 0.13 && ScreenSubtitles.textTop([]) == nil
    }
    check("Screen subtitles: yellow ink separates yellow text from beige; white text only shows with the light ink") {
        let rgb: [UInt8]=[235,188,30,255, 225,195,110,255, 250,250,250,255]
        var light=[UInt8](repeating:0,count:3), yellow=[UInt8](repeating:0,count:3)
        ScreenSubtitles.prepare(rgb,count:3,into:&light,ink:.light); ScreenSubtitles.prepare(rgb,count:3,into:&yellow,ink:.yellow)
        return abs(Int(light[0])-Int(light[1])) < 10 && Int(yellow[1])-Int(yellow[0]) >= 80 && light[2] < 10 && yellow[2] == 255
    }
    check("Screen subtitles: scoring prefers whole words over broken or misread ones") {
        ScreenSubtitles.score("Ce petit bébé s'appelle Camille.",.fr) > ScreenSubtitles.score("Ce to t petit bébé s'appelle C ille.",.fr)
            && ScreenSubtitles.score("Cest un beau matin de mai",.fr) > ScreenSubtitles.score("nrC'est un beaunnatln de mai",.fr)
            && ScreenSubtitles.score("et Camille est déià actionnaire de son avenir.",.fr) > ScreenSubtitles.score("ille",.fr)
            && ScreenSubtitles.score("Il a 1 000 euros à 18 ans.",.fr) > ScreenSubtitles.score("Il a I OOO euros à I8 ans.",.fr)
    }
    check("Screen subtitles: a clearly better ink is used alone, the other only when it finds nothing") {
        let choice=ScreenSubtitles.InkChoice(); var calls: [ScreenSubtitles.Ink]=[]
        for _ in 0..<25 { _=choice.read(.fr) { ink in calls.append(ink); return ink == .yellow ? ("a le nez de sa maman",0.2) : ("a le nez e sa mama",0.2) } }
        calls=[]
        let settled=choice.read(.fr) { ink in calls.append(ink); return ink == .yellow ? ("",nil) : ("Merci",0.3) }
        return choice.settled == .yellow && calls == [.yellow,.light] && settled.text == "Merci"
    }
    check("AI: on-screen subtitles use the saved area unless a region is given; bad languages or regions are refused") {
        let drawn=PictureRegion.corners(0.9,0.95,0.3,0.85)
        let a=try ScreenSubtitles.request(["source_language":"fr","target_language":"zh"],saved:drawn)
        let top=try ScreenSubtitles.request(["source_language":"en","target_language":"fr","region":["x":0,"y":0,"width":1,"height":0.2]],saved:nil)
        func rejects(_ args: [String:Any]) -> Bool { (try? ScreenSubtitles.request(args,saved:nil)) == nil }
        let fallback=try ScreenSubtitles.request([:],saved:nil)
        return a.languages == GenerationLanguages(source:.fr,target:.zh) && a.region == drawn
            && top.languages == GenerationLanguages(source:.en,target:.fr) && top.region == PictureRegion(x:0,y:0,width:1,height:0.2)
            && fallback.region == .default
            && rejects(["source_language":"de","target_language":"zh"]) && rejects(["source_language":"fr","target_language":"zh","region":["x":0,"y":1.5,"width":1,"height":0.2]])
            && rejects(["source_language":"fr","target_language":"zh","region":"bottom"])
    }
    check("Screen subtitles: the recognised row is hidden and a new translation sits above the text; a styled one keeps its place") {
        var p=Project(); p.duration=10000
        p.placeScreenTranslation(GenerationLanguages(source:.fr,target:.zh),textTop:0.2,hadTarget:false)
        let zh=p.style(for:Cue(language:.zh,start:0,end:1,text:""))
        var kept=Project(); kept.duration=10000; kept.placeScreenTranslation(GenerationLanguages(source:.fr,target:.zh),textTop:0.2,hadTarget:true)
        var same=Project(); same.duration=10000; same.placeScreenTranslation(GenerationLanguages(source:.fr,target:.fr),textTop:0.2,hadTarget:false)
        return !p.visible(.fr) && p.visible(.zh) && abs(zh.y-0.26)<1e-9
            && !kept.visible(.fr) && kept.style(for:Cue(language:.zh,start:0,end:1,text:"")).y == SubtitleStyle.standard(.zh).y
            && same.visible(.fr)
    }
    check("AI: recognize_screen_subtitles is offered to AI and MCP") {
        AgentTools.editingTools.contains(AgentTools.screenSubtitles) && AgentTools.definitions.contains { $0["name"] as? String == AgentTools.screenSubtitles }
    }
    check("Indexed Vision label lookup matches full scan across singular, plural and compound identifiers") {
        let known: Set<String>=["sky","blue_sky","night_sky","city","cities","glass","puppy","dog_park","cat"]
        let index=FootageLexicon.identifierIndex(for:known)
        return ["sky","skies","cities","city","glass","puppies","park","cat","cats","unknown"].allSatisfy { w in
            FootageLexicon.identifiers(matching:w,in:index,known:known) == FootageLexicon.identifiers(matching:w,in:known)
        }
    }
    check("Cached speed ramp binary search matches segment traversal on boundaries and interior points") {
        let base=VideoClip(path:"/ramp.mov",duration:20000)
        let clip=base.withRamp(SpeedRampPreset.hero.points(sourceStart:0,sourceEnd:20000))
        let segs=clip.speedSegments
        guard clip.duration == segs.reduce(0,{ $0+$1.duration }), clip.sourceTime(atOffset:0) == 0,
              clip.sourceTime(atOffset:clip.duration) == 20000, clip.timelineOffset(ofSource:0) == 0,
              clip.timelineOffset(ofSource:20000) == clip.duration else { return false }
        var elapsed: Int64=0
        for s in segs {
            guard clip.sourceTime(atOffset:elapsed) == s.sourceStart,
                  clip.timelineOffset(ofSource:s.sourceStart) == elapsed else { return false }
            elapsed += s.duration
        }
        return elapsed == clip.duration
    }
    check("Split marks: add, move, remove, navigate, reject invalid/duplicate, and persist cleanly") {
        var q=try Project().replacingClips([VideoClip(path:"/a.mp4",duration:10_000)])
        q=try q.addingSplitMark(at:6000)
        q=try q.addingSplitMark(at:2000)
        guard q.splitPoints == [2000,6000], q.splitSegments.map(\.start) == [0,2000,6000], q.splitSegments.map(\.end) == [2000,6000,10_000] else { return false }
        guard q.previousSplitMark(before:6000) == 2000, q.previousSplitMark(before:2000) == nil,
              q.nextSplitMark(after:2000) == 6000, q.nextSplitMark(after:6000) == nil else { return false }
        guard rejects({ _ = try q.addingSplitMark(at:0) }),
              rejects({ _ = try q.addingSplitMark(at:10_000) }),
              rejects({ _ = try q.addingSplitMark(at:2000) }),
              rejects({ _ = try q.movingSplitMark(from:2000,to:6000) }) else { return false }
        let moved=try q.movingSplitMark(from:2000,to:7500)
        guard moved.splitPoints == [6000,7500] else { return false }
        let data=try JSONEncoder().encode(moved)
        let restored=try JSONDecoder().decode(Project.self,from:data)
        try restored.validate()
        let removed=try restored.removingSplitMark(at:6000)
        let cleared=removed.clearingSplitMarks()
        // Legacy projects without splitMarks decode cleanly as nil.
        var legacy=Project(); legacy.duration=5000; legacy.videoPath="/a.mp4"
        let legacyDecoded=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(legacy))
        return restored == moved && removed.splitPoints == [7500] && cleared.splitMarks == nil && legacyDecoded.splitMarks == nil
    }
    check("Split marks: batch even, interval, clip boundaries, and clamping on trim") {
        let q=try Project().replacingClips([VideoClip(path:"/a.mp4",duration:9000)])
        let even=try q.settingEvenSplitMarks(parts:3)
        let interval=try q.settingIntervalSplitMarks(intervalMs:2500)
        guard even.splitPoints == [3000,6000], interval.splitPoints == [2500,5000,7500] else { return false }
        guard rejects({ _ = try q.settingEvenSplitMarks(parts:1) }),
              rejects({ _ = try q.settingIntervalSplitMarks(intervalMs:200) }),
              rejects({ _ = try q.settingClipBoundarySplitMarks() }) else { return false }
        // Trim video shorter than existing split marks: marks past the new end are dropped automatically.
        let trimmed=try even.trimmingClip(even.clips[0].id,at:5000,removeBefore:false)
        guard trimmed.duration == 5000, trimmed.splitPoints == [3000] else { return false }
        // Multi-clip main track with dissolve: boundary lands at dissolve midpoint.
        let c1=VideoClip(path:"/a.mp4",duration:4000)
        var c2=VideoClip(path:"/b.mp4",duration:4000); c2.transition=1000
        let multi=try Project().replacingClips([c1,c2])
        let byClips=try multi.settingClipBoundarySplitMarks()
        return byClips.splitPoints == [3500]
    }
    check("Split export slicing: preserves video, subtitles, text tracks, music, layers, speed, dissolves, and cover") {
        var clip=VideoClip(path:"/main.mp4",duration:12_000); clip.speed=2 // 6000 ms timeline
        var q=try Project().replacingClips([clip])
        let track=TextTrack(name:"Title"); q.textTracks=[track]
        q.cues=[
            Cue(language:.fr,start:500,end:2500,text:"Un"),
            Cue(language:.zh,start:1500,end:4500,text:"二"),
            Cue(language:.zh,start:2000,end:5000,text:"标题",trackID:track.id)
        ]
        var music=BackgroundMusic(path:"/bgm.mp3",duration:10_000); music.start=1000
        q.backgroundMusic=[music]
        let overlayClip=VideoClip(path:"/layer.mp4",duration:3000)
        q=try q.addingLayerTrack([overlayClip],at:2000)
        q.cover=VideoCover(time:2500)
        q.playbackRate=1.5
        q=try q.addingSplitMark(at:2000)
        q=try q.addingSplitMark(at:4000)
        let segs=q.splitSegments
        guard segs.count == 3 else { return false }
        let s1=try q.sliced(from:segs[0].start,to:segs[0].end)
        let s2=try q.sliced(from:segs[1].start,to:segs[1].end)
        let s3=try q.sliced(from:segs[2].start,to:segs[2].end)
        guard s1.duration == 2000, s2.duration == 2000, s3.duration == 2000 else { return false }
        guard s1.clips[0].sourceStart == 0, s1.clips[0].sourceEnd == 4000,
              s2.clips[0].sourceStart == 4000, s2.clips[0].sourceEnd == 8000,
              s3.clips[0].sourceStart == 8000, s3.clips[0].sourceEnd == 12_000 else { return false }
        // Subtitles clipped & shifted accurately.
        guard s1.cues.map(\.start) == [500,1500], s1.cues.map(\.end) == [2000,2000] else { return false }
        guard s2.cues.count == 3, s2.cues[0].start == 0, s2.cues[0].end == 500, s2.cues[1].start == 0, s2.cues[1].end == 2000 else { return false }
        // Music clipped & shifted accurately.
        guard s1.music.count == 1, s1.music[0].start == 1000, s1.music[0].sourceStart == 0, s1.music[0].sourceEnd == 1000 else { return false }
        guard s2.music.count == 1, s2.music[0].start == 0, s2.music[0].sourceStart == 1000, s2.music[0].sourceEnd == 3000 else { return false }
        // Additional video layer present in segments 2 & 3 only.
        guard s1.layers.isEmpty, s2.layers.count == 1, s2.layers[0].start == 0, s2.layers[0].clip.sourceStart == 0, s2.layers[0].clip.sourceEnd == 2000 else { return false }
        guard s3.layers.count == 1, s3.layers[0].start == 0, s3.layers[0].clip.sourceStart == 2000, s3.layers[0].clip.sourceEnd == 3000 else { return false }
        // Frame cover falls in segment 2 only, shifted by -2000.
        guard s1.cover == nil, s2.cover?.time == 500, s3.cover == nil, s2.speed == 1.5, s2.splitMarks == nil else { return false }
        // Slicing through a dissolve succeeds cleanly without overlap errors.
        var d1=VideoClip(path:"/a.mp4",duration:4000), d2=VideoClip(path:"/b.mp4",duration:4000); d2.transition=1000
        let dissolved=try Project().replacingClips([d1,d2])
        let cutInDissolveA=try dissolved.sliced(from:0,to:3400)
        let cutInDissolveB=try dissolved.sliced(from:3400,to:7000)
        guard cutInDissolveA.duration == 3400, cutInDissolveB.duration == 3600 else { return false }
        // Slicing a pure timeline gap is rejected.
        var gapped=try Project().replacingClips([VideoClip(path:"/a.mp4",duration:3000)])
        gapped=try gapped.movingMainClip(gapped.clips[0].id,to:2000)
        return rejects { _ = try gapped.sliced(from:0,to:1500) }
    }
    check("Split export naming pads digits, sanitizes prefix, and avoids collisions") {
        let dir=URL(fileURLWithPath:"/tmp/split-test")
        let segs=[SplitSegment(index:1,start:0,end:1000),SplitSegment(index:2,start:1000,end:2000),SplitSegment(index:10,start:9000,end:10_000)]
        let urls=SplitExportNaming.outputURLs(prefix:"a/b:c",segments:segs,total:10,in:dir)
        guard urls.map(\.lastPathComponent) == ["a-b-c-01.mp4","a-b-c-02.mp4","a-b-c-10.mp4"] else { return false }
        let hundred=SplitExportNaming.fileName(prefix:"Trip",index:5,total:120)
        let unique=SplitExportNaming.uniqueOutputURLs(prefix:"Trip",segments:Array(segs.prefix(2)),total:2,in:dir,exists:{ $0.lastPathComponent == "Trip-01.mp4" })
        return hundred == "Trip-005.mp4" && unique.map(\.lastPathComponent) == ["Trip-2-01.mp4","Trip-2-02.mp4"]
    }
    check("Lossless split eligibility allows unmodified or contiguous split clips and rejects visual/audio edits") {
        let base=try Project().replacingClips([VideoClip(path:"/movie.mp4",duration:10_000)])
        guard base.canLosslessSplit, base.passthroughSlice == PassthroughSlice(path:"/movie.mp4",sourceStart:0,sourceEnd:10_000) else { return false }
        // Contiguous clips from splitting the same file stay lossless-eligible.
        let split=try base.splittingClip(base.clips[0].id,at:4000)
        guard split.canLosslessSplit, split.passthroughSlice == PassthroughSlice(path:"/movie.mp4",sourceStart:0,sourceEnd:10_000) else { return false }
        // Visible subtitle blocks lossless; hiding that subtitle row restores lossless eligibility.
        var withSub=base; withSub.cues=[Cue(language:.zh,start:1000,end:2000,text:"你好")]
        guard !withSub.canLosslessSplit, withSub.losslessSplitUnavailableReason != nil else { return false }
        withSub.showChinese=false
        guard withSub.canLosslessSplit else { return false }
        // Effects, LUT, speed, music, mute, and cover each disable lossless mode.
        var withFx=base; var fxClips=withFx.clips; fxClips[0].effects.brightness=0.2; withFx=try withFx.replacingClips(fxClips)
        var withSpeed=base; withSpeed.playbackRate=1.5
        var withMusic=base; withMusic.backgroundMusic=[BackgroundMusic(path:"/bgm.mp3",duration:5000)]
        var withMute=base; withMute.muteVideoAudio=true
        var withCover=base; withCover.cover=VideoCover(time:1000)
        return !withFx.canLosslessSplit && !withSpeed.canLosslessSplit && !withMusic.canLosslessSplit && !withMute.canLosslessSplit && !withCover.canLosslessSplit
    }
    check("Multi-line split time parser handles HH:MM:SS, MM:SS, decimals, labels, merge, and rejects bad/out-of-range lines") {
        let base=try Project().replacingClips([VideoClip(path:"/long.mp4",duration:1_200_000)]) // 20:00
        let sample="""
        00:04:40
        00:09:06
        00:13:32
        """
        let applied=try base.settingSplitMarks(fromText:sample)
        guard applied.splitPoints == [280_000,546_000,812_000], applied.splitSegments.count == 4 else { return false }
        // Mixed formats: MM:SS, fractional seconds, full-width colon, trailing chapter label, blank lines, duplicates.
        let mixed="\r\n  4:40.5 第一段\n00：09：06,25  Part 2\n\n812\n00:04:40.500\n"
        let parsedMixed=try base.settingSplitMarks(fromText:mixed)
        guard parsedMixed.splitPoints == [280_500,546_250,812_000] else { return false }
        // Merge with existing marks keeps old marks and adds new ones sorted.
        let merged=try applied.settingSplitMarks(fromText:"00:01:00\n00:15:00",mergeExisting:true)
        guard merged.splitPoints == [60_000,280_000,546_000,812_000,900_000] else { return false }
        // Format round-trip.
        guard SplitTimeParser.format(280_000) == "00:04:40", SplitTimeParser.format(280_500) == "00:04:40.500" else { return false }
        // Reject empty, malformed, zero, >= duration, or invalid minutes/seconds.
        return rejects { _ = try base.settingSplitMarks(fromText:"   \n  ") }
            && rejects { _ = try base.settingSplitMarks(fromText:"00:04:40\nnot-a-time") }
            && rejects { _ = try base.settingSplitMarks(fromText:"00:00:00") }
            && rejects { _ = try base.settingSplitMarks(fromText:"00:20:00") }
            && rejects { _ = try base.settingSplitMarks(fromText:"00:65:00") }
            && rejects { _ = try base.settingSplitMarks(fromText:"00:04:60") }
    }
}
check("Update versions compare by number, not text") {
    let order=["0.9","v1.0","1.0.1","1.2","1.10.0","2"].compactMap(AppVersion.init)
    return order.count == 6 && order == order.sorted() && AppVersion("v1.0") == AppVersion("1.0.0")
        && ["","v","1..2","1.0-beta","1.-2","1.2.3.4.5"].allSatisfy { AppVersion($0) == nil }
}
check("Update release needs a trusted address, package and checksum") {
    func answer(url: String="https://github.com/xyufr/video-editeur/releases/download/v1.2/VideoEditeur.app.zip",name: String="VideoEditeur.app.zip",digest: String="\"sha256:\(String(repeating:"aB",count:32))\"") -> Data {
        Data("{\"tag_name\":\"v1.2\",\"body\":null,\"assets\":[{\"name\":\"\(name)\",\"size\":9,\"digest\":\(digest),\"browser_download_url\":\"\(url)\"}]}".utf8)
    }
    func fails(_ data: Data,_ expected: AppUpdateError) -> Bool { do { _=try AppRelease.parse(data); return false } catch { return error as? AppUpdateError == expected } }
    let release=try AppRelease.parse(answer())
    return release.version == AppVersion("1.2") && release.sha256 == String(repeating:"ab",count:32) && release.notes.isEmpty
        && fails(answer(url:"http://github.com/xyufr/video-editeur/releases/download/v1.2/VideoEditeur.app.zip"),.untrustedAddress)
        && fails(answer(url:"https://github.com.example.org/xyufr/video-editeur/releases/download/a.zip"),.untrustedAddress)
        && fails(answer(url:"https://github.com/other/repo/releases/download/v1.2/VideoEditeur.app.zip"),.untrustedAddress)
        && fails(answer(url:"file:///tmp/VideoEditeur.app.zip"),.untrustedAddress)
        && fails(answer(name:"Source.zip"),.missingPackage)
        && fails(answer(digest:"null"),.missingChecksum) && fails(answer(digest:"\"sha256:12\""),.missingChecksum)
        && fails(Data("{\"message\":\"Not Found\"}".utf8),.unreadableRelease)
}
check("Automatic update checks run daily and respect a skipped version") {
    let now=Date(timeIntervalSince1970:1_000_000), v=AppVersion("1.2")!, old=AppVersion("1.1")!
    return AppUpdatePolicy.isDue(lastCheck:nil,now:now) && !AppUpdatePolicy.isDue(lastCheck:now-3600,now:now)
        && AppUpdatePolicy.isDue(lastCheck:now-86_400,now:now) && AppUpdatePolicy.isDue(lastCheck:now+3600,now:now)
        && AppUpdatePolicy.offers(v,current:old,skipped:nil) && !AppUpdatePolicy.offers(v,current:old,skipped:"1.2.0")
        && AppUpdatePolicy.offers(v,current:old,skipped:"1.1.5") && !AppUpdatePolicy.offers(v,current:v,skipped:nil) && !AppUpdatePolicy.offers(old,current:v,skipped:nil)
}
print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0:1)
