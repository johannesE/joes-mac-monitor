import Foundation

/// A chosen-folder result. This never enumerates a location until the user selects it.
struct StorageEntry: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case folder, file }
    let url: URL
    let name: String
    let size: Int64
    let kind: Kind
    var id: String { url.path }
}

struct FolderDrilldown: Equatable, Sendable {
    let root: URL
    let entries: [StorageEntry]
    let totalBytes: Int64
    let hiddenEntryCount: Int
}

/// True when `url` is inside `root` (and not `root` itself). Used to keep drilldown within the chosen folder.
func isStrictDescendant(_ url: URL, of root: URL) -> Bool {
    let path = url.standardizedFileURL.path, rootPath = root.standardizedFileURL.path
    let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
    return path != rootPath && path.hasPrefix(prefix)
}

/// Filesystem work used by the Storage screen. Call from a detached task and discard a nil result.
enum StorageInspector {
    static func inspect(
        root: URL,
        maximumEntries: Int = 12,
        shouldCancel: () -> Bool = { Task.isCancelled },
        progress: (_ completed: Int, _ total: Int) -> Void = { _, _ in }
    ) -> FolderDrilldown? {
        let resourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(resourceKeys), options: [.skipsHiddenFiles]) else { return nil }

        var entries: [StorageEntry] = []
        for (index, url) in urls.enumerated() {
            if shouldCancel() { return nil }
            progress(index + 1, urls.count)
            guard let values = try? url.resourceValues(forKeys: resourceKeys) else { continue }

            if values.isDirectory == true {
                guard let size = recursiveSize(of: url, shouldCancel: shouldCancel) else { return nil }
                entries.append(StorageEntry(url: url, name: url.lastPathComponent, size: size, kind: .folder))
            } else if values.isRegularFile == true {
                entries.append(StorageEntry(url: url, name: url.lastPathComponent, size: Int64(values.fileSize ?? 0), kind: .file))
            }
        }

        let sorted = entries.sorted { lhs, rhs in
            lhs.size == rhs.size ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending : lhs.size > rhs.size
        }
        return FolderDrilldown(
            root: root,
            entries: Array(sorted.prefix(max(1, maximumEntries))),
            totalBytes: entries.reduce(0) { $0 + $1.size },
            hiddenEntryCount: max(0, entries.count - maximumEntries)
        )
    }

    private static func recursiveSize(of root: URL, shouldCancel: () -> Bool) -> Int64? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }
        var size: Int64 = 0
        var itemCount = 0
        for case let url as URL in enumerator {
            itemCount += 1
            if itemCount.isMultiple(of: 128), shouldCancel() { return nil }
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            size += Int64(values.fileSize ?? 0)
        }
        return size
    }
}
