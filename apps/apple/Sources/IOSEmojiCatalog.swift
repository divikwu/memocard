import Foundation

enum IOSEmojiCatalog {
    static let categories = [
        (id: "smileys_people", title: "表情与人物", icon: "emoji-smile"),
        (id: "animals_nature", title: "动物与自然", icon: "tag-paw"),
        (id: "food_drink", title: "食物与饮料", icon: "emoji-spoon-and-fork"),
        (id: "travel_places", title: "旅行与地点", icon: "tag-airplane"),
        (id: "activities", title: "活动", icon: "tag-trophy"),
        (id: "objects", title: "物品", icon: "tag-idea"),
        (id: "symbols", title: "符号", icon: "emoji-shapes"),
        (id: "flags", title: "旗帜", icon: "tag-flag"),
    ]

    private struct Catalog: Decodable {
        struct Record: Decodable {
            let u: String
            let n: [String]
        }
        let emojis: [String: [Record]]
    }

    typealias Choice = (glyph: String, label: String)
    private static let sections: [String: [Choice]] = {
        guard let url = Bundle.main.url(forResource: "emoji-zh", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else {
            assertionFailure("Missing bundled Emoji catalog")
            return [:]
        }
        // Keep search terms from the original iOS shortcuts alongside the Web keywords.
        let aliases = ["📚": "书籍", "🗂️": "文件夹", "💡": "灵感", "⭐": "星标", "🎨": "设计", "💼": "工作",
                       "📝": "笔记", "🎯": "目标", "🌱": "生活", "📅": "日历", "📷": "摄影", "🧩": "项目"]
        return catalog.emojis.mapValues { records in
            records.compactMap { record in
                let codes = record.u.split(separator: "-")
                let scalars = codes.compactMap { UInt32($0, radix: 16).flatMap(Unicode.Scalar.init) }
                guard !scalars.isEmpty, scalars.count == codes.count else { return nil }
                let glyph = String(String.UnicodeScalarView(scalars))
                var names = record.n
                if let alias = aliases[glyph], !names.contains(alias) { names.append(alias) }
                return (glyph, names.joined(separator: "、"))
            }
        }
    }()
    private static let all = categories.flatMap { sections[$0.id] ?? [] }

    static func category(containing glyph: String) -> String {
        categories.first { sections[$0.id]?.contains(where: { $0.glyph == glyph }) == true }?.id ?? categories[0].id
    }

    static func choices(in category: String, matching query: String) -> [Choice] {
        guard !query.isEmpty else { return sections[category] ?? [] }
        if query.count == 1, query.utf16.count <= 32,
           query.unicodeScalars.contains(where: { $0.value == 0x20e3 || ($0.value > 127 && $0.properties.isEmoji) }) {
            return [all.first { $0.glyph == query } ?? (query, query)]
        }
        return all.filter { $0.label.localizedCaseInsensitiveContains(query) }
    }
}
