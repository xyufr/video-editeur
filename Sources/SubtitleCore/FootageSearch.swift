import Foundation

/// What on-device vision saw in one frame of a source file. `time` is source milliseconds.
public struct FootageSample: Codable, Equatable {
    public var time: Int64
    /// Vision classification identifiers with confidence 0…1 (only the likely ones are kept).
    public var labels: [String: Float]
    /// Recognised on-screen text lines.
    public var text: [String]
    public var faces: Int
    /// Focus, 0 (blurred) … 1 (sharp), from the frame's edge contrast. Nil in older analyses.
    public var sharpness: Float?
    /// Apple's image aesthetics score mapped to 0…1 (macOS 15 and later), nil otherwise.
    public var aesthetics: Float?
    /// Main salient object as [x, y, width, height], normalised with the origin at the bottom left.
    public var subject: [Float]?
    public init(time: Int64, labels: [String: Float] = [:], text: [String] = [], faces: Int = 0,
                sharpness: Float? = nil, aesthetics: Float? = nil, subject: [Float]? = nil) {
        self.time = time; self.labels = labels; self.text = text; self.faces = faces
        self.sharpness = sharpness; self.aesthetics = aesthetics; self.subject = subject
    }
}

/// Analysis of one whole source file, so trims, splits and speed changes never need a new analysis.
/// Stored in the app's support folder, not in the project.
public struct FootageIndex: Codable, Equatable {
    /// 2 adds sharpness, aesthetics and the salient subject; older caches are analysed again.
    public static let currentVersion = 2
    public var version = FootageIndex.currentVersion
    public var path: String
    public var fileSize: Int64
    public var modified: Double
    public var sourceDuration: Int64
    /// Source milliseconds between samples.
    public var interval: Int64
    public var samples: [FootageSample]
    public init(path: String, fileSize: Int64, modified: Double, sourceDuration: Int64, interval: Int64, samples: [FootageSample] = []) {
        self.path = path; self.fileSize = fileSize; self.modified = modified
        self.sourceDuration = sourceDuration; self.interval = interval; self.samples = samples
    }
    /// About one frame per second, fewer for long files (at most ~600 samples).
    public static func interval(for duration: Int64) -> Int64 { max(1000, (duration + 599) / 600) }
}

/// Pseudo label added when faces are detected, so "faces" and "people" queries find close-ups too.
public let faceLabel = "_face"

