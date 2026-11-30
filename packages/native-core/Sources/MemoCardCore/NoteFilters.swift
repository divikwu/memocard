import Foundation

enum NoteQuickFilter: String, Codable { case untagged, images, links }

// Match ASCII protocol casing without Foundation/ICU Unicode folding (for example, ſ → s).
private let quickFilterURLPattern = #"[hH][tT][tT][pP][sS]?://|[wW][wW][wW]\."#
private let quickFilterURLMarker = try! NSRegularExpression(pattern: quickFilterURLPattern)
// Consume internal links as whole tokens so URL-shaped labels do not count as webpage targets.
private let quickFilterLinkTokens = try! NSRegularExpression(pattern: #"(?i)!?\[\[[^\]\n]+\]\]|\[[^\]\n]+\]\(\s*<?([^)\n]+)\)|<a\b[^>]*\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))[^>]*>(?:[\s\S]*?</a\s*>)?|(?-i:\#(quickFilterURLPattern))[^\s<>"']+"#)
private let quickFilterWebTarget = try! NSRegularExpression(pattern: #"^(?:\#(quickFilterURLPattern))[^\s<>"')]+"#)

// Keep the same grammar in apps/ui/src/note-filters.ts.
func noteQuickFilters(_ note: Note) -> Set<NoteQuickFilter> {
    // None of the supported image/link forms can occur without these markers.
    // Avoid the Markdown regex pipeline for ordinary plain-text notes.
    if !note.body.utf8.contains(UInt8(ascii: "[")), !note.body.utf8.contains(UInt8(ascii: "<")),
       quickFilterURLMarker.firstMatch(in: note.body, range: NSRange(note.body.startIndex..., in: note.body)) == nil {
        return note.tags.isEmpty ? [.untagged] : []
    }
    var text = note.body
        .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)^ {0,3}(`{3,}|~{3,})[^\n]*\n[\s\S]*?(?:^ {0,3}\1[^\n]*(?:\n|$)|(?![\s\S]))"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)^(?: {4}|\t).*$"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(`+)[\s\S]*?\1"#, with: "", options: .regularExpression)
    let definitions = try! NSRegularExpression(pattern: #"(?m)^ {0,3}\[(?!\^)([^\]\n]+)\]:\s*(\S+).*$"#)
    var references: [String: String] = [:]
    for match in definitions.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        let label = (text as NSString).substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased()
        references[label] = (text as NSString).substring(with: match.range(at: 2))
    }
    text = definitions.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    let uses = try! NSRegularExpression(pattern: #"(!?)\[([^\]\n]+)\](?:\[([^\]\n]*)\])?(?!\(|\[)"#)
    for match in uses.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
        let source = text as NSString
        let label = source.substring(with: match.range(at: 2))
        let reference = match.range(at: 3).location == NSNotFound ? "" : source.substring(with: match.range(at: 3))
        if let target = references[(reference.isEmpty ? label : reference).trimmingCharacters(in: .whitespaces).lowercased()] {
            text = source.replacingCharacters(in: match.range, with: "\(source.substring(with: match.range(at: 1)))[\(label)](\(target))")
        }
    }
    let images = #"(?i)!\[[^\]\n]*\]\([^)\n]+\)|!\[\[[^\]\n]+\.(?:png|jpe?g|webp|gif|heic|heif|dng)(?:\|[^\]\n]*)?\]\]|<img\b[^>]*>"#
    let links = text.replacingOccurrences(of: images, with: "", options: .regularExpression)
    var filters = Set<NoteQuickFilter>()
    if note.tags.isEmpty { filters.insert(.untagged) }
    if text.range(of: images, options: .regularExpression) != nil { filters.insert(.images) }
    let hasWebLink = quickFilterLinkTokens.matches(in: links, range: NSRange(links.startIndex..., in: links)).contains { match in
        let targetRange = (1..<match.numberOfRanges).map { match.range(at: $0) }.first { $0.location != NSNotFound } ?? match.range
        let target = (links as NSString).substring(with: targetRange).trimmingCharacters(in: .whitespacesAndNewlines)
        return quickFilterWebTarget.firstMatch(in: target, range: NSRange(target.startIndex..., in: target)) != nil
    }
    if hasWebLink { filters.insert(.links) }
    return filters
}
