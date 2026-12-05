import XCTest

final class WorklightTests: XCTestCase {
    func testModel() throws { try Checks.model() }
    func testAdapters() throws { try Checks.adapters() }
    func testDisk() throws { try Checks.disk() }
}
