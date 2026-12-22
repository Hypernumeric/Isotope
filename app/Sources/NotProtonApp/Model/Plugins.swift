import AppKit
import Foundation
import Observation

// Plugin names: 1-64 UTF-8 bytes, no control characters or DEL.
enum PluginName {
    static func valid(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 64 else { return false }
        return !value.unicodeScalars.contains {
            $0.value < 0x20 || $0.value == 0x7f
        }
    }
}

struct PluginRecord: Equatable, Sendable {
    let id: String
    var label: String?
    var name: String?
    var group: String?
    // Display only. Grouping uses group.
    var shownGroup: String?
    var apps: [String] = []
    var requires: [String] = []
}

struct PluginFile: Identifiable, Equatable, Sendable {
    let url: URL
    let records: [PluginRecord]
    var translations: URL?

    var id: String { url.lastPathComponent }

    // name = on the first section names the plugin; a label only names a toggle.
    var title: String {
        if let name = records.first?.name { return name }
        let stem = url.deletingPathExtension().lastPathComponent
        let digits = stem.prefix { $0.isNumber }
        guard !digits.isEmpty, stem.dropFirst(digits.count).first == "-", stem.count > digits.count + 1 else { return stem }
        return String(stem.dropFirst(digits.count + 1))
    }

    // The part of group before " / ", the same top level the panel sorts rows under.
    // Without a group, the app its required files ship in, e.g. FEXMac.
    var category: String? {
        if let group = records.lazy.compactMap(\.group).first {
            let top = group.components(separatedBy: " / ")[0].trimmingCharacters(in: .whitespaces)
            return top.isEmpty ? nil : top
        }
        for path in requires {
            if let app = path.split(separator: "/").first(where: { $0.count > 4 && $0.hasSuffix(".app") }) {
                return String(app.dropLast(4))
            }
        }
        return nil
    }

    var categoryTitle: String? {
        guard let shown = records.first(where: { $0.group != nil })?.shownGroup else { return category }
        let top = shown.components(separatedBy: " / ")[0].trimmingCharacters(in: .whitespaces)
        return top.isEmpty ? category : top
    }

    var apps: [String] { records.flatMap(\.apps) }
    var requires: [String] { records.flatMap(\.requires) }
}

// A compatibility tool another app installed, such as FEXMac's.
struct ForeignTool: Identifiable, Equatable, Sendable {
    let url: URL
    let title: String
    let category: String

    var id: String { "tool:" + url.lastPathComponent }

    // The brand is the app the tool folder links to, e.g. FEXMac.app.
    nonisolated static func scan(_ folder: URL, skipping ours: Set<String>) -> [ForeignTool] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.sorted().compactMap { name in
            guard !name.hasPrefix("."), !ours.contains(name) else { return nil }
            let dir = folder.appending(path: name)
            let entries = (try? fm.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? []
            guard entries.contains("compatibilitytool.vdf"),
                  let app = entries.first(where: { $0.count > 4 && $0.hasSuffix(".app") })
            else { return nil }
            let vdf = (try? String(contentsOf: dir.appending(path: "compatibilitytool.vdf"), encoding: .utf8)) ?? ""
            return ForeignTool(url: dir, title: displayName(vdf) ?? name, category: String(app.dropLast(4)))
        }
    }

    nonisolated static func displayName(_ vdf: String) -> String? {
        for line in vdf.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\"", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count == 2, parts[0] == "display_name" { return parts[1] }
        }
        return nil
    }
}

enum PluginRow: Identifiable, Equatable, Sendable {
    case category(String, [PluginFile], [ForeignTool])
    case file(PluginFile)
    case tool(ForeignTool)

    // A file name can't contain "/", so a category can't collide with one.
    var id: String {
        switch self {
        case .category(let name, _, _): "/" + name
        case .file(let file): file.id
        case .tool(let tool): tool.id
        }
    }

    var files: [PluginFile] {
        switch self {
        case .category(_, let files, _): files
        case .file(let file): [file]
        case .tool: []
        }
    }

