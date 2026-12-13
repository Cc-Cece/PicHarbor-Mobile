import XCTest
@testable import PicHarbor

final class AboutVersionTests: XCTestCase {
    func testVersionDisplayIncludesShortVersionAndBuildNumber() {
        let info: [String: Any] = [
            "CFBundleShortVersionString": "2.0.3",
            "CFBundleVersion": "59",
        ]
        XCTAssertEqual(AppVersionInfo.versionDisplay(info: info), "2.0.3 (59)")
    }

    func testBuildMetadataFormatsCommitAndDate() {
        let info: [String: Any] = [
            "PicHarborBuildCommit": "ea88bb8",
            "PicHarborBuildDate": "2026-12-13",
        ]
        XCTAssertEqual(AppVersionInfo.buildMetadataLine(info: info), "ea88bb8 · 2026-12-13")
    }

    func testBuildMetadataIsNilWhenNotInjectedOrUnexpanded() {
        XCTAssertNil(AppVersionInfo.buildMetadataLine(info: [:]))
        XCTAssertNil(AppVersionInfo.buildMetadataLine(info: [
            "PicHarborBuildCommit": "",
            "PicHarborBuildDate": "   ",
        ]))
        XCTAssertNil(AppVersionInfo.buildMetadataLine(info: [
            "PicHarborBuildCommit": "$(PICHARBOR_BUILD_COMMIT)",
            "PicHarborBuildDate": "$(PICHARBOR_BUILD_DATE)",
        ]))
    }
}
