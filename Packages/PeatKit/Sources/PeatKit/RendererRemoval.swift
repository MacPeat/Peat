import Foundation

extension RendererPackage {
    public var removalWarning: String? {
        if isInstalledOnly {
            return L10n.translate("This version has been retired. Peat can’t download it again after you remove it.")
        }
        if isCustom {
            return L10n.translate("Keep the original manifest and archives to import this custom renderer again.")
        }
        return nil
    }
}

extension RendererPackage {
    /// Resolve the exact releases needed for launch. Settings only needs their IDs.
    public static func inUseIDs(_ packages: [RendererPackage], installed: Set<String>,
                                engines: [InstalledEngine], bottles: [Bottle],
                                preferences: [String: RendererPreference]) -> Set<String> {
        // A pin survives a missing engine, an offline game or a different active mode.
        // A legacy title-wide choice remains in effect only in copies that
        // haven't yet acquired their own settings.
        var used = Set(preferences.compactMap { itemID, preference -> String? in
            let key = GameGraphics.key(for: itemID)
            guard bottles.isEmpty || bottles.contains(where: { $0.settings.gameGraphics[key] == nil }) else { return nil }
            return preference.version?.packageID
        })
        for bottle in bottles {
            let settings = bottle.settings
            used.formUnion(settings.rendererPackages.values)
            used.formUnion(settings.gamePackageIDs)
            let pins = bottle.rendererPackages
            if settings.engineVersionPinned {
                used.formUnion((settings.resolvedRendererPackages ?? [:]).values)
            }
            let manifest = engines.first { $0.id == settings.engineID }?.manifest
                ?? (try? BundledData.shared.engines.first { $0.id == settings.engineID })
            guard let manifest, manifest.family == .wine else { continue }
            let resolver = manifest.resolver(packages: packages)

            func selectedID(_ mode: Renderer, pins: [String: String]) -> String? {
                resolver.select(mode, pin: pins[mode.rawValue], installed: installed.contains)?.id
            }

            func record(_ mode: Renderer, pins: [String: String]) {
                guard let id = selectedID(mode, pins: pins) else { return }
                used.insert(id)
                // Match Renderer.environment: D3DMetal also uses DXMT for 32-bit
                // programs, and Metal backends can take D3D9 from the DXVK package.
                if mode == .d3dmetal, let dxmt = selectedID(.dxmt, pins: pins) {
                    used.insert(dxmt)
                }
                if manifest.direct3D9 != "wined3d", [.dxmt, .d3dmetal, .mullion].contains(mode),
                   let dxvk = selectedID(.dxvk, pins: pins) {
                    used.insert(dxvk)
                }
            }

            var modes = Set(settings.gameRenderers.values)
            modes.formUnion(settings.pins.compactMap(\.renderer))
            // An unavailable environment default falls back at launch. A
            // missing exact release still reserves its pin above.
            if settings.renderer != .wined3d, selectedID(settings.renderer, pins: pins) == nil {
                if let fallback = manifest.adapter.fallbackOrder.first(where: { selectedID($0, pins: pins) != nil }) {
                    modes.insert(fallback)
                }
            } else {
                modes.insert(settings.renderer)
            }
            for mode in modes { record(mode, pins: pins) }
            for graphics in settings.gameGraphics.values {
                if let mode = graphics.mode {
                    record(mode, pins: bottle.applying(graphics).rendererPackages)
                }
            }
            // Library choices follow the game across environments. Recommended
            // explicitly clears an environment pin for this one launch.
            for (itemID, preference) in preferences where settings.gameGraphics[GameGraphics.key(for: itemID)] == nil {
                record(preference.mode, pins: bottle.applying(preference).rendererPackages)
            }
        }
        return used.intersection(installed)
    }
}

extension RendererStore {
    /// Resolve the ID against the local store. Never interpret caller input as a path.
    /// Recheck the files after confirmation, including pins changed by another client.
    public func remove(_ id: String) throws {
        let packages = try availablePackages()
        guard let package = packages.first(where: { $0.id == id }), installed(package) else {
            throw PeatError.missing("installed renderer \(id)")
        }
        let root = directory(package)
        guard Self.isDirectory(paths.renderers), Self.isDirectory(root),
              !package.isCustom || Self.isDirectory(imports) else {
            throw PeatError.invalid("Expected a renderer directory inside the Peat home.")
        }
        let bottles = try rendererEnvironments()
        let preferences = try LibraryStore(paths: paths).checkedRendererPreferences()
        let engines = try EngineStore(paths: paths).installedEngines(repair: false)
        let used = RendererPackage.inUseIDs(packages, installed: Set(packages.filter(installed).map(\.id)),
                                             engines: engines, bottles: bottles, preferences: preferences)
        if used.contains(id) {
            throw PeatError.failed(L10n.format("An environment or game uses %@. Choose another renderer or version first.", package.displayName))
        }

        // A running program can still have the previous version on its DLL
        // search path after a preference change. Leave that version in place.
        let processes = ProcessTable.matchingProcesses(in: bottles.map(\.url)) { _ in true }
        let prefix = root.path + "/"
        for process in processes.values.joined() {
            if process.environment["WINEDLLPATH_PREPEND"]?.split(separator: ":").contains(where: { $0.hasPrefix(prefix) }) == true {
                throw PeatError.failed(L10n.format("Close the Windows programs using %@ before removing it.", package.displayName))
            }
        }

        if package.isStandard {
            // Don't immediately suggest reinstalling a deliberately removed version.
            try Data().write(to: removalMarker(package), options: .atomic)
        }
        if let failure = Purge.tree(at: root).first {
            throw PeatError.failed(failure.description)
        }
    }

    private func rendererEnvironments() throws -> [Bottle] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.bottles.path) else { return [] }
        return try BottleStore.entries(of: paths.bottles).compactMap { url in
            guard fm.fileExists(atPath: url.appending(path: "bottle.json").path)
                    || fm.fileExists(atPath: url.appending(path: "gin.json").path) else { return nil }
            var settings = try Bottle.readSettings(in: url)
            settings.name = url.lastPathComponent
            return Bottle(url: url, settings: settings)
        }
    }

    func removalMarker(_ package: RendererPackage) -> URL {
        paths.renderers.appending(path: ".removed-\(package.id)")
    }

    public func diskBytes(of package: RendererPackage) -> Int64 {
        EngineStore.diskBytes(of: directory(package))
    }
}
