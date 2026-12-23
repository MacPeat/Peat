import ArgumentParser
import Darwin
import Foundation
import PeatKit

struct MetalVRCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "metalvr",
        abstract: "Run the MetalVR OpenXR server for a MetalSharp Wine environment.",
        discussion: """
        Leave this command running while playing with --renderer metalvr.
        Stop with Control-C to release the headset and remove Peat's temporary OpenXR registration.
        """
    )

    @Argument var bottle: String
    @Option(help: "Headset driver. Use sim to test without hardware.") var driver: MetalVRRuntime.Driver = .alvr
    @Option(help: "For ALVR, trust only the headset name shown in the client for this session.") var trust = ""

    @MainActor
    func run() async throws {
        let environment = try BottleStore().get(bottle)
        let engine = try EngineStore().engine(environment.settings.engineID)
        let server = MetalVRServer()
        let signals = [SIGINT, SIGTERM, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { Task { @MainActor in server.stop() } }
            source.resume()
            return source
        }
        defer { signals.forEach { $0.cancel() } }
        try await server.serve(WineRunner(engine: engine, bottle: environment), driver: driver, trust: trust) {
            print("MetalVR is ready for \(bottle) (\(driver.rawValue)). Use --renderer metalvr to play.")
            if let log = server.log { print("Server log: \(log.path)") }
        }
    }
}

extension MetalVRRuntime.Driver: ExpressibleByArgument {}
