import SwiftUI
import UniformTypeIdentifiers
import PeatKit

/// The two sources deliberately have separate rows, even when their IDs match.
struct RecipesPane: View {
    @Environment(AppState.self) private var state
    @State private var builtIns: [RecipeDocument] = []
    @State private var entries: [LocalRecipeStore.Entry] = []
    @State private var query = ""
    @State private var choosing = false
    @State private var review: RecipeReview?
    @State private var removing: LocalRecipeStore.Entry?
    @State private var problem: String?

    private var store: LocalRecipeStore { LocalRecipeStore(paths: state.paths) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                TextField(L("Search recipes"), text: $query)
                    .textFieldStyle(.roundedBorder)
                Button(L("Import Recipe…"), systemImage: "square.and.arrow.down") { choosing = true }
            }
            Text(L("Import a JSON file to review and save a local recipe. Apply it separately to an environment."))
                .font(.callout).foregroundStyle(.secondary)
            library
        }
        .padding(20)
        .task { await reload() }
        .onChange(of: state.pendingImport, initial: true) {
            guard state.pendingImport == .recipe else { return }
            state.pendingImport = nil
            choosing = true
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            Task {
                do {
                    let file = try result.get()
                    let access = file.startAccessingSecurityScopedResource()
                    defer { if access { file.stopAccessingSecurityScopedResource() } }
                    let document = try await Self.read(file)
                    review = RecipeReview(document, .save(try store.action(for: document)))
                } catch { problem = String(describing: error) }
            }
        }
        .sheet(item: $review) { request in
            RecipeReviewSheet(request: request,
                              existing: entries.first { $0.id == request.document.id }?.document,
                              builtIn: try? BundledData.shared.document(request.document.id)) { bottle in
                review = nil
                commit(request, to: bottle)
            }
        }
        .confirmationDialog(L("Remove local recipe?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { entry in
            Button(L("Remove Local Copy"), role: .destructive) {
                do {
                    try store.remove(entry.id)
                    entries.removeAll { $0.id == entry.id }
                } catch { problem = String(describing: error) }
            }
        } message: { entry in
            Text(L10n.format("Removing %@ deletes its local file. Applied changes stay in their environments. You can still apply the built-in version if available.", entry.id))
        }
        .alert(L("Recipe error"), isPresented: Binding(
            get: { problem != nil }, set: { if !$0 { problem = nil } }
        )) { Button(L("OK")) { problem = nil } } message: { Text(verbatim: problem ?? "") }
    }

    private func matches(_ id: String, _ title: String?) -> Bool {
        query.isEmpty || id.localizedCaseInsensitiveContains(query) || title?.localizedCaseInsensitiveContains(query) == true
    }

    private var library: some View {
        let local = entries.filter { matches($0.id, $0.document?.recipe.title) }
        let bundled = builtIns.filter { matches($0.id, $0.recipe.title) }
        return List {
            if !local.isEmpty {
                Section(L("Local recipes")) {
                    ForEach(local) { entry in
                        if let document = entry.document {
                            row(document, local: true, entry: entry)
                        } else {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(verbatim: entry.id)
                                    Text(verbatim: entry.issue ?? "").foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                Spacer()
                                Button(L("Remove…"), role: .destructive) { removing = entry }
                            }
                        }
                    }
                }
            }
            if !bundled.isEmpty {
                Section(L("Built-in recipes")) {
                    ForEach(bundled) { row($0, local: false) }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .peatPanel()
        .overlay {
            if local.isEmpty && bundled.isEmpty && !query.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ document: RecipeDocument, local: Bool, entry: LocalRecipeStore.Entry? = nil) -> some View {
        let applied = state.bottles.filter { $0.settings.usesLocalRecipe(document.id) }
        let isOverride = local && AppState.recipe(document.id) != nil
        return HStack(spacing: 12) {
            Image(systemName: document.recipe.kind.icon)
                .font(.title3).foregroundStyle(.secondary).frame(width: 26)
                .accessibilityLabel(document.recipe.kind.displayName)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: document.recipe.title).font(.body.weight(.medium)).lineLimit(1)
                Text(verbatim: document.id).foregroundStyle(.secondary).font(.caption.monospaced())
                if isOverride { Text(L("Local override")).font(.caption.weight(.medium)).foregroundStyle(PeatTheme.accent) }
                if local {
                    ForEach(applied, id: \.name) { bottle in
                        let same = bottle.settings.localRecipeRevisions?[document.id] == document.revision
                        Text(same ? L10n.format("Applied in %@", bottle.name) : L10n.format("Earlier version in %@", bottle.name))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button(!local && !applied.isEmpty ? L("Restore Built-In…") : L("Review…")) {
                review = RecipeReview(document, local ? .applyLocal : .applyBuiltIn)
            }
            Menu {
                Button(L("Export Recipe…")) { export(document) }
                if let entry {
                    if let original = builtIns.first(where: { $0.id == entry.id }) {
                        Button(L("Review Built-In…")) { review = RecipeReview(original, .applyBuiltIn) }
                    }
                    Divider()
                    Button(L("Remove Local Copy…"), role: .destructive) { removing = entry }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(PeatTheme.accent).fixedSize()
            .accessibilityLabel(L("Recipe actions"))
        }
        .padding(.vertical, 5)
    }

    @concurrent private static func read(_ file: URL) async throws -> RecipeDocument {
        try LocalRecipeStore.read(file)
    }

    @concurrent private static func loadBuiltIns() async throws -> [RecipeDocument] {
        let data = try BundledData.shared
        return try data.recipes.keys.map { try data.document($0) }
            .sorted { $0.recipe.title.localizedStandardCompare($1.recipe.title) == .orderedAscending }
    }

    @concurrent private static func loadEntries(_ store: LocalRecipeStore) async throws -> [LocalRecipeStore.Entry] {
        try store.entries()
    }

    private func reload() async {
        do {
            if builtIns.isEmpty { builtIns = try await Self.loadBuiltIns() }
            entries = try await Self.loadEntries(store)
        } catch { problem = String(describing: error) }
    }

    private func commit(_ review: RecipeReview, to bottle: Bottle?) {
        switch review.action {
        case .save(let action):
            do {
                try store.save(review.document, confirming: action)
                query = ""
                Task { await reload() }
            } catch { problem = String(describing: error) }
        case .applyLocal:
            if let bottle { state.applyLocalRecipe(review.document, to: bottle) }
        case .applyBuiltIn:
            if let bottle { state.applyRecipe(review.document.id, to: bottle) }
        }
    }

    private func export(_ document: RecipeDocument) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = document.id + ".json"
        panel.begin { response in
            guard response == .OK, let file = panel.url else { return }
            do { try document.source.write(to: file, options: .atomic) }
            catch { problem = String(describing: error) }
        }
    }
}

private extension Recipe.Kind {
    var icon: String {
        switch self {
        case .game: "gamecontroller"
        case .launcher: "square.grid.2x2"
        case .tweak: "wrench.and.screwdriver"
        }
    }

    var displayName: String {
        switch self {
        case .game: L("Game")
        case .launcher: L("Launcher")
        case .tweak: L("Tweak")
        }
    }
}

private struct RecipeReview: Identifiable {
    enum Action { case save(LocalRecipeStore.Action), applyLocal, applyBuiltIn }
    let id = UUID()
    let document: RecipeDocument
    let action: Action

    init(_ document: RecipeDocument, _ action: Action) {
        self.document = document
        self.action = action
    }

    var saving: Bool {
        if case .save = action { return true }
        return false
    }

    var builtIn: Bool {
        if case .applyBuiltIn = action { return true }
        return false
    }

    var button: String {
        switch action {
        case .save(.add): L("Save Local Recipe")
        case .save(.overrideBuiltIn): L("Save Local Override")
        case .save(.replaceLocal): L("Replace Local Copy")
        case .applyLocal: L("Apply Local Recipe")
        case .applyBuiltIn: L("Apply Built-In")
        }
    }
}

private struct RecipeReviewSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let request: RecipeReview
    let existing: RecipeDocument?
    let builtIn: RecipeDocument?
    let commit: (Bottle?) -> Void

    @State private var bottleName = ""
    @State private var trusted = false

    private var bottle: Bottle? { state.bottles.first { $0.name == bottleName } }
    private var recipe: Recipe { request.document.recipe.routed(onEngine: bottle?.settings.engineID) }
    private var engine: InstalledEngine? {
        guard let bottle else { return nil }
        return state.engines.first { $0.id == bottle.settings.engineID }?.selecting(bottle.rendererPackages)
    }

    private func engineName(_ bottle: Bottle) -> String {
        let id = bottle.settings.engineID
        return state.engines.first { $0.id == id }?.manifest.engineLabel.short
            ?? (try? BundledData.shared.engineLabels[id]?.short) ?? id
    }

    private var unavailable: String? {
        guard !request.saving else { return nil }
        if let blocked = recipe.blocked { return blocked.reason }
        if state.bottles.isEmpty { return L("Create an environment before applying a recipe.") }
        guard let bottle else { return nil }
        guard let engine else {
            return L10n.format("The engine %@ is not installed.", engineName(bottle))
        }
        if let wanted = recipe.engineToOffer(current: engine.manifest, known: AppState.bundledManifests) {
            return L10n.format("Choose an environment with %@ or a compatible revision.", wanted.engineLabel.short)
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: recipe.kind.icon).font(.title).foregroundStyle(PeatTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: recipe.title).peatHeading(PeatTheme.heading).lineLimit(2)
                    Text(verbatim: "\(recipe.kind.displayName) · \(recipe.id)").foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Text(request.saving ? L("Import Recipe") : request.builtIn ? L("Built-in recipe") : L("Local recipe"))
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            if request.saving {
                if let builtIn {
                    Text(L10n.format("This ID matches “%@”. The built-in version stays available. Saving a local override changes no environments.", builtIn.recipe.title))
                }
                if case .save(.replaceLocal) = request.action {
                    Text(L("This replaces the saved local file. Environments keep their current settings until you apply the new version."))
                }
            } else {
                Picker(L("Environment"), selection: $bottleName) {
                    Text(L("Choose an environment…")).tag("")
                    ForEach(state.bottles, id: \.name) { bottle in
                        Text(verbatim: "\(bottle.name) · \(engineName(bottle))").tag(bottle.name)
                    }
                }
                .onChange(of: bottleName) { trusted = false }
                if let unavailable {
                    Label(unavailable, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else if request.builtIn, bottle?.settings.usesLocalRecipe(recipe.id) == true {
                    Text(L("Applying the built-in version replaces this environment’s local recipe. It cannot undo installers, registry edits or file changes."))
                }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if recipe.kind == .game, builtIn == nil,
                       !state.gameDB.byTitle.values.contains(where: { $0.id == recipe.id }),
                       !state.gameDB.byAppID.values.contains(where: { $0.id == recipe.id }),
                       !state.gameDB.byEpicAppName.values.contains(where: { $0.id == recipe.id }) {
                        Label(L("No game matches this ID. Per-game settings need the ID of an existing compatibility entry."),
                              systemImage: "exclamationmark.triangle")
                    }
                    if let requires = recipe.requires, !requires.isEmpty {
                        let names = requires.map { AppState.recipe($0)?.title ?? $0 }
                        Text(L10n.format("Requires %@", names.joined(separator: ", ")))
                        if requires.contains(where: { AppState.recipe($0)?.kind == .tweak }) {
                            Text(L("Missing built-in tweaks run first. Launchers are listed for reference."))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    RecipeSteps(recipe: recipe, engine: engine)
                    if request.saving, let preview = recipe.route {
                        Divider()
                        Text(L("Preview route")).font(.headline)
                        RecipeSteps(recipe: preview, engine: nil)
                    }
                    Divider()
                    source(request.document, label: L("Recipe JSON"))
                    if !request.builtIn, let builtIn { source(builtIn, label: L("Built-in JSON")) }
                    if request.saving, let existing { source(existing, label: L("Current local JSON")) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
            }
            Divider()
            if !request.builtIn {
                Label(L("Recipes can run installers and change files on your Mac. Only use recipes from sources you trust."),
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Toggle(L("I reviewed this recipe and trust its source."), isOn: $trusted).toggleStyle(.checkbox)
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(request.button) { commit(bottle) }
                    .peatProminentButton()
                    .disabled((!request.builtIn && !trusted) || (!request.saving && (bottle == nil || state.busy || unavailable != nil)))
            }
        }
        .padding(22)
        .frame(width: 650, height: 610)
        .presentationBackground(PeatTheme.ground)
    }

    private func source(_ document: RecipeDocument, label: String) -> some View {
        DisclosureGroup(label) {
            Text(verbatim: String(decoding: document.source, as: UTF8.self))
                .font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Show the resolved plan, including the actual download destination.
/// Raw v1 JSON remains available below.
private struct RecipeSteps: View {
    let recipe: Recipe
    let engine: InstalledEngine?

    private func graphics(_ mode: Renderer) -> String {
        engine?.graphicsName(mode) ?? Renderer.displayName(mode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let engine = recipe.engine { LabeledContent(L("Engine"), value: engine) }
            if let mode = recipe.renderer { LabeledContent(L("Environment renderer"), value: graphics(mode)) }
            if let mode = recipe.gameRenderer { LabeledContent(L("Game renderer"), value: graphics(mode)) }
            Text(L("Steps")).font(.headline)
            ForEach(recipe.steps.enumerated(), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(index + 1)").foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 18, alignment: .trailing)
                    Text(verbatim: description(step)).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func description(_ step: Recipe.Step) -> String {
        switch step {
        case let .installer(url, hash, arguments, label, _, _):
            ([label, url.absoluteString, hash.map { "SHA-256 \($0)" } ?? L("Rolling installer without a pinned checksum")]
                + arguments).joined(separator: "\n")
        case let .registry(key, name, type, data): "\(type) · \(key)\\\(name) = \(data)"
        case let .winetricks(verbs, _): "Winetricks · " + verbs.joined(separator: ", ")
        case let .environment(name, value): "\(name)=\(value)"
        case let .renderer(mode): L("Environment renderer") + " · " + graphics(mode)
        case let .sync(mode): L("Synchronization") + " · " + mode.rawValue
        case let .winver(version): L("Windows version") + " · " + version.rawValue
        case let .file(path, _): L10n.format("Write %@", path)
        case let .copy(from, to, _): "\(from) → \(to)"
        case let .pin(pin): L10n.format("Pin %@", pin.path)
        case let .note(text): text
        case let .dllOverride(value): "WINEDLLOVERRIDES · \(value)"
        case let .frameCap(value): "\(value) FPS"
        case let .dxvkConfig(exe, options): "DXVK · \(exe)\n" + options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        }
    }
}