    var title: String {
        switch self {
        case .category(let name, _, _): name
        case .file(let file): file.title
        case .tool(let tool): tool.title
        }
    }

    // Tools only join a category some plugin already opened.
    static func rows(_ plugins: [PluginFile], tools: [ForeignTool] = []) -> [PluginRow] {
        var rows: [PluginRow] = []
        var at: [String: Int] = [:]
        for file in plugins {
            guard let key = file.category else { rows.append(.file(file)); continue }
            let title = file.categoryTitle ?? key
            if let i = at[key], case .category(let name, let files, _) = rows[i] {
                rows[i] = .category(name == key ? title : name, files + [file], [])
            } else {
                at[key] = rows.count
                rows.append(.category(title, [file], []))
            }
        }
        for tool in tools {
            guard let i = at[tool.category], case .category(let name, let files, let had) = rows[i] else { continue }
            rows[i] = .category(name, files, had + [tool])
        }
        return rows
    }
}

enum PluginConf {
    static func parse(_ text: String) -> [PluginRecord] {
        var records: [PluginRecord] = []
        var lastNamedRecord: Int?
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let hasSection = lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") }
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                guard let close = line.lastIndex(of: "]") else { continue }
                let id = line[line.index(after: line.startIndex)..<close].trimmingCharacters(in: .whitespaces)
                if !id.isEmpty { records.append(PluginRecord(id: id)) }
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            if records.isEmpty && !hasSection { records.append(PluginRecord(id: "")) }
            if records.isEmpty { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let last = records.count - 1
            if key == "name" {
                records[last].name = lastNamedRecord != last && PluginName.valid(value) ? value : nil
                lastNamedRecord = last
                continue
            }
            guard !value.isEmpty else { continue }
            switch key {
            case "label": if records[last].label == nil { records[last].label = value }
            case "group": if records[last].group == nil { records[last].group = value }
            case "apps": records[last].apps.append(value)
            case "requires": if records[last].requires.count < 4 { records[last].requires.append(value) }
            default: break
            }
        }
        return records
    }

    static let languageFilesMax = 64

    // Same rules as np_conf_lang_of in conf.c.
    static func language(of name: String) -> String? {
        guard name.hasSuffix(".lang") else { return nil }
        let tag = name.dropLast(5).replacingOccurrences(of: "_", with: "-")
        guard !tag.isEmpty, tag.count < 36 else { return nil }
        for (i, sub) in tag.split(separator: "-", omittingEmptySubsequences: false).enumerated() {
            let letters = sub.allSatisfy { $0.isASCII && $0.isLetter }
            let alnum = sub.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            guard i == 0 ? letters && (2...3).contains(sub.count) : alnum && (1...8).contains(sub.count)
            else { return nil }
        }
        return normalized(tag)
    }

    // zh regions map to a script. Plain zh is Simplified.
    static func normalized(_ tag: String) -> String {
        var t = tag.lowercased().replacingOccurrences(of: "_", with: "-")
        if t == "zh" { return "zh-hans" }
        for (region, script) in [("zh-cn", "zh-hans"), ("zh-sg", "zh-hans"), ("zh-tw", "zh-hant"),
                                 ("zh-hk", "zh-hant"), ("zh-mo", "zh-hant")]
        where t == region || t.hasPrefix(region + "-") {
            t = script + t.dropFirst(region.count)
        }
        return t
    }

    // Same matching as NP_WEB_TR in webpatch.c. nil shows the conf as written.
    static func pick(_ offered: [String], for language: String?) -> String? {
        guard let language else { return nil }
        let tag = normalized(language)
        let norwegian = { (p: String) -> [String] in
            for (from, to) in [("nb", "no"), ("no", "nb")] where p == from || p.hasPrefix(from + "-") {
                return [p, to + p.dropFirst(2)]
            }
            return [p]
        }
        var p = tag
        while !p.isEmpty && p != "zh" {
            if let hit = norwegian(p).first(where: offered.contains) { return hit }
            p = p.lastIndex(of: "-").map { String(p[..<$0]) } ?? ""
        }
        let base = tag.split(separator: "-").first.map(String.init) ?? ""
        guard base != "zh" else { return nil }
        return offered.first { $0.split(separator: "-").first.map(String.init) == base }
    }

