import SwiftUI
import PeatKit

private struct GameSettingRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.caption).foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            content
        }
    }
}

private extension GamePageCopy.WillDo {
    var symbol: String {
        if isNote { return "info.circle" }
        if done { return "checkmark" }
        return cost == nil ? "arrow.right" : "hourglass"
    }
}

private struct GameRecipeAction<Primary: View>: View {
    let status: GamePageCopy.RecipeStatus
    let title: String
    let disabled: Bool
    let apply: () -> Void
    let primary: Primary

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if status.showsApplyButton {
                let button = Button(L("Apply Recipe"), systemImage: "list.bullet.rectangle", action: apply)
                    .buttonStyle(PeatButtonStyle(prominent: false))
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(PeatTheme.hairline)
                            .allowsHitTesting(false)
                    }
                    .disabled(disabled)
                    .help(L10n.format("Apply the %@ recipe now", title))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { primary; button }
                    VStack(alignment: .leading, spacing: 10) { primary; button }
                }
            } else {
                primary
            }
            Label(status.text, systemImage: status == .applied ? "checkmark.circle" : "list.bullet.rectangle")
                .font(.callout)
                .foregroundStyle(status == .applied ? PeatTheme.success : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Media and store copy alongside the existing launch plan; game settings stay inline below.
struct GameDetailView: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    let passedItem: LibraryItem
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var storeDetails: SteamGameDetails?
    /// The registry's ActiveUser for the game's environment, as last read (accountNote).
    @State private var activeUserRead: ActiveUserRead?
    private struct SizeRequest: Equatable {
        let installation: LibraryItem.InstallationID
        let installed: Bool
        let epic: EpicStore.InstalledGame?
    }

    private enum SizeResult: Sendable {
        case installed(AppState.InstalledSizes)
        case windows(DownloadEstimate?)
        case mac(DownloadEstimate?)
    }

    @State private var sizes: AppState.InstalledSizes?
    @State private var windowsEstimate: DownloadEstimate?
    @State private var macEstimate: DownloadEstimate?
    /// The estimates have been asked for and answered (or not): "Checking…" until then, "Unknown" after.
    @State private var estimatesDone = false
    /// How this GOG game's saves sync, per version; asked when the page opens.
    @State private var cloudSetup: GOGSaves.CloudSetup?
    @State private var cloudSetupAsked = false
    /// The installed Mac build's cloud-save locations Peat syncs: the ones resolveMac gives a
    /// folder, as the play sync does (gogMacSaveLocations). The others are left alone.
    @State private var macSyncedSaves: [GOGSaves.Location] = []
    @State private var showCloudHelp = false
    @State private var loadingDetails = true
    @State private var expandedDescription = false
    @State private var selectedGalleryURL: URL?
    @State private var choseGalleryImage = false
    @State private var coverAspectRatio: CGFloat?
    /// The launch arguments being typed; saved on Return, on Play and when the page closes, so a
    /// space typed between two arguments is not normalised away mid-word.
    @State private var argsText = ""
    /// The game keeps saves in Epic's cloud (EpicSaves.supportsCloudSaves): read once per page.
    @State private var epicCloudSaves = false
    /// Where legendary keeps the game's saves, once a sync has worked it out.
    @State private var epicSaveFolder: URL?
    /// When this install's saves last synced with GOG or Epic, for the Cloud saves setting.
    @State private var lastSynced: Date?
    @State private var argsLoaded = false
    /// Saves a line still being typed, so the Play that follows launches with it. Skipped until the
    /// field has loaded, or its empty text would clear the stored arguments.
    private func commitTypedArguments() {
        guard argsLoaded else { return }
        state.setLaunchArguments(argsText, for: item)
    }
    private var item: LibraryItem {
        state.liveInstallation(for: passedItem) ?? passedItem
    }
    @State private var showWhy = false

    private var entry: GameDBEntry? {
        var row = state.gameDB.entry(for: item)
        // On a game's preview route the route's mode is the game's, whatever the row verified for its other route.
        if let recipe = applicableRecipe, recipe.isPreviewRoute {
            row?.renderer = recipe.renderer; row?.rendererMinMacOS = nil
            if let verified = recipe.previewRouteVerified { row?.verified = verified; row?.lastVerified = recipe.lastVerified?.date }
        }
        return row
    }
    private var bottle: Bottle? {
        guard item.installed || item.source == .pin || steamHasManifest || state.destinations.count == 1 else { return nil }
        return item.windowsEnvironmentName.flatMap { name in state.bottles.first { $0.name == name } }
    }
    // A Mac download offered by the store also has no Wine settings until
    // the player installs the Windows version.
    private var showsWindowsSettings: Bool {
        bottle != nil && (item.installed || !hasMacVersion)
    }
    private var blocked: Bool { entry?.isBlocked == true }
    /// Steam already has an appmanifest for it (downloading or updating), as opposed to a game
    /// that is only owned.
    private var steamHasManifest: Bool {
        guard let name = item.bottleName, let appid = item.steamAppID else { return false }
        return state.gamesByBottle[name]?.contains { $0.appid == appid } == true
    }
    private var applicableRecipe: PeatKit.Recipe? { item.installedOnMac && !item.installed ? nil : state.applicableRecipe(for: item) }
    private var recipeApplied: Bool {
        guard let applicableRecipe, let bottle else { return false }
        return bottle.settings.recipes.contains(applicableRecipe.id) && applicableRecipe.artifactsPresent(driveC: bottle.driveC, steamGames: state.gamesByBottle[bottle.name] ?? [])
    }
    private var running: GameSession? { state.session(for: item) }
    private var verdict: GamePageCopy.Verdict { GamePageCopy.verdict(entry, myChip: state.machineChip) }
    /// Play follows changes to a bundled recipe on its next launch. A local recipe stays as applied.
    private var recipeRenderer: Renderer? {
        guard entry?.nativeVulkan != true else { return nil }
        guard let recipe = applicableRecipe else { return bottle?.settings.launchRenderer(for: entry) }
        guard !recipe.isOptIn || bottle?.settings.recipes.contains(recipe.id) == true else { return nil }
        return recipe.gameRenderer
    }
    private var willDo: [GamePageCopy.WillDo] {
        GamePageCopy.willDo(entry, recipe: applicableRecipe, applied: recipeApplied, bottleRenderer: bottle?.settings.renderer ?? .dxvk,
                            explicit: (bottle?.settings.rendererExplicit ?? false) && applicableRecipe?.isPreviewRoute != true, gameOverride: state.rendererOverride(for: item),
                            recipeRenderer: recipeRenderer,
                            needsDirect3D12: item.installed && entry?.nativeVulkan != true && state.programNeedsDirect3D12(item))
    }
    private var engineName: String? { bottle.flatMap { state.engine(for: $0) }?.displayName }

    private var storeAppID: Int? { item.steamAppID }

    private struct ActiveUserRead: Equatable {
        let bottle: String
        let user: UInt64?
    }

    /// What the ActiveUser task depends on: the Steam game's environment, whether its Steam runs,
    /// and whether more than one account uses it.
    private struct AccountWatch: Equatable {
        let bottle: String?
        let running: Bool
        let severalAccounts: Bool
    }

    private var accountWatch: AccountWatch {
        let name = item.source == .steam && item.steamAppID != nil ? item.windowsEnvironmentName : nil
        return AccountWatch(bottle: name, running: name.map { state.steamClients.contains($0) } ?? false,
                            severalAccounts: name.map { (state.steamAccountsByBottle[$0]?.count ?? 0) > 1 } ?? false)
    }

    /// Who installed this Steam game, and whether Steam is signed in, or signed in last, to an
    /// account that may not have it: "is signed in" only while that Steam runs, and an account
    /// the Account row counts as having the game is never warned about.
    private func accountNote(_ owners: SteamAccounts.Owners?) -> SteamAccounts.GameNote? {
        guard item.source == .steam, let name = item.windowsEnvironmentName, let read = activeUserRead, read.bottle == name else { return nil }
        return SteamAccounts.note(installedBy: state.steamInstaller(for: item),
                                  accounts: state.steamAccountsByBottle[name] ?? [], activeUser: read.user,
                                  steamRunning: state.steamClients.contains(name),
                                  owners: owners?.reason == .unknown ? nil : owners?.accounts)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        let width = max(0, min(geometry.size.width - 64, 1320))
                        let showsPreparation = item.readyOnWindows && !blocked
                        let maxHeight = min(520, max(360, geometry.size.height * 0.65))
                        // A lone poster needs less space than a screenshot gallery. Keep the
                        // columns stable when someone browses screenshots of different sizes.
                        let aspect = storeDetails?.screenshots.isEmpty == false ? nil : coverAspectRatio
                        let hasPoster = aspect.map { $0 <= 1 } ?? false
                        if width >= 860 || (width >= 700 && hasPoster) {
                            let available = width - 32
                            let mediaLimit = min(available * 0.58, available - 350)
                            let galleryWidth = aspect.map { min(mediaLimit, max(260, $0 * maxHeight)) } ?? mediaLimit
                            HStack(alignment: .top, spacing: 32) {
                                VStack(alignment: .leading, spacing: 20) {
                                    gallery(width: galleryWidth, maxHeight: maxHeight)
                                    if showsPreparation { libraryInfo }
                                }
                                .frame(width: galleryWidth)
                                // Keep the launch notes next to Play, even for long recipes.
                                VStack(alignment: .leading, spacing: 20) {
                                    overview(scroll: scroll)
                                    if showsPreparation { launchNotes } else { libraryInfo }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            overview(scroll: scroll)
                            gallery(width: width, maxHeight: maxHeight)
                            if showsPreparation { launchNotes }
                            libraryInfo
                        }
                        aboutGame
                        if showsWindowsSettings {
                            gameSettings.id("game-settings")
                        }
                    }
                    .padding(32)
                    .frame(maxWidth: 1384, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(PeatBackdrop(scene: .detail))
        .navigationTitle(state.displayTitle(item))
        .onChange(of: state.liveInstallation(for: passedItem) == nil) { _, disappeared in
            if disappeared { dismiss() }
        }
        .task(id: "\(item.id)|\(item.installed)|\(item.installedOnMac)|epic") {
            // Read off the main thread: legendary's metadata and install records are JSON files.
            // Epic names a cloud save folder per build, so it's the installed build's that counts.
            let saves = EpicSaves(store: state.epicStore), app = item.epicAppName
            let windows = item.installed, mac = item.installedOnMac
            let found = await Task.detached {
                app.map { ((windows && saves.supportsCloudSaves($0)) || (mac && saves.supportsCloudSaves($0, mac: true)), saves.savePath($0)) }
            }.value
            epicCloudSaves = found?.0 ?? false
            epicSaveFolder = found?.1
        }
        // Read again whenever a sync ends (AppState.savesSynced).
        .task(id: "\(item.id)|\(state.savesSynced)") {
            lastSynced = await syncedAt()
        }
        .task(id: storeAppID) {
            storeDetails = nil
            expandedDescription = false
            guard let appID = storeAppID else { loadingDetails = false; return }
            loadingDetails = true
            let language: SteamGameDetailsStore.Language = Locale.preferredLanguages.first?.hasPrefix("fr") == true ? .french : .english
            let details = await SteamGameDetailsStore.shared.details(appID: appID, language: language)
            guard !Task.isCancelled else { return }
            storeDetails = details
            loadingDetails = false
        }
        .task(id: "\(item.id)|\(item.installed)|\(item.installedOnMac)|cloud") {
            cloudSetup = nil; cloudSetupAsked = false; macSyncedSaves = []
            guard item.source == .gog, item.installedAnywhere else { return }
            let setup = await state.gogCloudSetup(for: item)
            if let setup, let mac = item.gogID.flatMap({ state.gogMacInstalled[$0] }) {
                macSyncedSaves = await Task.detached {
                    setup.mac.filter { GOGSaves.resolveMac($0.template, installFolder: mac.folder, gameID: mac.id) != nil }
                }.value
            }
            cloudSetup = setup
            cloudSetupAsked = true
        }
        // How much room it takes: the store's estimate before an install, the folders after.
        // All three at once, each shown as it comes: a store's answer takes seconds.
        .task(id: SizeRequest(installation: item.installationID, installed: item.installed, epic: state.epicInstallation(for: item))) {
            sizes = nil; windowsEstimate = nil; macEstimate = nil; estimatesDone = false
            let item = item
            let wantsWindows = !item.installed && [.gog, .epic, .steam].contains(item.source)
            let wantsMac = hasMacVersion && !item.installedOnMac
            // A size saved earlier shows at once; one older than a day is checked again quietly.
            if wantsWindows { windowsEstimate = state.savedEstimate(for: item, mac: false) }
            if wantsMac { macEstimate = state.savedEstimate(for: item, mac: true) }
            // Children return values. Only this view's task writes state, as each answer arrives.
            let state = state
            await withTaskGroup(of: SizeResult.self) { group in
                if item.installedAnywhere {
                    group.addTask { .installed(await state.installedSizes(for: item)) }
                }
                if wantsWindows, windowsEstimate == nil || state.estimateIsStale(for: item, mac: false) {
                    let refresh = windowsEstimate != nil
                    group.addTask { .windows(await state.downloadEstimate(for: item, mac: false, refresh: refresh)) }
                }
                if wantsMac, macEstimate == nil || state.estimateIsStale(for: item, mac: true) {
                    let refresh = macEstimate != nil
                    group.addTask { .mac(await state.downloadEstimate(for: item, mac: true, refresh: refresh)) }
                }
                for await result in group {
                    guard !Task.isCancelled else { return }
                    switch result {
                    case .installed(let value): sizes = value
                    case .windows(let fresh): if let fresh { windowsEstimate = fresh }
                    case .mac(let fresh): if let fresh { macEstimate = fresh }
                    }
                }
            }
            if !Task.isCancelled { estimatesDone = true }
        }
        // Which account Steam is signed in to, for accountNote. Only that is read here: the install
        // records and accounts are already in the app's state. Read with more than one account
        // only, again every few seconds while Steam runs (switching accounts happens in Steam),
        // and once more when it starts or quits.
        .task(id: accountWatch) {
            let watch = accountWatch
            guard let name = watch.bottle, watch.severalAccounts,
                  let bottle = state.bottles.first(where: { $0.name == name }) else { return }
            while !Task.isCancelled {
                let user = await Task.detached { SteamAccounts.signedIn(bottleURL: bottle.url) }.value
                let read = ActiveUserRead(bottle: name, user: user)
                if read != activeUserRead { activeUserRead = read }
                guard watch.running else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func gallery(width: CGFloat, maxHeight: CGFloat) -> some View {
        GameMediaGallery(item: item, details: storeDetails, width: width, maxHeight: maxHeight,
                         coverAspectRatio: $coverAspectRatio,
                         selectedURL: $selectedGalleryURL, choseImage: $choseGalleryImage)
    }

    private func overview(scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(state.displayTitle(item))
                    .peatHeading(PeatTheme.title)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let location = item.installationName {
                    Label(location, systemImage: item.installationSymbol).foregroundStyle(PeatTheme.muted)
                }
            }
            if let macBuild {
                macBlock(macBuild)
            } else if state.macListed(item) || item.installedOnMac, item.source == .gog || item.source == .epic {
                storeMacBlock
            } else if let outdated = GamePageCopy.outdatedMacBuild(appInfo: item.steamAppID.flatMap { state.macAppInfoByAppID[$0] }, entry: entry) {
                Label(L(outdated), systemImage: "apple.logo").font(.callout).foregroundStyle(.secondary)
            }
            if !item.installedOnMac {
                verdictBlock
            }
            HStack(alignment: .top, spacing: 10) {
                playRow
                if item.installedAnywhere, item.installationIssue == nil, let launcher = state.launcherDestination(for: item) {
                    Button { launcher.open(in: state, for: item) } label: {
                        ViewThatFits(in: .horizontal) {
                            Text(item.source == .steam ? L("Open in Steam") : launcher.title).fixedSize()
                            Image(systemName: "arrow.up.right.square").font(.title3)
                        }
                        .frame(minWidth: 24, minHeight: 24).padding(.vertical, 8)
                    }
                    .buttonStyle(PeatButtonStyle(prominent: false))
                    .disabled(state.busy)
                    .help(launcher.help)
                    .accessibilityLabel(launcher.help)
                }
                if showsWindowsSettings && !item.installedOnMac {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            scroll.scrollTo("game-settings", anchor: .top)
                        }
                    } label: {
                        Image(systemName: "gearshape.fill").font(.title3.weight(.semibold))
                            .frame(width: 24, height: 24).padding(.vertical, 8)
                    }
                    .buttonStyle(PeatButtonStyle(prominent: false))
                    .accessibilityLabel(L("Game settings"))
                    .help(L("Game settings"))
                }
                Spacer(minLength: 0)
            }
            if item.installedOnMac, item.installed {
                VStack(alignment: .leading, spacing: 8) {
                    PeatTheme.eyebrow(L("Windows version"))
                    verdictBlock
                }
            }
        }
    }

    /// A sync that worked shows nothing else, so the setting says when the last one was; not
    /// while sync is turned off for the game (`on` false), when no sync runs.
    @ViewBuilder private func lastSyncedLine(on: Bool) -> some View {
        if on, let lastSynced {
            Text(String(format: L("Last synced: %@"), Self.syncedFormatter.string(from: lastSynced)))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// "Today at 10:50", "Yesterday at 21:04", or the date.
    private static let syncedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium; f.timeStyle = .short; f.doesRelativeDateFormatting = true
        return f
    }()

    /// This install's last sync, read off the main thread (the stores keep it in JSON files).
    private func syncedAt() async -> Date? {
        switch item.source {
        case .gog:
            guard let id = item.gogID else { return nil }
            let windows = item.windowsEnvironmentName.flatMap { state.gogInstalledByBottle[$0]?.first { $0.id == id } }
            let mac = state.gogMacInstalled[id]?.asInstalledGame
            guard let game = state.prefersMacBuild(item) ? mac ?? windows : windows ?? mac else { return nil }
            let saves = GOGSaves(store: state.gogStore)
            return await Task.detached { saves.lastSynced(game) }.value
        case .epic:
            guard let app = item.epicAppName, let path = state.epicInstalls[app] ?? state.epicMacInstalls[app] else { return nil }
            let saves = EpicSaves(store: state.epicStore), install = URL(fileURLWithPath: path, isDirectory: true)
            return await Task.detached { saves.lastSynced(app, install: install) }.value
        default:
            return nil
        }
    }

    /// An Epic game's cloud-save setting, in its Cloud saves row: the one place it shows, for a
    /// Windows build and a Mac-only install alike (a Mac build's page has no game settings).
    @ViewBuilder private func epicCloudControls(_ app: String) -> some View {
        Toggle(L("Sync saves with Epic"), isOn: Binding(
            get: { !state.epicCloudSavesOff.contains(app) }, set: { state.epicSetCloudSaves($0, for: app) }))
            .toggleStyle(.checkbox).controlSize(.small).disabled(!state.epicSignedIn)
        if let epicSaveFolder {
            Text(String(format: L("Saves sync from %@."), (epicSaveFolder.path as NSString).abbreviatingWithTildeInPath))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        lastSyncedLine(on: !state.epicCloudSavesOff.contains(app))
    }

    /// Both GOG launchers use the same per-game account preferences.
    @ViewBuilder private func gogAchievements(_ id: String) -> some View {
        let cometOff = state.gogSettings.cometOff[id]
        HStack(alignment: .top, spacing: 12) {
            Text(L("Achievements")).font(.caption).foregroundStyle(.secondary).frame(width: Self.infoLabelWidth, alignment: .leading).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L("Achievements and stats (comet)"), isOn: Binding(
                    get: { cometOff == nil }, set: { state.gogSetComet($0, for: id) }))
                    .toggleStyle(.checkbox).disabled(!state.gogSignedIn)
                Text(cometOff == GOGSettings.crashedWithComet
                     ? L("Turned off after the game closed at once with comet running and then started fine without it. Turn it back on to try again.")
                     : L("comet sends achievements, stats and play time to your GOG account."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !state.gogSignedIn {
                    Button(L("Connect GOG")) { state.showGOGSignIn = true }.controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private func gogCloudControls(_ id: String) -> some View {
        Toggle(L("Sync saves with GOG"), isOn: Binding(
            get: { !state.gogSettings.cloudSavesOff.contains(id) }, set: { state.gogSetCloudSaves($0, for: id) }))
            .toggleStyle(.checkbox).disabled(!state.gogSignedIn)
        Text(L("Saves come down from GOG's cloud before Play and go back up when the game ends. If both copies changed, Peat asks which one wins."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        lastSyncedLine(on: !state.gogSettings.cloudSavesOff.contains(id))
    }

    /// Launch tasks and in-place updates apply to the Windows installation.
    @ViewBuilder private func gogSettings(_ game: GOGStore.InstalledGame) -> some View {
        if !game.launchChoices.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                Text(L("Launch option")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading).padding(.top, 4)
                Picker("", selection: Binding(
                    get: { state.gogSettings.launchChoice[game.id] ?? -1 },
                    set: { state.gogSetLaunchChoice($0 < 0 ? nil : $0, for: game.id) })) {
                    Text(L("GOG's default")).tag(-1)
                    ForEach(Array(game.launchChoices.enumerated()), id: \.offset) { index, task in
                        Text(verbatim: task.name ?? task.path ?? "").tag(index)
                    }
                }.labelsHidden().frame(maxWidth: 360)
            }
        }
        if state.gogStore.hasManifest(game) {
            HStack(alignment: .top, spacing: 12) {
                Text(L("Version")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading).padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(verbatim: game.buildID.map { String(format: L("GOG build %@"), $0) } ?? "GOG").font(.callout)
                        Button(L("Update from GOG")) { state.gogUpdate(item) }.controlSize(.small).disabled(state.busy)
                    }
                    Text(L("Downloads only what changed since this build. Nothing happens when it is already the newest."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var libraryInfo: some View {
        VStack(alignment: .leading, spacing: 12) {
            row(L("Source"), item.source == .steam ? "Steam" : item.source == .epic ? "Epic Games"
                : item.source == .gog ? "GOG" : item.source == .battlenet ? "Battle.net" : L("Windows program"))
            let owners = state.steamOwners(for: item)
            if let owners, accountWatch.severalAccounts { steamAccountRow(owners) }
            if let note = accountNote(owners) {
                VStack(alignment: .leading, spacing: 6) {
                    row(L("Installed by"), note.installedBy.displayName)
                    if let other = note.otherAccount {
                        Label(String(format: note.signedInNow
                                     ? L("Steam is signed in as %@. That account may not have access to this game.")
                                     : L("Steam last signed in as %@. That account may not have access to this game."),
                                     other.displayName),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(PeatTheme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, Self.infoLabelWidth + 12)   // under the row's value
                    }
                }
            }
            // Every game says how much room it takes: what an install needs before, what is on disk after.
            if item.source != .pin || item.installed {
                row(hasMacVersion ? L("Size (Windows)") : L("Size"), windowsSize)
            }
            if hasMacVersion {
                row(L("Size (Mac)"), macSize)
            }
            if item.source == .gog, item.installedAnywhere, let id = item.gogID { gogAchievements(id) }
            if item.source == .steam || item.source == .epic || (item.source == .gog && item.installedAnywhere),
               !cloudSaveLines.isEmpty { cloudSavesRow }
            if let saves = sizes?.saves {
                row(item.source == .steam ? L("Steam Cloud saves") : L("Saves"), Self.bytes(saves))
            }
            if let played = item.lastPlayed {
                row(L("Last played"), played.formatted(date: .abbreviated, time: .shortened))
            }
            libraryVisibility
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .peatPanel()
    }

    // Keep the entire action readable under a narrow poster, including longer translations.
    private var libraryVisibility: some View {
        let hidden = state.isHidden(item)
        let status = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(L("Library")).font(.caption).foregroundStyle(.secondary).frame(width: Self.infoLabelWidth, alignment: .leading)
            if hidden { Text(L("Hidden")).font(.callout) }
        }
        let action = Group {
            if hidden {
                Button(L("Show in library")) { state.setHidden(false, for: item) }
            } else {
                Button(L("Hide from library")) { state.setHidden(true, for: item) }
                    .help(L("Takes the game out of the library without touching it. The Hidden filter lists it again."))
            }
        }
        .controlSize(.small)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                status
                action
            }
            VStack(alignment: .leading, spacing: 6) {
                status
                action
            }
        }
    }

    @ViewBuilder private var aboutGame: some View {
        if let details = storeDetails {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(L("About this game")).peatHeading(PeatTheme.heading)
                    Spacer()
                    Link(destination: details.storeURL) {
                        Label(L("View on Steam"), systemImage: "arrow.up.right")
                            .font(.callout).foregroundStyle(PeatTheme.accent)
                    }
                }
                if !details.summary.isEmpty {
                    Text(verbatim: details.summary).font(.body).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if !details.description.isEmpty, details.description != details.summary {
                    DisclosureGroup(isExpanded: $expandedDescription) {
                        Text(verbatim: details.description).font(.body).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    } label: {
                        // The words open it too, not only the chevron: with a plain label macOS
                        // toggles a DisclosureGroup from its chevron alone, and players clicked
                        // "Read more" and saw nothing happen.
                        Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { expandedDescription.toggle() } } label: {
                            HStack(spacing: 8) {
                                Text(L("Read more"))
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !details.genres.isEmpty {
                    Text(verbatim: details.genres.joined(separator: " · "))
                        .font(.callout.weight(.medium)).foregroundStyle(PeatTheme.accent)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 40) { storeFacts(details) }
                    VStack(alignment: .leading, spacing: 16) { storeFacts(details) }
                }
                Text(L("Game information and screenshots from Steam.")).font(.caption).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .peatSectionBreak()
        } else if storeAppID != nil {
            HStack(spacing: 10) {
                if loadingDetails {
                    ProgressView().controlSize(.small)
                    Text(L("Loading game information…")).font(.callout).foregroundStyle(.secondary)
                } else {
                    if let appID = storeAppID, let url = URL(string: "https://store.steampowered.com/app/\(appID)/") {
                        Link(destination: url) {
                            Text(L("View on Steam")).font(.callout).foregroundStyle(PeatTheme.accent)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func storeFacts(_ details: SteamGameDetails) -> some View {
        if !details.developers.isEmpty { storeFact(L("Developer"), details.developers.joined(separator: ", ")) }
        if !details.publishers.isEmpty { storeFact(L("Publisher"), details.publishers.joined(separator: ", ")) }
        if let date = details.releaseDate { storeFact(L("Release date"), date) }
    }

    private func storeFact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.tertiary)
            Text(verbatim: value).font(.callout).textSelection(.enabled)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var verdictColor: Color {
        switch entry?.status {
        case "verified-local": return PeatTheme.success
        case let s? where s.hasPrefix("blocked-"): return PeatTheme.error
        case nil: return .secondary
        default: return PeatTheme.warning
        }
    }

    private var verdictBlock: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle().fill(verdictColor).frame(width: 7, height: 7)
                .rotationEffect(.degrees(45)).padding(.top, 7).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verdict.headline).font(.title3.weight(.semibold)).foregroundStyle(PeatTheme.ivory)
                if let detail = verdict.detail {
                    Text(detail).font(.callout).foregroundStyle(PeatTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var macBuild: GamePageCopy.MacBuild? {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
        return GamePageCopy.macBuild(state.macSteamBuild(for: item), entry: entry, myChip: state.machineChip, macOS: os)
    }

    /// A native Mac build on Steam: what it is, why it matters, what it needs. Above the verdict,
    /// which is about the Windows build.
    private func macBlock(_ copy: GamePageCopy.MacBuild) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "apple.logo").foregroundStyle(PeatTheme.brass).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(copy.headline).font(.callout.weight(.semibold)).foregroundStyle(PeatTheme.ivory)
                Text(copy.detail).font(.callout).foregroundStyle(.secondary)
                // This Mac only next to what the build asks for: the verdict below already names the chip.
                if let requirements = copy.requirements {
                    Text(requirements).font(.callout).foregroundStyle(.secondary)
                    Text(copy.yourMac).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    macButton
                    Text(copy.source).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A Mac version GOG's or Epic's catalog lists (LibraryItem.macListed): the purchase includes
    /// it, and the store's own app or site hands it out. Listed is not proven: an old 32-bit Mac
    /// build no longer runs, and neither catalog says which.
    private var storeMacBlock: some View {
        let gog = item.source == .gog
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "apple.logo").foregroundStyle(PeatTheme.brass).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(gog ? L("Your GOG purchase includes a Mac version") : L("Your Epic purchase includes a Mac version"))
                    .font(.callout.weight(.semibold)).foregroundStyle(PeatTheme.ivory)
                Text(gog ? L("GOG lists a Mac build of this game. It runs without Windows or Wine, though some older Mac versions no longer start on current macOS.")
                         : L("Epic lists a Mac build of this game. It runs without Windows or Wine, though some older Mac versions no longer start on current macOS."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if gog, let game = item.gogID.flatMap({ state.gogMacInstalled[$0] }) {
                    if let note = Self.archNote(game.arch) {
                        Text(note).font(.callout).foregroundStyle(game.arch == .only32Bit ? PeatTheme.warning : .secondary)
                    }
                    Text(L("Peat can't update the Mac version yet: for a newer build, remove it and install it again."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([game.app ?? game.folder]) }
                        Button(L("Move the Mac version to the Trash…")) { state.pendingGOGMacTrash = item }.disabled(state.busy || state.isRunningNow(item))
                    }
                    .controlSize(.small).padding(.top, 2)
                } else if gog {
                    // With the Windows build installed the play row offers that one; the Mac one is here.
                    if item.installed {
                        HStack(spacing: 8) {
                            Button(L("Install the Mac version")) { state.installOnMac(item) }.controlSize(.small).disabled(state.busy)
                            estimateText(macEstimate)
                        }
                        .padding(.top, 2)
                    }
                } else if let folder = state.macFolder(for: item) {
                    // Epic's Mac build, installed through legendary; its processor read once per refresh.
                    let arch = item.epicAppName.flatMap { state.epicMacArch[$0] } ?? .unknown
                    if let note = Self.archNote(arch) {
                        Text(note).font(.callout).foregroundStyle(arch == .only32Bit ? PeatTheme.warning : .secondary)
                    }
                    Text(L("Peat checks for updates before Play. You can update first or play the installed version."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        Button(L("Remove the Mac version…")) { state.pendingEpicMacUninstall = item }.disabled(state.busy || state.isRunningNow(item))
                    }
                    .controlSize(.small).padding(.top, 2)
                } else if item.installed {
                    // Epic keeps one build per game: from the Windows one, a switch.
                    HStack(spacing: 8) {
                        Button(L("Switch to the Mac version…")) { state.installOnMac(item) }.controlSize(.small).disabled(state.busy || state.isRunningNow(item))
                        estimateText(macEstimate)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }

    /// How the game saves, said as what it does, with an explanation a click away: Steam Cloud's
    /// and Epic's cloud from their own data, GOG's per installed version from its settings.
    private var cloudSavesRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(L("Cloud saves")).font(.caption).foregroundStyle(.secondary).frame(width: Self.infoLabelWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(cloudSaveLines, id: \.self) { Text($0).font(.callout).fixedSize(horizontal: false, vertical: true) }
                if item.source == .epic, epicCloudSaves, let app = item.epicAppName { epicCloudControls(app) }
                if item.source == .gog, let id = item.gogID,
                   (item.installed && cloudSetup?.windows.isEmpty == false) || !macSyncedSaves.isEmpty {
                    gogCloudControls(id)
                }
            }
            Button { showCloudHelp = true } label: { Image(systemName: "info.circle") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help(L("How this game's saves sync"))
                .popover(isPresented: $showCloudHelp, arrowEdge: .trailing) { cloudSavesHelp }
        }
    }

    private var cloudSaveLines: [String] {
        switch item.source {
        case .steam:
            // Nothing until an environment's Steam has listed the game: a Steam for Mac game, or
            // the moment before the owned refresh lands, is one Peat cannot say about.
            guard let cloud = item.steamAppID.flatMap({ state.steamCloudByAppID[$0] }) else { return [] }
            return [cloud ? L("Steam syncs this game's saves with Steam Cloud, for whichever account plays it.")
                          : L("This game keeps its own saves, on this Mac or with its publisher's service.")]
        case .epic:
            // Nothing until Epic's library lists the game, as for Steam.
            guard let game = state.epicOwned.first(where: { $0.app_name == item.epicAppName }) else { return [] }
            guard game.cloudSaves else { return [L("This game keeps its own saves, on this Mac or with its publisher's service.")] }
            // Peat syncs whichever build is installed when that build names a cloud save folder
            // (epicCloudSaves); before an install, the toggle and sign-in decide.
            let installed = item.installed || item.installedOnMac
            let syncing = (!installed || epicCloudSaves) && state.epicSignedIn && !state.epicCloudSavesOff.contains(game.app_name)
            return [syncing ? L("This game's saves sync with Epic's cloud before and after you play.")
                            : L("Epic's cloud keeps this game's saves when Epic's own launcher plays it. Played from Peat, they stay on this Mac.")]
        default: break
        }
        guard cloudSetupAsked else { return [L("Checking…")] }
        guard let setup = cloudSetup, let id = item.gogID else {
            switch state.gogCloudMiss(for: item) {
            case .noClientID: return [L("GOG keeps no cloud saves for this game.")]
            case .notFound: return []
            case .unreachable, nil: return [L("Peat could not reach GOG to see how this game saves.")]
            }
        }
        let syncing = !state.gogSettings.cloudSavesOff.contains(id)
        func line(_ folders: [GOGSaves.Location], synced: String, own: String) -> String {
            folders.isEmpty ? own : syncing ? synced : L("Saves stay on this Mac until you turn on Sync saves with GOG.")
        }
        var lines: [String] = []
        if item.installed {
            lines.append(line(setup.windows, synced: L("The Windows version's saves sync with GOG's cloud before and after you play."),
                              own: L("The game handles the Windows version's saves; some games sync them with GOG's cloud themselves while comet runs.")))
        }
        if item.installedOnMac {
            // GOG names Mac folders none of which is clearly the game's own: nothing syncs them.
            let macLine = !setup.mac.isEmpty && macSyncedSaves.isEmpty
                ? L("GOG names a folder for the Mac version's saves that other apps may share, so Peat does not sync it: the saves stay on this Mac.")
                : line(macSyncedSaves, synced: L("The Mac version's saves sync with GOG's cloud before and after you play."),
                       own: L("The game handles the Mac version's saves; some games sync them with GOG's cloud themselves while comet runs."))
            if macLine != lines.last { lines.append(macLine) }
        }
        return lines
    }

    /// How the game's store syncs saves; for GOG, the two ways and the folders this game's covers.
    @ViewBuilder private var cloudSavesHelp: some View {
        switch item.source {
        case .steam:
            VStack(alignment: .leading, spacing: 10) {
                Text(L("How Steam Cloud works")).font(.headline)
                Text(L("Steam syncs a game's saves with Steam Cloud itself, before and after you play, for the account signed in to Steam. Peat starts the game through Steam, so nothing changes. The Steam Cloud saves row is Steam's copy on this Mac."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(16).frame(width: 380, alignment: .leading)
        case .epic:
            VStack(alignment: .leading, spacing: 10) {
                Text(L("How Epic's cloud saves work")).font(.headline)
                Text(L("Epic's launcher syncs a game's saves with Epic's cloud when the game sets a cloud save folder for that version."))
                    .font(.callout).foregroundStyle(.secondary)
                Text(L("Before Play, newer saves come down from Epic's cloud, after this Mac's are backed up; when the game ends, this Mac's go back up. If both changed since the last sync, Peat asks which to keep."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(16).frame(width: 380, alignment: .leading)
        default:
            gogCloudSavesHelp
        }
    }

    /// The two ways GOG syncs saves, and the folders this game's file sync covers.
    private var gogCloudSavesHelp: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("How saves sync with GOG")).font(.headline)
            Text(L("GOG syncs saves in one of two ways, chosen per game and per version.")).font(.callout)
            Text(L("Folder sync: GOG names the folders a game saves in, and Peat copies them to and from GOG's cloud before and after you play, as GOG Galaxy does. When both copies changed, Peat asks which one to keep."))
                .font(.callout).foregroundStyle(.secondary)
            Text(L("The game's own sync: some games send their saves to GOG's cloud themselves, through GOG's game kit. With Peat that works while comet runs beside the game, and the game says so when it syncs, as Cyberpunk 2077 does."))
                .font(.callout).foregroundStyle(.secondary)
            let folders = ((cloudSetup.map { item.installed ? $0.windows : [] } ?? []) + (item.installedOnMac ? macSyncedSaves : [])).map(\.template)
            if !folders.isEmpty {
                Text(L("Folders this game syncs")).font(.caption.weight(.semibold)).padding(.top, 2)
                ForEach(folders, id: \.self) { Text(verbatim: $0).font(.caption.monospaced()).textSelection(.enabled) }
            }
        }
        .padding(16).frame(width: 380, alignment: .leading)
    }

    /// A native Mac version exists: Steam's (MacSteamBuild), or one GOG or Epic lists.
    private var hasMacVersion: Bool { state.offersMacVersion(item) }

    /// The Windows build (or the program): on disk when installed, the store's figure before.
    private var windowsSize: String {
        if item.installed {
            if item.sizeOnDisk > 0 { return String(format: L("Uses %@ of space"), Self.bytes(item.sizeOnDisk)) }
            if let game = sizes?.game { return String(format: L("Uses %@ of space"), Self.bytes(game)) }
            return sizes == nil ? L("Measuring…") : L("Unknown")
        }
        return Self.beforeInstall(windowsEstimate, done: estimatesDone)
    }

    private var macSize: String {
        if item.installedOnMac {
            if let mac = sizes?.macGame { return String(format: L("Uses %@ of space"), Self.bytes(mac)) }
            return sizes == nil ? L("Measuring…") : L("Unknown")
        }
        return Self.beforeInstall(macEstimate, done: estimatesDone)
    }

    /// "Takes 2.18 GB of space (301.8 MB to download)" before an install: the room on the Mac
    /// first, the compressed transfer second. "Checking…" while the store is
    /// asked, "Unknown" when it could not say, never a blank.
    static func beforeInstall(_ estimate: DownloadEstimate?, done: Bool) -> String {
        guard let estimate, estimate.disk != nil || estimate.download != nil else { return done ? L("Unknown") : L("Checking…") }
        switch (estimate.disk, estimate.download) {
        case let (disk?, download?): return String(format: L("Takes %@ of space (%@ to download)"), bytes(disk), bytes(download))
        case let (disk?, nil): return String(format: L("Takes %@ of space"), bytes(disk))
        case let (nil, download?): return String(format: L("%@ to download"), bytes(download))
        default: return L("Unknown")
        }
    }

    /// The same figure beside an install button, so the choice is made knowing the room it takes.
    @ViewBuilder private func estimateText(_ estimate: DownloadEstimate?) -> some View {
        if let estimate, estimate.download != nil || estimate.disk != nil {
            Text(Self.beforeInstall(estimate, done: true)).font(.callout).foregroundStyle(.secondary)
        }
    }

    /// What an installed Mac build's executable says about running here (MacBinaryArch).
    static func archNote(_ arch: MacBinaryArch) -> String? {
        switch arch {
        case .native: L("Built for Apple silicon: runs natively.")
        case .intelOnly: L("Built for Intel Macs: runs through Rosetta.")
        case .only32Bit: L("A 32-bit build, which current macOS can't run. Play the Windows version instead.")
        case .unknown: nil
        }
    }

    /// Keep access to native Steam files independent of the Windows settings.
    @ViewBuilder private var macButton: some View {
        if let folder = state.macFolder(for: item) {
            Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                .controlSize(.small)
        } else if item.installed, !item.installedOnMac {
            Button(state.steamForMacInstalled ? L("Install on Mac") : L("Get Steam for Mac")) { state.installOnMac(item) }
                .controlSize(.small)
        }
    }

    private func primaryActionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.title3.weight(.semibold))
            .frame(minWidth: 140, minHeight: 24).padding(.vertical, 8)
    }

    @ViewBuilder private func withRecipe<Primary: View>(@ViewBuilder _ action: () -> Primary) -> some View {
        if item.installed, let bottle, let recipe = applicableRecipe {
            let status = GamePageCopy.RecipeStatus(recipe, applied: recipeApplied,
                                                   needsAttention: item.installationIssue != nil,
                                                   prefersMac: state.prefersMacBuild(item))
            GameRecipeAction(status: status, title: recipe.title,
                             disabled: state.busy || state.isRunningNow(item),
                             apply: { state.applyRecipe(recipe.id, to: bottle) }, primary: action())
        } else {
            action()
        }
    }

    private var playRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let running {
                Button { state.stopSession(running) } label: { primaryActionLabel(L("Stop"), symbol: "stop.fill") }.buttonStyle(.bordered).controlSize(.large)
                TimelineView(.periodic(from: .now, by: 15)) { ctx in
                    Text(ActivityText.minutes(since: running.started, now: ctx.date)
                            .map { String(format: L("Running for %d min"), $0) } ?? L("Running"))
                        .font(.callout).foregroundStyle(PeatTheme.success)
                }
            } else if state.prefersMacBuild(item) {
                // The native build first; a Windows copy in a bottle stays one click away.
                withRecipe {
                    Button { commitTypedArguments(); state.playOnMac(item) } label: {
                        primaryActionLabel(L("Play on Mac"), symbol: "play.fill")
                    }
                    .buttonStyle(PeatButtonStyle())
                    .disabled(state.macPlayUnavailable(item))
                }
                if let issue = item.installationIssue, let bottle {
                    Button(issue.launcherTitle(in: state, bottle: bottle)) { issue.openLauncher(in: state, bottle: bottle, for: item) }
                        .controlSize(.large).disabled(state.busy)
                    installationNote(issue)
                } else if item.installed {
                    // Not while the Mac build Peat started runs: one build at a time.
                    Button(L("Play the Windows version")) { commitTypedArguments(); state.play(item, windowsBuild: true) }
                        .controlSize(.large).disabled(state.busy || blocked || state.isRunningNow(item))
                } else {
                    Text(item.source == .steam ? L("Starts through Steam for Mac.") : L("Opens the Mac version, without Wine."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if let issue = item.installationIssue, let bottle {
                withRecipe {
                    Button { issue.openLauncher(in: state, bottle: bottle, for: item) } label: {
                        primaryActionLabel(issue.launcherTitle(in: state, bottle: bottle), symbol: issue.symbol)
                    }
                    .buttonStyle(PeatButtonStyle()).disabled(state.busy)
                }
                installationNote(issue)
                if item.installedOnMac {
                    Button(L("Play on Mac")) { commitTypedArguments(); state.playOnMac(item) }.controlSize(.large)
                        .disabled(state.macPlayUnavailable(item))
                }
            } else if item.readyOnWindows {
                withRecipe {
                    Button { commitTypedArguments(); state.play(item) } label: {
                        primaryActionLabel(L("Play"), symbol: "play.fill")
                    }
                    .buttonStyle(PeatButtonStyle())
                    .disabled(state.busy || blocked || state.isRunningNow(item))
                }
                if item.installedOnMac {
                    // The row put the Windows build first (a Mac build missing content); the Mac one stays a click away.
                    Button(L("Play on Mac")) { commitTypedArguments(); state.playOnMac(item) }.controlSize(.large)
                        .disabled(state.macPlayUnavailable(item))
                } else {
                    Text(!blocked ? L("Peat will ask how it went when you finish.")
                         : entry?.status == "blocked-publisher" ? L("Its publisher stops it on macOS on purpose.")
                         : L("Its anti-cheat does not run on macOS."))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if item.source == .gog || item.source == .epic, state.macListed(item), !item.installedOnMac {
                // A Mac version is listed: that's the install on offer, the Windows one a click away.
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 10) {
                        Button { state.installOnMac(item) } label: { primaryActionLabel(L("Install the Mac version"), symbol: "apple.logo") }
                            .buttonStyle(PeatButtonStyle()).disabled(state.busy)
                        Text(String(format: L("Goes into %@, outside every environment."), "~/Applications/\(PeatIdentity.name) Games"))
                            .font(.callout).foregroundStyle(.secondary)
                        estimateText(macEstimate)
                    }
                    HStack(spacing: 6) {
                        Button(L("Install the Windows version instead")) { state.install(item) }
                            .buttonStyle(.link).foregroundStyle(PeatTheme.accent).font(.callout).disabled(state.busy)
                        estimateText(windowsEstimate)
                    }
                }
            } else if item.source == .epic, item.installedOnMac {
                // Epic keeps one build per game, and this Mac one is not played (32-bit, or the
                // database row says it is not the one to play): the way out is the Windows build,
                // which takes its place.
                Text(item.epicAppName.flatMap { state.epicMacArch[$0] } == .only32Bit
                     ? L("This Mac version is 32-bit, which current macOS can't run.")
                     : L("Peat's game database says this Mac version is not the one to play: the Windows version is."))
                    .font(.callout).foregroundStyle(PeatTheme.warning)
                Button(L("Switch to the Windows version…")) { state.pendingEpicWindowsSwitch = item }
                    .controlSize(.large).disabled(state.busy || state.isRunningNow(item))
            } else if item.source == .epic || item.source == .gog {
                Button { state.install(item) } label: { primaryActionLabel(L("Install"), symbol: "arrow.down") }.buttonStyle(PeatButtonStyle())
                    .disabled(state.busy)
                if state.destinations.count == 1, let target = state.destinations.first {
                    Text(String(format: L("Installs into %@."), target.name)).font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(L("Choose an environment when you install.")).font(.callout).foregroundStyle(.secondary)
                }
                estimateText(windowsEstimate)
            } else if item.source == .steam, !steamHasManifest, state.macSteamBuild(for: item) != nil {
                // A native build exists: that's the install on offer; the Windows one is the
                // way around it, not the default.
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 10) {
                        Button { state.installOnMac(item) } label: {
                            primaryActionLabel(state.steamForMacInstalled ? L("Install on Mac") : L("Get Steam for Mac"), symbol: "apple.logo")
                        }
                        .buttonStyle(PeatButtonStyle())
                        Text(state.steamForMacInstalled ? L("Steam for Mac asks where to put it.")
                                                        : L("The Mac build installs through Steam for Mac."))
                            .font(.callout).foregroundStyle(.secondary)
                        estimateText(macEstimate)
                    }
                    HStack(spacing: 6) {
                        Button(L("Install the Windows version instead")) { state.install(item) }
                            .buttonStyle(.link).foregroundStyle(PeatTheme.accent).font(.callout).disabled(state.busy || blocked)
                            .help(L("For when the Mac build lags behind or a mod needs the Windows one."))
                        estimateText(windowsEstimate)
                    }
                }
            } else if item.source == .steam, !steamHasManifest {
                // Owned, never installed here (highball#199): Steam's own dialog takes it from here.
                Button { state.install(item) } label: { primaryActionLabel(L("Install"), symbol: "arrow.down") }.buttonStyle(PeatButtonStyle())
                    .disabled(state.busy)
                Text(L("Steam asks where to put it.")).font(.callout).foregroundStyle(.secondary)
                estimateText(windowsEstimate)
            } else if item.source == .steam {
                Text(L("Not downloaded yet. Install it from the Steam window.")).font(.callout).foregroundStyle(.secondary)
                if let bottle, state.hasLauncher(.steam, in: bottle.name) {
                    Button(L("Open Steam")) { state.showSteam(in: bottle) }.controlSize(.large)
                }
            } else {
                Text(L("Not installed.")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func installationNote(_ issue: LibraryItem.InstallationIssue) -> some View {
        Text(issue.guidance)
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var launchNotes: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Next to Play on Mac, "Play" alone would read as the Mac build's.
            PeatTheme.eyebrow(state.prefersMacBuild(item) ? L("When you play the Windows version") : L("When you press Play"))
            ForEach(Array(willDo.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: line.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(line.done ? PeatTheme.success : Color.secondary)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    Text(line.text).font(.callout).lineSpacing(2).foregroundStyle(PeatTheme.ivory)
                    if let cost = line.cost {
                        Text(cost).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if let held = GamePageCopy.rowRendererHeldBack(entry, bottleRenderer: bottle?.settings.renderer ?? .dxvk,
                                                           explicit: bottle?.settings.rendererExplicit ?? false,
                                                           gameOverride: state.rendererOverride(for: item) ?? recipeRenderer,
                                                           needsDirect3D12: item.installed && state.programNeedsDirect3D12(item)),
               let engine = bottle.flatMap({ state.engine(for: $0) }), held.availability(in: engine) == .available {
                Button(String(format: L("Use %@ for this game"), GamePageCopy.plainName(held))) {
                    state.setRendererOverride(held, for: item.id)
                }
                .controlSize(.small).padding(.top, 2)
            }
            HStack(spacing: 6) {
                Text(entry == nil ? L("No row in the compatibility database yet.") : L("From the open compatibility database."))
                    .font(.caption).foregroundStyle(.secondary)
                if entry != nil {
                    Button(L("Why these settings?")) { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { showWhy.toggle() } }
                        .buttonStyle(.link).foregroundStyle(PeatTheme.accent).font(.caption)
                }
            }
            if showWhy { whyExplanation }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .peatPanel()
    }

    /// Explain the recommendation and where to override it for this game.
    private var whyExplanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Why these settings")).font(.headline)
            if let notes = entry?.notes { Text(notes).font(.callout) }
            if let p = entry?.provenance {
                Text(p).font(.caption).foregroundStyle(.secondary)
            }
            if let results = entry?.rendererResults, !results.isEmpty {
                Divider()
                ForEach(results.keys.sorted(), id: \.self) { key in
                    if let r = results[key] {
                        Text("\(key.uppercased()): \(r.verdict)\(r.detail.map { ", \($0)" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if entry?.nativeVulkan != true {
                Divider()
                Text(L("The renderer you choose here applies only to this game."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rendererSetting(for bottle: Bottle) -> some View {
        GameSettingRow(title: L("Renderer")) {
            if entry?.nativeVulkan != true, let engine = state.engine(for: bottle), engine.id == bottle.settings.engineID {
                let preference = state.libraryOverrides[item.id]
                let game = bottle.applying(preference)
                GraphicsBackendPicker(
                    bottle: bottle, manifest: engine.manifest,
                    options: engine.selecting(game.rendererPackages).graphicsChoices,
                    automatic: recipeRenderer.map { L10n.format("Recipe (%@)", engine.manifest.rendererTypeName($0)) }
                        ?? L("Automatic"),
                    selection: preference?.mode, automaticMode: recipeRenderer,
                    pins: game.rendererPackages, isGame: true
                ) { mode, version in
                    state.setRendererOverride(mode, for: item.id, version: version)
                }
                .frame(width: Self.pickerWidth, alignment: .leading)
            } else {
                let reason = entry?.nativeVulkan == true ? L("This game uses Vulkan directly.") : L("Engine missing")
                Text(reason).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var gameSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Game settings")).peatHeading(PeatTheme.heading)
            if let bottle {
                rendererSetting(for: bottle)
                if entry?.nativeVulkan != true,
                   (state.rendererOverride(for: item) ?? recipeRenderer ?? bottle.settings.renderer) == .metalvr,
                   state.engine(for: bottle)?.metalVR != nil {
                    GameSettingRow(title: "MetalVR") { MetalVRControls(bottle: bottle) }
                }
                GameSettingRow(title: L("Engine")) {
                    EnvironmentEnginePicker(bottle: bottle, isGame: true)
                }
                if let emulated = state.displayModeEmulation(for: item) {
                    GameSettingRow(title: L("Display mode")) {
                        VStack(alignment: .leading, spacing: 4) {
                            // Two values give the native checkbox its mixed state. The first click
                            // from that state enables emulation for the whole game.
                            let set: @MainActor @Sendable (Bool) -> Void = { on in
                                state.setDisplayModeEmulation(emulated == .mixed || on, for: item)
                            }
                            Toggle(L("Emulate display mode changes"),
                                   sources: [Binding(get: { emulated != .off }, set: set), Binding(get: { emulated == .on }, set: set)],
                                   isOn: \.self)
                                .toggleStyle(.checkbox)
                            if emulated == .mixed {
                                Text(L("On for only some of this game's programs. A click turns it on for all of them."))
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Text(L("For a game that opens small, off-centre, or refuses its fullscreen mode. The Mac cannot switch its display for it, so Wine pretends and scales the picture instead. A recipe may have set this already."))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                let stored = state.displayChoice(for: item) ?? ""
                let monitors = Monitor.connected()
                GameSettingRow(title: L("Display")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker(L("Display"), selection: Binding(
                            get: { stored },
                            set: { state.setDisplay($0.isEmpty ? nil : $0, for: item) })) {
                            Text(L("Main display")).tag("")
                            ForEach(monitors) { monitor in Text(monitor.name).tag(monitor.id) }
                            if !stored.isEmpty, !monitors.contains(where: { $0.id == stored }) {
                                Text(L("Disconnected display")).tag(stored)
                            }
                        }
                        .labelsHidden()
                        .frame(width: Self.pickerWidth, alignment: .leading)
                        Text(L("Peat moves the game's window here after it opens, for windowed and borderless games. A fullscreen game usually opens on the Mac's main display, which you choose in System Settings, Displays. Needs Accessibility permission for Peat."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if item.source == .steam || item.source == .epic || item.source == .gog {
                    GameSettingRow(title: L("Launch arguments")) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("", text: $argsText, prompt: Text(L("None")))
                                .font(.body.monospaced()).frame(maxWidth: 360)
                                .onSubmit { state.setLaunchArguments(argsText, for: item) }
                            Text(L("Peat adds these arguments after the recipe’s arguments each time you play. Quote arguments that contain spaces."))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .onAppear {
                        guard !argsLoaded else { return }
                        argsText = ArgumentLine.join(state.launchArguments(for: item)); argsLoaded = true
                    }
                    .onDisappear { state.setLaunchArguments(argsText, for: item) }
                }
                if item.source == .gog, let game = state.gogInstalled(item, in: bottle) {
                    gogSettings(game)
                }
                // A second route on a preview engine: Play asks once, and here it can be asked again.
                if let offer = state.routeOffer(for: item) {
                    HStack(alignment: .top, spacing: 12) {
                        Text(L("Other route")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        Button(String(format: L("Try the %@ engine…"), GamePageCopy.shortEngineName(offer.manifest))) {
                            state.pendingPreview = (offer.recipe, bottle, offer.manifest, item, nil)
                        }.disabled(state.busy)
                    }
                }
                // Variables a recipe scoped to this game (highball#198): the environment's own
                // editor shows only the environment-wide ones, so the page says what this
                // game gets on top of them.
                if let entry, bottle.settings.usesLocalRecipe(entry.id) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(L("Local recipe")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        Button(L("Manage recipes…")) { state.settingsTab = .recipes; openSettings() }.controlSize(.small)
                    }
                }
                let scoped = bottle.settings.environment(forGame: entry?.id)
                if !scoped.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        Text(L("This game's variables")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(scoped.keys.sorted(), id: \.self) { key in
                                Text("\(key)=\(scoped[key] ?? "")").font(.callout.monospaced()).textSelection(.enabled)
                            }
                            Text(L("The recipe sets these variables for this game only."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(L("Environment")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                    Text(bottle.name).font(.callout)
                    Button(L("Environment settings…")) {
                        state.showEnvironment(bottle.name)
                        openSettings()
                    }.controlSize(.small)
                    // An Epic game lives where its folder is, so it can move alone, where the
                    // engine switch moves every game of the environment (highball#566).
                    if item.source == .epic, item.installed, state.bottles.count > 1 {
                        Menu(L("Move to…")) {
                            ForEach(state.bottles.filter { $0.name != bottle.name }, id: \.name) { other in
                                Button(other.name) { state.moveEpicGame(item, to: other) }
                            }
                        }
                        .controlSize(.small).fixedSize().disabled(state.busy || running != nil)
                        .help(L("Moves this game's folder into another environment, where it plays with that environment's engine and settings. Its other games stay where they are. Saves the game keeps in the environment's user folders stay behind, unless Epic keeps them in the cloud."))
                    }
                    // A program added by hand that lives outside the environment moves
                    // alone, its files stay where they are (highball#753).
                    if item.source == .pin, state.pin(for: item)?.isOutsideEnvironment == true, state.bottles.count > 1 {
                        Menu(L("Move to…")) {
                            ForEach(state.bottles.filter { $0.name != bottle.name }, id: \.name) { other in
                                Button(other.name) { state.moveProgram(item, to: other) }
                            }
                        }
                        .controlSize(.small).fixedSize().disabled(state.busy || running != nil)
                        .help(L("Moves this program to another environment, where it plays with that environment's engine and settings. Its files stay where they are on your Mac."))
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(L("Files")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                    if let folder = state.programFolder(for: item) {
                        Button(L("Show the game's folder")) { NSWorkspace.shared.open(folder) }.controlSize(.small)
                            .help(L("Opens the game's own folder in the Finder, where mods and config files go."))
                    }
                    Button(L("Show the Windows drive")) { NSWorkspace.shared.open(bottle.driveC) }.controlSize(.small)
                    if item.installed {
                        Button(item.installedOnMac ? L("Uninstall the Windows version…") : L("Uninstall…"), role: .destructive) {
                            state.askUninstall(item)
                        }
                            .controlSize(.small)
                            .disabled(state.uninstallWaitsFor(item) != nil)
                            .help(state.uninstallWaitsFor(item).map { String(format: L("Available once “%@” has finished."), $0) }
                                  ?? L("Steam and the Epic tools do their own uninstalling, so their libraries stay right."))
                    }
                    if state.hasMacApp(libraryID: item.id) {
                        Button(L("Update the Mac app")) { state.makeMacApp(for: item) }.controlSize(.small)
                        Button(L("Remove the Mac app")) { state.removeMacApp(libraryID: item.id) }.controlSize(.small)
                            .help(L("Moves this game's Mac shortcut to the Trash."))
                    } else if PlayLink.target(for: item) != nil {
                        Button(L("Make a Mac app…")) { state.makeMacApp(for: item) }.controlSize(.small)
                            .help(L("Creates a Mac app with this game's icon in your shortcut folder. Open it from the Dock, Spotlight or Launchpad to start the game without opening Peat first."))
                    }
                }
                if item.installed {
                    GameSettingRow(title: L("Saves")) {
                        Button(L("Back Up Local Saves…")) { state.copyGameSaves(for: item, in: bottle) }
                            .controlSize(.small)
                            .disabled(state.busy || running != nil)
                            .help(L("Choose the game's local save folder and make a separate copy. Quit the game first."))
                    }
                }
                if let log = state.lastLaunchLog(for: item) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(L("Log")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        Button(L("Show the last launch log")) { NSWorkspace.shared.open(log) }.controlSize(.small)
                            .help(log.lastPathComponent)
                    }
                }
                if let applicableRecipe, item.installed, recipeApplied {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(L("Recipe")).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                        Button(L10n.format("Reapply the %@ recipe", applicableRecipe.title)) {
                            state.applyRecipe(applicableRecipe.id, to: bottle)
                        }
                        .controlSize(.small).disabled(state.busy)
                    }
                }
            }
        }
        .padding(.top, 6)
    }

    /// Whose Steam game this is, by profile name, and why Peat thinks so; the menu sets it.
    /// Shown with more than one account on its Steam, also when Peat has no sign of whose it is
    /// (SteamAccounts.Owners), so the player can say.
    private func steamAccountRow(_ owners: SteamAccounts.Owners) -> some View {
        // The accounts of this game's own Steam: another environment's are no answer here.
        let accounts = state.steamAccountsByBottle[item.bottleName ?? ""] ?? []
        let names = owners.reason == .unknown ? [L("Any account")]
            : owners.accounts.compactMap { state.steamAccountName($0) }.sorted()
        let why: String = switch owners.reason {
        case .chosen: L("set by you")
        case .installed: L("installed it")
        case .added: L("signed in when it was added")
        case .unknown: L("no sign of whose it is")
        }
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(L("Account")).font(.caption).foregroundStyle(.secondary).frame(width: Self.infoLabelWidth, alignment: .leading)
            Menu {
                // A checkmark on the player's own pick.
                let picked = owners.reason == .chosen ? owners.accounts : nil
                ForEach(accounts, id: \.id) { account in
                    Button { state.setSteamOwners([account.id], for: item) } label: {
                        if picked == [account.id] { Label(account.displayName, systemImage: "checkmark") } else { Text(account.displayName) }
                    }
                }
                Button { state.setSteamOwners(Set(accounts.map(\.id)), for: item) } label: {
                    if accounts.count > 1, picked == Set(accounts.map(\.id)) { Label(L("Every account here"), systemImage: "checkmark") } else { Text(L("Every account here")) }
                }
                Divider()
                Button(L("Let Peat guess")) { state.setSteamOwners(nil, for: item) }
            } label: {
                Text(names.joined(separator: ", ")).font(.callout)
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            .help(L("Whose Steam game this is. Peat goes by who installed it and who was signed in when it appeared; pick one to set it."))
            Text(why).font(.caption).foregroundStyle(.secondary)
        }
    }

    private static let pickerWidth: CGFloat = 180
    private static let infoLabelWidth: CGFloat = 88

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: Self.infoLabelWidth, alignment: .leading)
            Text(value).font(.callout).textSelection(.enabled)
        }
    }
}
