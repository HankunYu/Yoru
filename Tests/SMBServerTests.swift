import Foundation
import Testing
@testable import Yoru

/// The Samba servers of `Scripts/smb-test-server`, which these tests talk to. They run
/// only when `YORU_SMB_TEST_HOST` names the machine the servers are on; see `run.sh` there.
enum SMBTestServer: String {
    /// No requirements; lets guests in to `public`, and asks for encryption on `sealed`.
    case plain
    /// Every packet has to be signed.
    case signed
    /// SMB 3.1.1 only, and everything encrypted.
    case sealed

    static let host = ProcessInfo.processInfo.environment["YORU_SMB_TEST_HOST"]
    static var isRunning: Bool { host != nil }
    /// Whether someone is at hand to restart a server while a test reads from it.
    static var isRestarted: Bool { ProcessInfo.processInfo.environment["YORU_SMB_TEST_RESTART"] != nil }

    private var port: Int {
        switch self {
        case .plain: 4450
        case .signed: 4451
        case .sealed: 4452
        }
    }

    func credentials(username: String = "yoru", password: String = "yoru-test") -> SMBCredentials {
        SMBCredentials(host: "\(Self.host ?? "127.0.0.1"):\(port)", username: username, password: password)
    }

    /// The size of `media/pattern.bin`, in which every 8 bytes are their own offset.
    static let patternSize: Int64 = 24 * 1024 * 1024

    /// Whether `bytes`, read at `offset` of the pattern file, are what the file holds.
    static func isPattern(_ bytes: [UInt8], at offset: Int64) -> Bool {
        bytes.indices.allSatisfy { index in
            let position = offset + Int64(index)
            let word = UInt64(position / 8 * 8)
            return bytes[index] == UInt8(truncatingIfNeeded: word >> (8 * UInt64(7 - position % 8)))
        }
    }

    /// Reads `count` bytes from where the stream stands, or up to its end.
    static func read(_ count: Int, from stream: SMBStream) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let read = try bytes.withUnsafeMutableBytes { buffer in
                try stream.read(into: buffer.baseAddress! + filled, count: count - filled)
            }
            if read == 0 { break }
            filled += read
        }
        return Array(bytes[..<filled])
    }
}

/// What a failing call threw, as an `errno`.
private func code(_ body: () throws -> Void) -> Int32? {
    do {
        try body()
        return nil
    } catch {
        return (error as? SMBError)?.code ?? -1
    }
}

@Suite(.enabled(if: SMBTestServer.isRunning))
struct SMBServerTests {
    private let server = SMBTestServer.plain

    // MARK: Logging in

    @Test func listsTheDiskSharesThatAreNotHidden() throws {
        let shares = try SMBConnection.shares(of: server.credentials())
        #expect(Set(shares.map(\.name)) == ["media", "public", "sealed"])
        #expect(shares.allSatisfy { $0.isDirectory })
    }

    @Test func aWrongPasswordIsARefusedLogin() {
        let credentials = server.credentials(password: "wrong")
        let failure1 = code { _ = try SMBConnection.shares(of: credentials) }
        #expect(failure1 == EACCES)
        let failure2 = code { _ = try SMBConnection(credentials, share: "media") }
        #expect(failure2 == EACCES)
    }

    @Test func aShareThatIsNotThereIsNotFound() {
        let failure3 = code { _ = try SMBConnection(server.credentials(), share: "nothing") }
        #expect(failure3 == ENOENT)
    }

    @Test func aDomainBeforeTheUsernameLogsIn() throws {
        let connection = try SMBConnection(server.credentials(username: "TESTGROUP\\yoru"), share: "media")
        #expect(try connection.contents(of: []).contains { $0.name == "small.txt" })
        connection.disconnect()
    }