/// Words in Chinese, French and English mapped to Vision classification identifiers.
public enum FootageLexicon {
    public static let entries: [String: [String]] = {
        var map: [String: [String]] = [:]
        func add(_ ids: String, _ words: String) {
            let list = ids.split(separator: " ").map(String.init)
            for word in words.split(separator: "|") { map[String(word).folded, default: []] += list }
        }
        // People
        add("people adult child baby teen crowd \(faceLabel)", "人|人物|人们|有人|行人|people|person|persons|human|humans|personne|personnes|gens|monde")
        add("\(faceLabel) people", "人脸|脸|面孔|face|faces|visage|visages|portrait|肖像|特写人物")
        add("child baby teen", "小孩|孩子|儿童|小朋友|kid|kids|children|enfant|enfants|gamin")
        add("baby", "婴儿|宝宝|bebe|nourrisson")
        add("crowd", "人群|人山人海|观众|crowd|audience|foule|public")
        add("bride groom wedding wedding_dress wedding_cake", "婚礼|新娘|新郎|结婚|wedding|bride|groom|mariage|mariee|marie")
        add("dancing ballet ballet_dancer breakdancing samba bellydance", "跳舞|舞蹈|舞|dance|dancing|danse|danser|ballet|芭蕾")
        add("singer concert music performance karaoke deejay", "唱歌|歌手|演唱会|音乐会|表演|concert|singer|singing|chanteur|chanteuse|spectacle|performance")
        add("celebration birthday_cake ceremony party", "庆祝|派对|聚会|生日|party|celebration|fete|anniversaire|birthday")
        // Animals
        add("animal mammal bird fish insect reptile", "动物|animal|animals|animaux|bete")
        add("dog canine puppy", "狗|狗狗|小狗|犬|dog|dogs|puppy|chien|chiens|chiot")
        add("cat feline kitten adult_cat", "猫|猫咪|小猫|cat|cats|kitten|chat|chats|chaton")
        add("bird gull pigeon dove sparrow parrot eagle owl swan", "鸟|小鸟|鸟儿|bird|birds|oiseau|oiseaux")
        add("horse equestrian", "马|骑马|horse|horses|cheval|chevaux")
        add("fish goldfish koi aquarium", "鱼|fish|poisson|poissons")
        add("cow", "牛|奶牛|cow|cows|vache|vaches")
        add("sheep", "羊|绵羊|sheep|mouton|brebis")
        add("insect butterfly bee ant", "昆虫|虫子|insect|insecte")
        add("butterfly", "蝴蝶|butterfly|papillon")
        // Places and nature
        add("beach shore sand ocean", "海滩|沙滩|海边|beach|plage|bord de mer|seaside")
        add("ocean water_body shore", "海|大海|海洋|sea|ocean|mer|ocean")
        add("lake water_body", "湖|湖泊|湖边|lake|lac")
        add("river creek waterways", "河|河流|小溪|江|river|stream|riviere|fleuve|seine|塞纳河")
        add("waterfall", "瀑布|waterfall|cascade|chute d'eau")
        add("water water_body", "水|水面|water|eau")
        add("mountain hill cliff canyon", "山|山脉|高山|山峰|mountain|mountains|montagne|montagnes|hill|colline")
        add("forest tree foliage jungle", "森林|树林|树|森|forest|woods|tree|trees|foret|arbre|arbres|bois")
        add("flower blossom rose tulip sunflower flower_arrangement bouquet", "花|鲜花|花朵|flower|flowers|fleur|fleurs")
        add("grass vegetation plant garden park", "草|草地|植物|绿地|grass|plant|plants|herbe|plante|plantes|pelouse")
        add("garden park", "花园|公园|garden|park|jardin|parc")
        add("sky blue_sky cloudy", "天空|蓝天|天|sky|ciel")
        add("cloudy", "云|云朵|多云|cloud|clouds|nuage|nuages")
        add("sunset_sunrise sun", "日落|日出|夕阳|黄昏|朝阳|sunset|sunrise|dusk|dawn|coucher de soleil|lever de soleil|crepuscule")
        add("sun daytime", "太阳|阳光|白天|sun|sunny|soleil|journee")
        add("night_sky moon celestial_body aurora", "夜空|星空|月亮|星星|night sky|stars|moon|lune|etoiles")
        add("night_sky cityscape", "夜景|晚上|夜晚|夜|night|nuit|soir")
        add("snow winter_sport skiing blizzard snowman", "雪|下雪|雪景|冬天|snow|snowy|winter|neige|hiver")
        add("desert sand_dune", "沙漠|desert")
        add("island", "岛|岛屿|island|ile")
        add("underwater scuba diving coral_reef", "水下|潜水|海底|underwater|diving|plongee|sous l'eau")
        add("fire flame fireplace embers", "火|火焰|篝火|fire|flame|feu|flamme")
        add("fireworks firecracker pyrotechnics sparkler", "烟花|烟火|fireworks|feu d'artifice|feux d'artifice")
        add("rainbow", "彩虹|rainbow|arc-en-ciel")
        add("storm thunderstorm lightning", "暴风雨|雷雨|闪电|storm|lightning|orage|eclair")
        // Built environment
        add("cityscape skyscraper building street", "城市|都市|街景|city|cityscape|ville|urbain")
        add("street road sidewalk crosswalk alley", "街道|街|马路|道路|路|street|road|rue|route|chemin")
        add("building structure apartment house_single", "建筑|楼|大楼|房子|building|buildings|batiment|immeuble|maison|house")
        add("skyscraper", "摩天大楼|高楼|skyscraper|gratte-ciel")
        add("tower belltower clock_tower", "塔|tower|tour")
        add("bridge", "桥|大桥|bridge|pont")
        add("castle", "城堡|castle|chateau")
        add("monument statue obelisk megalith", "纪念碑|雕像|monument|statue")
        add("museum", "博物馆|美术馆|museum|musee")
        add("church dome", "教堂|church|eglise|cathedrale")
        add("restaurant", "餐厅|饭店|restaurant")
        add("kitchen kitchen_room kitchen_countertop", "厨房|kitchen|cuisine")
        add("bedroom bed", "卧室|床|bedroom|bed|chambre|lit")
        add("living_room sofa", "客厅|沙发|living room|sofa|salon|canape")
        add("office desk computer laptop cubicle", "办公室|办公|电脑|office|computer|laptop|bureau|ordinateur")
        add("classroom chalkboard whiteboard", "教室|课堂|黑板|classroom|salle de classe|tableau")
        add("stadium arena", "体育场|球场|stadium|stade")
        add("airport airplane aircraft", "机场|airport|aeroport")
        add("train_station train train_real railroad", "火车站|车站|station|gare")
        add("harbour dock pier", "港口|码头|harbour|harbor|port|quai")
        add("interior_room", "室内|房间|indoor|indoors|room|interieur|piece")
        add("outdoor", "户外|室外|outdoor|outdoors|exterieur|dehors")
        // Vehicles
        add("car automobile vehicle sportscar suv convertible", "车|汽车|轿车|小汽车|car|cars|voiture|voitures|auto")
        add("bus", "公交|公交车|巴士|bus")
        add("train train_real streetcar tramway monorail", "火车|列车|地铁|电车|train|metro|tram")
        add("airplane aircraft", "飞机|airplane|plane|avion")
        add("boat sailboat yacht canoe kayak watercraft ship cruise_ship", "船|小船|帆船|boat|ship|bateau|navire|voilier")
        add("bicycle cycling", "自行车|单车|骑车|bicycle|bike|velo|cyclisme")
        add("motorcycle scooter", "摩托车|摩托|motorcycle|motorbike|moto|scooter")
        add("truck semi_truck", "卡车|货车|truck|camion")
        add("drone_machine helicopter", "无人机|drone|直升机|helicopter|helicoptere")
        // Food and drink
        add("food dessert meat vegetable fruit baked_goods", "食物|美食|吃|饭|菜|food|meal|nourriture|repas|plat")
        add("cake dessert pastry cupcake", "蛋糕|甜点|甜品|cake|dessert|gateau|patisserie")
        add("bread baked_goods croissant baguette", "面包|bread|pain|croissant")
        add("fruit apple banana oranges strawberry grape", "水果|fruit|fruits")
        add("coffee cup mug", "咖啡|coffee|cafe")
        add("tea_drink teapot", "茶|tea")
        add("wine red_wine white_wine wine_bottle drinking_glass", "酒|葡萄酒|红酒|wine|vin")
        add("beer", "啤酒|beer|biere")
        add("pizza", "披萨|pizza")
        add("noodles ramen pasta spaghetti", "面|面条|拉面|意面|noodles|pasta|pates")
        // Objects and activities
        add("phone", "手机|电话|phone|smartphone|telephone")
        add("book bookshelf library", "书|书本|book|books|livre|livres")
        add("guitar piano violin drum musical_instrument", "乐器|吉他|钢琴|小提琴|鼓|guitar|piano|violin|instrument|guitare|violon")
        add("camera", "相机|摄像机|camera|appareil photo")
        add("sport ball soccer basketball tennis football", "运动|体育|足球|篮球|网球|sport|sports|football|basket|tennis|soccer")
        add("swimming pool", "游泳|泳池|swimming|pool|piscine|natation")
        add("hiking trail", "徒步|登山|爬山|hiking|randonnee")
        add("flag", "旗|旗帜|国旗|flag|drapeau")
        add("sign street_sign billboards", "标志|招牌|路牌|sign|panneau|enseigne")
        add("christmas_tree christmas_decoration santa_claus", "圣诞|圣诞树|christmas|noel")
        add("umbrella", "伞|雨伞|umbrella|parapluie")
        add("toy doll stuffed_animals", "玩具|toy|toys|jouet|jouets")
        return map
    }()

