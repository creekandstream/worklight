import XCTest

final class WorklightTests: XCTestCase {
    func testRegisteredChecks() {
        for check in allChecks {
            do { try check.run() } catch { XCTFail("\(check.name): \(error)") }
        }
    }
}
