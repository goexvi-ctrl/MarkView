import Foundation

// Watches a file URL for changes using DispatchSource vnode events.
// Handles atomic saves, which put another file at the path, by re-arming on
// the new one; while there is none, it watches the parent directory.
@MainActor
final class FileWatcher {

    private let url: URL
    private let callback: @MainActor () -> Void
    // nonisolated(unsafe): accessed only from DispatchSource handlers (main queue),
    // scheduleCallback (@MainActor), and deinit.
    nonisolated(unsafe) private var fileSource: DispatchSourceFileSystemObject?
    nonisolated(unsafe) private var dirSource: DispatchSourceFileSystemObject?
    nonisolated(unsafe) private var debounceWorkItem: DispatchWorkItem?

    // The callback comes this long after the last of a burst of changes, but
    // no later than maxWait after the first: a file that a build or a download
    // keeps writing to has no last one.
    private static let debounce: TimeInterval = 0.15
    private static let maxWait: TimeInterval = 1
    private var burstEnd: DispatchTime?

    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        self.url = url
        self.callback = onChange
        arm()
    }

    deinit {
        debounceWorkItem?.cancel()
        fileSource?.cancel()
        dirSource?.cancel()
    }

    // MARK: - Watch setup

    /// Watches the file now at the path, or the directory until there is one.
    private func arm() {
        fileSource?.cancel()
        fileSource = watch(url, for: [.write, .extend, .attrib, .rename, .delete, .link]) { [weak self] in
            self?.handleFileEvent()
        }
        if fileSource != nil {
            dirSource?.cancel()
            dirSource = nil
        } else if dirSource == nil {
            dirSource = watch(url.deletingLastPathComponent(), for: [.write, .extend, .rename]) { [weak self] in
                self?.handleDirEvent()
            }
            // The file may have come back before the directory was watched.
            if dirSource != nil { handleDirEvent() }
        }
    }

    private func watch(_ url: URL, for events: DispatchSource.FileSystemEvent,
                       handler: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: .main)
        src.setEventHandler { MainActor.assumeIsolated(handler) }
        src.setCancelHandler { close(fd) }
        src.resume()
        return src
    }

    // MARK: - Event handlers

    private func handleFileEvent() {
        if !isWatchedFileAtPath() { arm() }
        scheduleCallback()
    }

    private func handleDirEvent() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        arm()
        scheduleCallback()
    }

    /// False after an atomic save, a delete or a rename.
    private func isWatchedFileAtPath() -> Bool {
        guard let fileSource else { return false }
        var watched = stat(), current = stat()
        return fstat(Int32(fileSource.handle), &watched) == 0 && stat(url.path, &current) == 0
            && watched.st_dev == current.st_dev && watched.st_ino == current.st_ino
    }

    private func scheduleCallback() {
        debounceWorkItem?.cancel()
        let now = DispatchTime.now()
        let end = burstEnd ?? now + Self.maxWait
        burstEnd = end
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.burstEnd = nil
            self.callback()
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: min(now + Self.debounce, end), execute: work)
    }
}