    @Test func aGuestSeesWhatGuestsMay() throws {
        let guest = server.credentials(username: "", password: "")
        #expect(try SMBConnection.shares(of: guest).contains { $0.name == "public" })
        let stream = try SMBStream(credentials: guest, path: ["public", "hello.txt"])
        #expect(try SMBTestServer.read(64, from: stream) == Array("hello\n".utf8))
        stream.close()
        let failure4 = code { _ = try SMBConnection(guest, share: "media") }
        #expect(failure4 == EACCES)
    }

    @Test func aServerThatTakesNoGuestsRefusesOne() {
        let guest = SMBTestServer.signed.credentials(username: "", password: "")
        let failure5 = code { _ = try SMBConnection.shares(of: guest) }
        #expect(failure5 == EACCES)
    }

    // MARK: Listing

    @Test func listsADirectory() throws {
        let connection = try SMBConnection(server.credentials(), share: "media")
        defer { connection.disconnect() }
        let entries = try connection.contents(of: [])
        #expect(Set(entries.map(\.name)) == ["pattern.bin", "small.txt", "a", "中文 目录", "empty", "many"])

        let pattern = try #require(entries.first { $0.name == "pattern.bin" })
        #expect(!pattern.isDirectory)
        #expect(pattern.size == Int(SMBTestServer.patternSize))
        // Written when the image was built: some time ago, and not at the epoch.
        let modified = try #require(pattern.modified)
        #expect(modified < Date() && modified > Date(timeIntervalSince1970: 1_700_000_000))

        let folder = try #require(entries.first { $0.name == "many" })
        #expect(folder.isDirectory)
        #expect(folder.size == nil)
    }

    @Test func listsNamesOutsideASCII() throws {
        let connection = try SMBConnection(server.credentials(), share: "media")
        defer { connection.disconnect() }
        let names = try connection.contents(of: ["中文 目录"]).map(\.name)
        #expect(Set(names) == ["第 01 話 「夜」.srt", "🎬 film (2024) [1080p].txt"])
        let file = try connection.openFile(["中文 目录", "第 01 話 「夜」.srt"])
        #expect(try connection.stamp(of: file).size == Int64("字幕\n".utf8.count))
        connection.close(file)
    }

    @Test func listsDirectoriesEmptyLargeAndDeep() throws {
        let connection = try SMBConnection(server.credentials(), share: "media")
        defer { connection.disconnect() }
        #expect(try connection.contents(of: ["empty"]).isEmpty)
        let many = try connection.contents(of: ["many"])
        #expect(many.count == 1200)
        #expect(Set(many.map(\.name)).count == 1200)
        #expect(try connection.contents(of: ["a", "b", "c"]).map(\.name) == ["deep.txt"])
    }

    @Test func whatIsNotThereIsNotFound() throws {
        let connection = try SMBConnection(server.credentials(), share: "media")
        let failure6 = code { _ = try connection.contents(of: ["nothing"]) }
        #expect(failure6 == ENOENT)
        // A command the server refuses leaves the connection as good as it was.
        let failure7 = code { _ = try connection.openFile(["nothing.mkv"]) }
        #expect(failure7 == ENOENT)
        #expect(try connection.contents(of: ["empty"]).isEmpty)
        connection.disconnect()
        let failure8 = code { _ = try SMBStream(credentials: server.credentials(), path: ["media", "nothing.mkv"]) }
        #expect(failure8 == ENOENT)
        let failure9 = code { _ = try SMBStream(credentials: server.credentials(), path: ["media"]) }
        #expect(failure9 == ENOENT)
    }

    // MARK: Reading

    @Test func readsAFileWhole() throws {
        let stream = try SMBStream(credentials: server.credentials(), path: ["media", "pattern.bin"])
        defer { stream.close() }
        #expect(stream.size == SMBTestServer.patternSize)
        let bytes = try SMBTestServer.read(Int(SMBTestServer.patternSize) + 4096, from: stream)
        #expect(bytes.count == Int(SMBTestServer.patternSize))
        #expect(SMBTestServer.isPattern(bytes, at: 0))
    }

