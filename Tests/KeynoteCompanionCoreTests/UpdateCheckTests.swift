import XCTest
@testable import KeynoteCompanionCore

final class UpdateCheckTests: XCTestCase {
    private func newer(tag: String, than current: String) -> String? {
        let json = #"{"tag_name": "\#(tag)", "prerelease": false, "assets": []}"#
        return UpdateCheck.newerVersion(inLatestRelease: Data(json.utf8), than: current)
    }

    func testNewerReleaseIsReported() {
        XCTAssertEqual(newer(tag: "v0.2.0", than: "0.1.0"), "0.2.0")
        XCTAssertEqual(newer(tag: "0.2.0", than: "0.1.0"), "0.2.0")
        XCTAssertEqual(newer(tag: "v0.10.0", than: "0.9.0"), "0.10.0")
        XCTAssertEqual(newer(tag: "v1.0.0", than: "0.9.9"), "1.0.0")
    }

    func testSameOrOlderReleaseIsNot() {
        XCTAssertNil(newer(tag: "v0.1.0", than: "0.1.0"))
        XCTAssertNil(newer(tag: "v0.9.0", than: "0.10.0"))
    }

    func testDownloadURLMatchesTheReleaseWorkflowsAsset() {
        XCTAssertEqual(
            UpdateCheck.downloadURL(forVersion: "0.1.0").absoluteString,
            "https://github.com/horinezachary/horinetech-keynote-companion/releases/download/v0.1.0/Keynote-Companion-v0.1.0.zip")
    }

    func testAnythingElseIsIgnored() {
        XCTAssertNil(newer(tag: "nightly", than: "0.1.0"))
        XCTAssertNil(newer(tag: "", than: "0.1.0"))
        let rateLimited = Data(#"{"message": "API rate limit exceeded"}"#.utf8)
        XCTAssertNil(UpdateCheck.newerVersion(inLatestRelease: rateLimited, than: "0.1.0"))
        XCTAssertNil(UpdateCheck.newerVersion(inLatestRelease: Data(), than: "0.1.0"))
    }
}
