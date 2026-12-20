import Foundation

/// User files live outside both resource bundles. A stored file never participates
/// in automatic recipe lookup. Even a previously saved recipe is validated on read.
public struct LocalRecipeStore: Sendable {
    public struct Entry: Identifiable, Sendable {
        public let id: String
        public let document: RecipeDocument?
        public let issue: String?
    }

    public enum Action: Sendable { case add, overrideBuiltIn, replaceLocal }

    public let paths: PeatPaths

    public init(paths: PeatPaths = PeatPaths()) { self.paths = paths }

    public static func read(_ file: URL) throws -> RecipeDocument {
        guard file.isFileURL, file.pathExtension.lowercased() == "json",
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw PeatError.invalid("Select a regular .json recipe file.")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: RecipeDocument.byteLimit + 1) ?? Data()
        return try BundledData.shared.importRecipe(data)
    }

    public func entries() throws -> [Entry] {
        guard try hasDirectory() else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: paths.recipes, includingPropertiesForKeys: nil)
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map { file in
            let id = file.deletingPathExtension().lastPathComponent
            do {
                return Entry(id: id, document: try document(id), issue: nil)
            } catch {
                return Entry(id: id, document: nil, issue: String(describing: error))
            }
        }
    }

    public func document(_ id: String) throws -> RecipeDocument {
        let file = try url(id)
        let document = try Self.read(file)
        guard document.id == id else { throw PeatError.invalid("Recipe ID does not match \(file.lastPathComponent).") }
        return document
    }

    public func action(for document: RecipeDocument) throws -> Action {
        let file = try url(document.id)
        if FileManager.default.fileExists(atPath: file.path) { return .replaceLocal }
        return try BundledData.shared.recipes[document.id] == nil ? .add : .overrideBuiltIn
    }

    /// Save the exact snapshot the user saw, even if the input file changed while
    /// the review was open. A newly appeared local copy needs a fresh review.
    public func save(_ document: RecipeDocument, confirming action: Action) throws {
        guard try self.action(for: document) == action else {
            throw PeatError.invalid("Recipes changed during review. Import the file again.")
        }
        if try !hasDirectory() {
            try FileManager.default.createDirectory(at: paths.recipes, withIntermediateDirectories: true)
        }
        try document.source.write(to: url(document.id), options: action == .replaceLocal ? .atomic : .withoutOverwriting)
    }

    /// Deleting a source file does not run an installer or edit any environment.
    public func remove(_ id: String) throws {
        let file = try url(id)
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw PeatError.invalid("Expected a regular recipe file.")
        }
        try FileManager.default.removeItem(at: file)
    }

    private func hasDirectory() throws -> Bool {
        let folder = paths.recipes
        let fm = FileManager.default
        if !fm.fileExists(atPath: folder.path), (try? fm.destinationOfSymbolicLink(atPath: folder.path)) == nil { return false }
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else {
            throw PeatError.invalid("The local recipes folder must be a directory inside the Peat home.")
        }
        return true
    }

    private func url(_ id: String) throws -> URL {
        guard RecipeDocument.validID(id) else { throw PeatError.invalid("Invalid recipe id.") }
        let file = paths.recipes.appending(component: id + ".json", directoryHint: .notDirectory)
        if try hasDirectory(), (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil {
            throw PeatError.invalid("Local recipes cannot be symbolic links.")
        }
        return file
    }
}
