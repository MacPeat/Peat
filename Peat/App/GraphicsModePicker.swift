import SwiftUI
import PeatKit

/// Shared by the environment and per-game selectors. Each mode appears once.
/// An optional package becomes the active choice only after installation.
struct GraphicsBackendPicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle?
    let manifest: EngineManifest
    let options: [GraphicsChoice]
    let automatic: String
    let selection: Renderer?
    var automaticMode: Renderer?
    var automaticNote: String?
    let pins: [String: String]
    var isGame = false
    let choose: (Renderer?, RendererPreference.Version?) -> Void

    private var packageID: String? {
        selection.flatMap { pins[$0.rawValue] }
    }

    /// An automatic environment may still supply a particular D3DMetal version
    /// to recipes. It should never need to switch every game to D3DMetal first.
    private var versions: [RendererPackage] {
        if let mode = selection ?? automaticMode {
            return manifest.rendererVersions(for: mode, in: state.rendererPackages)
        }
        return options.flatMap { choice -> [RendererPackage] in
            let releases = manifest.rendererVersions(for: choice.mode, in: state.rendererPackages)
            if (isGame || bottle == nil) && !releases.contains(where: \.isCustom) { return [] }
            return releases.count > 1 ? releases : []
        }
    }

    private var current: (title: String, note: String?) {
        guard let selection else { return (automatic, automaticNote) }
        if let packageID, !versions.contains(where: { $0.id == packageID }) {
            return (packageID, L("Unavailable"))
        }
        guard let choice = options.first(where: { $0.mode == selection }) else {
            return (Renderer.displayName(selection), L("Unavailable"))
        }
        return (choice.name, packageID == nil ? nil : L("Pinned"))
    }

    var body: some View {
        let value = current
        let description = [value.title, value.note].compactMap { $0 }.joined(separator: " · ")
        Group {
            if bottle == nil {
                LabeledContent(L("Renderer")) {
                    Menu { choices } label: { Text(verbatim: description) }
                }
            } else {
                Menu { choices } label: {
                    SettingsRowLabel(title: L("Renderer"), symbol: "square.3.layers.3d",
                                     value: value.title, note: value.note,
                                     compact: isGame, valueColor: PeatTheme.accent)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            }
        }
        .accessibilityLabel(L("Renderer"))
        .accessibilityValue(description)
        .disabled(state.busy)
    }

    @ViewBuilder private var choices: some View {
        let downloads = options.filter { $0.download != nil }
        Button { choose(nil, nil) } label: {
            if selection == nil { Label(automatic, systemImage: "checkmark") }
            else { Text(automatic) }
        }
        Divider()
        ForEach(options.filter { $0.download == nil }) { option in
            Button { select(option) } label: {
                if selection == option.mode { Label(label(option), systemImage: "checkmark") }
                else { Text(label(option)) }
            }
        }
        if !downloads.isEmpty {
            Section(bottle == nil ? L("Download during setup") : L("Download & use")) {
                ForEach(downloads) { option in
                    Button { select(option) } label: {
                        Label(label(option), systemImage: "arrow.down.circle")
                    }
                }
            }
        }
        if versions.count > 1 {
            Divider()
            RendererVersionMenu(versions: versions, pins: pins,
                                scope: isGame ? L("This game") : L("This environment")) { package in
                installIfNeeded(package) {
                    let preferred = versions.first { $0.mode == package.mode && !$0.isCustom }
                    choose(package.mode, preferred?.id == package.id ? .recommended : .pinned(package.id))
                }
            }
        }
    }

    private func select(_ option: GraphicsChoice) {
        installIfNeeded(option.download) {
            // Reselecting the current mode must not lose a pin.
            if option.mode != selection || (packageID != nil && !versions.contains { $0.id == packageID }) {
                choose(option.mode, option.requiredPin.map(RendererPreference.Version.pinned))
            }
        }
    }

    private func installIfNeeded(_ package: RendererPackage?, then apply: @escaping @MainActor () -> Void) {
        guard let bottle, let package else { apply(); return }
        state.downloadRenderer(package) {
            guard let live = state.bottles.first(where: { $0.name == bottle.name }),
                  live.settings.engineID == manifest.id, let engine = state.engine(for: live),
                  engine.id == manifest.id,
                  engine.manifest.rendererVersions(for: package.mode, in: state.rendererPackages).contains(where: { $0.id == package.id })
            else { return }
            apply()
        }
    }

    private func label(_ choice: GraphicsChoice) -> String {
        let detail = switch choice.mode {
        case .dxmt: "Direct3D 11"
        case .mullion: manifest.family == .metalSharp ? "Direct3D 9–12" : "Direct3D 10–12"
        case .dxvk: "Vulkan"
        case .vkd3d: manifest.family == .highball ? "Direct3D 12" : "VKD3D-Proton + DXVK"
        case .d3dmetal: "Direct3D 11–12"
        case .winemetalgl, .wined3d: "OpenGL"
        }
        var parts = [choice.name, detail]
        if choice.requiredPin != nil || state.rendererPackages.contains(where: {
            $0.isCustom && $0.id == pins[choice.mode.rawValue]
        }) {
            parts.append(L("Custom"))
        }
        if manifest.family == .wine, [.mullion, .vkd3d, .winemetalgl].contains(choice.mode) {
            parts.append(L("Experimental"))
        }
        if choice.needsLicense { parts.append(L("License required")) }
        if let download = choice.download {
            let size = ByteCountFormatter.string(fromByteCount: Int64(download.downloadBytes), countStyle: .file)
            parts.append(download.downloadBytes > 0 ? "\(L("Download")) \(size)" : L("Download"))
        }
        return parts.joined(separator: " · ")
    }
}

