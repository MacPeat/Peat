import SwiftUI
import PeatKit
import UniformTypeIdentifiers

struct CustomEngineSettings: View {
    @Environment(AppState.self) private var state
    @State private var showWarning = false
    @State private var choosing = false
    @State private var source: Source?

    private enum Source: Hashable, Identifiable {
        case file(URL)
        case web
        var id: Self { self }
    }

    var body: some View {
        let imports = state.customEngineImport
        PreferenceSection(title: L("Custom engines")) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L("Allow custom engine imports"), isOn: Binding(
                    get: { imports.isEnabled },
                    set: { enabled in
                        if enabled { showWarning = true }
                        else {
                            source = nil
                            state.disableCustomEngineImports()
                        }
                    }
                ))
                .toggleStyle(.checkbox)
                .fontWeight(.medium)
                Text(L("Custom engines run native Mac code. Only import builds from developers you trust."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 21)
                if imports.isEnabled {
                    HStack {
                        Button(L("Install from file…")) { choosing = true }
                        Button(L("Install from URL…")) {
                            source = .web
                        }
                    }
                    .disabled(state.busy)
                    .padding(.leading, 21)
                }
            }
            .padding(.vertical, 12)
        }
        .onChange(of: state.pendingImport, initial: true) {
            guard state.pendingImport == .engineManifest else { return }
            if imports.isEnabled { continueFileImport() }
            else { showWarning = true }
        }
        .alert(L("Allow custom engine imports?"), isPresented: $showWarning) {
            Button(L("Cancel"), role: .cancel) {
                state.pendingImport = nil
            }.keyboardShortcut(.defaultAction)
            Button(L("Allow Imports"), role: .destructive) {
                imports.enableAfterWarning()
                continueFileImport()
            }
        } message: {
            Text(L("A custom engine runs native code with access to your Mac and files. Peat does not verify its publisher or provide Gatekeeper’s usual downloaded-app check. A matching SHA-256 checksum only confirms that the files match the manifest. Continue only if you trust the source."))
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            guard imports.isEnabled, !state.busy else { return }
            do { source = .file(try result.get()) }
            catch { state.fail(error) }
        }
        .fileDialogMessage(L("Choose an engine manifest JSON file."))
        .fileDialogConfirmationLabel(L("Review"))
        .sheet(item: $source) { selected in
            if imports.isEnabled {
                switch selected {
                case .file(let url): CustomEngineReview(file: url)
                case .web: CustomEngineReview(file: nil)
                }
            }
        }
    }

    /// Enabling the preference on its own should not summon a file dialog.
    private func continueFileImport() {
        guard state.pendingImport == .engineManifest else { return }
        state.pendingImport = nil
        choosing = true
    }
}

private struct CustomEngineReview: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let file: URL?
    @State private var text = ""
    @State private var request: URL?
    @State private var review: CustomEngineImport.Review?
    @State private var error: String?
    @State private var trusted = false

    private var url: URL? { file ?? CustomEngineImport.manifestURL(from: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L("Install custom engine"), systemImage: "shippingbox")
                .font(.title2.bold())
            if let review {
                details(review)
                Toggle(L("I trust this engine and its download sources."), isOn: $trusted)
                    .toggleStyle(.checkbox)
            } else if request != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(L("Loading engine manifest"))
                }
            } else if file == nil {
                TextField(L("Manifest URL"), text: $text, prompt: Text(verbatim: "https://example.org/engine.json"))
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: text) { error = nil }
                Text(L("Paste a direct link to the engine manifest JSON. Peat will show the components before installation."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let error {
                Text(error).foregroundStyle(PeatTheme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button(L("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if let review {
                    Button(L("Install")) {
                        guard trusted, state.customEngineImport.isEnabled, !state.busy else { return }
                        state.installCustomEngine(review)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!trusted || state.busy)
                } else if request == nil {
                    Button(file == nil ? L("Review") : L("Retry")) {
                        error = nil
                        request = url
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(url == nil || state.busy)
                }
            }
        }
        .padding(24)
        .frame(width: 540)
        .onAppear { request = file }
        .task(id: request) {
            guard let request else { return }
            let access = request.isFileURL && request.startAccessingSecurityScopedResource()
            defer { if access { request.stopAccessingSecurityScopedResource() } }
            do {
                review = try await state.customEngineImport.review(from: request, reservedIDs: state.reservedEngineIDs())
            } catch {
                guard !Task.isCancelled else { return }
                self.error = L(AppState.message(for: error))
                self.request = nil
            }
        }
    }

    private func details(_ review: CustomEngineImport.Review) -> some View {
        let manifest = review.manifest
        let sources = Set(manifest.components.values.map { Self.origin($0.url) }).sorted()
        let insecure = ([review.source] + manifest.components.values.map(\.url)).contains { $0.scheme?.lowercased() == "http" }
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: manifest.displayName).font(.headline).lineLimit(2)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(L("Engine ID")).foregroundStyle(.secondary)
                    Text(verbatim: manifest.id).monospaced().lineLimit(2)
                }
                GridRow {
                    Text(L("Requires")).foregroundStyle(.secondary)
                    Text(verbatim: "\(manifest.arch) · macOS \(manifest.minMacOS)+")
                }
                GridRow {
                    Text(L("Manifest")).foregroundStyle(.secondary)
                    Text(verbatim: Self.origin(review.source)).lineLimit(3).truncationMode(.middle)
                }
            }
            .textSelection(.enabled)
            Text(L("Component sources")).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sources, id: \.self) { Text(verbatim: $0).textSelection(.enabled) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(CGFloat(sources.count) * 28 + 12, 118))
            if insecure {
                Label(L("An HTTP connection is unencrypted. Verify the source independently."), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(PeatTheme.warning)
            }
            Text(L("This engine can access your files. Peat does not verify its publisher. After installation, select it in an environment’s settings."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }

    // Keep access tokens and other query parameters out of the review sheet.
    private static func origin(_ url: URL) -> String {
        if url.isFileURL { return url.path }
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.port = url.port
        return components.string ?? url.host ?? ""
    }
}
