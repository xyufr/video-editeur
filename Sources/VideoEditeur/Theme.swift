import AppKit
import SubtitleCore

/// A colour theme: the light or dark base palette, optionally tinted (surfaces lean towards `tint`)
/// with its own accent. Same themes and mixing rules as the Windows edition.
struct ColorTheme {
    let id: String, title: String, dark: Bool
    var tint: UInt32?=nil, strength: CGFloat=0, accent: UInt32?=nil
    /// Background of selected segments under white text; nil keeps the system colour.
    var accentFill: UInt32?=nil
}

/// Resolved colours for the current theme. UI code reads them through dynamic `NSColor`s
/// (`accent`, `panelColor`, `muted`, `Theme.color(...)`), so a switch only needs a redraw.
struct ThemePalette {
    var window, panel, timeline, timelineHeader, grid, text, muted, accent, input: NSColor
    var accentFill: NSColor?
}

enum Theme {
    static let preferenceKey="editor.colorTheme"
    static let systemID="system"
    static let changed=Notification.Name("VideoEditeurThemeChanged")

    enum Key: CaseIterable { case window, panel, timeline, timelineHeader, grid, text, muted, accent, input }
    /// (light, dark). Keep the editing canvas quieter than the surrounding controls.
    static let base: [Key:(UInt32,UInt32)]=[
        .window:(0xE9EDF2,0x101217), .panel:(0xFFFFFF,0x1B1F27), .timeline:(0xF7F9FC,0x14171E),
        .timelineHeader:(0xEFF3F7,0x1B1F27), .grid:(0xDFE5ED,0x2A303A), .text:(0x18202B,0xF2F5FB),
        .muted:(0x5E6878,0xA4ADBC), .accent:(0x006F69,0x53E3CE), .input:(0xF6F8FB,0x13161D),
    ]
    /// How strongly each surface takes the tint: the window background (toolbar and gaps) carries
    /// the colour, editing surfaces stay calm.
    static let tintWeight: [Key:CGFloat]=[.window:2.6, .panel:0.7, .timeline:0.5, .timelineHeader:0.9, .grid:1.0, .input:0.35]

    static let all: [ColorTheme]=[
        ColorTheme(id:"light",title:"浅色",dark:false,accentFill:0x00746D),
        ColorTheme(id:"dark",title:"深色",dark:true,accentFill:0x08776F),
        ColorTheme(id:"sunnyDay",title:"晴日",dark:false,tint:0xF2C230,strength:0.16,accent:0x8A6410,accentFill:0x9A7012),
        ColorTheme(id:"mangoParadise",title:"芒果",dark:false,tint:0xFF9A3C,strength:0.13,accent:0xB8560A,accentFill:0xD0661A),
        ColorTheme(id:"icyMint",title:"冰薄荷",dark:false,tint:0x4FCFB0,strength:0.12,accent:0x0F8A72,accentFill:0x16A085),
        ColorTheme(id:"coolBreeze",title:"微风",dark:false,tint:0x4C9BE8,strength:0.12,accent:0x1C66B8,accentFill:0x2478D0),
        ColorTheme(id:"bubblegum",title:"泡泡糖",dark:false,tint:0xFF7EC0,strength:0.12,accent:0xC02C78,accentFill:0xD63C8C),
        ColorTheme(id:"silkyPink",title:"丝绒粉",dark:false,tint:0xE8A0B4,strength:0.15,accent:0xA8446A,accentFill:0xB8507A),
        ColorTheme(id:"juicyPlum",title:"李子",dark:true,tint:0x8A3FA6,strength:0.16,accent:0xD59BF0,accentFill:0x8E44AD),
        ColorTheme(id:"moonlightGlow",title:"月光",dark:true,tint:0x4A5FA8,strength:0.16,accent:0x9DB2FF,accentFill:0x4A63C8),
        ColorTheme(id:"mysticalForest",title:"森林",dark:true,tint:0x3E7A4C,strength:0.16,accent:0x7CD38C,accentFill:0x2E8B47),
        ColorTheme(id:"spicyRed",title:"辣椒红",dark:true,tint:0xA63A30,strength:0.15,accent:0xFF8A7A,accentFill:0xC23B2E),
        ColorTheme(id:"coolSlate",title:"石板",dark:true,tint:0x5A6E85,strength:0.18,accent:0x8CBBEA,accentFill:0x3C6E9F),
    ]

