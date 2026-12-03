import AppKit
import SubtitleCore

/// Switches the interface language while the app runs. Windows, menus and controls keep their state; every
/// title, label, placeholder and tooltip that is a known interface string is replaced by its counterpart, and
/// the parts the editor builds from the project (lists, inspector, timeline, status) are refreshed.
/// Text that is not an interface string (subtitles, file and project names) is never touched.
enum LiveLanguage {
    static func translated(_ text: String, _ language: InterfaceLanguage) -> String? {
        UILocalization.counterpart(text,in:language)
    }
    static func apply(_ menu: NSMenu, _ language: InterfaceLanguage) {
        if let t=translated(menu.title,language) { menu.title=t }
        for item in menu.items {
            if let t=translated(item.title,language) { item.title=t }
            if let tip=item.toolTip, let t=translated(tip,language) { item.toolTip=t }
            if let submenu=item.submenu { apply(submenu,language) }
        }
    }
    /// Ticks the chosen language in App › Interface Language.
    static func checkLanguage(in menu: NSMenu,_ language: InterfaceLanguage) {
        for item in menu.items {
            if item.action == #selector(AppDelegate.changeInterfaceLanguage(_:)) { item.state=(item.representedObject as? String) == language.rawValue ? .on : .off }
            if let submenu=item.submenu { checkLanguage(in:submenu,language) }
        }
    }
    static func apply(_ view: NSView, _ language: InterfaceLanguage) {
        if let tip=view.toolTip, let t=translated(tip,language) { view.toolTip=t }
        if let menu=view.menu { apply(menu,language) }
        switch view {
        case let popup as NSPopUpButton:
            if let menu=popup.menu { apply(menu,language) }
            popup.synchronizeTitleAndSelectedItem()
        case let segmented as NSSegmentedControl:
            for i in 0..<segmented.segmentCount {
                if let label=segmented.label(forSegment:i), let t=translated(label,language) { segmented.setLabel(t,forSegment:i) }
                if let tip=segmented.toolTip(forSegment:i), let t=translated(tip,language) { segmented.setToolTip(t,forSegment:i) }
            }
        case let button as NSButton:
            if let t=translated(button.title,language) { button.title=t }
            if let t=translated(button.alternateTitle,language) { button.alternateTitle=t }
            if let label=button.accessibilityLabel(), let t=translated(label,language) { button.setAccessibilityLabel(t) }
            // Action buttons use a smaller font for the longer English titles; keep the weight.
            if button is ActionButton, let font=button.font {
                let from: CGFloat=language == .en ? NSFont.systemFontSize : 11, to: CGFloat=language == .en ? 11 : NSFont.systemFontSize
                if font.pointSize == from, let resized=NSFont(descriptor:font.fontDescriptor,size:to) { button.font=resized }
            }
        case let field as NSTextField:
            // Editable fields hold the user's text; only their placeholder is interface text.
            if !field.isEditable, let t=translated(field.stringValue,language) { field.stringValue=t }
            if let placeholder=field.placeholderString, let t=translated(placeholder,language) { field.placeholderString=t }
        case let box as NSBox:
            if let t=translated(box.title,language) { box.title=t }
        case let tab as PanelTab:
            if let t=translated(tab.title,language) { tab.title=t }
        case let table as NSTableView:
            for column in table.tableColumns {
                if let t=translated(column.headerCell.stringValue,language) { column.headerCell.stringValue=t }
                if let tip=column.headerToolTip, let t=translated(tip,language) { column.headerToolTip=t }
            }
            table.headerView?.needsDisplay=true
        default: break
        }
        for sub in view.subviews { apply(sub,language) }
        view.needsDisplay=true; view.needsLayout=true
    }
}

extension EditorController {
    /// Switches the interface to `language` without restarting.
    func switchInterfaceLanguage(_ language: InterfaceLanguage) {
        guard language != InterfaceLanguage.current else { InterfaceLanguage.select(language); return }
        InterfaceLanguage.select(language)
        if let main=NSApp.mainMenu { LiveLanguage.apply(main,language); LiveLanguage.checkLanguage(in:main,language) }
        for window in NSApp.windows {
            if let t=LiveLanguage.translated(window.title,language) { window.title=t }
            if let content=window.contentView { LiveLanguage.apply(content,language) }
        }
        // Language-dependent widths chosen when the views were built.
        for (constraint,zh,en) in languageWidths { constraint.constant = language == .en ? en : zh }
        timeline.leading = language == .en ? 128 : 116
        view.window?.minSize=NSSize(width:Self.minimumWindowWidth,height:view.window?.minSize.height ?? 760)
        if let window=view.window, window.frame.width < Self.minimumWindowWidth {
            var frame=window.frame; frame.size.width=Self.minimumWindowWidth; window.setFrame(frame,display:true)
        }
        // Text built from the project and state.
        refresh(); refreshInspector(); refreshPlayback()
        root.needsLayout=true; root.layoutSubtreeIfNeeded()
        themeChanged()
        statusLabel.stringValue=L("界面语言已切换")
    }
}
