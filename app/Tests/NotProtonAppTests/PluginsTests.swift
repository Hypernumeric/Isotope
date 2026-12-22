import Foundation
import Testing

@testable import NotProtonApp

@Suite("Listing plugins")
struct PluginsTests {

    @Test("A plugin's records, label, games and requires are read")
    func parsesRecords() {
        let text = """
        # comment
        [NOTPROTON_ROSETTA_TRAP_BOOST]
        label = Forza Horizon 6 fix
        label = second label is ignored
        inject = 1
        requires = Library/Application Support/notproton/plugins/boost.dylib
        apps = 2483190
        apps = 1551360

        [NOTPROTON_ENV_HUD_POS]
        type = choice
        empty =
        [ no close
        """
        let records = PluginConf.parse(text)
        #expect(records.map(\.id) == ["NOTPROTON_ROSETTA_TRAP_BOOST", "NOTPROTON_ENV_HUD_POS"])
        #expect(records[0].label == "Forza Horizon 6 fix")
        #expect(records[0].apps == ["2483190", "1551360"])
        #expect(records[0].requires == ["Library/Application Support/notproton/plugins/boost.dylib"])
        #expect(records[1].label == nil)
    }

    @Test("A plugin is listed by its name, or its file name without the number, never a toggle's label")
    func titles() {
        func title(_ file: String, _ text: String) -> String {
            PluginFile(url: URL(filePath: "/p/\(file)"), records: PluginConf.parse(text)).title
        }
        #expect(title("10-framescope.conf", "[A]\nname = FrameScope\nlabel = HUD\n") == "FrameScope")
        #expect(title("30-kosmickrisp.conf", "[A]\nlabel = KosmicKrisp (Mesa Vulkan)\n") == "kosmickrisp")
        #expect(title("mgf-shared.conf", "[A]\nlabel = Engine fixes\n") == "mgf-shared")
        #expect(title("20-.conf", "[A]\n") == "20-")
        #expect(title("40-b.conf", "[A]\nlabel = x\n[B]\nname = Late\n") == "b")
    }

    @Test("Requires resolve against home the way the launcher does")
    func resolvesLikeTheLauncher() {
        let home = URL(filePath: "/Users/tester")
        #expect(PluginConf.resolve("lib/a.dylib", home: home).path(percentEncoded: false) == "/Users/tester/lib/a.dylib")
        #expect(PluginConf.resolve("~/lib/a.dylib", home: home).path(percentEncoded: false) == "/Users/tester/lib/a.dylib")
        #expect(PluginConf.resolve("$HOME/lib/a.dylib", home: home).path(percentEncoded: false) == "/Users/tester/lib/a.dylib")
        #expect(PluginConf.resolve("/opt/a.dylib", home: home).path(percentEncoded: false) == "/opt/a.dylib")
    }

    @Test("A translation file's name gives its language, as conf.c reads it")
    func translationNames() {
        #expect(PluginConf.language(of: "zh-Hans.lang") == "zh-hans")
        #expect(PluginConf.language(of: "pt_BR.lang") == "pt-br")
        #expect(PluginConf.language(of: "zh_TW.lang") == "zh-hant")
        #expect(PluginConf.language(of: "zh.lang") == "zh-hans")
        #expect(PluginConf.language(of: "es-419.lang") == "es-419")
        #expect(PluginConf.language(of: "fil.lang") == "fil")
        #expect(PluginConf.language(of: "EN_US.lang") == "en-us")
        #expect(PluginConf.language(of: "en-aaaaaaaa-bbbbbbbb-cccccccc-ddddd.lang") != nil)
        for bad in [".lang", "1x.lang", "en-abcdefghi.lang", "e.lang", "language.lang", "it.conf", "nothoyo.it.lang",
                    "en-aaaaaaaa-bbbbbbbb-cccccccc-dddddd.lang"] {
            #expect(PluginConf.language(of: bad) == nil, "\(bad)")
        }
    }

