import Foundation
import Testing

@testable import NotProtonApp

@Suite("Localization")
struct LocalizationTests {
    let chinese = Bundle.module.path(forResource: "zh-Hans", ofType: "lproj").flatMap(Bundle.init(path:))

    @Test("Chinese text is looked up with interpolated values in place")
    func chineseLookup() throws {
        let zh = try #require(chinese)
        #expect(String(localized: "Profiles", bundle: zh) == "配置文件")
        #expect(String(localized: "Delete \(3) prefixes?", bundle: zh) == "删除 3 个游戏容器？")
    }

    @Test("Chinese text can put interpolated values in another order")
    func chineseReorders() throws {
        let zh = try #require(chinese)
        #expect(String(localized: "Opened \("Wine Configuration") in \("Zuma Deluxe").", bundle: zh)
            == "已在“Zuma Deluxe”中打开Wine Configuration。")
    }

    let italian = Bundle.module.path(forResource: "it", ofType: "lproj").flatMap(Bundle.init(path:))

    @Test("Italian text is looked up with interpolated values in place")
    func italianLookup() throws {
        let it = try #require(italian)
        #expect(String(localized: "Profiles", bundle: it) == "Profili")
        #expect(String(localized: "Delete \(3) prefixes?", bundle: it) == "Eliminare 3 prefissi?")
        #expect(String(localized: "Opened \("Wine Configuration") in \("Zuma Deluxe").", bundle: it)
            == "Aperto Wine Configuration in Zuma Deluxe.")
    }

    @Test("Selected languages in the packaged app include setup and formatted profile changes",
          .enabled(if: ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_APP"]?.isEmpty == false))
    func packagedTranslations() throws {
        let path = try #require(ProcessInfo.processInfo.environment["ISOTOPE_PACKAGED_APP"])
        let resources = URL(fileURLWithPath: path).appending(path: "Contents/Resources")
        for (language, setup, saved, expected) in [
            ("it", "Configura Isotope", "Queste impostazioni sono già salvate.",
             "Modificato AppID 42\nPrima: A\nDopo: B"),
            ("zh-Hans", "设置 Isotope", "这些设置已保存。", "已修改 AppID 42\n更改前：A\n更改后：B")
        ] {
            let bundle = try #require(Bundle(url: resources.appending(path: "\(language).lproj")))
            #expect(String(localized: "Set Up Isotope", bundle: bundle) == setup)
            let change = String(localized: "Modified AppID \(UInt32(42))\nBefore: \("A")\nAfter: \("B")",
                                bundle: bundle)
            #expect(change == expected)
            #expect(String(localized: "These settings are already saved.", bundle: bundle) == saved)
        }
    }

    @Test("A string not yet translated into one language shows English there")
    func pendingTranslationFallsBack() throws {
        // Exercise a missing key without requiring a gap in the shipping catalog.
        let work = try scratchDirectory("translation")
        defer { try? FileManager.default.removeItem(at: work) }
        func fixture(_ language: String, _ entries: [String: String]) throws -> Bundle {
            let folder = work.appending(path: "\(language).lproj")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0)
            try data.write(to: folder.appending(path: "Localizable.strings"))
            return try #require(Bundle(url: folder))
        }
        let zh = try fixture("zh-Hans", ["Home": "主页"])
        let it = try fixture("it", ["Set Up Isotope": "Configura Isotope"])
        #expect(String(localized: "Home", bundle: zh) == "主页")
        #expect(String(localized: "Set Up Isotope", bundle: zh) == "Set Up Isotope")
        #expect(String(localized: "Set Up Isotope", bundle: it) == "Configura Isotope")
    }
}