    @Test func readsWhereItIsSentTo() throws {
        let stream = try SMBStream(credentials: server.credentials(), path: ["media", "pattern.bin"])
        defer { stream.close() }
        // Odd offsets, back and forth, and across the end.
        for offset: Int64 in [20_000_003, 5, 12_345_679, 0, SMBTestServer.patternSize - 1000] {
            #expect(stream.seek(to: offset))
            let bytes = try SMBTestServer.read(100_000, from: stream)
            #expect(bytes.count == Int(min(100_000, SMBTestServer.patternSize - offset)))
            #expect(SMBTestServer.isPattern(bytes, at: offset))
        }
        #expect(stream.seek(to: SMBTestServer.patternSize + 10))
        #expect(try SMBTestServer.read(10, from: stream).isEmpty)
    }

    @Test func aCancelledStreamReadsNoMore() throws {
        let stream = try SMBStream(credentials: server.credentials(), path: ["media", "pattern.bin"])
        defer { stream.close() }
        _ = try SMBTestServer.read(1000, from: stream)
        stream.cancel()
        #expect(throws: MPVStreamError.self) { _ = try SMBTestServer.read(1000, from: stream) }
        // Nor does it open the file again.
        #expect(throws: MPVStreamError.self) { _ = try SMBTestServer.read(1000, from: stream) }
    }

    @Test func measuresItsSpeed() throws {
        let credentials = server.credentials()
        var limits = SpeedTest.Limits()
        limits.duration = 2
        let test = SpeedTest(limits: limits) { try SMBStream(credentials: credentials, path: ["media", "pattern.bin"]) }
        let result = try test.run { _ in }
        #expect(result.stage == .done)
        #expect(try #require(result.openTime) > 0)
        #expect(result.bytesRead > 0 && result.bytesRead <= SMBTestServer.patternSize)
        #expect(result.speed > 0)
        #expect(try #require(result.jumpTime) > 0)
    }

    // MARK: Servers with requirements

    @Test(arguments: [("plain", "sealed"), ("signed", "media"), ("sealed", "media")])
    func readsFromAServerThatAsksForMore(server name: String, share: String) throws {
        let server = try #require(SMBTestServer(rawValue: name))
        if server != .plain {
            #expect(try SMBConnection.shares(of: server.credentials()).contains { $0.name == share })
        }
        let connection = try SMBConnection(server.credentials(), share: share)
        #expect(try connection.contents(of: ["many"]).count == 1200)
        connection.disconnect()

        let stream = try SMBStream(credentials: server.credentials(), path: [share, "pattern.bin"])
        defer { stream.close() }
        #expect(stream.seek(to: 3_000_003))
        let bytes = try SMBTestServer.read(4_000_000, from: stream)
        #expect(bytes.count == 4_000_000)
        #expect(SMBTestServer.isPattern(bytes, at: 3_000_003))
    }

    // MARK: A server that goes away

    /// Reads for some 20 s, as slowly as a film plays, and tries a failed read again as
    /// playback does. Restart the server meanwhile: `run.sh restart plain`.
    @Test(.enabled(if: SMBTestServer.isRestarted))
    func readsOnAfterTheServerWasRestarted() throws {
        let stream = try SMBStream(credentials: server.credentials(), path: ["media", "pattern.bin"])
        defer { stream.close() }
        var offset: Int64 = 0
        var failures = 0
        let started = Date()
        while Date().timeIntervalSince(started) < 20 {
            do {
                let bytes = try SMBTestServer.read(65536, from: stream)
                #expect(SMBTestServer.isPattern(bytes, at: offset))
                offset += Int64(bytes.count)
                if offset >= SMBTestServer.patternSize {
                    offset = 0
                    #expect(stream.seek(to: 0))
                }
            } catch {
                failures += 1
                try #require(failures < 40, "the stream did not come back")
                #expect(stream.seek(to: offset))
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        #expect(failures > 0, "the server was not restarted while reading")
    }
}