    /// The saved id; the app was dark-only before themes, so dark stays the default.
    static var savedID: String { UserDefaults.standard.string(forKey:preferenceKey) ?? "dark" }
    private(set) static var current: ColorTheme=resolve(savedID)
    private(set) static var palette: ThemePalette=makePalette(current)

    static func resolve(_ id: String) -> ColorTheme {
        if id == systemID { return all[systemUsesDark ? 1 : 0] }
        return all.first { $0.id == id } ?? all[1]
    }
    static var systemUsesDark: Bool {
        UserDefaults.standard.string(forKey:"AppleInterfaceStyle")?.lowercased() == "dark"
    }

    static func select(_ id: String) {
        UserDefaults.standard.set(id,forKey:preferenceKey); apply()
    }
    /// Applies the saved theme (also after the system appearance changes, for "Use System Setting").
    static func apply() {
        current=resolve(savedID); palette=makePalette(current)
        NSApp.appearance=NSAppearance(named:current.dark ? .darkAqua : .aqua)
        NotificationCenter.default.post(name:changed,object:nil)
    }

    static func makePalette(_ theme: ColorTheme) -> ThemePalette {
        func value(_ key: Key) -> NSColor {
            let pair=base[key]!; let baseColor=rgb(theme.dark ? pair.1 : pair.0)
            guard let tint=theme.tint.map(rgb),let accent=theme.accent.map(rgb) else { return baseColor }
            switch key {
            case .accent: return accent
            // Text leans slightly towards the accent so it sits in the palette without losing contrast.
            case .text: return mix(baseColor,accent,theme.dark ? 0.06 : 0.12)
            case .muted: return mix(baseColor,accent,0.22)
            default: return mix(baseColor,tint,min(0.6,theme.strength*(tintWeight[key] ?? 0)))
            }
        }
        return ThemePalette(window:value(.window),panel:value(.panel),timeline:value(.timeline),timelineHeader:value(.timelineHeader),
                            grid:value(.grid),text:value(.text),muted:value(.muted),accent:value(.accent),input:value(.input),
                            accentFill:theme.accentFill.map(rgb))
    }

    /// A colour that always resolves against the current theme.
    static func color(_ pick: @escaping (ThemePalette)->NSColor) -> NSColor {
        NSColor(name:nil) { _ in pick(Theme.palette) }
    }

    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed:CGFloat(hex>>16 & 0xFF)/255,green:CGFloat(hex>>8 & 0xFF)/255,blue:CGFloat(hex & 0xFF)/255,alpha:1)
    }
    static func mix(_ a: NSColor,_ b: NSColor,_ t: CGFloat) -> NSColor {
        let a=a.usingColorSpace(.sRGB)!, b=b.usingColorSpace(.sRGB)!
        return NSColor(srgbRed:a.redComponent+(b.redComponent-a.redComponent)*t,green:a.greenComponent+(b.greenComponent-a.greenComponent)*t,
                       blue:a.blueComponent+(b.blueComponent-a.blueComponent)*t,alpha:1)
    }

    /// Appearance → Color Theme submenu, grouped like the Windows edition.
    static func makeMenu(target: AnyObject, action: Selector) -> NSMenu {
        let menu=NSMenu(title:L("颜色主题"))
        func add(_ id: String,_ title: String) {
            let item=NSMenuItem(title:L(title),action:action,keyEquivalent:""); item.target=target; item.representedObject=id
            item.state=savedID == id ? .on : .off; menu.addItem(item)
        }
        for (i,theme) in all.enumerated() {
            if i == 2 || i == 8 { menu.addItem(.separator()) }
            add(theme.id,theme.title)
        }
        menu.addItem(.separator()); add(systemID,"跟随系统设置")
        return menu
    }
}
