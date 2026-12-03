import Foundation

/// A model offered by the installed Codex CLI (`codex debug models`).
public struct CodexModelChoice: Equatable {
    public let slug: String
    public let name: String
    public init(slug: String, name: String) { self.slug=slug; self.name=name }
}

public enum CodexCatalog {
    /// Models Codex itself lists in its picker (`visibility` "list"), in its priority order. Output may carry
    /// log lines before the JSON; anything unreadable gives an empty list.
    public static func parse(_ data: Data) -> [CodexModelChoice] {
        guard let start=data.firstIndex(of:UInt8(ascii:"{")),
              let object=try? JSONSerialization.jsonObject(with:data[start...]) as? [String:Any],
              let models=object["models"] as? [[String:Any]] else { return [] }
        var seen=Set<String>()
        return models.enumerated()
            .filter { ($0.element["visibility"] as? String ?? "list") == "list" }
            .sorted { (($0.element["priority"] as? Int) ?? Int.max, $0.offset) < (($1.element["priority"] as? Int) ?? Int.max, $1.offset) }
            .compactMap { entry -> CodexModelChoice? in
                guard let slug=entry.element["slug"] as? String, !slug.isEmpty, seen.insert(slug).inserted else { return nil }
                let name=(entry.element["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? slug
                return CodexModelChoice(slug:slug,name:name)
            }
    }
    /// Slugs for the model menu: "" (Codex's own default, no `-m`) first, then the catalog; a saved model the
    /// catalog no longer lists is kept so opening the dialog does not change it.
    public static func menu(_ catalog: [CodexModelChoice], saved: String) -> [CodexModelChoice] {
        var items=[CodexModelChoice(slug:"",name:"")]+catalog
        if !saved.isEmpty, !catalog.contains(where: { $0.slug == saved }) { items.append(CodexModelChoice(slug:saved,name:saved)) }
        return items
    }
}
