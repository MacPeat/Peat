import SwiftUI
import PeatKit

/// Native menu state stays visible when macOS hides menu item images.
struct RendererMenuOption: View {
    let title: String
    let selected: Bool
    let select: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { selected }, set: { _ in select() })) {
            Text(verbatim: title)
        }
    }
}

/// The first menu chooses a renderer. The submenu lets a player choose a
/// specific build directly, even when the game is still on Automatic.
struct GraphicsBackendPicker: View {
    @Environment(AppState.self) private var state
    let bottle: Bottle?
    let manifest: EngineManifest
    let options: [GraphicsChoice]
    let automatic: String
    let selection: Renderer?
    var automaticMode: Renderer?
    let pins: [String: String]
    var isGame = false
    let choose: (Renderer?, RendererPreference.Version?) -> Void

    private var current: String {
        guard let selection else { return automatic }
        let name = manifest.rendererTypeName(selection)
        return options.contains { $0.mode == selection } ? name : "\(name) · \(L("Unavailable"))"
    }

    var body: some View {
        if isGame {
            menu
        } else if bottle != nil {
            HStack(spacing: 10) {
                SettingsRowLabel(title: L("Renderer"), symbol: "square.3.layers.3d", showsChevron: false)
                    .accessibilityHidden(true)
                menu.frame(width: 190)
            }
        } else {
            LabeledContent(L("Renderer")) {
                menu.frame(width: 190)
            }
        }
    }

    private var menu: some View {
        Menu {
            choices
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: current).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.bold())
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .buttonSizing(.flexible)
        .menuIndicator(.hidden)
        .accessibilityLabel(L("Renderer"))
        .accessibilityValue(current)
        .disabled(state.busy)
    }

    @ViewBuilder private var choices: some View {
        let downloads = options.filter { $0.download != nil }
        RendererMenuOption(title: automatic, selected: selection == nil) { choose(nil, nil) }
        Divider()
        ForEach(options.filter { $0.download == nil }) { option in
            RendererMenuOption(title: manifest.rendererTypeName(option.mode), selected: selection == option.mode) {
                select(option)
            }
        }
        if !downloads.isEmpty {
            Section(bottle == nil ? L("Download during setup") : L("Download & use")) {
                ForEach(downloads) { option in
                    RendererMenuOption(title: manifest.rendererTypeName(option.mode), selected: selection == option.mode) {
                        select(option)
                    }
                }
            }
        }
        let groups = manifest.rendererVersionGroups(in: state.rendererPackages, installed: state.installedRendererIDs)
        if !groups.isEmpty {
            Divider()
            RendererVersionMenu(groups: groups, selection: selection ?? automaticMode,
                                pins: pins, isGame: isGame) { package, version in
                installIfNeeded(package) {
                    // A game can opt into a newer recommendation without
                    // changing the accepted version for its neighbours.
                    if isGame, version == .recommended,
                       let accepted = bottle?.settings.resolvedRendererPackages?[package.mode.rawValue],
                       accepted != package.id {
                        choose(package.mode, .pinned(package.id))
                    } else {
                        choose(package.mode, version)
                    }
                }
            }
        }
    }

    private func select(_ option: GraphicsChoice) {
        installIfNeeded(option.download) {
            // Reselecting the current mode must not lose a pin.
            if option.mode != selection || option.requiredPin != nil {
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
            guard let engine = state.engine(for: live) else { return }
            copy.settings.selectRendererVersion(version, for: mode, in: engine)
            // Automatic environments can pin builds independently for recipes.
            // A custom-only mode needs both the renderer and its exact pin.
            if copy.settings.rendererExplicit || state.engine(for: live)?.graphicsChoices.contains(where: {
                $0.mode == mode && $0.requiredPin != nil
            }) == true {
                copy.settings.rendererExplicit = true
                copy.settings.renderer = mode
            }
        } else {
            copy.settings.rendererExplicit = mode != nil
            if let mode { copy.settings.renderer = mode }
            else if copy.settings.renderer == .metalvr, let engine = state.engine(for: live) {
                copy.settings.renderer = Renderer.defaultMode(for: engine)
            }
        }
        if let engine = state.engine(for: copy), !copy.supportsDLSS(engine: engine, renderer: copy.settings.renderer) {
            copy.settings.dlssEnabled = false
        }
        state.update(copy)
    }

    var body: some View {
        if let engine = state.engine(for: live), engine.id == live.settings.engineID {
            let name = engine.graphicsName(live.settings.renderer)
            GraphicsBackendPicker(bottle: live, manifest: engine.manifest, options: engine.graphicsChoices,
                                  automatic: L("Automatic"), selection: selection,
                                  pins: live.rendererPackages, choose: choose)
                .help(live.settings.rendererExplicit
                      ? String(format: L("Use %@ unless a game has its own override or requires Direct3D 12."), name)
                      : String(format: L("Use each game’s recommended renderer, or %@ if there’s no recommendation."), name))
            if engine.metalVR != nil {
                Divider()
                HStack(spacing: 10) {
                    SettingsRowLabel(title: "MetalVR · OpenXR", symbol: "visionpro", showsChevron: false)
                    MetalVRControls(bottle: live)
                }
            }
        } else {
            SettingsRowLabel(title: L("Renderer"), symbol: "square.3.layers.3d",
                             value: L("Engine missing"), showsChevron: false)
        }
    }
}
