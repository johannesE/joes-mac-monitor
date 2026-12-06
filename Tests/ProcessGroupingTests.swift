import Foundation
import XCTest
@testable import Joe_s_Mac_Monitor

final class ProcessGroupingTests: XCTestCase {
    private func row(
        _ pid: Int,
        _ path: String?,
        name: String? = nil,
        cpu: Double = 1,
        energy: Double? = nil,
        memory: Int64 = 1_000,
        read: Int64? = nil,
        write: Int64? = nil
    ) -> ProcessInfoRow {
        let fallbackName = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "daemon\(pid)"
        return ProcessInfoRow(
            pid: pid, name: name ?? fallbackName, cpu: cpu, cpuTime: 10, energyImpact: energy, memory: memory,
            executablePath: path, diskReadPerSecond: read, diskWritePerSecond: write
        )
    }

    // MARK: Bundle paths

    func testOutermostBundleForPlainApp() {
        XCTAssertEqual(outermostAppBundlePath(forExecutable: "/Applications/Claude.app/Contents/MacOS/Claude"), "/Applications/Claude.app")
    }

    func testOutermostBundleForNestedHelper() {
        let helper = "/Applications/X.app/Contents/Frameworks/Y.framework/Helpers/Z.app/Contents/MacOS/Z"
        XCTAssertEqual(outermostAppBundlePath(forExecutable: helper), "/Applications/X.app")
    }

    func testBundlePathKeepsSpaces() {
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        XCTAssertEqual(outermostAppBundlePath(forExecutable: helper), "/Applications/Google Chrome.app")
        XCTAssertEqual(appDisplayName(bundlePath: "/Applications/Google Chrome.app"), "Google Chrome")
    }

    func testNoBundleForDaemonsBareNamesAndNil() {
        XCTAssertNil(outermostAppBundlePath(forExecutable: "/usr/libexec/logd"))
        XCTAssertNil(outermostAppBundlePath(forExecutable: "autofsd"))
        XCTAssertNil(outermostAppBundlePath(forExecutable: nil))
        XCTAssertNil(outermostAppBundlePath(forExecutable: "/usr/local/bin/tool.app"), "An executable is never its own bundle")
        XCTAssertNil(outermostAppBundlePath(forExecutable: "/opt/.app/bin/x"), "A bare .app component is not a bundle name")
    }

    func testRevealTargetPrefersAppBundle() {
        XCTAssertEqual(revealTarget(forExecutable: "/Applications/X.app/Contents/MacOS/X")?.path, "/Applications/X.app")
        XCTAssertEqual(revealTarget(forExecutable: "/usr/libexec/logd")?.path, "/usr/libexec/logd")
        XCTAssertNil(revealTarget(forExecutable: nil))
        XCTAssertNil(revealTarget(forExecutable: "autofsd"))
    }

    // MARK: Grouping

    func testUngroupedRowsAreOnePerProcessWithoutChildren() {
        let rows = processTableRows([row(1, "/Applications/A.app/Contents/MacOS/A"), row(2, "/usr/libexec/logd")], grouped: false)
        XCTAssertEqual(rows.map(\.id), [.process(1), .process(2)])
        XCTAssertTrue(rows.allSatisfy { $0.children == nil })
        XCTAssertEqual(rows[0].bundlePath, "/Applications/A.app", "Icons still need the bundle when ungrouped")
    }

    func testGroupingNestsHelpersUnderTheirApp() throws {
        let processes = [
            row(10, "/Applications/Claude.app/Contents/MacOS/Claude"),
            row(11, "/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)"),
            row(12, "/Applications/Calculator.app/Contents/MacOS/Calculator"),
            row(13, "/usr/libexec/logd")
        ]
        let rows = processTableRows(processes, grouped: true)
        XCTAssertEqual(rows.count, 3)
        let claude = try XCTUnwrap(rows.first { $0.id == .group(.app(bundlePath: "/Applications/Claude.app")) })
        XCTAssertEqual(claude.name, "Claude")
        XCTAssertEqual(claude.displayName, "Claude (2)")
        XCTAssertEqual(claude.processCount, 2)
        XCTAssertEqual(Set(claude.children?.map(\.id) ?? []), [.process(10), .process(11)])
        XCTAssertNil(claude.pid, "Group rows are not processes and cannot be quit")
        XCTAssertEqual(claude.revealURL?.path, "/Applications/Claude.app")
        XCTAssertTrue(rows.contains { $0.id == .process(12) && $0.children == nil }, "A single-process app stays a process row")
        XCTAssertEqual(rows.first { $0.id == .process(12) }?.bundlePath, "/Applications/Calculator.app")
        XCTAssertTrue(rows.contains { $0.id == .process(13) && $0.children == nil })
    }

    func testIdenticalExecutablesOutsideBundlesGroupByPath() throws {
        let processes = [
            row(1, "/usr/sbin/distnoted"),
            row(2, "/usr/sbin/distnoted"),
            row(3, "/usr/sbin/distnoted"),
            row(4, "/opt/homebrew/bin/node"),
            row(5, "/usr/local/bin/node"),
            row(6, "/usr/libexec/logd")
        ]
        let rows = processTableRows(processes, grouped: true)
        XCTAssertEqual(rows.count, 4, "Same name at different paths are different executables")
        let distnoted = try XCTUnwrap(rows.first { $0.id == .group(.executable("/usr/sbin/distnoted")) })
        XCTAssertEqual(distnoted.displayName, "distnoted (3)")
        XCTAssertNil(distnoted.bundlePath)
        XCTAssertEqual(distnoted.revealURL?.path, "/usr/sbin/distnoted")
        XCTAssertEqual(distnoted.children?.map(\.id), [.process(1), .process(2), .process(3)])
        XCTAssertTrue(rows.contains { $0.id == .process(4) })
        XCTAssertTrue(rows.contains { $0.id == .process(5) })
    }

