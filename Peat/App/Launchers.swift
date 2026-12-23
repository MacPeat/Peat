import PeatKit
import SwiftUI

extension GameLauncher {
    var symbol: String {
        switch self {
        case .steam: "gamecontroller.fill"
        case .battleNet: "shield.fill"
        case .epic: "bag.fill"
        case .galaxy: "g.circle.fill"
        case .ea: "e.square.fill"
        case .ubisoft: "u.circle.fill"
        case .rockstar: "r.circle.fill"
        }
    }

    /// Epic also has a separate account connection through Legendary.
    var installerName: String { self == .epic ? "Epic Games Launcher" : name }

    static var installable: [GameLauncher] { allCases.filter { $0 != .galaxy } }
}

extension LibraryItem.InstallationIssue {
    var title: String {
        switch self {
        case .steamUpdate: L("Update required")
        case .battleNetAttention: L("Needs attention")
        }
    }

    var symbol: String {
        switch self {
        case .steamUpdate: "arrow.triangle.2.circlepath"
        case .battleNetAttention: "exclamationmark.circle"
        }
    }

    var guidance: String {
        switch self {
        case .steamUpdate: L("The Windows version is installed. Finish the update in Steam’s Downloads before playing.")
        case .battleNetAttention: L("This game is installed. Check Battle.net for updates or repairs before playing.")
        }
    }

    @MainActor func launcherTitle(in state: AppState, bottle: Bottle) -> String {
        switch self {
        case .steamUpdate: state.steamLauncherTitle(in: bottle)
        case .battleNetAttention: LauncherDestination.windows(.battleNet, bottle.name).title
        }
    }

    @MainActor func openLauncher(in state: AppState, bottle: Bottle, for item: LibraryItem) {
        switch self {
        case .steamUpdate: state.showSteam(in: bottle)
        case .battleNetAttention: LauncherDestination.windows(.battleNet, bottle.name).open(in: state, for: item)
        }
    }
}

struct StoreRequest: Equatable {
    let source: LibrarySource
    let environment: String?
}

enum LauncherDestination: Equatable {
    case windows(GameLauncher, String)
    case choose(GameLauncher)
    case steamForMac

    var title: String {
        switch self {
        case .windows(let launcher, _), .choose(let launcher): String(format: L("Open %@"), launcher.name)
        case .steamForMac: L("Open Steam for Mac")
        }
    }

    var help: String {
        switch self {
        case .windows(let launcher, let environment):
            String(format: L("Open %@ in %@"), launcher.name, environment)
        case .choose: "\(title)…"
        case .steamForMac: title
        }
    }

    @MainActor func open(in state: AppState, steamDetails: Int? = nil, for item: LibraryItem? = nil) {
        let steamDetails = steamDetails ?? item?.steamAppID
        switch self {
        case .steamForMac: _ = state.openInSteamForMac(SteamLibrary.clientURL(for: steamDetails))
        case .choose(let launcher): state.openLauncher(launcher, steamDetails: steamDetails)
        case .windows(let launcher, let name):
            guard let bottle = state.destinations.first(where: { $0.name == name }),
                  var pin = launcher.installedPin(in: bottle) else {
                state.refresh()
                state.fail(PeatError.failed(String(format: L("%@ is no longer installed in %@."), launcher.name, name)))
                return
            }
            if launcher == .battleNet, let item, item.source == .battlenet, item.bottleName == name,
               let entry = state.gameDB.entry(for: item) {
                pin = BattleNetLibrary.clientPin(pin, for: entry.id, settings: bottle.settings,
                                                recipe: state.applicableRecipe(for: item), renderer: state.rendererOverride(for: item))
            }
            state.launch(pin: pin, in: bottle, steamDetails: launcher == .steam ? steamDetails : nil)
        }
    }
}

extension AppState {
    func hasLauncher(_ launcher: GameLauncher, in name: String) -> Bool {
        launcherPins[launcher]?[name] != nil && !deletingBottles.contains(name)
    }

