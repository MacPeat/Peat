import SwiftUI
import PeatKit
import UniformTypeIdentifiers

struct EngineManifestSettings: View {
    @Environment(AppState.self) private var state
    @State private var showWarning = false
    @State private var importing = false

    var body: some View {
        let imports = state.engineImport
        PreferenceSection(title: L("Custom imports")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle(L("Allow custom engine manifests"), isOn: Binding(
                        get: { imports.isEnabled },
                        set: { enabled in
                            if enabled { showWarning = true }
                            else { state.disableEngineImports() }
                        }
                    ))
                    .toggleStyle(.checkbox).fontWeight(.medium)
                    Spacer()
                    if imports.isEnabled {
                        Button(L("Import Engine Manifest…")) { importing = true }.disabled(state.busy)
                    }
                }
                Text(L("A manifest can contain Wine engines, renderers, or both. Only import native code from developers you trust."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 21)
            }
            .padding(.vertical, 12)
            ForEach(state.rendererPackages.filter(\.isCustom)) { package in
                Divider()
                InstalledCustomRenderer(package: package)
            }
        }
        .onChange(of: state.pendingImport, initial: true) {
            guard state.pendingImport == .engineManifest else { return }
            if imports.isEnabled { openPendingImport() }
            else { showWarning = true }
        }
        .alert(L("Allow custom engine manifests?"), isPresented: $showWarning) {
            Button(L("Cancel"), role: .cancel) { state.pendingImport = nil }.keyboardShortcut(.defaultAction)
            Button(L("Allow Imports"), role: .destructive) {
                imports.enableAfterWarning()
                openPendingImport()
            }
        } message: {
            Text(L("Custom engines and renderers run native code with access to your Mac and files. Peat does not verify the publisher or provide Gatekeeper’s usual downloaded-app check. A matching SHA-256 checksum only confirms that the files match the manifest. Continue only if you trust the source."))
        }
        .sheet(isPresented: $importing) {
            if imports.isEnabled { EngineManifestImportSheet() }
        }
    }

    private func openPendingImport() {
        guard state.pendingImport == .engineManifest else { return }
        state.pendingImport = nil
        importing = true
    }
}

private struct InstalledCustomRenderer: View {
    @Environment(AppState.self) private var state
    let package: RendererPackage

    var body: some View {
        let names = Set((state.engines.map(\.manifest) + AppState.knownManifests)
            .filter { !$0.compatibleRenderers(in: [package]).isEmpty }.map(\.displayName)).sorted()
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: package.displayName).fontWeight(.medium)
                Text(verbatim: "\(package.id) · \(package.manifest.arch)").textSelection(.enabled)
                Text(names.isEmpty ? L("No compatible Wine build found.") : names.formatted(.list(type: .and)))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer()
            Label(L("Installed"), systemImage: "checkmark.circle.fill").foregroundStyle(PeatTheme.success)
        }
        .padding(.vertical, 12)
    }
}

private struct EngineManifestImportSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var text = ""
    @State private var request: URL?
    @State private var review: CustomEngineImport.Review?
    @State private var selected = Set<String>()
    @State private var error: String?
    @State private var trusted = false

    private var url: URL? { CustomEngineImport.manifestURL(from: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L("Import Engine Manifest"), systemImage: "shippingbox").font(.title2.bold())
            if let review {
                EngineManifestReview(review: review, selected: $selected)
                Toggle(L("I trust the selected items and their download sources."), isOn: $trusted)
                    .toggleStyle(.checkbox).disabled(selected.isEmpty)
                    .onChange(of: selected) { trusted = false }
            } else if request != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(L("Loading engine manifest"))
                }
            } else {
                Text(L("Choose a JSON file or paste a direct link. You can review Wine engines, renderers, or both before installing."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(L("Choose File…"), systemImage: "folder") { choosing = true }
                HStack {
                    TextField(L("Manifest URL"), text: $text, prompt: Text(verbatim: "https://example.org/manifest.json"))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: text) { error = nil }
                    Button(L("Review")) { error = nil; request = url }
                        .keyboardShortcut(.defaultAction).disabled(url == nil || state.busy)
                }
            }
            if let error {
                Text(error).foregroundStyle(PeatTheme.error).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if review != nil {
                    Button(L("Back")) {
                        review = nil
                        request = nil
                        selected.removeAll()
                        trusted = false
                    }
                }
                Spacer()
                Button(L("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if let review {
                    Button(L("Install Selected")) {
                        guard trusted, !state.busy, state.engineImport.isEnabled else { return }
                        state.installManifest(review, selecting: selected)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected.isEmpty || !trusted || state.busy)
                }
            }
        }
        .padding(24).frame(width: 580)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            do { error = nil; request = try result.get() }
            catch { self.error = L(AppState.message(for: error)) }
        }
        .fileDialogMessage(L("Choose an engine manifest JSON file."))
        .fileDialogConfirmationLabel(L("Review"))
        .task(id: request) {
            guard let request else { return }
            let access = request.isFileURL && request.startAccessingSecurityScopedResource()
            defer { if access { request.stopAccessingSecurityScopedResource() } }
            do {
                let snapshot = try await state.engineImport.review(from: request, in: EngineManifestInstaller(paths: state.paths))
                selected = snapshot.manifest.items.count == 1 ? snapshot.availableIDs : []
                review = snapshot
            } catch {
                guard !Task.isCancelled else { return }
                self.error = L(AppState.message(for: error))
                self.request = nil
            }
        }
    }
}

