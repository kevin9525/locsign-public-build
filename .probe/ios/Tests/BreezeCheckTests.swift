import XCTest
@testable import BreezeCheck

final class BreezeCheckTests: XCTestCase {
    func testOfficialBreezeReleasePassesImportPreviewAndAutomaticPreflight() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Breeze", withExtension: "ipa", subdirectory: "Sample"))
        let preview = try IPAImportPreviewInspector().inspect(url)
        XCTAssertEqual(preview.name, "Breeze")
        XCTAssertEqual(preview.version, "3.1.0")
        XCTAssertEqual(preview.build, "2226")
        XCTAssertEqual(preview.bundleID, "com.zephyr.breeze")
        XCTAssertEqual(preview.fileSize, 27_861_953)
        XCTAssertNil(preview.automaticSigningIssue)
        XCTAssertTrue(preview.extensions.isEmpty)
        XCTAssertEqual(try ProvisioningIPAPreflight().inspect(url).bundleID, "com.zephyr.breeze")
    }
}
