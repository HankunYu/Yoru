import Foundation
import Testing
@testable import Yoru

@MainActor
struct InboxTests {
    private let library: URL
    private let inbox: Inbox

    init() throws {
        library = FileManager.default.temporaryDirectory.appending(path: "inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        let directory = library.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        inbox = Inbox(directory: directory, library: library)
    }

    private func write(_ name: String, in folder: URL, _ text: String = "x") throws -> URL {
        let file = folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func aFileHandedOverIsMovedIntoTheLibrary() throws {
        let arrived = try write("Film.mkv", in: inbox.directory)
        let claimed = inbox.claim(arrived)
        #expect(claimed.lastPathComponent == "Film.mkv")
        #expect(claimed.deletingLastPathComponent().resolvingSymlinksInPath() == library.resolvingSymlinksInPath())
        #expect(names(in: inbox.directory).isEmpty)
        #expect(names(in: library) == ["Film.mkv", "Inbox"])
    }

    @Test func aTakenNameKeepsBothFiles() throws {
        _ = try write("Film.mkv", in: library, "old")
        let claimed = inbox.claim(try write("Film.mkv", in: inbox.directory, "new"))
        #expect(claimed.lastPathComponent == "Film 2.mkv")
        #expect(try String(contentsOf: library.appending(path: "Film.mkv"), encoding: .utf8) == "old")
        #expect(try String(contentsOf: claimed, encoding: .utf8) == "new")
    }

    @Test func aFileElsewhereIsLeftWhereItIs() throws {
        let file = try write("Film.mkv", in: library)
        #expect(inbox.claim(file) == file)
        #expect(names(in: library) == ["Film.mkv", "Inbox"])
    }

    @Test func aFileSweptAtLaunchIsStillFoundByItsInboxURL() throws {
        _ = try write("Film.mkv", in: library)
        let arrived = try write("Film.mkv", in: inbox.directory)
        inbox.sweep()
        #expect(names(in: inbox.directory).isEmpty)
        // The system hands over the URL the file had before the sweep.
        #expect(inbox.claim(arrived).lastPathComponent == "Film 2.mkv")
    }

    @Test func theSameNameArrivingAgainIsMovedAgain() throws {
        let first = inbox.claim(try write("Film.mkv", in: inbox.directory, "first"))
        let second = inbox.claim(try write("Film.mkv", in: inbox.directory, "second"))
        #expect(first.lastPathComponent == "Film.mkv")
        #expect(second.lastPathComponent == "Film 2.mkv")
        #expect(try String(contentsOf: second, encoding: .utf8) == "second")
        #expect(names(in: inbox.directory).isEmpty)
    }

    @Test func knowsItsOwnFolderHoweverTheContainerIsSpelled() {
        #expect(inbox.isInbox(inbox.directory))
        #expect(inbox.isInbox(URL(filePath: inbox.directory.path + "/")))
        #expect(!inbox.isInbox(library))
        #expect(!inbox.isInbox(library.appending(path: "Films/Inbox")))
    }
}
