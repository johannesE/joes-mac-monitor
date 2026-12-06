import Foundation

// MARK: - App bundle paths

/// The outermost `*.app` bundle that contains an executable. A helper nested at
/// `/Applications/X.app/Contents/Frameworks/Y.framework/Helpers/Z.app/Contents/MacOS/Z`
/// belongs to `/Applications/X.app`. Nil for bare names and executables outside any app.
func outermostAppBundlePath(forExecutable path: String?) -> String? {
    guard let path, path.hasPrefix("/") else { return nil }
    var prefix: [Substring] = []
    // The executable itself is never its own bundle, so only directories are considered.
    for component in path.split(separator: "/").dropLast() {
        prefix.append(component)
        if isAppBundleName(component) {
            return "/" + prefix.joined(separator: "/")
        }
    }
    return nil
}

private func isAppBundleName(_ component: Substring) -> Bool {
    component.count > 4 && component.lowercased().hasSuffix(".app")
}

/// "/Applications/Claude.app" → "Claude".
func appDisplayName(bundlePath: String) -> String {
    URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
}

/// What Reveal in Finder selects: the app bundle when the executable lives inside one,
/// otherwise the executable. Nil when the path is unknown.
func revealTarget(forExecutable path: String?) -> URL? {
    guard let path, path.hasPrefix("/") else { return nil }
    return URL(fileURLWithPath: outermostAppBundlePath(forExecutable: path) ?? path)
}

// MARK: - Group keys

/// How processes collapse when grouping: by the app bundle they live in, otherwise by identical
/// executable (so 34 `node` or 20 `distnoted` instances become one row).
enum ProcessGroupKey: Hashable, Sendable {
    case app(bundlePath: String)
    /// An absolute executable path, or the bare command name when `ps` reports no path.
    case executable(String)
}

func processGroupKey(for process: ProcessInfoRow) -> ProcessGroupKey {
    if let bundlePath = outermostAppBundlePath(forExecutable: process.executablePath) {
        return .app(bundlePath: bundlePath)
    }
    return .executable(process.executablePath ?? process.name)
}

// MARK: - Table rows

enum ProcessTableRowID: Hashable, Sendable {
    case process(Int)
    case group(ProcessGroupKey)
}

/// One row of the Processes table: a single process, or a group summing its processes.
struct ProcessTableRow: Identifiable, Equatable, Sendable {
    let id: ProcessTableRowID
    let name: String
    /// Outermost app bundle; drives the icon and Reveal in Finder.
    let bundlePath: String?
    /// Absolute executable path shared by the row's processes; nil for app groups and unknown paths.
    let executablePath: String?
    /// The real process behind a leaf row. Nil for groups.
    let process: ProcessInfoRow?
    let processCount: Int
    let cpu: Double
    let cpuTime: TimeInterval
    let energyImpact: Double?
    let memory: Int64
    let diskReadPerSecond: Int64?
    let diskWritePerSecond: Int64?
    /// Nil for process rows so the table shows no disclosure triangle.
    var children: [ProcessTableRow]?

    var pid: Int? { process?.pid }
    var isGroup: Bool { process == nil }

    /// "node (34)" for groups, the plain name for processes.
    var displayName: String {
        isGroup ? "\(name) (\(String(processCount)))" : name
    }

    /// The app bundle when there is one, otherwise the executable. Nil when the path is unknown.
    var revealURL: URL? {
        (bundlePath ?? executablePath).map { URL(fileURLWithPath: $0) }
    }

    // Sort keys: unavailable values sort below every measured value.
    var pidSort: Int { pid ?? -1 }
    var energyImpactSort: Double { energyImpact ?? -1 }
    var diskReadSort: Int64 { diskReadPerSecond ?? -1 }
    var diskWriteSort: Int64 { diskWritePerSecond ?? -1 }
}

extension ProcessTableRow {
    init(process: ProcessInfoRow) {
        self.init(process: process, bundlePath: outermostAppBundlePath(forExecutable: process.executablePath))
    }

    init(process: ProcessInfoRow, bundlePath: String?) {
        id = .process(process.pid)
        name = process.name
        self.bundlePath = bundlePath
        executablePath = process.executablePath
        self.process = process
        processCount = 1
        cpu = process.cpu
        cpuTime = process.cpuTime
        energyImpact = process.energyImpact
        memory = process.memory
        diskReadPerSecond = process.diskReadPerSecond
        diskWritePerSecond = process.diskWritePerSecond
        children = nil
    }

