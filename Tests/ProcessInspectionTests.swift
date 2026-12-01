import XCTest
@testable import Joe_s_Mac_Monitor

final class ProcessInspectionTests: XCTestCase {
    func testSignatureLabelsAreHumanReadable() {
        XCTAssertEqual(ProcessSignatureStatus.verified.label, "Verified signature")
        XCTAssertEqual(ProcessSignatureStatus.unsigned.label, "Unsigned or ad-hoc")
        XCTAssertEqual(ProcessSignatureStatus.unavailable.label, "Signature unavailable")
    }

    func testCurrentProcessHasInspectableIdentity() {
        let currentPID = Int(ProcessInfo.processInfo.processIdentifier)
        let inspection = inspectProcess(pid: currentPID)
        XCTAssertEqual(inspection.pid, currentPID)
        XCTAssertNotNil(inspection.user)
        XCTAssertNotNil(inspection.executablePath)
    }
}
