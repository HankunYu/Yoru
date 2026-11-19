import Foundation

/// The folder the system copies a file into when another app hands it over (a share sheet,
/// AirDrop, "Copy to YORU"). The system owns the folder: the app may take files out of it
/// but cannot remove it. So files are moved on into the library as they arrive, and the
/// folder itself is not listed.
final class Inbox: Sendable {
    static let shared = Inbox(
        directory: URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory),
        library: .documentsDirectory
    )

    let directory: URL
    private let library: URL
    /// Where each file went, by the name it had in the inbox. A file the app is launched
    /// with has already been swept out by the time its URL is handed over.
    @MainActor private var moved: [String: URL] = [:]

    init(directory: URL, library: URL) {
        self.directory = directory
        self.library = library
    }

    func isInbox(_ url: URL) -> Bool {
        Self.path(of: url) == Self.path(of: directory)
    }

    /// Moves everything waiting in the inbox into the library.
    @MainActor
    func sweep() {
        let waiting = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in waiting {
            _ = moveOut(url)
        }
    }

    /// Where the file at `url` is to be played from: its place in the library if it came
    /// through the inbox, and `url` itself for a file anywhere else.
    @MainActor
    func claim(_ url: URL) -> URL {
        guard isInbox(url.deletingLastPathComponent()) else { return url }
        // A file still there has just arrived, whatever went by that name before.
        if FileManager.default.fileExists(atPath: url.path) {
            return moveOut(url)
        }
        return moved[url.lastPathComponent] ?? url
    }

    /// Returns where the file now is; that is still the inbox if it could not be moved.
    @MainActor
    private func moveOut(_ url: URL) -> URL {
        let name = url.lastPathComponent
        // A name already taken in the library keeps both files.
        let destination = FileTransfers.availableURL(for: name, in: library)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            Log.app.error("Moving \(name, privacy: .public) out of the inbox failed: \(error, privacy: .public)")
            return url
        }
        moved[name] = destination
        return destination
    }

    /// Spelled the same whether the container is given as `/var/...` or `/private/var/...`.
    private static func path(of url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }
}