struct GraphicsModePicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle

    private var live: Bottle { state.bottles.first { $0.name == bottle.name } ?? bottle }

    /// nil means that per-game compatibility recommendations can override the default.
    private var selection: Renderer? { live.settings.rendererExplicit ? live.settings.renderer : nil }

    private func choose(_ mode: Renderer?, version: RendererPreference.Version?) {
        var copy = live
        if let version, let mode {
            copy.settings.rendererPackages[mode.rawValue] = version.packageID
            // With no catalog alternative, the mode row itself names a custom
            // version. Selecting it must set both the mode and its exact pin.
            if let engine = state.engine(for: live),
               engine.graphicsChoices.contains(where: { $0.mode == mode && $0.requiredPin != nil }) {
                copy.settings.rendererExplicit = true
                copy.settings.renderer = mode
            }
        } else {
            copy.settings.rendererExplicit = mode != nil
            if let mode { copy.settings.renderer = mode }
        }
        if let engine = state.engine(for: copy), !copy.supportsDLSS(engine: engine, renderer: copy.settings.renderer) {
            copy.settings.dlssEnabled = false
        }
        state.update(copy)
    }

    var body: some View {
        if let engine = state.engine(for: live), engine.id == live.settings.engineID {
            let name = engine.graphicsName(live.settings.renderer)
            let pinned = live.settings.rendererPackages.keys.sorted().compactMap(Renderer.init(rawValue:))
            let note = pinned.isEmpty ? nil : ([L("Pinned")] + pinned.map(engine.graphicsName)).joined(separator: " · ")
            GraphicsBackendPicker(bottle: live, manifest: engine.manifest, options: engine.graphicsChoices,
                                  automatic: L("Automatic"), selection: selection, automaticNote: note,
                                  pins: live.settings.rendererPackages, choose: choose)
                .help(live.settings.rendererExplicit
                      ? String(format: L("Use %@ unless a game has its own override or requires Direct3D 12."), name)
                      : String(format: L("Use each game’s recommended renderer, or %@ if there’s no recommendation."), name))
        } else {
            SettingsRowLabel(title: L("Renderer"), symbol: "square.3.layers.3d",
                             value: L("Engine missing"), showsChevron: false)
        }
    }
}