    static func translate(_ records: [PluginRecord], with text: String) -> [PluginRecord] {
        let tr = Dictionary(parse(text).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return records.map { rec in
            guard let t = tr[rec.id] else { return rec }
            var r = rec
            r.name = t.name ?? r.name
            r.shownGroup = t.group
            r.label = t.label ?? r.label
            return r
        }
    }

    static func resolve(_ path: String, home: URL) -> URL {
        if path.hasPrefix("/") { return URL(filePath: path) }
        var rel = Substring(path)
        if rel.hasPrefix("~/") { rel = rel.dropFirst(2) } else if rel.hasPrefix("$HOME/") { rel = rel.dropFirst(6) }
        return home.appending(path: String(rel))
    }

}

@MainActor
@Observable
final class PluginsModel {

    private(set) var plugins: [PluginFile] = []
    private(set) var tools: [ForeignTool] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false

    let folder: URL
    let home: URL
    let compatTools: URL

    init(folder: URL = GraphicsBackends.pluginsFolder, home: URL = SupportPaths.home,
         compatTools: URL = SupportPaths.Steam.compatTools) {
        self.folder = folder
        self.home = home
        self.compatTools = compatTools
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        let folder = folder, compatTools = compatTools
        let (plugins, tools) = await Task.detached {
            let ours = Set(SupportPaths.Steam.notprotonTools(in: compatTools).map(\.lastPathComponent))
            return (Self.scan(folder), ForeignTool.scan(compatTools, skipping: ours))
        }.value
        self.plugins = plugins
        self.tools = tools
        hasLoaded = true
    }

    nonisolated static func scan(_ folder: URL, language: String? = Locale.preferredLanguages.first) -> [PluginFile] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.filter { !$0.hasPrefix(".") && $0.hasSuffix(".conf") }.sorted().map { name in
            let url = folder.appending(path: name)
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let translations = folder.appending(path: "translations").appending(path: String(name.dropLast(5)))
            guard FileManager.default.fileExists(atPath: translations.path(percentEncoded: false)) else {
                return PluginFile(url: url, records: PluginConf.parse(text))
            }
            let records = translated(PluginConf.parse(text), from: translations, language: language)
            return PluginFile(url: url, records: records, translations: translations)
        }
    }

    nonisolated static func translated(_ records: [PluginRecord], from folder: URL,
                                       language: String?) -> [PluginRecord] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        var files: [String: String] = [:]
        var order: [String] = []
        for (i, (name, lang)) in names.sorted().compactMap({ n in PluginConf.language(of: n).map { (n, $0) } })
            .enumerated() where i < PluginConf.languageFilesMax && files[lang] == nil {
            files[lang] = name
            order.append(lang)
        }
        guard let lang = PluginConf.pick(order, for: language), let name = files[lang],
              let text = try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
        else { return records }
        return PluginConf.translate(records, with: text)
    }

    func missing(_ file: PluginFile) -> String? {
        let exists: (String) -> Bool = { rel in
            let path = PluginConf.resolve(rel, home: self.home).resolvingSymlinksInPath().path(percentEncoded: false)
            let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type]
            return (type as? FileAttributeType) == FileAttributeType.typeRegular
        }
        return file.records.first { !$0.requires.isEmpty && !$0.requires.contains(where: exists) }?.requires.first
    }

    var rows: [PluginRow] { PluginRow.rows(plugins, tools: tools) }

    func row(_ id: PluginRow.ID?) -> PluginRow? {
        guard let id else { return nil }
        for row in rows {
            if row.id == id { return row }
            guard case .category(_, let files, let tools) = row else { continue }
            if let file = files.first(where: { $0.id == id }) { return .file(file) }
            if let tool = tools.first(where: { $0.id == id }) { return .tool(tool) }
        }
        return nil
    }

}