    /// Pre-sorted lexicon keys (longest first) so queries do not re-sort ~800 keys on every search.
    public static let sortedKeys: [String] = entries.keys.sorted { $0.count > $1.count }

    /// Inverted index from token to sorted Vision identifiers, for O(1) lookup during embedding expansion.
    public static func identifierIndex(for known: Set<String>) -> [String: [String]] {
        var map: [String: Set<String>] = [:]
        for id in known {
            map[id, default: []].insert(id)
            for part in id.split(separator: "_") {
                map[String(part), default: []].insert(id)
            }
        }
        return map.mapValues { $0.sorted() }
    }

    /// Identifiers matching `word` using a prebuilt index from `identifierIndex(for:)`.
    public static func identifiers(matching word: String, in index: [String: [String]], known: Set<String>) -> [String] {
        let w = word.folded
        guard w.count >= 3 else { return known.contains(w) ? [w] : [] }
        let singular = w.hasSuffix("ies") ? String(w.dropLast(3)) + "y" : w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w
        if w == singular { return index[w] ?? [] }
        let a = index[w] ?? [], b = index[singular] ?? []
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return Array(Set(a).union(b)).sorted()
    }

    /// Identifiers that are Vision labels, for matching English words directly ("sky" → sky, blue_sky, night_sky).
    public static func identifiers(matching word: String, in known: Set<String>) -> [String] {
        let w = word.folded
        guard w.count >= 3 else { return known.contains(w) ? [w] : [] }
        let singular = w.hasSuffix("ies") ? String(w.dropLast(3)) + "y" : w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w
        return known.filter { id in
            id == w || id == singular || id.split(separator: "_").contains { $0 == w || $0 == singular }
        }.sorted()
    }
}

