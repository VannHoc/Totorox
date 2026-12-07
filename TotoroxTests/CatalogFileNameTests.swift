import Foundation
import XCTest
@testable import Totorox

final class CatalogFileNameTests: XCTestCase {
    func testExportUsesHeroAndSkinWithVietnameseAccents() {
        let item = makeMod(hero: "Airi", skin: "Thứ nguyên Vệ thần")
        XCTAssertEqual(item.exportFileName, "Airi - Thứ nguyên Vệ thần.zip")
    }

    func testExportTrimsWhitespaceAndDoesNotDuplicateZipExtension() {
        let item = makeMod(hero: "  Murad  ", skin: " Thiên Luân Kiếm Thánh.ZIP ")
        XCTAssertEqual(item.exportFileName, "Murad - Thiên Luân Kiếm Thánh.zip")
    }

    func testExportFallsBackToDisplayNameWhenSkinMetadataIsMissing() {
        let item = makeMod(hero: "Airi", skin: "", name: "Airi - Thứ nguyên Vệ thần")
        XCTAssertEqual(item.exportFileName, "Airi - Thứ nguyên Vệ thần.zip")
        XCTAssertEqual(makeMod(hero: "", skin: "", name: "").exportFileName, "Mod.zip")
    }

    func testExportRemovesPathSeparatorsAndControlCharacters() {
        let item = makeMod(hero: "../Airi", skin: "Thứ/nguyên\\Vệ:thần\u{0000}")
        let fileName = item.exportFileName
        XCTAssertFalse(fileName.contains("/"))
        XCTAssertFalse(fileName.contains("\\"))
        XCTAssertFalse(fileName.contains(":"))
        XCTAssertFalse(fileName.contains("\u{0000}"))
        XCTAssertFalse(fileName.hasPrefix("."))
        XCTAssertTrue(fileName.hasSuffix(".zip"))
    }

    func testExportBoundsUnicodeFilenameLength() {
        let fileName = makeMod(hero: "Điêu Thuyền", skin: String(repeating: "Nhật Nguyệt ", count: 100)).exportFileName
        XCTAssertLessThanOrEqual(fileName.utf8.count, 244)
        XCTAssertTrue(fileName.hasSuffix(".zip"))
    }

    func testRepeatedDownloadsKeepReadableNamesWithoutOverwritingEachOther() throws {
        let sourceDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }
        let firstSource = sourceDirectory.appendingPathComponent("first.tmp")
        let secondSource = sourceDirectory.appendingPathComponent("second.tmp")
        let firstBytes = Data("first archive".utf8)
        let secondBytes = Data("second archive".utf8)
        try firstBytes.write(to: firstSource)
        try secondBytes.write(to: secondSource)
        let name = makeMod(hero: "Airi", skin: "Thứ nguyên Vệ thần").exportFileName
        let first = try APIService.stageModDownload(from: firstSource, fileName: name)
        defer { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }
        let second = try APIService.stageModDownload(from: secondSource, fileName: name)
        defer { try? FileManager.default.removeItem(at: second.deletingLastPathComponent()) }
        XCTAssertEqual(first.lastPathComponent, "Airi - Thứ nguyên Vệ thần.zip")
        XCTAssertEqual(second.lastPathComponent, first.lastPathComponent)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), firstBytes)
        XCTAssertEqual(try Data(contentsOf: second), secondBytes)
    }

    func testExportPreservesTotoExtension() {
        let item = ModCatalogItem(
            id: 8, name: "Airi TOTO", heroName: "Airi", skinName: "Thứ nguyên Vệ thần.toto", heroID: 130,
            resourceVersion: "1.64.1.14", version: nil, category: "skin",
            skinIconURL: nil, heroIconURL: nil, fileName: "Airi_ThuNguyenVeThan.toto",
            fileSize: 123, sha256: "", downloadCount: 0, createdAt: 0
        )
        XCTAssertTrue(item.isTotoPackage)
        XCTAssertEqual(item.exportFileName, "Airi - Thứ nguyên Vệ thần.toto")
    }

    private func makeMod(hero: String, skin: String, name: String = "Display name") -> ModCatalogItem {
        ModCatalogItem(
            id: 7, name: name, heroName: hero, skinName: skin, heroID: nil,
            resourceVersion: "1.64.1.14", version: nil, category: "skin",
            skinIconURL: nil, heroIconURL: nil, fileName: "Totorox_EVO_Lv5_ugly.zip",
            fileSize: 0, sha256: "", downloadCount: 0, createdAt: 0
        )
    }
}
