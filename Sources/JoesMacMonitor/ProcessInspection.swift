import Foundation
import Security

enum ProcessSignatureStatus: Equatable {
    case verified
    case unsigned
    case unavailable

    var label: String {
        switch self {
        case .verified: "Verified signature"
        case .unsigned: "Unsigned or ad-hoc"
        case .unavailable: "Signature unavailable"
        }
    }
}

struct ProcessInspection: Equatable {
    let pid: Int
    let parentPID: Int?
    let user: String?
    let executablePath: String?
    let signature: ProcessSignatureStatus
}

/// Reads only local, public process metadata. It neither attaches to nor changes the process.
func inspectProcess(pid: Int) -> ProcessInspection {
    let fields = processMetadata(pid: pid)
    let path = fields.executablePath
    return ProcessInspection(
        pid: pid,
        parentPID: fields.parentPID,
        user: fields.user,
        executablePath: path,
        signature: signatureStatus(at: path)
    )
}

private func processMetadata(pid: Int) -> (parentPID: Int?, user: String?, executablePath: String?) {
    let task = Process()
    let output = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-p", "\(pid)", "-o", "ppid=,user=,comm="]
    task.standardOutput = output
    guard (try? task.run()) != nil else { return (nil, nil, nil) }
    let line = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .split(whereSeparator: \.isNewline)
        .first
    task.waitUntilExit()
    guard let line else { return (nil, nil, nil) }
    let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
    guard fields.count == 3 else { return (nil, nil, nil) }
    return (Int(fields[0]), String(fields[1]), String(fields[2]))
}

private func signatureStatus(at path: String?) -> ProcessSignatureStatus {
    guard let path, FileManager.default.fileExists(atPath: path) else { return .unavailable }
    var staticCode: SecStaticCode?
    let createStatus = SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode)
    guard createStatus == errSecSuccess, let staticCode else { return .unavailable }
    let validationStatus = SecStaticCodeCheckValidity(staticCode, [], nil)
    if validationStatus == errSecSuccess { return .verified }
    if validationStatus == errSecCSUnsigned { return .unsigned }
    return .unavailable
}
