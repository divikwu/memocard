import Foundation
import Yams

struct FileIdentity: Codable {
    var id: String
    var path: String
    var hash: String
    var createdAt: String
}

func tagKey(_ value: String) -> String { value.lowercased().precomposedStringWithCanonicalMapping }

func normalizedPropertyTag(_ value: String) -> String? {
    var tag = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if tag.hasPrefix("#") { tag.removeFirst() }
    tag = tagKey(tag)
    return tag.range(of: #"^[\p{L}\p{N}_-]+(?:/[\p{L}\p{N}_-]+)*$"#, options: .regularExpression) != nil && tag.range(of: #"[\p{L}_-]"#, options: .regularExpression) != nil ? tag : nil
}
func propertyTags(_ node: Node?) -> [String] {
    guard let node else { return [] }
    let values = node.sequence.map(Array.init) ?? [node]
    var seen = Set<String>()
    return values.compactMap { $0.tag == Tag(.str) ? $0.scalar.flatMap { normalizedPropertyTag($0.string) } : nil }.filter { seen.insert($0).inserted }
}

private let inlineTagExpression = try! NSRegularExpression(pattern: #"(?:^|[\s(])#([\p{L}\p{N}_-]+(?:/[\p{L}\p{N}_-]+)*)(?![\p{L}\p{N}_/-])"#)

private let ignoredTagMarkdown = [
    #"(?m)^ {0,3}(`{3,}|~{3,})[^\n]*\n[\s\S]*?(?:^ {0,3}\1[^\n]*(?:\n|$)|(?![\s\S]))"#,
    #"(?m)^(?: {4}|\t).*$"#,
    #"(`+)[\s\S]*?\1"#,
    #"!?\[[^\]\n]*\]\([^\n)]*\)|\[\[[^\]\n]*\]\]|<[^>]*>|\$\$[\s\S]*?\$\$|\$[^\n$]+\$"#,
]

/// Source positions for editing, including an unfinished "#" or trailing path separator.
public struct EditableInlineTag {
    public let range: NSRange
    public let name: String?
}

private let editableTagExpression = try! NSRegularExpression(
    pattern: #"(?:^|[\s(])(#[\p{L}\p{N}_/-]*)"#)
private let excludedTagExpressions = ignoredTagMarkdown.map { try! NSRegularExpression(pattern: $0) }

public func editableInlineTags(in body: String) -> [EditableInlineTag] {
    guard body.contains("#") else { return [] }
    let source = body as NSString
    let whole = NSRange(location: 0, length: source.length)
    let excluded = excludedTagExpressions.flatMap { $0.matches(in: body, range: whole).map(\.range) }
    return editableTagExpression.matches(in: body, range: whole).compactMap { match in
        let range = match.range(at: 1)
        guard !excluded.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { return nil }
        return EditableInlineTag(range: range, name: normalizedPropertyTag(source.substring(with: range)))
    }
}

public func inlineTags(_ body: String) -> [String] {
    let text = ignoredTagMarkdown.reduce(body) { $0.replacingOccurrences(of: $1, with: "", options: .regularExpression) }
    var seen = Set<String>()
    return inlineTagExpression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
        guard let range = Range(match.range(at: 1), in: text) else { return nil }
        let tag = tagKey(String(text[range]))
        guard seen.insert(tag).inserted else { return nil }
        return tag.range(of: #"[\p{L}_-]"#, options: .regularExpression) == nil ? nil : tag
    }
}

private let obsidianHeader = try! NSRegularExpression(pattern: #"^(?:\uFEFF)?---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)"#)

// Validate body-only writes with exactly the same parser as disk reads,
// including a UTF-8 BOM or CRLF. A lone horizontal rule stays body text.
func hasKnowledgeHeader(_ body: String) -> Bool {
    obsidianHeader.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)) != nil
}

func parseObsidianNote(_ data: Data, relativePath: String, vaultID: String, identity: FileIdentity, modified: Date) throws -> ParsedNote {
    guard let decoded = String(data: data, encoding: .utf8) else { throw VaultError(code: "INVALID_NOTE", message: "笔记必须为 UTF-8 Markdown 文件。") }
    // Foundation validates UTF-8 but strips a leading BOM. Keep it in the original header.
    let source = data.starts(with: [0xEF, 0xBB, 0xBF]) ? String(decoding: data, as: UTF8.self) : decoded
    let match = obsidianHeader.firstMatch(in: source, range: NSRange(source.startIndex..., in: source))
    var header = source.hasPrefix("\u{FEFF}") ? "\u{FEFF}" : ""
    var root = Node([(Node, Node)]())
    if let match, let whole = Range(match.range, in: source), let yaml = Range(match.range(at: 1), in: source) {
        header = String(source[whole])
        do {
            if let node = try Yams.compose(yaml: String(source[yaml])), node.null == nil {
                guard let mapping = node.mapping else { throw VaultError(code: "INVALID_FRONTMATTER", message: "YAML 属性必须是键值对象。") }
                var keys = Set<String>()
                for pair in mapping {
                    guard let key = pair.key.scalar?.string, keys.insert(key).inserted else { throw VaultError(code: "INVALID_FRONTMATTER", message: "YAML 属性包含重复或非字符串键。") }
                }
                root = node
            }
        } catch { throw VaultError(code: "INVALID_FRONTMATTER", message: "无法安全读取 YAML 属性。") }
    }
    let (title, body) = noteContent(String(source.dropFirst(header.count)), path: relativePath, header: header)
    let tags = try validatedTags(propertyTags(root["tags"]) + inlineTags(body))
    let override = root[creationTimePropertyKey]?.scalar?.string
    let createdAt = override.flatMap { (try? parseDate($0)) != nil ? $0 : nil } ?? identity.createdAt
    return ParsedNote(note: Note(title: title, id: identity.id, body: body, tags: tags, createdAt: createdAt,
        updatedAt: timestamp(modified), deletedAt: nil, contentHash: sha256(data), relativePath: relativePath,
        sourceUrl: "memocard://note/\(identity.id)?vault=\(vaultID)",
        contentTypeOverride: ContentType.read(from: root), photoOrder: NotePhotoOrder.read(from: root)), frontmatter: root, createdDate: try parseDate(createdAt), identityCreatedAt: identity.createdAt, originalHeader: header)
}

func encodedObsidianNote(_ parsed: ParsedNote?, body: String, displayTitle: String?) -> Data {
    var header = withoutLegacyNoteTitle(parsed?.originalHeader ?? "")
    let newline = header.contains("\r\n") ? "\r\n" : "\n"
    let content = bodyWithNoteTitle(body, title: displayTitle, newline: newline)
    if !content.isEmpty, header.hasSuffix("---") { header += newline }
    return Data((header + content).utf8)
}

/// Rewrite only tag tokens that the Markdown index recognizes. Keep the original
/// UTF-16 offsets as code, links and math are removed from the searchable copy.
public func replacingInlineTag(in body: String, from: String, to: String?, keepLabel: Bool = true) -> String {
    var searchable = body as NSString
    var offsets = Array(0..<searchable.length)
    for pattern in ignoredTagMarkdown {
        let regex = try! NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: searchable as String, range: NSRange(location: 0, length: searchable.length))
        guard !matches.isEmpty else { continue }
        var kept: [Int] = []
        var cursor = 0
        for match in matches {
            kept.append(contentsOf: offsets[cursor..<match.range.location])
            cursor = NSMaxRange(match.range)
        }
        kept.append(contentsOf: offsets[cursor...])
        offsets = kept
        searchable = regex.stringByReplacingMatches(in: searchable as String, range: NSRange(location: 0, length: searchable.length), withTemplate: "") as NSString
    }
    let result = NSMutableString(string: body)
    for match in inlineTagExpression.matches(in: searchable as String, range: NSRange(location: 0, length: searchable.length)).reversed() {
        let token = match.range(at: 1), first = offsets[token.location - 1], last = offsets[NSMaxRange(token) - 1]
        guard last - first == token.length, tagKey(searchable.substring(with: token)) == tagKey(from) else { continue }
        let replacement = to.map { "#" + $0 } ?? (keepLabel ? searchable.substring(with: token) : "")
        result.replaceCharacters(in: NSRange(location: first, length: last - first + 1), with: replacement)
    }
    return result as String
}
