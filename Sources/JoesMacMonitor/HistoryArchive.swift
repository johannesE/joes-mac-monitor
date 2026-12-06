import Foundation

/// The on-disk form of recorded chart history: 30-second bucket averages of each series.
/// Decoding is defensive: a corrupt, unreadable, or newer-format file is ignored, never fatal,
/// and is replaced by the next save.
struct HistoryArchive: Codable, Equatable {
    static let currentVersion = 1
    /// Matches the 1h chart bucket, so restored history charts at the same resolution as live history.
    static let bucket: TimeInterval = 30
    static let fileName = "history.json"

    var version = Self.currentVersion
    var cpu: [TimeSample]
    var network: [NetworkSample]
    var cpuTemperature: [TimeSample]
    /// Optional so files written before these series existed still decode.
    var memory: [TimeSample]?
    var gpu: [TimeSample]?

    init(cpu: [TimeSample], network: [NetworkSample], cpuTemperature: [TimeSample], memory: [TimeSample]? = nil, gpu: [TimeSample]? = nil) {
        self.cpu = cpu
        self.network = network
        self.cpuTemperature = cpuTemperature
        self.memory = memory
        self.gpu = gpu
    }

    init(
        cpu: MetricHistory<TimeSample>,
        network: MetricHistory<NetworkSample>,
        cpuTemperature: MetricHistory<TimeSample>,
        memory: MetricHistory<TimeSample> = MetricHistory(),
        gpu: MetricHistory<TimeSample> = MetricHistory()
    ) {
        self.init(
            cpu: cpu.archived(bucket: Self.bucket),
            network: network.archived(bucket: Self.bucket),
            cpuTemperature: cpuTemperature.archived(bucket: Self.bucket),
            memory: memory.archived(bucket: Self.bucket),
            gpu: gpu.archived(bucket: Self.bucket)
        )
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// Nil for anything unreadable. Samples older than `retention` or dated in the future are dropped.
    static func decode(_ data: Data, now: Date, retention: TimeInterval = 86_400) -> HistoryArchive? {
        guard let archive = try? JSONDecoder().decode(HistoryArchive.self, from: data),
              archive.version == currentVersion else { return nil }
        let earliest = now.addingTimeInterval(-retention)
        func recent<Sample: ChartSample>(_ samples: [Sample]) -> [Sample] {
            samples.filter { $0.date >= earliest && $0.date <= now }.sorted { $0.date < $1.date }
        }
        return HistoryArchive(
            cpu: recent(archive.cpu),
            network: recent(archive.network),
            cpuTemperature: recent(archive.cpuTemperature),
            memory: archive.memory.map(recent),
            gpu: archive.gpu.map(recent)
        )
    }
}

/// Reads and writes `history.json` in Application Support/<bundle id>/.
struct HistoryArchiveFile: Sendable {
    let url: URL

    /// The app's archive location, or nil when hosting unit tests so tests never touch the user's history.
    static func standard() -> HistoryArchiveFile? {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = Bundle.main.bundleIdentifier ?? "com.johannese.joesmacmonitor"
        return HistoryArchiveFile(url: support.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(HistoryArchive.fileName))
    }

    func load(now: Date = Date()) -> HistoryArchive? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return HistoryArchive.decode(data, now: now)
    }

    /// Atomic write, so an interrupted save cannot leave a half-written file behind.
    func save(_ archive: HistoryArchive) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try archive.encoded().write(to: url, options: .atomic)
    }
}