    func environments(with launcher: GameLauncher) -> [Bottle] {
        destinations.filter { hasLauncher(launcher, in: $0.name) }
    }

    /// Installed game buttons always resolve within the copy's own environment.
    func launcherDestination(for item: LibraryItem) -> LauncherDestination? {
        guard let client = GameLauncher(source: item.source) else { return nil }
        if item.installedOnMac {
            return client == .steam && steamForMacInstalled ? .steamForMac : nil
        }
        if item.installed {
            guard let name = item.bottleName, hasLauncher(client, in: name) else { return nil }
            return .windows(client, name)
        }
        let locations = environments(with: client)
        if let name = EnvironmentDestination.resolved(locations.map(\.name)) { return .windows(client, name) }
        return locations.isEmpty ? nil : .choose(client)
    }

    func openLauncher(_ client: GameLauncher, steamDetails: Int? = nil) {
        let options = environments(with: client)
        guard !options.isEmpty else { return }
        chooseEnvironment(String(format: L("Open %@"), client.name), among: options) { state, bottle in
            LauncherDestination.windows(client, bottle.name).open(in: state, steamDetails: steamDetails)
        }
    }

    /// Adding a launcher is distinct from opening an installed one. A new copy
    /// can go in any environment, even if another environment has this client.
    func addLauncher(_ client: GameLauncher) {
        guard GameLauncher.installable.contains(client) else { return }
        chooseEnvironment(client.installerName, launcher: client, canCreate: true) { state, bottle in
            state.openOrInstall(client, in: bottle)
        }
    }

    func openOrInstall(_ client: GameLauncher, in bottle: Bottle) {
        let destination = LauncherDestination.windows(client, bottle.name)
        if hasLauncher(client, in: bottle.name) {
            destination.open(in: self)
        } else if client == .steam || client == .epic {
            applyRecipe(client.id, to: bottle, then: DoneState(
                title: String(format: L("%@ is installed in %@"), client.installerName, bottle.name),
                ctaTitle: destination.title,
                cta: { [weak self] in
                    guard let self else { return }
                    destination.open(in: self)
                }))
        } else {
            applyRecipe(client.id, to: bottle)
        }
    }

    func launcherActionTitle(_ client: GameLauncher) -> String {
        let installed = !environments(with: client).isEmpty
        if destinations.count > 1 {
            guard client == .epic else { return L("Choose environment…") }
            return installed ? "\(client.installerName)…" : String(format: L("Install %@…"), client.installerName)
        }
        return String(format: installed ? L("Open %@") : L("Install %@"), client.installerName)
    }
}

/// A menu without a primary action: an ambiguous click can never open the default client.
struct LaunchersMenu: View {
    let state: AppState

    private var hasClients: Bool {
        state.steamForMacInstalled || GameLauncher.allCases.contains { !state.environments(with: $0).isEmpty }
    }

    var body: some View {
        Menu {
            ForEach(GameLauncher.allCases) { client in
                let locations = state.environments(with: client)
                let includeMac = client == .steam && state.steamForMacInstalled
                if locations.count > 1 || includeMac {
                    Menu(client.name, systemImage: client.symbol) {
                        ForEach(locations, id: \.name) { bottle in
                            Button(bottle.name) {
                                LauncherDestination.windows(client, bottle.name).open(in: state)
                            }
                        }
                        if includeMac {
                            if !locations.isEmpty { Divider() }
                            Button(L("Open Steam for Mac"), systemImage: "apple.logo") {
                                LauncherDestination.steamForMac.open(in: state)
                            }
                        }
                    }
                } else if let bottle = locations.first {
                    Button("\(client.name) · \(bottle.name)", systemImage: client.symbol) {
                        LauncherDestination.windows(client, bottle.name).open(in: state)
                    }
                }
            }
        } label: {
            Label(L("Launchers"), systemImage: "square.grid.2x2")
        }
        .disabled(state.busy || !hasClients)
    }
}
