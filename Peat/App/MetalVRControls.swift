import PeatKit
import SwiftUI

struct MetalVRLaunch: Identifiable {
    let id = UUID()
    let bottle: Bottle
    let game: LibraryItem
}

extension AppState {
    func startMetalVR(in bottle: Bottle, driver: MetalVRRuntime.Driver, trust: String, game: LibraryItem?) {
        guard metalVRTask == nil, !busy else { return }
        metalVRTask = Task {
            defer { metalVRTask = nil }
            guard !Task.isCancelled else { return }
            do {
                let current = try bottleStore.get(bottle.name)
                guard current.settings.engineID == bottle.settings.engineID else {
                    throw PeatError.failed(L("The engine changed. Open MetalVR again."))
                }
                let runner = WineRunner(paths: paths, engine: try engineStore.engine(current.settings.engineID), bottle: current)
                try await metalVRServer.serve(runner, driver: driver, trust: trust) {
                    if let game, let live = liveInstallation(for: game), live.bottleName == current.name {
                        play(live, renderer: .metalvr)
                    }
                }
            } catch {
                fail(error, bottle: bottle)
            }
        }
    }
}

struct MetalVRControls: View {
    @Environment(AppState.self) private var state
    @State private var showSetup = false
    let bottle: Bottle

    var body: some View {
        let server = state.metalVRServer
        HStack(spacing: 10) {
            if let active = server.bottleName, active != bottle.name {
                Text(L10n.format("In use by %@", active)).foregroundStyle(.secondary)
            } else {
                switch server.phase {
                case .idle:
                    if bottle.metalVRReady {
                        Text(L("Running in another window")).foregroundStyle(.secondary)
                    } else {
                        Button(L("Start Server…")) { showSetup = true }
                            .disabled(state.busy || state.metalVRTask != nil)
                    }
                case .starting:
                    ProgressView().controlSize(.small)
                    Button(L("Cancel")) { server.stop() }
                case .running:
                    if let log = server.log {
                        Button(L("Show Log")) { NSWorkspace.shared.activateFileViewerSelecting([log]) }
                            .buttonStyle(.link)
                    }
                    Button(L("Stop Server")) { server.stop() }
                case .stopping:
                    ProgressView().controlSize(.small)
                    Text(L("Stopping…")).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: $showSetup) { MetalVRSetup(bottle: bottle) }
    }
}

struct MetalVRSetup: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var driver = MetalVRRuntime.Driver.alvr
    @State private var client = ""
    let bottle: Bottle
    var game: LibraryItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("MetalVR · OpenXR", systemImage: "visionpro").font(.title2.bold())
            Text(game.map { L10n.format("Start the headset server and play “%@”. MetalVR handles OpenXR for the entire “%@” environment until you stop the server.", $0.title, bottle.name) }
                 ?? L10n.format("While the server runs, MetalVR handles OpenXR for the entire “%@” environment. Choose Mullion + MetalVR for the game and start it in OpenXR mode.", bottle.name))
                .fixedSize(horizontal: false, vertical: true)
            Picker(L("Headset"), selection: $driver) {
                Text(L("Quest or Steam Frame (ALVR)")).tag(MetalVRRuntime.Driver.alvr)
                Text(verbatim: "Oculus Rift CV1 / Rift S").tag(MetalVRRuntime.Driver.rift)
                Text(verbatim: "HTC Vive / Valve Index").tag(MetalVRRuntime.Driver.lighthouse)
                Text(verbatim: "PlayStation VR2").tag(MetalVRRuntime.Driver.psvr2)
                Text(L("Simulated headset")).tag(MetalVRRuntime.Driver.sim)
            }
            if driver == .alvr {
                TextField(L("ALVR headset name"), text: $client, prompt: Text(verbatim: "1234.client.local."))
                    .accessibilityLabel(L("ALVR headset name"))
                    .autocorrectionDisabled()
                Text(L("Enter the name shown in the ALVR client. Only trust your own headset. It can view game windows and send input during this session."))
                    .font(.callout).foregroundStyle(.secondary)
            } else if driver == .sim {
                Text(L("Tests OpenXR without a physical headset. No video is sent to another device."))
                    .font(.callout).foregroundStyle(.secondary)
            } else if driver == .lighthouse {
                Text(L("The included MetalVR server tracks only rotation on Vive and Index headsets. See the headset setup guide for details."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(L("Connect the headset to your Mac and follow the hardware setup guide before starting the server."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Link(L("Headset setup guide"), destination: URL(string: "https://github.com/metalsharp/MetalVR/blob/main/docs/headsets/README.md")!)
                Spacer()
                Button(L("Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(game == nil ? L("Start Server") : L("Start & Play")) {
                    state.startMetalVR(in: bottle, driver: driver, trust: driver == .alvr ? client : "", game: game)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(state.busy || state.metalVRTask != nil ||
                          (driver == .alvr && !MetalVRRuntime.Driver.acceptsClient(client)))
            }
        }
        .padding(24)
        .frame(width: 470)
    }
}
