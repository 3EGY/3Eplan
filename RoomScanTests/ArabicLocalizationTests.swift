import XCTest
@testable import RoomScan

final class ArabicLocalizationTests: XCTestCase {
    func testArabicCatalogIsBundled() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ar", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(bundle.localizedString(forKey: "保存", value: nil, table: nil), "حفظ")
        XCTAssertEqual(bundle.localizedString(forKey: "取消", value: nil, table: nil), "إلغاء")
    }

    func testBrandInAllBundledLanguages() throws {
        for language in ["ar", "en", "es", "ja", "zh-Hans", "zh-Hant"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(bundle.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist"), "3Eplan", language)
            XCTAssertEqual(bundle.localizedString(forKey: "CFBundleName", value: nil, table: "InfoPlist"), "3Eplan", language)
        }
    }

    func testArabicExportGuide() {
        let result = ExportPackager.readme(SampleData.plan(), chinese: false, arabic: true)
        XCTAssertTrue(result.contains("الإحداثيات والوحدات"))
        XCTAssertTrue(result.contains("scene.json"))
        XCTAssertFalse(result.contains("{{"))
    }

    func testArabicAndWesternDigits() {
        XCTAssertEqual(Fmt.positiveMillimeters("٤١٨٠"), 4180)
        XCTAssertEqual(Fmt.positiveMillimeters("۴۱۸۰"), 4180)
        XCTAssertEqual(Fmt.positiveMillimeters("4180"), 4180)
        XCTAssertNil(Fmt.positiveMillimeters("٠"))
        XCTAssertNil(Fmt.positiveMillimeters(""))
    }
}
