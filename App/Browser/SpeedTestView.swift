import Network
import Observation
import SwiftUI

/// One file's speed test, as the sheet shows it.
@MainActor
@Observable
final class SpeedTestRun {
    enum Phase: Equatable {
        /// Finding out what kind of network the phone is on.
        case checking
        /// On a network that is paid for by the amount: waiting to be told to go on.
        case asking
        case running
        case finished
        case failed(String)
    }

    let item: BrowserItem
    private(set) var phase = Phase.checking
    private(set) var measurement = SpeedTest.Measurement()
    let limits = SpeedTest.Limits()
    @ObservationIgnored private var test: SpeedTest?

    init(item: BrowserItem) {
        self.item = item
    }

    /// Starts the test, unless the network is one to ask about first.
    func begin() async {
        guard phase == .checking else { return }
        if await Self.isNetworkMetered() {
            phase = .asking
        } else {
            start()
        }
    }

    func start() {
        cancel()
        let url = item.url
        let test = SpeedTest(limits: limits) {
            guard let stream = try MediaSources.source(for: url).stream(of: url) else {
                throw CocoaError(.featureUnsupported)
            }
            return stream
        }
        self.test = test
        measurement = SpeedTest.Measurement()
        phase = .running
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result = try test.run { measurement in
                    Task { @MainActor in self?.show(measurement, of: test) }
                }
                await self?.finish(.finished, result, of: test)
            } catch is CancellationError {
            } catch {
                let reason = (error as? MPVStreamError)?.reason ?? error.localizedDescription
                await self?.finish(.failed(reason), nil, of: test)
            }
        }
    }

    func cancel() {
        test?.cancel()
        test = nil
    }

    /// How far the reading has come, 0...1: by time or by amount, whichever is ahead.
    var readProgress: Double {
        min(1, max(measurement.readTime / limits.duration, Double(measurement.bytesRead) / Double(limits.bytes)))
    }

    // Word from a test that was cancelled or run again is not this one's.
    private func show(_ measurement: SpeedTest.Measurement, of test: SpeedTest) {
        guard self.test === test, phase == .running else { return }
        self.measurement = measurement
    }

    private func finish(_ phase: Phase, _ result: SpeedTest.Measurement?, of test: SpeedTest) {
        guard self.test === test else { return }
        self.test = nil
        if let result {
            measurement = result
        }
        self.phase = phase
    }

    /// Whether data on the current network is counted and paid for, as cellular data and
    /// a personal hotspot are.
    private static func isNetworkMetered() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        for await path in monitor {
            return path.isExpensive || path.usesInterfaceType(.cellular)
        }
        return false
    }
}

/// Measures how fast a server delivers a file, and shows it.
struct SpeedTestView: View {
    @State private var run: SpeedTestRun
    @Environment(\.dismiss) private var dismiss

    init(item: BrowserItem) {
        _run = State(initialValue: SpeedTestRun(item: item))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: run.item.name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .listRowBackground(Theme.card)
                    row("Time to Open", isMeasuring: measurement.stage == .opening) {
                        measurement.openTime.map(Self.time)
                    }
                    readRow
                    row("Seek Response", isMeasuring: measurement.stage == .jumping) {
                        measurement.jumpTime.map(Self.time)
                    }
                    if case .failed(let reason) = run.phase {
                        Label(reason, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .listRowBackground(Theme.card)
                    }
                } footer: {
                    Text("Reads from the file for up to \(Int(run.limits.duration)) seconds or \(Self.amount(run.limits.bytes)). What was read a moment ago may come from the server's memory, faster than from its disks.")
                }
                if !isRunning, run.phase != .checking, run.phase != .asking {
                    Section {
                        Button("Test Again") { run.start() }
                            .listRowBackground(Theme.card)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Speed Test")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await run.begin() }
        .onDisappear { run.cancel() }
        .alert("Cellular Data", isPresented: .constant(run.phase == .asking)) {
            Button("Start") { run.start() }
            Button("Cancel", role: .cancel) { dismiss() }
        } message: {
            Text("The test may use up to \(Self.amount(run.limits.bytes)) of cellular data.")
        }
    }

    private var measurement: SpeedTest.Measurement { run.measurement }
    private var isRunning: Bool { run.phase == .running }

    /// The rate while it is being read, with how far the reading has come, and the
    /// average once it is over.
    private var readRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Read Speed") {
                if measurement.stage == .reading {
                    Text(verbatim: isRunning ? Self.speed(measurement.recentSpeed) : "–")
                } else {
                    Text(verbatim: measurement.bytesRead > 0 ? Self.speed(measurement.speed) : "–")
                }
            }
            .monospacedDigit()
            if isRunning, measurement.stage == .reading {
                ProgressView(value: run.readProgress)
                    .tint(Theme.accent)
            }
        }
        .listRowBackground(Theme.card)
    }

    private func row(_ title: LocalizedStringKey, isMeasuring: Bool, value: () -> String?) -> some View {
        LabeledContent(title) {
            if let value = value() {
                Text(verbatim: value)
            } else if isMeasuring, isRunning {
                ProgressView()
            } else {
                Text(verbatim: "–")
            }
        }
        .monospacedDigit()
        .listRowBackground(Theme.card)
    }

    /// A rate in the unit files are counted in, and in the one bitrates are given in.
    static func speed(_ bytesPerSecond: Double) -> String {
        let megabits = bytesPerSecond * 8 / 1_000_000
        let bitrate = megabits.formatted(.number.precision(.fractionLength(megabits < 10 ? 1 : 0)))
        return "\(amount(Int64(bytesPerSecond)))/s · \(bitrate) Mbps"
    }

    static func time(_ seconds: TimeInterval) -> String {
        seconds < 1
            ? "\(Int((seconds * 1000).rounded())) ms"
            : "\(seconds.formatted(.number.precision(.fractionLength(2)))) s"
    }

    private static func amount(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .binary))
    }
}
