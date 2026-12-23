import Foundation
import Observation

/// One headset at a time. The app and the foreground CLI command use the
/// same lifecycle. Only signal the child this instance started.
@MainActor @Observable
public final class MetalVRServer {
    public enum Phase { case idle, starting, running, stopping }

    public private(set) var phase: Phase = .idle
    public private(set) var bottleName: String?
    public private(set) var log: URL?
    private var process: Process?
    private var readyLock: FileHandle?

    public init() {}

    public func stop() {
        guard phase == .starting || phase == .running else { return }
        phase = .stopping
        try? readyLock?.close()
        readyLock = nil
        if let process, process.isRunning { process.terminate() }
    }

    /// Returns after shutdown and registry cleanup. ALVR remembers trusted
    /// clients in its configuration, so give each run a fresh directory.
    public func serve(_ runner: WineRunner, driver: MetalVRRuntime.Driver, trust: String = "",
                      onReady: () -> Void = {}) async throws {
        guard phase == .idle else { throw PeatError.failed(L10n.translate("A MetalVR server is already running.")) }
        guard let runtime = runner.engine.metalVR, runner.engine.id == runner.bottle.settings.engineID else {
            throw PeatError.failed(MetalVRRuntime.requirement)
        }
        let config = FileManager.default.temporaryDirectory.appending(path: "peat-metalvr-\(UUID())")
        let arguments = try driver.arguments(trust: trust, config: config)
        let session = try MetalVRLock.session(in: runner.bottle.url).acquire()
        defer { try? session.close() }
        let ready = try MetalVRLock.ready(for: runner.bottle)
        let registration = try MetalVRRegistration(runner: runner, manifest: runtime.manifest)
        phase = .starting
        bottleName = runner.bottle.name
        log = nil
        defer {
            process = nil
            bottleName = nil
            phase = .idle
        }
        try Task.checkCancellation()
        try await runner.prepareForLaunch()
        guard phase == .starting else { return }
        try runner.paths.ensure()
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: config) }
        let logURL = WineRunner.uniqueLogURL(in: runner.paths.logs, named: "metalvr-\(UUID())")
        try Data().write(to: logURL, options: .withoutOverwriting)
        log = logURL
        let output = try FileHandle(forWritingTo: logURL)
        defer { try? output.close() }
        let child = Process()
        child.executableURL = runtime.server
        child.arguments = arguments
        child.currentDirectoryURL = config
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = output
        child.standardError = output
        let (exits, continuation) = AsyncStream<Void>.makeStream()
        child.terminationHandler = { _ in continuation.finish() }
        process = child
        try child.run()
        // A cancelled caller must still wait for the child to release the port
        // and finish writing to its configuration directory.
        let stopped = Task { for await _ in exits {} }

        var ownsRegistration = false
        var failure: Error?
        do {
            try await waitForListener(child, log: logURL)
            if phase == .starting {
                // Finish any registry write even on cancellation, so we always
                // know whether this session owns the value.
                ownsRegistration = try await Task { try await registration.activate() }.value
                try Task.checkCancellation()
                guard child.isRunning || phase == .stopping else { throw serverError(logURL) }
            }
            if phase == .starting {
                readyLock = try ready.acquire()
                phase = .running
                onReady()
                await withTaskCancellationHandler {
                    await stopped.value
                } onCancel: {
                    Task { @MainActor in
                        if self.process === child { self.stop() }
                    }
                }
                if phase != .stopping { failure = serverError(logURL) }
            }
        } catch {
            if phase != .stopping { failure = error }
        }
        stop()
        await stopped.value
        if ownsRegistration {
            // Cancellation of a foreground launch must not cancel the registry repair.
            try await Task { try await registration.deactivate() }.value
        }
        try Task.checkCancellation()
        if let failure { throw failure }
    }

    private func waitForListener(_ child: Process, log: URL) async throws {
        let handle = try FileHandle(forReadingFrom: log)
        defer { try? handle.close() }
        var bytes = Data()
        let marker = Data("[metalvrd] listening on 127.0.0.1:\(MetalVRRuntime.port),".utf8)
        let deadline = ContinuousClock.now + .seconds(30)
        while child.isRunning && ContinuousClock.now < deadline {
            if phase == .stopping { return }
            if let more = try handle.read(upToCount: 8192) {
                bytes.append(more)
                if bytes.range(of: marker) != nil { return }
                bytes = bytes.suffix(marker.count)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw serverError(log)
    }

    private func serverError(_ log: URL) -> PeatError {
        .failed(L10n.format("MetalVR stopped unexpectedly. Check the headset connection and close any other VR server. See %@ for details.", log.path))
    }
}
