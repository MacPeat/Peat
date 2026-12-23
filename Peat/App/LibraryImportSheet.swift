import PeatKit
import SwiftUI
import UniformTypeIdentifiers

/// Both entry points start a new review. A failed clone or a changed estimate
/// can reopen the same folders and selection, without carrying over consent.
struct LibraryImportRequest: Identifiable {
    let id = UUID()
    var source: LibraryImport.Source = .crossOver
    var folder: URL = CrossOverLibrary.defaultHome
    var selectedIDs: Set<String>?
    var issue: LibraryImport.ReviewRequired?
}

struct LibraryImportSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var location: LibraryImportRequest
    @State private var choosing = false
    @State private var review: LibraryImport?
    @State private var error: String?
    @State private var selection = LibraryImport.Selection()

    init(request: LibraryImportRequest) {
        _location = State(initialValue: request)
    }

    var body: some View {
        let folder = location.folder
        let selected = review?.selecting(selection.ids)
        VStack(alignment: .leading, spacing: 13) {
            Text(L("Import Library")).peatHeading(PeatTheme.heading)
            Picker(L("Library source"), selection: Binding(get: { location.source }, set: { newSource in
                guard newSource != location.source else { return }
                choose(newSource.defaultFolder, source: newSource)
            })) {
                ForEach(LibraryImport.Source.allCases, id: \.self) { source in
                    Text(verbatim: source.rawValue).tag(source)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            HStack {
                Label { Text(verbatim: folder.path(percentEncoded: false)).truncationMode(.middle) } icon: {
                    Image(systemName: "folder")
                }
                .font(.callout).lineLimit(1).help(folder.path)
                Spacer()
                Button(L("Choose Folder…")) { choosing = true }
            }
            Divider()
            if let message = location.issue?.errorDescription {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(PeatTheme.warning).font(.callout)
            }
            if let review, let selected {
                LibraryEnvironmentList(library: review, ids: $selection.ids)
                if !review.environments.isEmpty {
                    LibraryImportOptions(library: selected, selection: $selection)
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
                Button(actionTitle(for: selected)) {
                    guard let selected, selection.canImport(selected), !state.busy else { return }
                    dismiss()
                    state.importLibrary(selected, selection: selection)
                }
                .keyboardShortcut(.defaultAction).peatProminentButton()
                .disabled(state.busy || selected.map(selection.canImport) != true)
            }
        }
        .padding(22).frame(width: 600)
        .presentationBackground(PeatTheme.ground)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { choose(url, source: location.source) }
        }
        .task(id: location.id) { await scan(location) }
    }

    private func choose(_ url: URL, source: LibraryImport.Source) {
        review = nil
        error = nil
        selection = LibraryImport.Selection()
        location = LibraryImportRequest(source: source, folder: url)
    }

    private func scan(_ request: LibraryImportRequest) async {
        let paths = state.paths
        let worker = Task.detached {
            try LibraryImport(source: request.source, home: request.folder, destination: paths, forceFullCopy: request.issue != nil)
        }
        do {
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, request.id == location.id else { return }
            selection = LibraryImport.Selection(result)
            if let ids = request.selectedIDs { selection.ids.formIntersection(ids) }
            review = result
        } catch {
            if !Task.isCancelled, request.id == location.id { self.error = AppState.message(for: error) }
        }
    }

    private func actionTitle(for selected: LibraryImport?) -> String {
        guard let selected, !selected.environments.isEmpty else { return L("Import") }
        let one = selected.environments.count == 1
        if selection.mode == .link { return one ? L("Create Live Link") : L("Create Live Links") }
        if selected.copyIssue != nil { return L("Copy") }
        if let bytes = selected.fullCopyBytes {
            return String(format: L("Copy %@"), ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        }
        return one ? L("Create APFS Copy") : L("Create APFS Copies")
    }
}

private struct LibraryEnvironmentList: View {
    let library: LibraryImport
    @Binding var ids: Set<String>

    private var height: CGFloat {
        let rows = library.environments.count * 46 + library.alreadyImported.count * 24 + library.unavailable.count * 32
        return min(CGFloat(rows), 140)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Windows environments")).font(.headline)
                Spacer()
                Text(String(format: L("%d selected"), ids.count)).font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(library.environments) { item in
                        LibraryEnvironmentRow(item: item, selected: Binding(
                            get: { ids.contains(item.id) },
                            set: { if $0 { ids.insert(item.id) } else { ids.remove(item.id) } }
                        ))
                    }
                    ForEach(library.alreadyImported, id: \.self) { name in
                        Label(String(format: L("Already imported · %@"), name), systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                    ForEach(library.unavailable, id: \.self) { name in
                        Label {
                            Text(verbatim: "\(name) · \(library.reasons[name] ?? "")")
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: { Image(systemName: "exclamationmark.triangle") }
                        .foregroundStyle(PeatTheme.warning).font(.callout)
                    }
                }
            }
            .frame(height: height)
        }
    }
}

private struct LibraryEnvironmentRow: View {
    let item: LibraryImport.Environment
    @Binding var selected: Bool

    var body: some View {
        let version = item.windows == .win81 ? "Windows 8.1" : item.windows.rawValue.replacingOccurrences(of: "win", with: "Windows ")
        let summary = ([version] + item.launchers).joined(separator: " · ")
        let name = item.id == item.name ? item.name : "\(item.id) → \(item.name)"
        let engine = item.originalEngineID == item.engine.id ? item.engine.displayName : "\(item.originalEngineID) → \(item.engine.displayName)"
        Toggle(isOn: $selected) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).fontWeight(.medium).lineLimit(1).help(name)
                    Text(verbatim: summary).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(summary)
                }
                Spacer()
                Text(verbatim: engine).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing).lineLimit(2).frame(maxWidth: 235, alignment: .trailing).help(engine)
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, 4)
    }
}

