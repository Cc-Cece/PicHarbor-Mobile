import XCTest
@testable import PicHarbor

final class ScopeDecouplingTests: XCTestCase {
    func testSavingScopeDoesNotTriggerAutomaticScan() {
        XCTAssertFalse(ScopeSavePolicy.shouldScanOnSettingsSave(triggerAutomaticScan: false))
        XCTAssertTrue(ScopeSavePolicy.shouldScanOnSettingsSave(triggerAutomaticScan: true))
    }

    func testTogglingAutomaticBackupTriggersScanOnEnableAndStopsOnDisable() {
        XCTAssertTrue(ScopeSavePolicy.shouldScanOnAutomaticToggle(previous: false, current: true))
        XCTAssertFalse(ScopeSavePolicy.shouldStopScanOnAutomaticToggle(previous: false, current: true))

        XCTAssertFalse(ScopeSavePolicy.shouldScanOnAutomaticToggle(previous: true, current: false))
        XCTAssertTrue(ScopeSavePolicy.shouldStopScanOnAutomaticToggle(previous: true, current: false))

        XCTAssertFalse(ScopeSavePolicy.shouldScanOnAutomaticToggle(previous: true, current: true))
        XCTAssertFalse(ScopeSavePolicy.shouldScanOnAutomaticToggle(previous: false, current: false))
    }

    func testFirstTimeScopeConfirmationPromptsIncrementalBackup() {
        XCTAssertTrue(ScopeSavePolicy.shouldPromptIncrementalBackup(wasScopeConfirmed: false))
        XCTAssertFalse(ScopeSavePolicy.shouldPromptIncrementalBackup(wasScopeConfirmed: true))
    }
}
