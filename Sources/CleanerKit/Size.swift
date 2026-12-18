import Foundation

/// Allocated bytes of `url` and everything below it. `lstat`-based: a symlink counts as the
/// link itself and is never followed. Unreadable or missing entries count 0; never throws.
public func allocatedSize(of url: URL) -> UInt64 {
    var st = stat()
    guard lstat(url.path, &st) == 0 else { return 0 }
    switch st.st_mode & S_IFMT {
    case S_IFDIR:
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                     options: [], errorHandler: { _, _ in true })
        else { return 0 }
        var total: UInt64 = 0
        for case let child as URL in e { total &+= entrySize(child) }
        return total
    default:
        return entrySize(url)
    }
}

/// One entry, not descending. Regular files use the allocated-size resource keys.
private func entrySize(_ url: URL) -> UInt64 {
    var st = stat()
    guard lstat(url.path, &st) == 0 else { return 0 }
    let blocks = UInt64(max(st.st_blocks, 0)) * 512
    switch st.st_mode & S_IFMT {
    case S_IFREG:
        let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        if let n = v?.totalFileAllocatedSize ?? v?.fileAllocatedSize { return UInt64(n) }
        return blocks
    case S_IFDIR:
        return 0
    default:
        return blocks   // symlinks, sockets, …: the entry itself only
    }
}