extension String {
    /// Lowercased, without accents or full-width forms, for matching.
    public var folded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var hasCJK: Bool { unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) } }
}

/// A parsed search: weighted Vision concepts plus the text to look for in on-screen text and subtitles.
public struct FootageQuery: Equatable {
    public var text: String
    public var terms: [String]
    public var concepts: [String: Double]
    /// Words that matched nothing in the lexicon or the label list (candidates for embedding expansion).
    public var unmatched: [String]

    public init(_ raw: String, knownLabels: Set<String> = []) {
        let folded = raw.folded
        text = folded; concepts = [:]; unmatched = []
        var rest = folded
        // Longest lexicon phrases first, so "bord de mer" beats "mer" and "小狗" beats "狗".
        for key in FootageLexicon.sortedKeys where Self.contains(rest, key) {
            for id in FootageLexicon.entries[key]! { concepts[id] = 1 }
            rest = Self.removing(key, from: rest)
        }
        let separators = CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "'-"))
        terms = folded.components(separatedBy: separators).filter { !$0.isEmpty && !Self.stopWords.contains($0) }
        for word in rest.components(separatedBy: separators) where !word.isEmpty && !Self.stopWords.contains(word) {
            let ids = FootageLexicon.identifiers(matching: word, in: knownLabels)
            if ids.isEmpty { unmatched.append(word) } else { for id in ids { concepts[id] = max(concepts[id] ?? 0, 1) } }
        }
    }
    public var isEmpty: Bool { text.isEmpty }
    public mutating func add(_ id: String, weight: Double) { concepts[id] = max(concepts[id] ?? 0, min(1, weight)) }

    static let stopWords: Set<String> = ["the", "a", "an", "of", "with", "in", "on", "at", "and", "some", "shot", "shots", "scene", "scenes", "clip", "clips",
                                         "le", "la", "les", "un", "une", "des", "du", "de", "avec", "dans", "sur", "et", "plan", "plans", "scene",
                                         "的", "有", "在", "和", "镜头", "画面", "片段", "出现"]
    /// Latin keys must match whole words; Chinese keys match anywhere.
    static func contains(_ text: String, _ key: String) -> Bool {
        if key.hasCJK { return text.contains(key) }
        return range(of: key, in: text) != nil
    }
    static func removing(_ key: String, from text: String) -> String {
        if key.hasCJK { return text.replacingOccurrences(of: key, with: " ") }
        var result = text
        while let r = range(of: key, in: result) { result.replaceSubrange(r, with: " ") }
        return result
    }
    private static func range(of key: String, in text: String) -> Range<String.Index>? {
        var start = text.startIndex
        while let r = text.range(of: key, range: start..<text.endIndex) {
            let before = r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter
            let after = r.upperBound == text.endIndex || !text[r.upperBound].isLetter
            if before && after { return r }
            start = text.index(after: r.lowerBound)
        }
        return nil
    }
}