    /// Sums every member. Optional readings sum only the measured values and stay nil if none were measured.
    init(group key: ProcessGroupKey, processes: [ProcessInfoRow]) {
        let bundlePath: String?
        switch key {
        case .app(let path):
            bundlePath = path
            name = appDisplayName(bundlePath: path)
            executablePath = nil
        case .executable(let path):
            bundlePath = nil
            name = processes.first?.name ?? path
            executablePath = path.hasPrefix("/") ? path : nil
        }
        id = .group(key)
        self.bundlePath = bundlePath
        process = nil
        processCount = processes.count
        cpu = processes.map(\.cpu).reduce(0, +)
        cpuTime = processes.map(\.cpuTime).reduce(0, +)
        energyImpact = sumOfAvailable(processes.map(\.energyImpact))
        memory = processes.map(\.memory).reduce(0, +)
        diskReadPerSecond = sumOfAvailable(processes.map(\.diskReadPerSecond))
        diskWritePerSecond = sumOfAvailable(processes.map(\.diskWritePerSecond))
        children = processes.map { ProcessTableRow(process: $0, bundlePath: bundlePath) }
    }
}

func sumOfAvailable<Value: AdditiveArithmetic>(_ values: [Value?]) -> Value? {
    let measured = values.compactMap { $0 }
    guard !measured.isEmpty else { return nil }
    return measured.reduce(.zero, +)
}

// MARK: - Grouping, filtering, sorting

/// Flat rows, or (when grouping) one row per group key. A key with a single process stays a
/// plain process row, so it has no disclosure triangle and remains directly actionable.
func processTableRows(_ processes: [ProcessInfoRow], grouped: Bool) -> [ProcessTableRow] {
    guard grouped else { return processes.map { ProcessTableRow(process: $0) } }
    var order: [ProcessGroupKey] = []
    var membersByKey: [ProcessGroupKey: [ProcessInfoRow]] = [:]
    for process in processes {
        let key = processGroupKey(for: process)
        if membersByKey[key] == nil { order.append(key) }
        membersByKey[key, default: []].append(process)
    }
    return order.map { key in groupRow(key: key, members: membersByKey[key] ?? []) }
}

private func groupRow(key: ProcessGroupKey, members: [ProcessInfoRow]) -> ProcessTableRow {
    guard members.count == 1 else { return ProcessTableRow(group: key, processes: members) }
    if case .app(let bundlePath) = key {
        return ProcessTableRow(process: members[0], bundlePath: bundlePath)
    }
    return ProcessTableRow(process: members[0], bundlePath: nil)
}

/// Matches process name, PID, or the name of the app the process belongs to.
func processMatches(_ process: ProcessInfoRow, query: String) -> Bool {
    if query.isEmpty { return true }
    if process.name.localizedCaseInsensitiveContains(query) { return true }
    if String(process.pid).contains(query) { return true }
    guard let bundlePath = outermostAppBundlePath(forExecutable: process.executablePath) else { return false }
    return appDisplayName(bundlePath: bundlePath).localizedCaseInsensitiveContains(query)
}

/// Sorts top-level rows and each group's children with the same comparators.
func sortedProcessRows(_ rows: [ProcessTableRow], using order: [KeyPathComparator<ProcessTableRow>]) -> [ProcessTableRow] {
    rows.sorted(using: order).map { row in
        var sorted = row
        sorted.children = row.children.map { $0.sorted(using: order) }
        return sorted
    }
}

/// Finds a row by ID at any depth.
func processRow(withID id: ProcessTableRowID, in rows: [ProcessTableRow]) -> ProcessTableRow? {
    for row in rows {
        if row.id == id { return row }
        if let child = row.children?.first(where: { $0.id == id }) { return child }
    }
    return nil
}

/// "756 processes in 212 groups", or "12 of 756 processes" while filtering.
func processCountLabel(total: Int, matching: Int, topLevelRows: Int, isFiltering: Bool, grouped: Bool) -> String {
    if isFiltering { return "\(matching) of \(total) processes" }
    let processes = total == 1 ? "1 process" : "\(total) processes"
    guard grouped else { return processes }
    return processes + (topLevelRows == 1 ? " in 1 group" : " in \(topLevelRows) groups")
}
