import Darwin
import Foundation

/// Per-process state carried between scans so CPU %, energy, and disk I/O are measured over the interval.
struct ProcessSample: Equatable, Sendable {
    let cpuSeconds: Double
    let energyNanojoules: UInt64?
    let date: Date
    /// Nil when rusage is unreadable (processes owned by other users).
    var diskIO: DiskIOCounters? = nil
}

/// Cumulative bytes a process has read from and written to disk (rusage `ri_diskio_*`).
struct DiskIOCounters: Equatable, Sendable {
    let bytesRead: UInt64
    let bytesWritten: UInt64
}

struct DiskIORates: Equatable, Sendable {
    let readPerSecond: Int64
    let writePerSecond: Int64
}

struct ProcessScan: Sendable {
    let processes: [ProcessInfoRow]
    let samples: [Int: ProcessSample]
}

/// One `ps -axo pid=,pcpu=,rss=,time=,comm=` line. `ps` is kept because libproc cannot read
/// processes owned by other users (root daemons), while `ps` can.
struct PSLine: Equatable, Sendable {
    let pid: Int
    let decayedCPU: Double
    let residentKB: Int64
    let cpuSeconds: Double
    let path: String

    init?(_ line: Substring) {
        let fields = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
        guard fields.count == 5, let pid = Int(fields[0]), let cpu = Double(fields[1]), let rss = Int64(fields[2]) else { return nil }
        self.pid = pid
        decayedCPU = cpu
        residentKB = rss
        cpuSeconds = parseCPUTime(String(fields[3]))
        path = String(fields[4])
    }

    var name: String {
        let last = URL(fileURLWithPath: path).lastPathComponent
        return last.isEmpty ? path : last
    }

    /// `ps` reports a bare name (e.g. `autofsd`) when it cannot see the full path.
    var executablePath: String? {
        path.hasPrefix("/") ? path : nil
    }
}

func parseCPUTime(_ value: String) -> TimeInterval {
    let parts = value.split(separator: ":").map(String.init)
    guard let seconds = Double(parts.last ?? "") else { return 0 }
    let minutes = parts.dropLast().last.flatMap(Double.init) ?? 0
    let hours = parts.count > 2 ? (Double(parts[0]) ?? 0) : 0
    return hours * 3_600 + minutes * 60 + seconds
}

/// CPU % of one core over the interval (Activity Monitor convention: 100% = one full core).
/// Nil when there is no comparable previous sample.
func intervalCPUPercent(previous: ProcessSample?, cpuSeconds: Double, date: Date) -> Double? {
    guard let previous else { return nil }
    let wall = date.timeIntervalSince(previous.date)
    let used = cpuSeconds - previous.cpuSeconds
    guard wall > 0.1, used >= 0 else { return nil }
    return used / wall * 100
}

/// Derived 0–100 score: 10 W sustained over the interval scores 100. Not Apple's private metric.
func energyImpactScore(previous: ProcessSample?, energyNanojoules: UInt64, date: Date) -> Double? {
    guard let previous, let previousEnergy = previous.energyNanojoules, energyNanojoules >= previousEnergy else { return nil }
    let watts = Double(energyNanojoules - previousEnergy) / 1_000_000_000 / max(date.timeIntervalSince(previous.date), 0.1)
    return min(100, watts * 10)
}

/// Disk read/write bytes per second over the interval. Nil without a comparable previous sample,
/// and when either counter went backwards (the PID was reused by a new process).
func intervalDiskRates(previous: ProcessSample?, counters: DiskIOCounters, date: Date) -> DiskIORates? {
    guard let previous, let previousCounters = previous.diskIO else { return nil }
    let wall = date.timeIntervalSince(previous.date)
    guard wall > 0.1,
          counters.bytesRead >= previousCounters.bytesRead,
          counters.bytesWritten >= previousCounters.bytesWritten else { return nil }
    return DiskIORates(
        readPerSecond: bytesPerSecond(counters.bytesRead - previousCounters.bytesRead, over: wall),
        writePerSecond: bytesPerSecond(counters.bytesWritten - previousCounters.bytesWritten, over: wall)
    )
}

private func bytesPerSecond(_ bytes: UInt64, over seconds: TimeInterval) -> Int64 {
    let rate = (Double(bytes) / seconds).rounded()
    // Int64(Double) traps on overflow; corrupt counters must not crash the monitor.
    return rate < 9.0e18 ? Int64(rate) : .max
}

func runningProcesses(previousSamples: [Int: ProcessSample]) -> ProcessScan? {
    let task = Process(), output = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "pid=,pcpu=,rss=,time=,comm="]
    task.standardOutput = output
    do { try task.run() } catch { return nil }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    task.waitUntilExit()

    let now = Date()
    var samples: [Int: ProcessSample] = [:]
    let processes = text.split(whereSeparator: \.isNewline).compactMap { line -> ProcessInfoRow? in
        guard let ps = PSLine(line) else { return nil }
        let usage = processUsage(pid: ps.pid)
        // rusage is more precise than ps' centisecond `time`, but only readable for our own processes.
        let cpuSeconds = usage.map(\.cpuSeconds) ?? ps.cpuSeconds
        let previous = previousSamples[ps.pid]
        let sample = ProcessSample(cpuSeconds: cpuSeconds, energyNanojoules: usage?.energyNanojoules, date: now, diskIO: usage?.diskIO)
        samples[ps.pid] = sample
        let diskRates = usage.flatMap { intervalDiskRates(previous: previous, counters: $0.diskIO, date: now) }
        return ProcessInfoRow(
            pid: ps.pid,
            name: ps.name,
            cpu: intervalCPUPercent(previous: previous, cpuSeconds: cpuSeconds, date: now) ?? ps.decayedCPU,
            cpuTime: cpuSeconds,
            energyImpact: usage.flatMap { energyImpactScore(previous: previous, energyNanojoules: $0.energyNanojoules, date: now) },
            memory: ps.residentKB * 1024,
            executablePath: ps.executablePath,
            diskReadPerSecond: diskRates?.readPerSecond,
            diskWritePerSecond: diskRates?.writePerSecond
        )
    }
    return ProcessScan(processes: processes, samples: samples)
}

// MARK: - rusage

struct ProcessUsage: Equatable, Sendable {
    let cpuSeconds: Double
    let energyNanojoules: UInt64
    let diskIO: DiskIOCounters
}

@_silgen_name("proc_pid_rusage") private func rawProcPIDRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32

func processUsage(pid: Int) -> ProcessUsage? {
    var info = rusage_info_v6()
    let result = withUnsafeMutablePointer(to: &info) { rawProcPIDRusage(Int32(pid), RUSAGE_INFO_V6, UnsafeMutableRawPointer($0)) }
    guard result == 0 else { return nil }
    return ProcessUsage(
        cpuSeconds: machTicksToSeconds(info.ri_user_time + info.ri_system_time),
        energyNanojoules: info.ri_energy_nj,
        diskIO: DiskIOCounters(bytesRead: info.ri_diskio_bytesread, bytesWritten: info.ri_diskio_byteswritten)
    )
}

private let machTimebase: mach_timebase_info_data_t = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return info
}()

/// rusage CPU times are Mach absolute-time ticks, not nanoseconds. On Apple silicon one tick
/// is 125/3 ns, so treating ticks as nanoseconds under-reports CPU time ~41×.
func machTicksToSeconds(_ ticks: UInt64, timebase: mach_timebase_info_data_t = machTimebase) -> Double {
    guard timebase.denom > 0 else { return 0 }
    return Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
}