public struct FootageHit: Equatable {
    public enum Kind: String { case visual, onScreenText = "text", speech }
    public var kind: Kind
    /// Timeline range, half-open.
    public var start: Int64
    public var end: Int64
    public var score: Double
    /// Clip the moment is in (nil for subtitles).
    public var clipID: UUID?
    /// What matched: labels with confidence, an on-screen text line, or the subtitle text.
    public var detail: String
}

public enum FootageSearch {
    /// Labels below this confidence are ignored for search.
    public static let minimumConfidence: Float = 0.25

    /// Moments on the timeline that match `query`: visible things and on-screen text from the indexes of the
    /// clips' source files (only the used source range, mapped through trims and speed changes), and subtitles.
    public static func search(_ query: FootageQuery, project: Project, indexes: [String: FootageIndex], limit: Int = 100) -> [FootageHit] {
        guard !query.isEmpty else { return [] }
        var hits: [FootageHit] = []
        for placement in project.renderPlacements {
            guard let index = indexes[placement.clip.path] else { continue }
            hits += clipHits(query, placement: placement, index: index, visibleEnd: project.duration)
        }
        for cue in project.cues where cue.start < project.duration {
            let text = cue.text.folded.replacingOccurrences(of: "\n", with: " ")
            let score: Double
            if text.contains(query.text) { score = 1 }
            else if query.terms.count > 1, query.terms.allSatisfy({ text.contains($0) }) { score = 0.85 }
            else { continue }
            hits.append(FootageHit(kind: .speech, start: cue.start, end: min(cue.end, project.duration), score: score, clipID: nil, detail: cue.text.replacingOccurrences(of: "\n", with: " ")))
        }
        return Array(hits.sorted { $0.score != $1.score ? $0.score > $1.score : $0.start < $1.start }.prefix(limit))
    }

