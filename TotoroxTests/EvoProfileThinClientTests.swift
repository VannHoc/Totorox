import XCTest
@testable import Totorox

final class EvoProfileThinClientTests: XCTestCase {
    func testEvoProfilePathDetection() {
        XCTAssertTrue(AovModMergerEngine.isEvoProfilePath("Resources/1.64.1/Databin/__totorox_evo_profile.json"))
        XCTAssertTrue(AovModMergerEngine.isEvoProfilePath("databin/__totorox_evo_profile.json"))
        XCTAssertFalse(AovModMergerEngine.isEvoProfilePath("Resources/1.64.1/Databin/Client/Actor/heroSkin.bytes"))
    }

    func testEvoProfileInventoryPathMatchesBackendContract() {
        XCTAssertTrue(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/version.txt"))
        XCTAssertTrue(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Ages/Prefab_Characters/167_WuKong/skill/S1.xml"))
        XCTAssertTrue(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Vanhoc_Milo/vanhoc_milo_167.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/AssetBundle/ResourcePackerInfoSetAll.assetbundle"))
        XCTAssertTrue(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Languages/VN_Garena_VN/languageMap.txt"))
        XCTAssertTrue(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Languages/VN_Garena_VN/lanMapIncremental.txt"))
        XCTAssertTrue(AovModMergerEngine.isServerConfigPath("Resources/1.64.1/Languages/VN_Garena_VN/lanMapIncremental.txt"))

        XCTAssertFalse(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Databin/__totorox_evo_profile.json"))
        XCTAssertFalse(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Sound/iOS/Vietnamese/Hero_WuKong_Show.bnk"))
        XCTAssertFalse(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/AssetBundle/Prefab_Characters/16707.assetbundle"))
        XCTAssertFalse(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/Languages/VN_Garena_VN/other.txt"))
        XCTAssertFalse(AovModMergerEngine.isEvoProfileInventoryPath("Resources/1.64.1/../escape.xml"))
    }

    func testMergeLocalHashesIntoEvoProfilePreservesServerHashesAndAddsLocal() throws {
        let baseProfile: [String: Any] = [
            "schema": "totorox.evo-profile/1",
            "items": [
                ["hero_id": 167, "target_skin_id": 16700, "source_skin_id": 16707, "target_evo_level": 5]
            ],
            "files": [
                "version.txt": String(repeating: "a", count: 64)
            ]
        ]
        let baseData = try JSONSerialization.data(withJSONObject: baseProfile, options: [.sortedKeys])
        let updatedData = try XCTUnwrap(
            AovModMergerEngine.mergeLocalHashesIntoEvoProfile(
                profileData: baseData,
                extraHashes: [
                    "version.txt": String(repeating: "f", count: 64), // không được ghi đè server
                    "Resources/1.64.1/Ages/167_S1.xml": String(repeating: "b", count: 64),
                    "Sound/iOS/Vietnamese/Hero.bnk": String(repeating: "c", count: 64) // heavy -> bỏ qua
                ]
            )
        )
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: updatedData) as? [String: Any])
        let files = try XCTUnwrap(parsed["files"] as? [String: String])
        XCTAssertEqual(files["version.txt"], String(repeating: "a", count: 64))
        XCTAssertEqual(files["Ages/167_S1.xml"], String(repeating: "b", count: 64))
        XCTAssertNil(files["Sound/iOS/Vietnamese/Hero.bnk"])
    }
}