private struct LibraryImportOptions: View {
    let library: LibraryImport
    @Binding var selection: LibraryImport.Selection

    var body: some View {
        let app = library.source.rawValue
        let link = selection.mode == .link
        VStack(alignment: .leading, spacing: 10) {
            let downloads = library.downloads.map(\.displayName) + library.rendererDownloads.map(\.displayName)
            if !downloads.isEmpty {
                let locale = Locale(identifier: L10n.currentLanguage.rawValue)
                let summary = String(format: L("Peat will download %@ from its catalog."), downloads.formatted(.list(type: .and).locale(locale)))
                Text(summary).foregroundStyle(.secondary).lineLimit(2).help(summary)
            }
            Divider()
            Picker(L("Import as"), selection: $selection.mode) {
                Text(L("Copy (default)")).tag(LibraryImport.Mode.copy)
                Text(L("Live Link")).tag(LibraryImport.Mode.link)
            }
            .pickerStyle(.radioGroup).horizontalRadioGroupLayout()
            if link {
                VStack(alignment: .leading, spacing: 7) {
                    Label(L("Changes affect both apps"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(PeatTheme.warning).fontWeight(.semibold)
                    Text(String(format: L("Peat and %@ share the Windows drive and registry. Game updates, uninstalls, saves and sign-ins affect both apps. Using a different Wine build in Peat can rewrite shared system files. Keep the original folder and use one app at a time."), app))
                    Toggle(String(format: L("I understand that changes in Peat can affect %@."), app),
                           isOn: $selection.acknowledgedLink).toggleStyle(.checkbox)
                        .disabled(selection.ids.isEmpty)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .background(PeatTheme.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            } else {
                CopyDetails(library: library)
            }
            Text(String(format: L("Quit %@ and its Windows programs before importing."), app)).foregroundStyle(.secondary)
            Toggle(L("I trust this library and want to include its saved Windows sign-ins."), isOn: $selection.trusted)
                .toggleStyle(.checkbox).disabled(selection.ids.isEmpty)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CopyDetails: View {
    let library: LibraryImport

    var body: some View {
        let shared = Set(library.environments.flatMap(\.sharedFolders)).sorted().joined(separator: ", ")
        VStack(alignment: .leading, spacing: 5) {
            if let issue = library.copyIssue {
                Label(issue, systemImage: "exclamationmark.triangle.fill").foregroundStyle(PeatTheme.warning)
            } else if let bytes = library.fullCopyBytes {
                Text(String(format: L("Peat needs about %@ for a full copy. Mac folders and external game libraries stay shared."),
                            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))
            } else {
                Text(L("An APFS copy shares disk space until files change. Each Windows environment is independent. Mac folders and external game libraries stay shared."))
            }
            if !shared.isEmpty {
                Text(String(format: L("Shared folders and drives · %@"), shared))
                    .foregroundStyle(.secondary).lineLimit(2).help(shared)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11).peatPanel()
    }
}