    static func clipHits(_ query: FootageQuery, placement p: ClipPlacement, index: FootageIndex, visibleEnd: Int64) -> [FootageHit] {
        let clip = p.clip
        func timeline(_ source: Int64) -> Int64 { p.start + clip.timelineOffset(ofSource: min(max(source, clip.sourceStart), clip.sourceEnd)) }
        var result: [FootageHit] = []
        for kind in [FootageHit.Kind.visual, .onScreenText] {
            var run: (first: Int64, last: Int64, score: Double, detail: String)?
            func flush() {
                guard let r = run else { return }
                // Each sample stands for the frames within half an interval of it.
                let start = timeline(r.first - index.interval / 2), end = min(p.end, visibleEnd, max(start + 1, timeline(r.last + (index.interval + 1) / 2)))
                if start < end { result.append(FootageHit(kind: kind, start: start, end: end, score: r.score, clipID: clip.id, detail: r.detail)) }
                run = nil
            }
            // Samples within half an interval outside the used range still describe its first and last frames.
            for sample in index.samples where sample.time + index.interval / 2 > clip.sourceStart && sample.time - index.interval / 2 < clip.sourceEnd {
                let match = kind == .visual ? visualScore(query, sample) : textScore(query, sample)
                guard let (score, detail) = match else { flush(); continue }
                if var r = run, sample.time - r.last <= index.interval * 3 / 2 {
                    r.last = sample.time
                    if score > r.score { r.score = score; r.detail = detail }
                    run = r
                } else { flush(); run = (sample.time, sample.time, score, detail) }
            }
            flush()
        }
        return result
    }

    public static func visualScore(_ query: FootageQuery, _ sample: FootageSample) -> (Double, String)? {
        guard !query.concepts.isEmpty else { return nil }
        var best = 0.0, names: [(String, Float)] = []
        let hasFace = sample.faces > 0
        for (id, weight) in query.concepts {
            let confidence: Float? = (id == faceLabel && hasFace) ? 0.9 : sample.labels[id]
            guard let confidence, confidence >= minimumConfidence else { continue }
            best = max(best, weight * Double(confidence)); names.append((id, confidence))
        }
        guard best > 0 else { return nil }
        let detail = names.sorted { $0.1 > $1.1 }.prefix(3).map { "\($0.0 == faceLabel ? "face" : $0.0.replacingOccurrences(of: "_", with: " ")) \(Int(($0.1 * 100).rounded()))%" }.joined(separator: ", ")
        return (best, detail)
    }

    static func textScore(_ query: FootageQuery, _ sample: FootageSample) -> (Double, String)? {
        guard query.text.count >= 2 else { return nil }
        for line in sample.text {
            let folded = line.folded
            if folded.contains(query.text) { return (1, line) }
            if query.terms.count > 1, query.terms.allSatisfy({ folded.contains($0) }) { return (0.85, line) }
        }
        return nil
    }

    /// Short per-clip description for the AI planner: which things are visible when (timeline ms).
    public static func summary(project: Project, indexes: [String: FootageIndex], window: Int64 = 4000, maxCharacters: Int = 8000) -> [[String: Any]] {
        var out: [[String: Any]] = [], size = 0
        for p in project.renderPlacements {
            guard let index = indexes[p.clip.path] else { continue }
            var moments: [[String: Any]] = []
            var t = p.start
            while t < p.end && size < maxCharacters {
                let a = p.clip.sourceTime(atOffset: t - p.start), b = p.clip.sourceTime(atOffset: min(p.end, t + window) - p.start)
                let inside = index.samples.filter { $0.time >= a - index.interval / 2 && $0.time < max(b, a + 1) }
                var labels: [String: Float] = [:]
                for s in inside { for (id, c) in s.labels where c >= 0.5 { labels[id] = max(labels[id] ?? 0, c) }; if s.faces > 0 { labels["face"] = 0.9 } }
                let top = labels.sorted { $0.value > $1.value }.prefix(5).map { $0.key }
                let text = Array(Set(inside.flatMap(\.text))).prefix(2).map { String($0.prefix(60)) }
                if !top.isEmpty || !text.isEmpty {
                    var m: [String: Any] = ["from_ms": t, "to_ms": min(p.end, t + window), "sees": top]
                    if !text.isEmpty { m["on_screen_text"] = text }
                    moments.append(m); size += 60 + top.joined().count + text.joined().count
                }
                t += window
            }
            if !moments.isEmpty { out.append(["clip_id": p.clip.id.uuidString, "moments": moments]) }
        }
        return out
    }
}
