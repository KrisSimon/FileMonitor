import Testing
import Foundation

@testable import FileMonitor
import FileMonitorShared

/// A file whose name contains a space produces its event, with its real path.
///
/// Both watchers built the event's URL with `URL(string:)`, which parses a URL
/// rather than a path. On Linux an unescaped space made it return nil and the
/// inotify event was dropped without a message; Darwin's Foundation
/// percent-encodes what it cannot parse, so macOS only hid the bug.
@Suite(.serialized, .timeLimit(.minutes(1))) struct FileMonitorSpacesInNameTests {

    let tmp = FileManager.default.temporaryDirectory
    let dir: String

    init() throws {
        // The watched directory has a space too, so the joined path does.
        dir = "spaced dir \(String.random(length: 6))"
        let directory = tmp.appendingPathComponent(dir)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    struct SpaceWatcher: FileDidChangeDelegate {
        nonisolated(unsafe) static var matches = 0
        nonisolated(unsafe) static var reportedPaths: [String] = []
        let callback: @Sendable () -> Void
        let file: URL

        init(on file: URL, completion: @escaping @Sendable () -> Void) {
            self.file = file
            callback = completion
        }

        func fileDidChanged(event: FileChangeEvent) {
            guard case .added(let fileInEvent) = event else { return }
            SpaceWatcher.reportedPaths.append(fileInEvent.path)
            if fileInEvent.lastPathComponent == file.lastPathComponent {
                SpaceWatcher.matches += 1
                callback()
            }
        }
    }

    @Test func fileWithSpaceInNameIsReported() async throws {
        defer { cleanup() }
        let testFile = tmp.appendingPathComponent(dir).appendingPathComponent("a b.txt")
        SpaceWatcher.matches = 0
        SpaceWatcher.reportedPaths = []

        await confirmation("Wait for 'a b.txt' to be reported") { confirmed in
            let watcher = SpaceWatcher(on: testFile) { confirmed() }
            let monitor = try! FileMonitor(directory: tmp.appendingPathComponent(dir), delegate: watcher)
            try! monitor.start()

            try! "hello".write(to: testFile, atomically: false, encoding: .utf8)
            #expect(FileManager.default.fileExists(atPath: testFile.path))

            try? await Task.sleep(for: .seconds(5))
            monitor.stop()
        }

        #expect(SpaceWatcher.matches == 1)
        // The path is the file's, not a percent-encoded rendering of it.
        let resolved = testFile.resolvingSymlinksInPath().path
        #expect(SpaceWatcher.reportedPaths.contains { path in
            path == testFile.path || URL(fileURLWithPath: path).resolvingSymlinksInPath().path == resolved
        })
        #expect(SpaceWatcher.reportedPaths.allSatisfy { !$0.contains("%20") })
    }

    private func cleanup() {
        try? FileManager.default.removeItem(at: tmp.appendingPathComponent(dir))
    }
}