private struct EngineManifestReview: View {
    let review: CustomEngineImport.Review
    @Binding var selected: Set<String>

    var body: some View {
        let items = review.manifest.items
        let insecure = review.source.scheme?.lowercased() == "http" || items.contains {
            $0.components.values.contains { $0.url.scheme?.lowercased() == "http" }
        }
        Text(verbatim: manifestOrigin(review.source)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
        if items.count > 1 { Text(L("Choose the items to install.")).font(.headline) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    EngineManifestItem(item: item, document: review.manifest,
                                       unavailable: review.unavailable[item.id], selected: $selected)
                    Divider()
                }
            }
            .padding(.trailing, 10)
        }
        .frame(height: 285)
        if insecure {
            Label(L("An HTTP connection is unencrypted. Verify the source independently."), systemImage: "exclamationmark.triangle")
                .foregroundStyle(PeatTheme.warning)
        }
        Text(L("Installation leaves your games and environments unchanged. Select the new versions in a compatible environment or game."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct EngineManifestItem: View {
    @Environment(AppState.self) private var state
    let item: EngineManifestDocument.Item
    let document: EngineManifestDocument
    private var multiple: Bool { document.engines.count + document.renderers.count > 1 }
    let unavailable: EngineManifestInstaller.Unavailable?
    @Binding var selected: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !multiple {
                Text(verbatim: item.displayName).font(.headline)
            } else {
                Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { on in
                    if on { selected.insert(item.id) } else { selected.remove(item.id) }
                })) {
                    Text(verbatim: item.displayName).font(.headline)
                }
                .toggleStyle(.checkbox).disabled(unavailable != nil)
            }
            VStack(alignment: .leading, spacing: 5) {
                switch item {
                case .engine(let engine):
                    Text(verbatim: "\(L("Wine engine")) · \(engine.arch) · macOS \(engine.minMacOS)+")
                case .renderer(let renderer):
                    Text(verbatim: "\(L("Renderer")) · \(renderer.arch)")
                }
                Text(verbatim: item.id).monospaced().textSelection(.enabled)
                if let unavailable {
                    switch unavailable {
                    case .installed: Text(L("Already installed"))
                    case .reserved: Text(L("This ID is already in use. Give the new build a unique ID."))
                    case .macOS: Text(L("Requires a newer version of macOS."))
                    }
                }
                if multiple {
                    DisclosureGroup(L("Compatibility and sources")) { details.padding(.vertical, 4) }
                } else {
                    details
                }
            }
            .font(.callout).padding(.leading, multiple ? 21 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 5) {
            if case .renderer(let renderer) = item {
                let profiles = document.engines + state.engines.map(\.manifest) + AppState.knownManifests
                Text(L("Compatible Wine builds")).fontWeight(.medium)
                ForEach(renderer.wineSHA256, id: \.self) { hash in
                    let names = Set(profiles.filter {
                        $0.family == .wine && $0.arch == renderer.arch && $0.components["wine"]?.sha256 == hash
                    }.map(\.displayName)).sorted()
                    Text(names.isEmpty ? L("Unknown Wine build") : names.formatted(.list(type: .and)))
                    Text(verbatim: hash).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Text(L("Component sources")).fontWeight(.medium).padding(.top, 3)
            ForEach(item.components.keys.sorted(), id: \.self) { name in
                if let component = item.components[name] {
                    Text(verbatim: "\(name) · \(manifestOrigin(component.url))").textSelection(.enabled)
                    Text(verbatim: component.sha256).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Keep access tokens and other query parameters out of the review sheet.
private func manifestOrigin(_ url: URL) -> String {
    if url.isFileURL { return url.path }
    var components = URLComponents()
    components.scheme = url.scheme
    components.host = url.host
    components.port = url.port
    return components.string ?? url.host ?? ""
}
