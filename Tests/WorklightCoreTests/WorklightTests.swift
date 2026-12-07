import XCTest

final class WorklightTests: XCTestCase {
    func testStateColors() throws { try checkStateColors() }
    func testSoundSelection() throws { try checkSoundSelection() }
    func testDoneSoundDefault() throws { try checkDoneSoundDefault() }
    func testLatestRelease() throws { try checkLatestRelease() }
    func testLoginItem() throws { try Checks.loginItem() }
    func testModel() throws { try Checks.model() }
    func testProcessOwners() throws { try Checks.processOwners() }
    func testStatusPills() throws { try Checks.statusPills() }
    func testAdapters() throws { try Checks.adapters() }
    func testDisk() throws { try Checks.disk() }
}