    func testBareCommandNamesGroupByName() throws {
        let processes = [row(1, nil, name: "node"), row(2, nil, name: "node"), row(3, nil, name: "autofsd")]
        let rows = processTableRows(processes, grouped: true)
        let node = try XCTUnwrap(rows.first { $0.id == .group(.executable("node")) })
        XCTAssertEqual(node.displayName, "node (2)")
        XCTAssertNil(node.revealURL, "No path is known, so nothing can be revealed")
        XCTAssertTrue(rows.contains { $0.id == .process(3) })
    }

    func testFilteringBeforeGroupingKeepsMatchingChildren() throws {
        let processes = [
            row(100, "/usr/sbin/cfprefsd"),
            row(200, "/usr/sbin/cfprefsd"),
            row(201, "/usr/sbin/cfprefsd"),
            row(300, "/usr/libexec/logd")
        ]
        let matching = processes.filter { processMatches($0, query: "20") }
        let rows = processTableRows(matching, grouped: true)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].children?.map(\.id), [.process(200), .process(201)])
        XCTAssertEqual(rows[0].displayName, "cfprefsd (2)")
    }

    func testCountLabel() {
        XCTAssertEqual(processCountLabel(total: 756, matching: 756, topLevelRows: 212, isFiltering: false, grouped: true), "756 processes in 212 groups")
        XCTAssertEqual(processCountLabel(total: 756, matching: 756, topLevelRows: 756, isFiltering: false, grouped: false), "756 processes")
        XCTAssertEqual(processCountLabel(total: 756, matching: 12, topLevelRows: 3, isFiltering: true, grouped: true), "12 of 756 processes")
        XCTAssertEqual(processCountLabel(total: 1, matching: 1, topLevelRows: 1, isFiltering: false, grouped: true), "1 process in 1 group")
    }

    func testGroupSumsOnlyMeasuredValues() {
        let processes = [
            row(1, "/Applications/A.app/Contents/MacOS/A", cpu: 12.5, energy: 4, memory: 100, read: 1_000, write: nil),
            row(2, "/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/B", cpu: 7.5, energy: nil, memory: 50, read: 500, write: nil)
        ]
        let group = processTableRows(processes, grouped: true)[0]
        XCTAssertEqual(group.cpu, 20, accuracy: 0.0001)
        XCTAssertEqual(group.cpuTime, 20, accuracy: 0.0001)
        XCTAssertEqual(group.memory, 150)
        XCTAssertEqual(group.energyImpact ?? -1, 4, accuracy: 0.0001)
        XCTAssertEqual(group.diskReadPerSecond, 1_500)
        XCTAssertNil(group.diskWritePerSecond, "No measured values must stay unavailable, not 0")
    }

    func testSumOfAvailable() {
        XCTAssertNil(sumOfAvailable([Int64?]()))
        XCTAssertNil(sumOfAvailable([nil, nil] as [Double?]))
        XCTAssertEqual(sumOfAvailable([1, nil, 2] as [Int64?]), 3)
    }

    // MARK: Filtering, sorting, lookup

    func testFilterMatchesNamePIDAndAppName() {
        let helper = row(4242, "/Applications/Claude.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        XCTAssertTrue(processMatches(helper, query: ""))
        XCTAssertTrue(processMatches(helper, query: "help"))
        XCTAssertTrue(processMatches(helper, query: "4242"))
        XCTAssertTrue(processMatches(helper, query: "claude"))
        XCTAssertFalse(processMatches(helper, query: "safari"))
    }

    func testSortingAppliesToGroupsAndChildren() {
        let processes = [
            row(1, "/Applications/A.app/Contents/MacOS/A", cpu: 1),
            row(2, "/Applications/A.app/Contents/Helpers/H.app/Contents/MacOS/H", cpu: 30),
            row(3, "/usr/libexec/logd", cpu: 5)
        ]
        let order = [KeyPathComparator(\ProcessTableRow.cpu, order: .reverse)]
        let rows = sortedProcessRows(processTableRows(processes, grouped: true), using: order)
        XCTAssertEqual(rows.map(\.id), [.group(.app(bundlePath: "/Applications/A.app")), .process(3)])
        XCTAssertEqual(rows[0].children?.map(\.id), [.process(2), .process(1)])
    }

    func testUnavailableDiskRatesSortBelowMeasuredZero() {
        let measured = ProcessTableRow(process: row(1, nil, read: 0))
        let unmeasured = ProcessTableRow(process: row(2, nil, read: nil))
        XCTAssertGreaterThan(measured.diskReadSort, unmeasured.diskReadSort)
    }

    func testRowLookupFindsChildren() {
        let processes = [
            row(1, "/Applications/A.app/Contents/MacOS/A"),
            row(2, "/Applications/A.app/Contents/Helpers/H.app/Contents/MacOS/H")
        ]
        let rows = processTableRows(processes, grouped: true)
        XCTAssertEqual(processRow(withID: .process(2), in: rows)?.pid, 2)
        XCTAssertEqual(processRow(withID: .group(.app(bundlePath: "/Applications/A.app")), in: rows)?.processCount, 2)
        XCTAssertNil(processRow(withID: .process(99), in: rows))
    }
}
