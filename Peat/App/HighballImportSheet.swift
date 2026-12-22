import PeatKit
import SwiftUI
import UniformTypeIdentifiers

struct HighballImportSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var home = HighballLibrary.defaultHome
    @State private var choosing = false
    @State private var review: HighballLibrary?
    @State private var error: String?
    @State private var mode = HighballLibrary.Mode.copy
    @State private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Import Highball Library")).peatHeading(PeatTheme.heading)
            HStack {
                Label { Text(verbatim: home.path(percentEncoded: false)).truncationMode(.middle) } icon: {
                    Image(systemName: "folder")
                }
                .lineLimit(1).help(home.path)
                Spacer()
                Button(L("Choose Folder…")) { choosing = true }
            }
            Divider()
            if let review {
                HighballReview(library: review)
                if !review.environments.isEmpty {
                    HighballImportOptions(canClone: review.environments.allSatisfy(\.canClone),
                                          mode: $mode, confirmed: $confirmed)
                }
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView(L("Looking for Windows environments…")).controlSize(.small)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .link ? L("Create Live Links") : L("Create APFS Copy")) {
                    guard let review, confirmed, !state.busy else { return }
                    dismiss()
                    state.importHighball(review, mode: mode)
                }
                .keyboardShortcut(.defaultAction).peatProminentButton()
                .disabled(state.busy || !confirmed || review?.environments.isEmpty != false)
            }
        }
        .padding(24).frame(width: 580)
        .presentationBackground(PeatTheme.ground)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { home = folder }
        }
        .task(id: home) {
            review = nil
            error = nil
            mode = .copy
            confirmed = false
            let folder = home, paths = state.paths
            guard FileManager.default.fileExists(atPath: folder.appending(path: "bottles").path) else {
                error = L("Choose the Highball data folder that contains the bottles folder.")
                return
            }
            do {
                let found = try await Task.detached { try HighballLibrary(home: folder, destination: paths) }.value
                if !Task.isCancelled {
                    if !found.environments.allSatisfy(\.canClone) { mode = .link }
                    review = found
                }
            } catch {
                if !Task.isCancelled { self.error = String(describing: error) }
            }
        }
    }
}

private struct HighballReview: View {
    let library: HighballLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !library.environments.isEmpty {
                Text(L("Windows environments")).font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(library.environments) { item in
                            HStack {
                                Text(verbatim: item.name).fontWeight(.medium).lineLimit(1).help(item.name)
                                Spacer()
                                let engine = item.originalEngineID == item.engine.id
                                    ? item.engine.id : "\(item.originalEngineID) → \(item.engine.id)"
                                Text(verbatim: engine).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    .lineLimit(2).multilineTextAlignment(.trailing).help(engine)
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(library.environments.count) * 34, 120))
                if !library.downloads.isEmpty {
                    Text(String(format: L("Peat will download %@ from its catalog."),
                                library.downloads.map(\.displayName).formatted(.list(type: .and))))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if !library.alreadyImported.isEmpty {
                Text(String(format: L("Already imported · %@"), library.alreadyImported.formatted()))
                    .foregroundStyle(.secondary).lineLimit(2).help(library.alreadyImported.formatted())
            }
            if !library.unavailable.isEmpty {
                Text(String(format: L("Unavailable or incompatible · %@"), library.unavailable.formatted()))
                    .foregroundStyle(.orange).lineLimit(2).help(library.unavailable.formatted())
            }
        }
    }
}

private struct HighballImportOptions: View {
    let canClone: Bool
    @Binding var mode: HighballLibrary.Mode
    @Binding var confirmed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(L("Import as"), selection: $mode) {
                Text(L("APFS Copy")).tag(HighballLibrary.Mode.copy).disabled(!canClone)
                Text(L("Live Link")).tag(HighballLibrary.Mode.link)
            }
            .pickerStyle(.radioGroup).horizontalRadioGroupLayout()
            .onChange(of: mode) { confirmed = false }

            if mode == .link {
                Text(L("Both apps use the same Windows files. Updates, uninstalls and sign-ins affect both. Keep Highball’s folder and use one app at a time."))
            } else {
                Text(L("An APFS copy shares disk space until files change. Each Windows environment is independent. Mac folders and external game libraries stay shared."))
            }
            if !canClone {
                Text(L("An APFS copy needs both libraries on the same local APFS volume and a local Windows drive."))
                    .foregroundStyle(.secondary)
            }
            Label {
                Text(L("Games, installed launchers and their saved Windows sign-ins come with each environment. Quit Highball and its Windows programs first. Peat’s own Epic and GOG connections stay separate."))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Toggle(L("I trust this library and want to include its saved Windows sign-ins."), isOn: $confirmed)
                .toggleStyle(.checkbox)
        }
        .font(.callout)
    }
}
