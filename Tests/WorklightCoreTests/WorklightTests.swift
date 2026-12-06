import XCTest

final class WorklightTests: XCTestCase {
    func testStateColors() throws { try checkStateColors() }
    func testSoundSelection() throws { try checkSoundSelection() }
    func testModel() throws { try Checks.model() }
    func testAdapters() throws { try Checks.adapters() }
    func testDisk() throws { try Checks.disk() }
}
