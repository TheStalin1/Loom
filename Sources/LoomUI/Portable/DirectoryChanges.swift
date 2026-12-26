import Foundation

#if canImport(Darwin)
final class LoomDirectoryChanges {
    private let directory: URL
    private let queue: DispatchQueue
    private let changed: () -> Void
    private let source: DispatchSourceFileSystemObject
    private var fileSources: [String: (inode: UInt64, source: DispatchSourceFileSystemObject)] = [:]

    init?(_ directory: URL, on queue: DispatchQueue, _ changed: @escaping () -> Void) {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        (self.directory, self.queue, self.changed) = (directory, queue, changed)
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend, .attrib], queue: queue)
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    func follow(_ names: Set<String>) {
        for (name, file) in fileSources where !names.contains(name) {
            file.source.cancel()
            fileSources[name] = nil
        }
        for name in names {
            let path = directory.appendingPathComponent(name).path
            var info = stat()
            guard stat(path, &info) == 0 else { continue }
            let inode = UInt64(info.st_ino)
            if let file = fileSources[name] {
                if file.inode == inode { continue }
                file.source.cancel()
                fileSources[name] = nil
            }
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: queue)
            source.setEventHandler(handler: changed)
            source.setCancelHandler { close(fd) }
            fileSources[name] = (inode, source)
            source.resume()
        }
    }

    func cancel() {
        source.cancel()
        for (_, file) in fileSources { file.source.cancel() }
        fileSources = [:]
    }
}
#else
final class LoomDirectoryChanges {
    static let interval = 3.0
    private var stop = {}

    init?(_ directory: URL, on queue: DispatchQueue, _ changed: @escaping () -> Void) {
        let observed = LoomOverrideWatcher.observeDirectory?(directory.path, queue) { [weak self] isGone in
            if isGone { self?.poll(directory, on: queue, changed) }
            changed()
        }
        if let observed { stop = observed } else { poll(directory, on: queue, changed) }
    }

    private func poll(_ directory: URL, on queue: DispatchQueue, _ changed: @escaping () -> Void) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        stop = { timer.cancel() }
        var seen = Self.stamp(directory)
        timer.setEventHandler {
            let now = Self.stamp(directory)
            guard now != seen else { return }
            seen = now
            changed()
        }
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(200))
        timer.resume()
    }

    private static func stamp(_ directory: URL) -> [String: [String]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Dictionary(uniqueKeysWithValues: names.map { name in
            let facts = try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(name).path)
            return (name, [FileAttributeKey.modificationDate, .size].map { "\(facts?[$0] ?? "")" })
        })
    }

    func follow(_ names: Set<String>) {}
    func cancel() { stop() }
}
#endif