    @Test("Every fixture file name gives the language conf.c gives it")
    func translationNamesAgreeWithConf() throws {
        let expected = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "dylib/tests/conf-fixtures/LANG_EXPECTED")
        var checked = 0
        for line in try String(contentsOf: expected, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: line.hasPrefix("!") ? "\t" : " ").map(String.init)
            if line.hasPrefix("== "), parts.count == 3 {
                let name = URL(filePath: parts[1]).lastPathComponent
                #expect(PluginConf.language(of: name) == parts[2], "\(name)")
                checked += 1
            } else if line.hasPrefix("!"), parts.count == 3, parts[2] == "bad-name" {
                let name = URL(filePath: parts[1]).lastPathComponent
                #expect(PluginConf.language(of: name) == nil, "\(name)")
                checked += 1
            }
        }
        #expect(checked > 10)
    }

    @Test("The Mac's first language picks a translation the way Steam's language does")
    func picksALanguage() {
        let offered = ["it", "zh-hans", "pt"]
        #expect(PluginConf.pick(offered, for: "zh-Hans-CN") == "zh-hans")
        #expect(PluginConf.pick(offered, for: "zh-CN") == "zh-hans")
        #expect(PluginConf.pick(offered, for: "pt-BR") == "pt")
        #expect(PluginConf.pick(offered, for: "fr-FR") == nil)
        #expect(PluginConf.pick(offered, for: "zh-Hant-TW") == nil)
        #expect(PluginConf.pick(["zh-hans"], for: "zh-TW") == nil)
        #expect(PluginConf.pick(["zh-hans"], for: "zh") == "zh-hans")
        #expect(PluginConf.pick(["no"], for: "nb-NO") == "no")
        #expect(PluginConf.pick(["nb"], for: "no") == "nb")
        #expect(PluginConf.pick(["pt-br"], for: "pt-PT") == "pt-br")
        #expect(PluginConf.pick(["es", "es-419"], for: "es-MX") == "es")
        #expect(PluginConf.pick(["es-419"], for: "es-MX") == "es-419")
        #expect(PluginConf.pick(offered, for: "en") == nil)
        #expect(PluginConf.pick(offered, for: nil) == nil)
        #expect(PluginConf.pick([], for: "en") == nil)
        #expect(PluginConf.pick(["en", "zh-hans"], for: "en-US") == "en", "a conf not written in English can ship en.lang")
    }

    @Test("A plugin is listed in the Mac's language, and its translations go with it")
    func translatedPlugin() throws {
        let home = try scratchDirectory("plugin-lang")
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "plugins")
        let tr = folder.appending(path: "translations")
        for dir in ["10-a", "20-other"] {
            try FileManager.default.createDirectory(at: tr.appending(path: dir), withIntermediateDirectories: true)
        }
        try "[NOTPROTON_A]\nname = Hoyo\ngroup = Games / Hoyo\nlabel = Enable\n[NOTPROTON_B]\nlabel = Fix\n"
            .write(to: folder.appending(path: "10-a.conf"), atomically: true, encoding: .utf8)
        try "[NOTPROTON_A]\nname = 米哈游\ngroup = 游戏 / 米哈游\n[NOTPROTON_B]\nlabel = 修复\n"
            .write(to: tr.appending(path: "10-a/zh-Hans.lang"), atomically: true, encoding: .utf8)
        try "[NOTPROTON_A]\nname = Hoyo IT\n"
            .write(to: tr.appending(path: "10-a/it.lang"), atomically: true, encoding: .utf8)
        try "[NOTPROTON_A]\nname = Elsewhere\n"
            .write(to: tr.appending(path: "20-other/zh-Hans.lang"), atomically: true, encoding: .utf8)

        let zh = try #require(PluginsModel.scan(folder, language: "zh-Hans-CN").first)
        #expect(zh.title == "米哈游")
        #expect(zh.category == "Games")
        #expect(zh.categoryTitle == "游戏")
        let other = PluginFile(url: URL(filePath: "/p/05-b.conf"), records: PluginConf.parse("[NOTPROTON_C]\ngroup = Games / Other\n"))
        let rows = PluginRow.rows([other, zh])
        #expect(rows.map(\.title) == ["游戏"])
        #expect(rows.first?.files.count == 2)
        #expect(zh.records.map(\.label) == ["Enable", "修复"])
        #expect(zh.translations?.lastPathComponent == "10-a")
        #expect(try #require(PluginsModel.scan(folder, language: "it").first).title == "Hoyo IT")
        #expect(try #require(PluginsModel.scan(folder, language: "en-US").first).title == "Hoyo")
    }

    @Test("Plugins sharing a group's top level are listed under it, in load order")
    func groupsByCategory() {
        func file(_ name: String, _ group: String?) -> PluginFile {
            var record = PluginRecord(id: name.uppercased())
            record.group = group
            return PluginFile(url: URL(filePath: "/p/\(name).conf"), records: [record])
        }
        let rows = PluginRow.rows([
            file("10-a", nil), file("20-b", "Brand / Video"), file("30-c", " "),
            file("40-d", "Other"), file("50-e", "Brand"),
        ])
        #expect(rows.map(\.id) == ["10-a.conf", "/Brand", "30-c.conf", "/Other"])
        #expect(rows[1].files.map(\.id) == ["20-b.conf", "50-e.conf"])
    }

    @Test("An app's plugins and its compatibility tool share the app's category")
    @MainActor
    func toolJoinsItsApp() async throws {
        let home = try scratchDirectory("plugin-tool")
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "plugins"), tools = home.appending(path: "tools")
        for dir in ["fexmac", "notproton-x", "loose"] {
            try FileManager.default.createDirectory(at: tools.appending(path: dir), withIntermediateDirectories: true)
            try "\"compat_tools\"\n{\n  \"\(dir)\"\n  {\n    \"display_name\" \"\(dir) tool\"\n  }\n}\n"
                .write(to: tools.appending(path: "\(dir)/compatibilitytool.vdf"), atomically: true, encoding: .utf8)
        }
        for dir in ["fexmac", "notproton-x"] {
            try FileManager.default.createSymbolicLink(
                at: tools.appending(path: "\(dir)/FEXMac.app"), withDestinationURL: URL(filePath: "/Applications/FEXMac.app"))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "[NOTPROTON_HUD]\nrequires = /Applications/FEXMac.app/Contents/Frameworks/libhud.dylib\n"
            .write(to: folder.appending(path: "10-hud.conf"), atomically: true, encoding: .utf8)

        let model = PluginsModel(folder: folder, home: home, compatTools: tools)
        await model.load()
        let row = try #require(model.row("/FEXMac"))
        guard case .category(_, let files, let found) = row else { Issue.record("not a category"); return }
        #expect(files.map(\.id) == ["10-hud.conf"])
        #expect(found.map(\.title) == ["fexmac tool"])
        #expect(model.row("tool:fexmac") == .tool(found[0]))
    }

    @Test("Preamble keys do not create phantom records in a sectioned file")
    func preambleKeysDoNotCreatePhantomRecords() {
        let records = PluginConf.parse("label = preamble\n[sec]\nlabel = real\n")
        #expect(records.count == 1)
        #expect(records[0].id == "sec")
        #expect(records[0].label == "real")
    }

    @Test("A directory at a requires path is not a requirement met")
    @MainActor
    func directoryRequirementIsRejected() async throws {
        let fm = FileManager.default
        let home = try scratchDirectory("plugin-dir-req")
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "plugins")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appending(path: "d"), withIntermediateDirectories: true)
        try "requires = d\n".write(to: folder.appending(path: "x.conf"), atomically: true, encoding: .utf8)
        let model = PluginsModel(folder: folder, home: home, compatTools: home)
        await model.load()
        #expect(model.missing(model.plugins[0]) == "d")
    }

    @Test("Only the first four requirement alternatives count")
    @MainActor
    func fifthOnlyMatchIsMissing() async throws {
        let fm = FileManager.default
        let home = try scratchDirectory("plugin-four-req")
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "plugins")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("e".utf8).write(to: home.appending(path: "e"))
        let conf = "requires = a\nrequires = b\nrequires = c\nrequires = d\nrequires = e\n"
        try conf.write(to: folder.appending(path: "x.conf"), atomically: true, encoding: .utf8)
        let model = PluginsModel(folder: folder, home: home, compatTools: home)
        await model.load()
        #expect(model.missing(model.plugins[0]) == "a")
    }

    @Test("A symlink to a regular file satisfies the requirement")
    @MainActor
    func fileSymlinkSatisfiesRequirement() async throws {
        let fm = FileManager.default
        let home = try scratchDirectory("plugin-symlink-ok")
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "plugins")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: home.appending(path: "real"))
        try fm.createSymbolicLink(at: home.appending(path: "l"), withDestinationURL: home.appending(path: "real"))
        try "requires = l\n".write(to: folder.appending(path: "x.conf"), atomically: true, encoding: .utf8)
        let model = PluginsModel(folder: folder, home: home, compatTools: home)
        await model.load()
        #expect(model.missing(model.plugins[0]) == nil)
    }

    @Test("A dangling symlink does not satisfy the requirement")
    @MainActor
    func danglingSymlinkIsMissing() async throws {
        let fm = FileManager.default
        let home = try scratchDirectory("plugin-symlink-dangling")
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "plugins")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appending(path: "l"), withDestinationURL: home.appending(path: "gone"))
        try "requires = l\n".write(to: folder.appending(path: "x.conf"), atomically: true, encoding: .utf8)
        let model = PluginsModel(folder: folder, home: home, compatTools: home)
        await model.load()
        #expect(model.missing(model.plugins[0]) == "l")
    }

    @Test("A symlink to a directory does not satisfy the requirement")
    @MainActor
    func directorySymlinkIsMissing() async throws {
        let fm = FileManager.default
        let home = try scratchDirectory("plugin-symlink-dir")
        defer { try? fm.removeItem(at: home) }
        let folder = home.appending(path: "plugins")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appending(path: "d"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appending(path: "l"), withDestinationURL: home.appending(path: "d"))
        try "requires = l\n".write(to: folder.appending(path: "x.conf"), atomically: true, encoding: .utf8)
        let model = PluginsModel(folder: folder, home: home, compatTools: home)
        await model.load()
        #expect(model.missing(model.plugins[0]) == "l")
    }

    @Test("Plugin names enforce the 64-byte and control-character rules")
    func nameValidation() {
        let ok64 = String(repeating: "n", count: 64)
        #expect(PluginName.valid(ok64))
        #expect(!PluginName.valid(ok64 + "n"))
        #expect(!PluginName.valid(""))
        #expect(!PluginName.valid("a\u{1}b"))
        #expect(!PluginName.valid("a\u{7f}b"))
        #expect(PluginName.valid("a b"))

        let parsed = PluginConf.parse("[A]\nname = \(ok64)\nlabel = L\n")
        #expect(parsed.first?.name == ok64)
        let bad = PluginConf.parse("[A]\nname = too\u{1}long-name\nlabel = L\n")
        #expect(bad.first?.name == nil)
        let repeated = PluginConf.parse("[A]\nname = First\nname = Second\nlabel = L\n")
        #expect(repeated.first?.name == nil)
        let invalidThenValid = PluginConf.parse("[A]\nname = bad\u{1}\nname = Second\nlabel = L\n")
        #expect(invalidThenValid.first?.name == nil)
        let mb64 = String(repeating: "é", count: 32)
        #expect(PluginName.valid(mb64))
        let mb65 = mb64 + "a"
        #expect(mb65.utf8.count == 65)
        #expect(PluginConf.parse("name=\(mb65)\nlabel=L").first?.name == nil)
        #expect(!PluginName.valid(mb64 + "é"))
        let mbParsed = PluginConf.parse("[A]\nname = \(mb64)\nlabel = L\n")
        #expect(mbParsed.first?.name == mb64)
    }

    @Test("An invalid translation never replaces a valid base name")
    func translationKeepsBaseName() {
        let base = PluginConf.parse("[A]\nname = Base\nlabel = L\n")
        let tr = "[A]\nname = Bad\u{1}\n"
        let out = PluginConf.translate(base, with: tr)
        #expect(out.first?.name == "Base")
        for fields in ["name=First\nname=Other", "name=\nname=Other", "name=First\nname=  ", "name=Bad\u{1}\nname=Other"] {
            #expect(PluginConf.parse(fields).first?.name == nil)
            #expect(PluginConf.translate(base, with: "[A]\n" + fields).first?.name == "Base")
        }
        let good = PluginConf.translate(base, with: "[A]\nname = Bueno\n")
        #expect(good.first?.name == "Bueno")
        let repeatedBase = PluginConf.parse("[A]\nname = Base\nname = Other\nlabel = L\n")
        #expect(PluginConf.translate(repeatedBase, with: "[A]\nname = Hola\n").first?.name == "Hola")
    }
}
