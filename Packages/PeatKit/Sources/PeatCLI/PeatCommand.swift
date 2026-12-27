import ArgumentParser
import Foundation
import PeatKit

public enum PeatCommand {
    public static func main() async { await Root.main() }
}

private struct Root: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: CommandLine.arguments.first.map { ($0 as NSString).lastPathComponent } == "peat-dev" ? "peat-dev" : "peat",
        abstract: "Peat — run Windows games on Apple Silicon. Free, open, engine-agnostic.",
        subcommands: [Config.self, Engine.self, RendererCommand.self, MetalVRCommand.self, Bottle.self, Run.self, LibraryCommand.self, Play.self, QuitCommand.self, PinCommand.self, Recipe.self, Tricks.self, Env.self, Epic.self, GOG.self, Report.self, BugReportCommand.self, Verify.self],
        defaultSubcommand: nil
    )
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

// MARK: - peat engine

struct Engine: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Manage Wine engines and import engine manifests.", subcommands: [List.self, Install.self, Accept.self, Manifest.self, Validate.self])

    struct Accept: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Accept a license for an installed engine (e.g. apple-gptk-license-2023-08-17 to enable D3DMetal).")
        @Argument var engine: String
        @Argument var license: String
        func run() async throws {
            let store = EngineStore()
            guard FileManager.default.fileExists(atPath: PeatPaths().engine(engine).appending(path: "manifest.json").path) else {
                fail("engine '\(engine)' is not installed; `peat engine list` shows the ids")
            }
            let e = try store.accept(license: license, engine: store.engine(engine))
            print("accepted \(license) for \(e.id); renderers now: \(e.graphicsModes.filter(e.canRun).map(\.rawValue).joined(separator: ","))")
        }
    }

    struct List: AsyncParsableCommand {
        @Flag(help: "List available profile IDs with the recommended profile first.") var bundled = false
        func run() async throws {
            if bundled {
                for engine in try BundledData.shared.downloadableEngines { print(engine.id) }
                return
            }
            let engines = try EngineStore().installedEngines()
            if engines.isEmpty { print("no engines installed — try: peat engine install"); return }
            for e in engines {
                let v = (try? e.wineVersion()) ?? "?"
                let renderers = PeatKit.Renderer.allCases.compactMap { r -> String? in
                    switch r.availability(in: e) {
                    case .available: return r.rawValue
                    case .needsLicence: return "\(r.rawValue) (licence not accepted)"
                    case .notShipped: return nil
                    }
                }.joined(separator: ",")
                let health = e.isComplete ? "" : "\tINCOMPLETE, missing: \(e.missingFiles.joined(separator: ", "))"
                print("\(e.id)\t\(e.displayName) · \(v)\trenderers: \(renderers)\(health)")
            }
        }
    }

    private static func source(_ value: String) throws -> URL {
        if let url = CustomEngineImport.manifestURL(from: value) { return url }
        guard !value.contains("://") else { throw ValidationError("Enter a local path or an HTTPS manifest URL.") }
        return URL(fileURLWithPath: value)
    }

    struct Manifest: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print an engine manifest for Wine, shared renderers or both.")
        @Argument(help: "Legacy single-profile export. Defaults to the recommended Wine build.") var profile: String?
        @Option(help: "Include a catalog Wine profile in a v1 document. Repeat for more profiles.") var engine: [String] = []
        @Option(help: "Include a shared renderer ID in a v1 document. Repeat for more renderers.") var renderer: [String] = []

        func run() throws {
            let catalog = try BundledData.shared
            if engine.isEmpty && renderer.isEmpty {
                if let profile, let entry = catalog.engines.first(where: { $0.id == profile }), catalog.isInstalledOnly(entry) {
                    throw ValidationError("Wine profile '\(profile)' is only available to existing installations.")
                }
                print(String(decoding: try catalog.manifestJSON(profile), as: UTF8.self))
                return
            }
            guard profile == nil else { throw ValidationError("Use --engine to include a Wine build in a v1 document.") }
            let engines = try engine.map { id in
                guard let entry = catalog.downloadableEngines.first(where: { $0.id == id }) else {
                    throw ValidationError("Unknown or retired Wine profile '\(id)'.")
                }
                return entry
            }
            let packages = try RendererStore().availablePackages()
            let renderers = try renderer.map { id in
                guard let entry = packages.first(where: { $0.id == id }), !entry.isInstalledOnly else {
                    throw ValidationError("Unknown or retired renderer '\(id)'.")
                }
                return entry.manifest
            }
            let document = EngineManifestDocument(engines: engines, renderers: renderers)
            try document.validate()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(document), as: UTF8.self))
        }
    }

    struct Validate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Check an engine manifest without downloading any archives.")
        @Argument(help: "Local file or HTTPS URL.") var manifest: String

        func run() async throws {
            let document = try await EngineManifestDocument.read(from: Engine.source(manifest))
            print("Valid Peat engine manifest v\(document.isLegacyEngine ? 0 : 1)")
            for item in document.items {
                switch item {
                case .engine(let wine): print("engine\t\(wine.id)\t\(wine.displayName)\t\(wine.arch)")
                case .renderer(let renderer):
                    print("renderer\t\(renderer.id)\t\(renderer.displayName)\t\(renderer.arch)")
                    for hash in renderer.wineSHA256 { print("  Wine\t\(hash)") }
                }
                for (name, component) in item.components.sorted(by: { $0.key < $1.key }) {
                    print("  \(name)\t\(component.sha256)\t\(component.url.host ?? component.url.path)")
                }
            }
        }
    }

    struct Install: AsyncParsableCommand {
        @Argument(help: "Engine manifest file or HTTPS URL containing Wine engines, renderers or both.") var manifest: String?
        @Option(help: "Only import this manifest entry ID. Repeat to select more items.") var only: [String] = []
        @Flag(help: "Trust the selected native code and its sources for this import.") var trust = false
        @Option(help: "Install a catalog profile by ID. The recommended engine is the default.") var profile: String?
        @Flag(name: .customLong("accept-d3dmetal-license"), help: "Accept Apple's Game Porting Toolkit license to enable D3DMetal.") var acceptD3DMetal = false

        func run() async throws {
            var accepted: Set<String> = []
            if acceptD3DMetal { accepted.insert("apple-gptk-license-2023-08-17") }
            if let manifest {
                guard profile == nil else { throw ValidationError("Choose a catalog profile or a manifest.") }
                let source = try Engine.source(manifest)
                let document = try await EngineManifestDocument.read(from: source)
                guard trust || (source.isFileURL && document.isLegacyEngine) else {
                    throw ValidationError("Engines and renderers can run native code. Review the manifest and pass --trust only for a trusted source.")
                }
                let ids = only.isEmpty ? Set(document.items.map(\.id)) : Set(only)
                try await EngineManifestInstaller().install(document, selecting: ids, acceptedLicenses: accepted)
                for id in ids.sorted() { print("installed \(id)") }
                return
            }
            guard only.isEmpty && !trust else { throw ValidationError("--only and --trust require an engine manifest.") }
            let m: EngineManifest
            if let profile {
                guard let entry = try BundledData.shared.engines.first(where: { $0.id == profile }) else {
                    fail("unknown profile '\(profile)' — see peat engine list --bundled")
                }
                m = entry
            } else {
                m = try BundledData.shared.defaultEngine
            }
            guard m.runs(onMacOS: EngineManifest.currentMacOS) else {
                throw PeatError.invalid("\(m.id) needs macOS \(m.minMacOS) or newer; this Mac runs \(EngineManifest.currentMacOS)")
            }
            print("installing \(m.id): \(m.engineLabel.full)")
            let engine = try await EngineStore().install(m, accepted: accepted) { name, got, total in
                let t = total ?? 0
                let mb = { (b: Int64) in String(format: "%.0f", Double(b) / 1_048_576) }
                // \r keeps one live-updating line per component; newline when it completes.
                print("\r  \(name): \(mb(got))\(t > 0 ? " / \(mb(t))" : "") MB", terminator: t > 0 && got >= t ? "\n" : "")
                fflush(stdout)
            }
            print("installed \(engine.id) at \(engine.root.path)")
            print("wine: \(try engine.wineVersion())")
        }
    }
}

struct RendererCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "renderer", abstract: "Manage shared graphics packages.",
                                                    subcommands: [List.self, Install.self, Remove.self, Select.self])

    struct List: ParsableCommand {
        @Option(help: "Show compatible packages or built-in modes for a runtime profile.") var engine: String?

        func run() throws {
            let data = try BundledData.shared
            let store = RendererStore()
            var packages = try store.availablePackages()
            if let engine {
                let local = try? EngineStore().engine(engine)
                guard let profile = local?.manifest ?? data.engines.first(where: { $0.id == engine }) else {
                    fail("unknown engine '\(engine)'")
                }
                if profile.family == .metalSharp ||
                    (profile.family == .highball && data.engineFamilies.contains { $0.profiles.contains(profile.id) }) {
                    for option in profile.graphicsChoices(in: store, installed: local) {
                        print("\(option.mode.rawValue)\t\(option.name)\tbuilt into \(profile.engineLabel.short)")
                    }
                    return
                }
                if profile.family == .highball {
                    if let local {
                        for mode in local.graphicsModes {
                            print("\(mode.rawValue)\t\(local.graphicsName(mode))\tengine-local")
                        }
                    } else { print("Legacy engine-local renderers") }
                    return
                }
                packages = profile.compatibleRenderers(in: packages)
            }
            for package in packages {
                let state = store.installed(package) ? "installed" : "available"
                let source = package.isInstalledOnly ? " (retired)" : package.isCustom ? " (custom)" : package.isStandard ? " (standard)" : ""
                print("\(package.id)\t\(package.mode.rawValue)\t\(package.displayName)\t\(state)\(source)")
            }
        }
    }

    struct Install: AsyncParsableCommand {
        @Argument(help: "Release ID from peat renderer list.") var id: String

        func run() async throws {
            guard let package = try BundledData.shared.rendererPackages.first(where: { $0.id == id }) else {
                fail("unknown shared renderer '\(id)' — see peat renderer list")
            }
            try await RendererStore().install(package)
            print("installed \(package.displayName)")
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove one unused shared renderer version.")
        @Argument(help: "Installed release ID from peat renderer list.") var id: String
        @Flag(help: "Confirm removal of a retired or custom build that Peat cannot download again.") var yes = false

        func run() throws {
            let store = RendererStore()
            guard let package = try store.availablePackages().first(where: { $0.id == id }), store.installed(package) else {
                throw ValidationError("No installed renderer '\(id)'. See peat renderer list.")
            }
            if !yes, let warning = package.removalWarning {
                throw ValidationError("\(warning) Pass --yes to remove \(package.displayName).")
            }
            try store.remove(id)
            print("removed \(id)")
        }
    }

    struct Select: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Pin a graphics package version for one environment. The graphics mode stays unchanged.")
        @Argument var bottle: String
        @Argument var mode: PeatKit.Renderer
        @Argument(help: "Installed release ID, or standard to clear the pin.") var id: String

        func run() throws {
            var b = try BottleStore().get(bottle)
            let engine = try EngineStore().engine(b.settings.engineID)
            if id == "standard" {
                b.settings.selectRendererVersion(.recommended, for: mode, in: engine)
            } else {
                guard engine.selecting([mode.rawValue: id]).selectedPackage(for: mode)?.id == id else {
                    fail("'\(id)' must be installed and compatible with \(engine.id) and \(mode.rawValue)")
                }
                b.settings.rendererPackages[mode.rawValue] = id
            }
            try b.save()
            print("\(b.name) • \(mode.rawValue) • \(id)")
        }
    }
}

// MARK: - peat bottle

struct Bottle: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Manage bottles (Wine prefixes).", subcommands: [List.self, Create.self, Rename.self, Delete.self, Set.self, Kill.self, Duplicate.self, Repair.self, Ps.self])

    struct List: AsyncParsableCommand {
        func run() async throws {
            let store = BottleStore()
            let bottles = try store.list()
            let damaged = (try? store.damaged()) ?? []
            if bottles.isEmpty && damaged.isEmpty { print("no bottles"); return }
            let catalog = try BundledData.shared
            let engines = try EngineStore().installedEngines()
            let visible = EngineChannels.visibleManifests(in: catalog)
            for b in bottles {
                let menu = EngineMenu(catalog: catalog, visible: visible, installed: engines, currentID: b.settings.engineID)
                let update = menu.proposedUpdate(for: b.settings).map { "\tengine-update=\($0.id)" } ?? ""
                let pin = b.settings.engineVersionPinned ? "on" : "off"
                print("\(b.name)\tengine=\(b.settings.engineID)\trenderer=\(b.settings.renderer.rawValue)\tpins=\(b.settings.pins.count)\trecipes=\(b.settings.recipes.joined(separator: ","))\tengine-pin=\(pin)\(update)")
            }
            // A folder that isn't a loadable bottle used to be silently skipped, which is how a
            // half-deleted bottle became invisible and unreachable (#38).
            for d in damaged { print("\(d.name)\tDAMAGED — \(d.reason) (delete it to free the name)") }
        }
    }

    struct Create: AsyncParsableCommand {
        @Argument var name: String
        @Option(help: "Engine ID. Prefer the catalog default when installed.") var engine: String?
        @Flag(help: "Keep this engine revision and its renderer versions. Hide update offers.") var pinEngine = false
        @Option(help: "Choose a renderer explicitly. Recipes won't override it.") var renderer: PeatKit.Renderer?
        @Option(help: "Apply this recipe after creation (id or path).") var recipe: String?

        func run() async throws {
            let store = EngineStore()
            let eng = try engine.map { try store.engine($0) } ?? EngineStore.defaultEngine(installed: store.installedEngines(), bundledID: BundledData.shared.defaultEngine.id)
            guard let eng else { fail("no engine installed") }
            print("creating bottle '\(name)' with \(eng.id) (wineboot takes ~90 s the first time)…")
            let bottle = try await BottleStore().create(name: name, engine: eng, renderer: renderer, pinEngineVersion: pinEngine)
            print("created \(bottle.url.path)")
            if let recipe {
                var r = RecipeRunner(engine: eng, bottle: bottle)
                let notes = try await applyRecipe(recipe, to: &r)
                for n in notes { print("note: \(n)") }
            }
        }
    }

    struct Rename: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Rename an environment after closing its Windows programs.")
        @Argument var name: String
        @Argument var newName: String

        func run() throws {
            let renamed = try BottleStore().rename(name, to: newName)
            print("renamed '\(name)' → '\(renamed.name)'")
        }
    }

    struct Delete: AsyncParsableCommand {
        @Argument var name: String
        func run() async throws {
            let store = BottleStore()
            // Stop the bottle first, like every other subcommand that touches a prefix. The
            // kill resolves the prefix by path, so it has to happen before the move.
            if let b = try? store.get(name), let eng = try? EngineStore().engine(b.settings.engineID) {
                _ = try? WineRunner(engine: eng, bottle: b).kill()
            }
            let leftovers = try store.delete(name)
            print("deleted \(name)")
            for failure in leftovers { print("left behind: \(failure)") }
        }
    }

    struct Set: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Change a bottle setting: engine, engine-pin on|off, renderer, winver, sync, hud, avx, dpi, retina on|off, dxvkasync, framegen, framegenadaptive, framegenflow, framegenperformance, framegenforcevsync, dlloverrides, keepfiles on|off, env KEY=VALUE (empty VALUE removes)")
        @Argument var name: String
        @Argument var setting: String
        @Argument var value: String

        func run() async throws {
            let bs = BottleStore()
            var b = try bs.get(name)
            switch setting {
            case "engine-pin":
                guard value == "on" || value == "off" else { throw ValidationError("engine-pin expects on or off") }
                try bs.setEngineVersionPinned(value == "on", for: name, engineID: b.settings.engineID)
                print("ok")
                return
            case "engine":
                guard value != b.settings.engineID else { print("ok"); return }
                try b.requireMetalVRStopped()
                // Point the bottle at another installed engine. Run `bottle repair` afterwards only
                // if the Wine build changed (a component-only engine, like r1's MoltenVK, needs none).
                guard let eng = try? EngineStore().engine(value) else { fail("engine '\(value)' is not installed") }
                let old = try EngineStore().engine(b.settings.engineID)
                guard old.manifest.arch == eng.manifest.arch else { fail("create a separate environment for a different CPU architecture") }
                let setup = try eng.rendererSetup(from: b.settings)
                for package in setup.packages {
                    try await RendererStore().install(package)
                }
                let latest = try bs.get(name)
                try latest.requireMetalVRStopped()
                guard latest.settings.hasSameEngineSelection(as: b.settings) else {
                    throw ValidationError("The engine changed. Review the current version and try again.")
                }
                b = latest
                try b.settings.selectEngine(eng, reviewed: setup)
            case "renderer":
                guard let r = PeatKit.Renderer(rawValue: value) else { fail("bad renderer") }
                let engine = try EngineStore().engine(b.settings.engineID).selecting(b.rendererPackages)
                if r.availability(in: engine) == .notShipped { fail(r.unavailableReason(in: engine) ?? "unsupported renderer") }
                b.settings.renderer = r
                b.settings.rendererExplicit = true   // recipes must not clobber this (#29)
            case "winver":
                guard let v = WindowsVersion(rawValue: value) else { fail("bad winver") }
                b.settings.windowsVersion = v
                let eng = try EngineStore().engine(b.settings.engineID)
                try await WineRunner(engine: eng, bottle: b).setWindowsVersion(v)
            case "sync": guard let s = SyncMode(rawValue: value) else { fail("bad sync") }; b.settings.sync = s
            case "hud": b.settings.metalHUD = (value == "1" || value == "true")
            case "avx": b.settings.advertiseAVX = (value == "1" || value == "true")
            case "dxvkasync": b.settings.dxvkAsync = (value == "1" || value == "true")
            case "framegen":
                guard let m = Int(value), (1...4).contains(m) else { fail("framegen expects a multiplier 1..4 (1 = off)") }
                b.settings.frameGen = m
            case "framegenadaptive": b.settings.frameGenAdaptive = (value == "1" || value == "true")
            case "framegenperformance": b.settings.frameGenPerformance = (value == "1" || value == "true")
            case "framegenforcevsync": b.settings.frameGenForceVsync = (value == "1" || value == "true")
            case "framegenflow":
                guard let f = Int(value), (25...100).contains(f) else { fail("framegenflow expects a percentage 25..100") }
                b.settings.frameGenFlowScale = f
            case "dlloverrides":
                b.settings.dllOverrides = value
            case "keepfiles":
                // Discussion #157: Documents inside the environment (on) or linked to ~/Documents (off).
                let on = (value == "1" || value == "true" || value == "on")
                for line in try UserFolders.set(inside: on, driveC: b.driveC) { print(line) }
                b.settings.keepFilesInside = on
            case "dpi":
                guard let scale = Int(value) else { fail("dpi expects a number (96..240; 96 = 100%, 192 = 200%)") }
                b.settings.dpiScale = scale
                let eng = try EngineStore().engine(b.settings.engineID)
                try await WineRunner(engine: eng, bottle: b).setDpi(logPixels: scale, retinaAt100: b.settings.retinaAt100)
            case "retina":
                // Native Retina pixels at 100% scaling too (above 100% they are always on).
                let on = (value == "1" || value == "true" || value == "on")
                b.settings.retinaAt100 = on
                let eng = try EngineStore().engine(b.settings.engineID)
                try await WineRunner(engine: eng, bottle: b).setDpi(logPixels: b.settings.dpiScale, retinaAt100: on)
            case "env":
                guard EnvAssignment.apply(value, to: &b.settings.environment) else { fail("env expects KEY=VALUE (empty VALUE removes)") }
            default: fail("unknown setting \(setting)")
            }
            try bs.update(b)
            print("ok")
        }
    }

    struct Duplicate: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Copy a bottle (stops it first so the copy is consistent).")
        @Argument var name: String
        @Argument(help: "Name for the copy (default: '<name> copy').") var newName: String?
        func run() async throws {
            let bs = BottleStore()
            let b = try bs.get(name)
            let eng = try EngineStore().engine(b.settings.engineID)
            _ = try? WineRunner(engine: eng, bottle: b).kill()
            try? await Task.sleep(for: .seconds(1))
            let copy = try bs.duplicate(name, as: newName)
            print("duplicated '\(name)' → '\(copy.name)'")
        }
    }

    struct Repair: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Refresh a bottle with wineboot -u -r without starting Windows login programs.")
        @Argument var name: String
        func run() async throws {
            let b = try BottleStore().get(name)
            let eng = try EngineStore().engine(b.settings.engineID)
            let runner = WineRunner(engine: eng, bottle: b)
            _ = try? runner.kill()
            try? await Task.sleep(for: .seconds(2))
            // The same sequence the app's Repair and an engine switch use, 32-bit check included
            // (#37): wineboot exits 0 even when it skipped building syswow64.
            try await BottleStore.refreshPrefix(runner: runner, bottle: b)
            print("repaired \(name)")
        }
    }

    /// What is really running in a bottle, and with which stack. Every launch bug of 2026-09-18
    /// (services booted under a setup-time environment, an installer's agent spawning the client
    /// without the renderer overlay, a sync mode adopted silently) was invisible in the launch
    /// log and obvious in the process environment. This prints that, and with --expect it fails
    /// when a program runs with a different stack than the bottle would launch it with, which
    /// is what the smokes assert after a fresh install and first Play.
    struct Ps: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List the bottle's processes with the renderer, sync mode and custom variables each one actually got. --expect fails (exit 1) when a program's stack differs from the bottle's launch environment.")
        @Argument var name: String
        @Flag(name: .long, help: "Fail when any program (not Wine's plumbing) runs with a stack that differs from what the bottle would launch it with.") var expect = false
        func run() async throws {
            let b = try BottleStore().get(name)
            let eng = try EngineStore().engine(b.settings.engineID)
            let wanted = try b.environment(engine: eng)
            let wantedRenderer = SteamRestart.rendererName(ofLive: wanted)
            let custom = Array(b.settings.environment.keys).sorted()
            let root = b.url.resolvingSymlinksInPath().path
            var mismatches = 0
            let rows = ProcessTable.processes(ofPrefix: b.url).compactMap { pid -> (pid_t, String, String, String, String, String, String?)? in
                guard let info = ProcessTable.commandLineAndEnvironment(of: pid) else { return nil }
                let argv0 = info.arguments.first ?? "?"
                let exe = argv0.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? argv0
                let cwd = ProcessTable.workingDirectory(of: pid).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } ?? ""
                let kind = ProcessTable.isPlumbing(executable: argv0, workingDirectory: cwd, prefix: root) ? "plumbing" : "program"
                let env = info.environment
                let renderer = env["WINEDLLPATH_PREPEND"] == nil && env["WINEPREFIX"] == nil ? "?" : SteamRestart.rendererName(ofLive: env)
                let sync = SyncMode(environment: env).rawValue
                let vars = custom.map { "\($0)=\(env[$0] ?? "-")" }.joined(separator: " ")
                var why: String? = nil
                if kind == "program", env["WINEPREFIX"] != nil {
                    // A program under a pinned program's folder is judged against that pin's
                    // environment (renderer and variables), which is what launched it.
                    var expected = wanted, expectedRenderer = wantedRenderer
                    if let pin = PeatKit.Bottle.pin(owning: argv0, in: b.settings.pins),
                       let e = try? b.environment(engine: eng, renderer: pin.renderer, extra: pin.environment) {
                        expected = e; expectedRenderer = SteamRestart.rendererName(ofLive: e)
                    }
                    why = SteamRestart.reason(live: env, wanted: expected, wantedRenderer: expectedRenderer, custom: custom)
                    if why != nil { mismatches += 1 }
                }
                return (pid, kind, exe, renderer, sync, vars, why)
            }
            if rows.isEmpty { print("no processes in \(name)"); return }
            for r in rows {
                print("\(r.0)\t\(r.1)\t\(r.2)\trenderer=\(r.3)\tsync=\(r.4)\(r.5.isEmpty ? "" : "\t" + r.5)\(r.6.map { "\tMISMATCH: " + $0 } ?? "")")
            }
            if expect && mismatches > 0 {
                print("\(mismatches) program\(mismatches == 1 ? "" : "s") run with a different stack than \(name) would launch them with")
                throw ExitCode(1)
            }
        }
    }

    struct Kill: AsyncParsableCommand {
        @Argument var name: String
        func run() async throws {
            let b = try BottleStore().get(name)
            let eng = try EngineStore().engine(b.settings.engineID)
            let ended = try WineRunner(engine: eng, bottle: b).kill()
            print(ended.isEmpty ? "stopped \(name)" : "stopped \(name), ended \(ended.count) leftover process\(ended.count == 1 ? "" : "es") the server did not")
        }
    }
}

// MARK: - peat run

// MARK: - peat pin

struct PinCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pin",
        abstract: "Per-program settings: persistent launch arguments, environment, renderer.",
        subcommands: [List.self, Add.self, Set.self])

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Pin a program: a Windows path, a unix path (preinstalled games anywhere on disk), or a drive_c-relative path.")
        @Argument var bottle: String
        @Argument var name: String
        @Argument var path: String

        func run() async throws {
            let bs = BottleStore()
            var b = try bs.get(bottle)
            guard !b.settings.pins.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                fail("a pin named '\(name)' already exists in \(b.name)")
            }
            let url: URL
            if path.contains(":") || path.contains("\\") {
                url = b.resolve(windowsPath: path)
            } else if path.hasPrefix("/") || path.hasPrefix("~") {
                url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            } else {
                url = b.driveC.appending(path: path)
            }
            guard FileManager.default.fileExists(atPath: url.path) else { fail("no file at \(url.path)") }
            let pin = Pin(name: name, path: Pin.storagePath(for: url, driveC: b.driveC))
            b.settings.pins.append(pin)
            try bs.update(b)
            print("pinned \(name) -> \(pin.path)")
        }
    }

    struct List: AsyncParsableCommand {
        @Argument var bottle: String
        func run() async throws {
            let b = try BottleStore().get(bottle)
            if b.settings.pins.isEmpty { print("no pins in \(b.name)"); return }
            for p in b.settings.pins {
                var extras: [String] = []
                if !p.arguments.isEmpty { extras.append("args=\(ArgumentLine.join(p.arguments))") }
                if !p.environment.isEmpty { extras.append("env=" + p.environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")) }
                if let r = p.renderer { extras.append("renderer=\(r.rawValue)") }
                print("\(p.name)\t\(p.path)" + (extras.isEmpty ? "" : "\t" + extras.joined(separator: "\t")))
            }
        }
    }

    struct Set: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Change a pin setting: args (rest of line), renderer (name or default), env KEY=VALUE (VALUE empty removes).")
        @Argument var bottle: String
        @Argument var pin: String
        @Argument var setting: String
        @Argument(parsing: .remaining) var value: [String] = []

        func run() async throws {
            let bs = BottleStore()
            var b = try bs.get(bottle)
            guard let i = b.settings.pins.firstIndex(where: { $0.name.lowercased() == pin.lowercased() }) else {
                fail("no pin '\(pin)' in \(b.name) (pins: \(b.settings.pins.map(\.name).joined(separator: ", ")))")
            }
            switch setting {
            case "args":
                b.settings.pins[i].arguments = value.count == 1 ? ArgumentLine.split(value[0]) : value
            case "renderer":
                guard let v = value.first else { fail("renderer expects a value or 'default'") }
                if v == "default" || v == "none" { b.settings.pins[i].renderer = nil }
                else if let r = PeatKit.Renderer(rawValue: v) { b.settings.pins[i].renderer = r }
                else { fail("bad renderer \(v)") }
            case "env":
                guard let v = value.first, EnvAssignment.apply(v, to: &b.settings.pins[i].environment) else { fail("env expects KEY=VALUE (empty VALUE removes)") }
            default: fail("unknown setting \(setting) (args, renderer, env)")
            }
            try bs.update(b)
            let p = b.settings.pins[i]
            print("ok — \(p.name): args=[\(ArgumentLine.join(p.arguments))] renderer=\(p.renderer?.rawValue ?? "default") env=\(p.environment.count) vars")
        }
    }
}

/// Apply facts from the same package resources as the app, regardless of the working directory.
func adoptKnownEngineFacts() {
    if let known = try? BundledData.shared.engines { EngineStore().adoptKnownFacts(known: known) }
}

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Run a program in a bottle: a pin name, a Windows path, or a Unix path.")
    @Argument var bottle: String
    @Argument var program: String
    @Argument(parsing: .remaining, help: "Arguments for the program; put them after `--`.") var arguments: [String] = []
    @Option var renderer: PeatKit.Renderer?
    @Flag(help: "Print wine output to the terminal as well as the log.") var verbose = false

    func run() async throws {
        let b = try BottleStore().get(bottle)
        adoptKnownEngineFacts()
        let echo: @Sendable (String) -> Void = { print($0) }
        let out: (@Sendable (String) -> Void)? = verbose ? echo : nil
        // Resolve the game's recipe once for both the Steam restart check and the launch.
        let pin = b.settings.pins.first { $0.name.lowercased() == program.lowercased() }
        let launchArguments = (pin?.arguments ?? []) + arguments
        let steamAppID: Int? = {
            let target = pin?.path ?? program
            guard target.lowercased() == "steam.exe" || WineRunner.isSteamExecutable(target),
                  let i = launchArguments.firstIndex(of: "-applaunch"), i + 1 < launchArguments.count else { return nil }
            return Int(launchArguments[i + 1])
        }()
        let entry = steamAppID.flatMap { cliGameDB[$0] }
        let scoped = b.settings.environment(forGame: entry?.id)
        let game: LibraryItem? = pin.flatMap { pin in
            guard steamAppID == nil, !LibraryIndex.isLauncherPin(pin) else { return nil }
            return LibraryItem(source: .pin, id: "pin:\(b.name):\(pin.id.uuidString)", title: pin.name,
                               bottleName: b.name, installed: true, pinID: pin.id)
        }
        let (runner, renderer) = try gameLaunch(in: b, requested: self.renderer,
            itemID: steamAppID.map { "steam:\($0)" } ?? game?.id,
            entry: entry ?? game.flatMap { cliGameDB.entry(for: $0) }, fallback: game == nil ? nil : pin?.renderer)
        let eng = runner.engine
        try runner.requireMetalVRServer(for: renderer)
        await BottleStore.preflight(runner: runner, bottle: runner.bottle) { print($0) }
        if !scoped.isEmpty { print("with the game's own variables: " + scoped.keys.sorted().joined(separator: ", ")) }
        if steamAppID != nil {
            var mode = renderer ?? pin?.renderer
            if pin != nil, let requested = mode, requested.unavailableReason(in: eng) != nil { mode = nil }
            let extra = (pin?.environment ?? [:]).merging(scoped) { _, new in new }
            switch try await runner.restartSteamIfMismatched(renderer: mode, extraEnvironment: extra) {
            case .restarted(let why): print("Restarted Steam: \(why)")
            case .kept(let why, _): print("Kept the running Steam client because a game is open: \(why)")
            case .noClient, .serves: break
            }
        }
        let result: LaunchResult
        if let pin {
            var p = pin
            if let renderer { p.renderer = renderer }
            p.arguments += arguments
            p.environment.merge(scoped) { _, new in new }
            if p.path.lowercased().hasSuffix("steam/steam.exe") {
                switch WineRunner.steamInvocation(clientRunning: runner.steamIsRunning(), arguments: p.arguments) {
                case .forward:
                    print("Steam is already running in this bottle; handed it: \(p.arguments.joined(separator: " "))")
                    if let forwarded = try await runner.forwardToRunningSteam(p.arguments, onOutput: out) { result = forwarded }
                    else { result = try await runner.start(pin: p, onOutput: out) }
                case .showWindow:
                    print("Steam is already running in this bottle; asked it to show its window")
                    if let shown = try await runner.showRunningSteam(onOutput: out) { result = shown }
                    else { result = try await runner.start(pin: p, onOutput: out) }
                case .start:
                    result = try await runner.startResumingKnownSteamCrash(pin: p, onOutput: out ?? { _ in }).result
                }
            } else {
                result = try await runner.start(pin: p, onOutput: out)
            }
        } else if program.contains(":") || program.contains("\\") {
            let named = b.resolve(windowsPath: program)
            WineReparsePoint.dematerializeAlong(named, driveC: b.driveC)
            let exe = WineReparsePoint.follow(named, driveC: b.driveC) ?? named
            result = try await runner.start(exe, arguments: arguments, renderer: renderer, extraEnvironment: scoped,
                                            workingDirectory: exe.deletingLastPathComponent(),
                                            program: exe.path == named.path ? nil : program, onOutput: out)
        } else if FileManager.default.fileExists(atPath: program) {
            let exe = URL(fileURLWithPath: program)
            result = try await runner.start(exe, arguments: arguments, renderer: renderer, extraEnvironment: scoped,
                                            workingDirectory: exe.deletingLastPathComponent(), onOutput: out)
        } else {
            // Not a pin, not a Windows path, not a local file: let Wine resolve it (cmd, dxdiag,
            // notepad, anything on the Windows PATH) instead of failing on a made-up unix path.
            if !b.settings.pins.isEmpty {
                print("note: '\(program)' is not a pin of this bottle (pins: \(b.settings.pins.map(\.name).joined(separator: ", "))) — passing it to Wine as a program name")
            }
            result = try await runner.run([program] + arguments, renderer: renderer, extraEnvironment: scoped, label: program, onOutput: out)
        }
        if let note = result.note { print("note: \(note)") }
        print("exit=\(result.exitStatus) after \(Int(result.duration))s — log: \(result.log.path)")
        if result.crashedEarly {
            // A sync-mode mismatch with the running wineserver kills the process before it does
            // anything (issue #32); it has nothing to do with renderers, so say what it is.
            if let log = try? String(contentsOf: result.log, encoding: .utf8), log.contains("msync_init") || log.contains("esync_init") {
                print("hint: died joining the bottle's running wineserver with a different sync mode; stop the bottle (peat bottle kill \(b.name)) and retry")
            } else {
                print("hint: exited within 10 s; try another renderer (--renderer dxmt|d3dmetal|dxvk|wined3d)")
            }
        }
        // The status Wine reports for the program becomes the CLI's, so scripts can assert on $?
        // (Scripts/test-cli-exit.sh) instead of grepping the exit= line. Wine keeps the low 8 bits
        // of the Windows code: 0 only for 0, but 3010 arrives as 194 and 256 as 1.
        throw ExitCode(result.exitStatus)
    }
}

// MARK: - peat recipe

struct Recipe: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Inspect or apply a recipe.",
        subcommands: [List.self, Apply.self, Show.self, Export.self, Validate.self])

    struct List: AsyncParsableCommand {
        @Option(help: "Show only game, launcher or tweak recipe IDs.") var kind: String?
        @Flag(help: "List recipes imported into this Peat home.") var local = false
        func run() async throws {
            if let kind, PeatKit.Recipe.Kind(rawValue: kind) == nil {
                throw ValidationError("Expected game, launcher or tweak.")
            }
            let recipes = try local ? LocalRecipeStore().entries().compactMap(\.document?.recipe)
                                    : Array(BundledData.shared.recipes.values)
            for recipe in recipes.sorted(by: { $0.id < $1.id }) where kind == nil || kind == recipe.kind.rawValue {
                print(recipe.id)
            }
        }
    }

    struct Apply: AsyncParsableCommand {
        @Argument var bottle: String
        @Argument(help: "Built-in recipe ID or path to a recipe JSON file.") var recipe: String
        @Flag(help: "Use the imported copy of this ID.") var local = false
        func run() async throws {
            let b = try BottleStore().get(bottle)
            let eng = try EngineStore().engine(b.settings.engineID)
            var r = RecipeRunner(engine: eng, bottle: b)
            let notes = try await applyRecipe(recipe, local: local, to: &r)
            for n in notes { print("note: \(n)") }
        }
    }

    struct Show: AsyncParsableCommand {
        @Argument var recipe: String
        @Flag(help: "Print a recipe with installer references resolved.") var json = false
        @Flag(help: "Show the imported copy of this ID.") var local = false
        func run() async throws {
            let document = try recipeDocument(recipe, local: local)
            if json {
                print(String(decoding: document.resolved, as: UTF8.self))
                return
            }
            let r = document.recipe
            print("\(r.id) (\(r.kind.rawValue)) — \(r.title)")
            if let mode = r.gameRenderer { print("  renderer for this game: \(mode.rawValue)") }
            for (i, s) in r.steps.enumerated() { print("  \(i + 1). \(s)") }
            if let v = r.lastVerified { print("  verified \(v.date) on \(v.engine) / macOS \(v.macos) / \(v.chip): \(v.result)") }
        }
    }

    struct Export: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print a portable v1 recipe with catalog package IDs.")
        @Argument var recipe: String
        @Flag(help: "Export the imported copy of this ID.") var local = false

        func run() throws {
            print(String(decoding: try recipeDocument(recipe, local: local).source, as: UTF8.self))
        }
    }

    struct Validate: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Check a recipe file against this release without saving or running it.")
        @Argument var file: String

        func run() throws {
            let document = try LocalRecipeStore.read(URL(filePath: file))
            print("Valid Peat recipe v\(RecipeDocument.version) — \(document.id) (\(document.recipe.kind.rawValue))")
        }
    }
}

// MARK: - peat env

struct Env: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print the environment Peat would use for a bottle (for debugging or a terminal session).")
    @Argument var bottle: String
    @Option var renderer: PeatKit.Renderer?
    func run() async throws {
        let b = try BottleStore().get(bottle)
        let eng = try EngineStore().engine(b.settings.engineID)
        let env = try b.environment(engine: eng, renderer: renderer)
        for (k, v) in env.sorted(by: { $0.key < $1.key }) { print("export \(k)=\"\(v)\"") }
        print("export PATH=\"\(eng.binDir.path):$PATH\"")
    }
}

// MARK: - peat tricks

struct Tricks: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Run winetricks verbs in a bottle (unattended).")
    @Argument var bottle: String
    @Argument(parsing: .remaining) var verbs: [String]
    func run() async throws {
        let b = try BottleStore().get(bottle)
        let eng = try EngineStore().engine(b.settings.engineID)
        guard let wt = eng.winetricks else { fail("winetricks not installed in engine \(eng.id)") }
        try await WineRunner(engine: eng, bottle: b).prepareForLaunch()
        var env = WineRunner.joiningLiveServer(try b.environment(engine: eng, renderer: .wined3d), prefix: b.url)
        env["WINE"] = eng.wineBinary.path
        env["WINE_BIN"] = eng.wineBinary.path
        env["WINESERVER_BIN"] = eng.wineserverBinary.path
        env["WINE_BINDIR"] = eng.wineBinary.deletingLastPathComponent().path
        env["WINESERVER"] = eng.wineserverBinary.path
        env["PATH"] = WinetricksWine.pathWithTools("\(eng.binDir.path):/usr/bin:/bin:/usr/sbin:/sbin")
        // bash, as the recipe path runs it (winetricks' macOS guidance). bash drops the DYLD vars
        // under SIP like sh does, so they reach wine through WinetricksWine's script.
        env = WinetricksWine.environment(env, wine: eng.wineBinary, script: try WinetricksWine.installScript(in: PeatPaths()))
        let out = try Shell.capture("/bin/bash", [wt.path, "--unattended"] + verbs, env: env)
        print(out.split(separator: "\n").suffix(12).joined(separator: "\n"))
    }
}

// MARK: - peat verify

struct Verify: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Automated compatibility runs: launch installed Steam games under one or more renderers, detect crashes and black screens, and record provenance-complete verdicts. Keep the display awake.")
    @Argument var bottle: String
    @Option(parsing: .upToNextOption, help: "Steam appids to test (default: every installed, ready game).") var games: [Int] = []
    @Option(parsing: .upToNextOption, help: "Test available accelerated renderers by default. Request metalvr explicitly with a running server.") var renderers: [PeatKit.Renderer] = []
    @Option(help: "Observation seconds per run.") var seconds: Int = 90
    @Flag(help: "Also test titles with known anti-cheat (skipped by default: automated runs of AC games are needless account risk).") var includeAnticheat = false

    func run() async throws {
        let b = try BottleStore().get(bottle)
        adoptKnownEngineFacts()
        let eng = try EngineStore().engine(b.settings.engineID)
        var library = SteamLibrary.games(in: b).filter(\.isReady)
        if !games.isEmpty { library = library.filter { games.contains($0.appid) } }
        let db = cliGameDB
        if !includeAnticheat {
            // Compliance guard: never auto-run titles with anti-cheat. Verifying those is a
            // deliberate human decision (--include-anticheat), not something a batch does.
            let skipped = library.filter { db[$0.appid]?.anticheat != nil || db[$0.appid]?.isBlocked == true }
            if !skipped.isEmpty { print("skipping (anti-cheat): " + skipped.map(\.name).joined(separator: ", ")) }
            library.removeAll { db[$0.appid]?.anticheat != nil || db[$0.appid]?.isBlocked == true }
        }
        if library.isEmpty { fail("no installed games matched") }
        var rs = renderers
        if rs.isEmpty {
            rs = eng.graphicsModes.filter { $0 != .wined3d && $0 != .metalvr && eng.canRun($0) }
        }
        print("verifying \(library.count) game(s) × \(rs.map(\.rawValue).joined(separator: ",")) — \(seconds)s each; display must stay awake")
        let verifier = Verifier(engine: eng, bottle: b)
        var results: [VerifyOutcome] = []
        for game in library {
            for r in rs {
                do {
                    // The game's own scoped variables ride along, as they do from Play (highball#198).
                    let o = try await verifier.run(game: game, renderer: r, runSeconds: seconds,
                                                   gameEnvironment: b.settings.environment(forGame: db[game.appid]?.id)) { print($0) }
                    results.append(o)
                } catch { print("[\(game.name)] \(r.rawValue): error \(error)") }
            }
        }
        print("\n=== results (also in logs/verify-results.jsonl) ===")
        for o in results { print([o.title, o.renderer.rawValue, o.verdict.rawValue, "\(o.secondsAlive)s"].joined(separator: "  ")) }
        print("\nSubmit interesting rows with: peat report \(bottle) \"<title>\" --rating N --notes \"…\"")
    }
}

// MARK: - peat report

struct Report: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Generate a compatibility report and open a pre-filled GitHub issue.")
    @Argument var bottle: String
    @Argument(help: "What you ran (game or launcher name).") var title: String
    @Option(help: "Rating 1-5.") var rating: Int = 3
    @Option(help: "Free-text notes.") var notes: String = ""
    @Flag(help: "Print the issue URL instead of opening the browser.") var printOnly = false

    func run() async throws {
        let b = try BottleStore().get(bottle)
        let hw = (try? Shell.capture("/usr/sbin/sysctl", ["-n", "machdep.cpu.brand_string"]).trimmingCharacters(in: .whitespacesAndNewlines)) ?? "unknown"
        let os = (try? Shell.capture("/usr/bin/sw_vers", ["-productVersion"]).trimmingCharacters(in: .whitespacesAndNewlines)) ?? "unknown"
        let body = """
        ### Compatibility report
        | field | value |
        |---|---|
        | title | \(title) |
        | rating | \(rating)/5 |
        | chip | \(hw) |
        | macOS | \(os) |
        | engine | \(b.settings.engineID) |
        | renderer | \(b.settings.renderer.rawValue) |
        | sync | \(b.settings.sync.rawValue) |

        \(notes)
        """
        var comps = URLComponents(string: "https://github.com/\(PeatKit.reportRepo)/issues/new")!
        comps.queryItems = [
            .init(name: "labels", value: "report"),
            .init(name: "title", value: "[report] \(title) — \(rating)/5"),
            .init(name: "body", value: body),
        ]
        let url = comps.url!
        if printOnly { print(url.absoluteString) } else {
            try Shell.run("/usr/bin/open", [url.absoluteString])
            print("opened issue form in browser")
        }
    }
}

// MARK: - helpers

private let cliGameDB = GameDB(directories: GameDB.defaultDirectories())

/// CLI launches use the same per-game package as Play. An explicit command-line
/// renderer takes priority. A program outside the library uses its own settings.
private func gameLaunch(in bottle: PeatKit.Bottle, requested: Renderer?, itemID: String?,
                        entry: @autoclosure () -> GameDBEntry?, fallback: Renderer? = nil) throws -> (WineRunner, Renderer?) {
    let choice = itemID.map { bottle.settings.graphics(for: $0, legacy: LibraryStore().rendererPreferences()[$0]) }
    let row = choice != nil || !bottle.settings.gameRenderers.isEmpty ? entry() : nil
    let game = row?.nativeVulkan == true ? bottle : choice.map { bottle.applying($0) } ?? bottle
    let engine = try EngineStore().engine(game.settings.engineID).selecting(game.rendererPackages)
    let decision = (choice ?? GameGraphics()).renderer(in: game.settings, entry: row, requested: requested, pin: fallback)
    let mode = decision.request ?? (decision.chosen == game.settings.renderer ? nil : decision.chosen)
    try game.validateRendererVersion(for: decision.chosen, in: engine)
    return (WineRunner(engine: engine, bottle: game), mode)
}

private func recipeDocument(_ idOrPath: String, local: Bool) throws -> RecipeDocument {
    if local { return try LocalRecipeStore().document(idOrPath) }
    if idOrPath.lowercased().hasSuffix(".json") { return try LocalRecipeStore.read(URL(filePath: idOrPath)) }
    return try BundledData.shared.document(idOrPath)
}

private func applyRecipe(_ idOrPath: String, local: Bool = false, to runner: inout RecipeRunner) async throws -> [String] {
    let document = try recipeDocument(idOrPath, local: local)
    if local || idOrPath.lowercased().hasSuffix(".json") {
        return try await runner.applyLocal(document) { print($0) }
    }
    let data = try BundledData.shared
    return try await runner.apply(document.recipe.routed(onEngine: runner.engine.id), resolve: { data.recipes[$0] }) { print($0) }
}

struct Epic: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Install and launch Epic games through Legendary (bypasses the Epic launcher's broken install flow).",
        subcommands: [Login.self, Auth.self, List.self, Install.self, Launch.self])

    struct Login: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the Epic sign-in URL; paste the code it gives you into 'peat epic auth <code>'.")
        func run() async throws {
            let store = EpicStore()
            _ = try await store.ensureInstalled()
            print("1. Open: \(EpicStore.loginURL.absoluteString)")
            print("2. Sign in with your Epic account; the page shows an authorizationCode.")
            print("3. Run: peat epic auth <that code>")
        }
    }

    struct Auth: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Finish sign-in with the code from the login page.")
        @Argument var code: String
        func run() async throws {
            let store = EpicStore()
            _ = try await store.ensureInstalled()
            try store.authenticate(code: code)
            print(store.isAuthenticated ? "signed in" : "sign-in did not complete — try 'peat epic login' again")
        }
    }

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List the account's games (Windows builds).")
        func run() async throws {
            let store = EpicStore()
            _ = try await store.ensureInstalled()
            guard store.isAuthenticated else { fail("not signed in — run 'peat epic login' first") }
            // Flat account view: show where each installed game lives, since legendary's
            // install state is global but the files belong to one bottle.
            let installed = Dictionary(uniqueKeysWithValues:
                ((try? store.installedGames()) ?? []).compactMap { g in g.install_path.map { (g.app_name, $0) } })
            for g in try store.ownedGames().sorted(by: { $0.app_title < $1.app_title }) {
                let mark = installed[g.app_name].map { "[installed: \(($0 as NSString).abbreviatingWithTildeInPath)] " } ?? ""
                print("\(mark)\(g.app_name)\t\(g.app_title)")
            }
        }
    }

    struct Install: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Install a game's Windows build into a bottle (drive_c/Games).")
        @Argument var bottle: String
        @Argument(help: "App name from 'peat epic list'.") var app: String
        func run() async throws {
            let store = EpicStore()
            _ = try await store.ensureInstalled()
            guard store.isAuthenticated else { fail("not signed in — run 'peat epic login' first") }
            let b = try BottleStore().get(bottle)
            let status = try store.install(app, into: b) { print($0) }
            guard status == 0 else { fail("legendary install exited with \(status)") }
            print("installed \(app) into \(b.name)")
        }
    }

    struct Launch: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Launch an installed Epic game in a bottle through Wine.")
        @Argument var bottle: String
        @Argument var app: String
        @Option var renderer: PeatKit.Renderer?
        @Flag(help: "Skip Epic online auth (for games that allow offline play).") var offline = false
        func run() async throws {
            let store = EpicStore()
            _ = try await store.ensureInstalled()
            let b = try BottleStore().get(bottle)
            let (runner, renderer) = try gameLaunch(in: b, requested: self.renderer, itemID: "epic:\(app)",
                                                    entry: store.databaseEntry(forApp: app, in: cliGameDB))
            let info = try store.launchInfo(app, offline: offline)
            let result = try await runner.start(info.executable, arguments: info.arguments,
                                                renderer: renderer, extraEnvironment: info.environment,
                                                workingDirectory: info.workingDirectory)
            print("exit=\(result.exitStatus) — log: \(result.log.path)")
        }
    }
}

struct GOG: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "gog",
        abstract: "Install and play GOG games through gogdl, with comet for achievements and gogdl for cloud saves (GOG Galaxy cannot sign in under Wine).",
        subcommands: [Login.self, Auth.self, List.self, Install.self, Launch.self])

    struct Login: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the GOG sign-in URL; paste the address it ends on into 'peat gog auth'.")
        func run() async throws {
            try await GOGStore().ensureInstalled()
            print("1. Open: \(GOGStore.loginURL.absoluteString)")
            print("2. Sign in. GOG ends on a mostly blank embed.gog.com page: copy its whole address.")
            print("3. Run: peat gog auth, and paste the address when asked.")
        }
    }

    struct Auth: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Finish sign-in with the address (or the code) the login page ended on; asks for it when not given, which keeps it out of shell history.")
        @Argument var pasted: String?
        func run() async throws {
            let store = GOGStore()
            try await store.ensureInstalled()
            var text = pasted
            if text == nil {
                print("Paste the address GOG's sign-in page ended on: ", terminator: "")
                text = readLine()
            }
            let reading = GOGStore.readSignIn(text ?? "")
            guard case let .code(code) = reading else {
                switch reading {
                case .signInPage: fail("that is the sign-in page itself; log in on it, then paste the address of the page it ends on")
                case .noCode: fail("that GOG address has no code; paste the address shown right after you log in")
                default: fail("no code in that; paste the whole embed.gog.com address")
                }
            }
            try store.authenticate(code: code)
            print("signed in\(store.username.map { " as \($0)" } ?? "")")
        }
    }

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List the account's games, and where each installed one lives.")
        func run() async throws {
            let store = GOGStore()
            try await store.ensureInstalled()
            guard store.isAuthenticated else { fail("not signed in — run 'peat gog login' first") }
            var installed: [String: String] = [:]
            for b in (try? BottleStore().list()) ?? [] {
                for g in GOGStore.installedGames(driveC: b.driveC) { installed[g.id] = b.name }
            }
            for g in try await store.ownedGames() {
                let mark = installed[g.id].map { "[installed: \($0)] " } ?? ""
                print("\(mark)\(g.id)\t\(g.title)")
            }
        }
    }

    struct Install: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Download a game's Windows build into a bottle (drive_c/Games) and run its GOG setup.")
        @Argument var bottle: String
        @Argument(help: "Product id from 'peat gog list'.") var id: String
        func run() async throws {
            let store = GOGStore()
            try await store.ensureInstalled()
            guard store.isAuthenticated else { fail("not signed in — run 'peat gog login' first") }
            let b = try BottleStore().get(bottle)
            let info = try store.info(id)
            let language = GOGStore.language(for: info.languages)
            if !info.dependencies.isEmpty { _ = try? store.downloadRedists(info.dependencies) { print($0) } }
            let downloadStart = Date()
            let status = try store.install(id, into: b, language: language) { line in
                if !line.contains("[PROGRESS]") || line.contains("= Progress:") { print(line) }
            }
            guard status == 0, store.downloadCompleted(id) else { fail("gogdl download did not finish (exit \(status)); run the same command to resume") }
            guard let game = GOGStore.installedGames(driveC: b.driveC).first(where: { $0.id == id }) else { fail("downloaded, but no goggame-\(id).info turned up in \(b.name)") }
            store.keepManifest(for: game)
            let eng = try EngineStore().engine(b.settings.engineID)
            let runner = WineRunner(engine: eng, bottle: b)
            try await store.runSetup(game, language: language, runner: runner,
                                     onStep: { n, total, label in print("setup \(n)/\(total): \(label)") },
                                     onFailure: { label, code in print("setup: \(label) ended with code \(code); carrying on") })
            GOGStore.recordInstallFiles(for: game, downloadStarted: downloadStart)   // so the app's uninstall keeps what the player adds (#652)
            print("installed \(game.title) into \(b.name): \(game.folder.path)")
        }
    }

    struct Launch: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Launch an installed GOG game in a bottle, with comet and cloud saves unless turned off.")
        @Argument var bottle: String
        @Argument var id: String
        @Option var renderer: PeatKit.Renderer?
        @Flag(help: "Run without comet (no achievements).") var noComet = false
        @Flag(help: "Skip the cloud-save sync before and after.") var noSaves = false
        func run() async throws {
            let store = GOGStore()
            let b = try BottleStore().get(bottle)
            guard let game = GOGStore.installedGames(driveC: b.driveC).first(where: { $0.id == id }),
                  let task = game.launchTask(choice: GOGSettings.load(store).launchChoice[id]),
                  let launch = GOGStore.launch(task, in: game) else { fail("GOG game \(id) is not installed in \(b.name)") }
            let (runner, renderer) = try gameLaunch(in: b, requested: self.renderer, itemID: "gog:\(id)",
                                                    entry: store.databaseEntry(for: game, in: cliGameDB))
            let saves = GOGSaves(store: store)
            let settings = GOGSettings.load(store)   // the game page's choices hold here too
            var folders: [(GOGSaves.Location, URL)] = []
            if !noSaves, !settings.cloudSavesOff.contains(id), store.isAuthenticated, let client = saves.clientID(for: game), let locations = try? saves.locations(clientID: client) {
                folders = locations.compactMap { l in GOGSaves.resolve(l.template, game: game, driveC: b.driveC).map { (l, $0) } }
                for (l, f) in folders { print("saves \(l.name) down: \(Self.describe(saves.sync(game, location: l, folder: f, direction: .download), direction: .download))") }
            }
            var comet: Process?
            if !noComet, settings.cometOff[id] == nil, store.isAuthenticated {
                if let tools = try? await store.ensureComet() { _ = try? await GOGComet.installService(from: tools.service, runner: runner) }
                let log = PeatPaths().logs.appending(path: "comet-\(id).log")
                comet = try? GOGComet(store: store).start(log: log)
                print(comet != nil ? "comet running (log \(log.path))" : "comet did not start; playing without achievements")
            }
            let result: LaunchResult
            do {
                result = try await runner.start(launch.executable, arguments: launch.arguments, renderer: renderer,
                                                workingDirectory: launch.workingDirectory)
            } catch {
                GOGComet(store: store).stop(comet)   // it would hold port 9977 and its copy of the tokens
                throw error
            }
            print("exit=\(result.exitStatus) — log: \(result.log.path)")
            // A launcher task hands over to another program in the folder and exits: the session
            // lasts while any of them runs in this bottle, so comet and the save upload wait for
            // the game itself.
            let markers = game.sessionMarkers(launching: launch.executable)
            var handedOver = false
            for _ in 0..<5 {   // the program it hands to can take a moment to appear
                if !SessionWatch.pids(ofPrefix: b.url, markers: markers).isEmpty { handedOver = true; break }
                try await Task.sleep(for: .seconds(2))
            }
            if handedOver {
                print("the game is still running (handed over from \(launch.executable.lastPathComponent)); waiting for it to close")
                while !SessionWatch.pids(ofPrefix: b.url, markers: markers).isEmpty {
                    try await Task.sleep(for: .seconds(2))
                }
            }
            GOGComet(store: store).stop(comet)
            for (l, f) in folders { print("saves \(l.name) up: \(Self.describe(saves.sync(game, location: l, folder: f, direction: .upload), direction: .upload))") }
        }

        static func describe(_ outcome: GOGSaves.Outcome, direction: GOGSaves.Direction) -> String {
            switch outcome {
            case .synced: return "synced"
            case .conflict: return "both copies changed, nothing moved; play from the app to choose which to keep"
            case .refused:
                return direction == .upload
                    ? "GOG's cloud has newer saves, nothing uploaded; they come down at the next play"
                    : "this Mac's saves are newer, nothing downloaded; they go up after the game"
            case .failed(let why): return "failed (\(why))"
            }
        }
    }
}

// MARK: - peat library / play (highball#432)

/// The library as the app builds it, read from disk: the environments' Steam games, installed and
/// owned, Steam for Mac's installs, Battle.net's installs, the GOG games in the environments, the
/// programs added by hand, and with `epic` the Epic account's games, which asks legendary, and the
/// GOG games' names and covers, which may ask GOG's database. Not-installed games are homed as the app homes them (AppState's
/// defaultBottle: the Games environment, else the first with Steam, else the first).
func currentLibrary(paths: PeatPaths, epic: Bool) -> [LibraryItem] {
    let bottles = (try? BottleStore(paths: paths).list()) ?? []
    let steam = Dictionary(bottles.map { ($0.name, SteamLibrary.games(in: $0)) }, uniquingKeysWith: { a, _ in a })
    let owned = Dictionary(bottles.map { ($0.name, SteamOwnedLibrary.games(in: $0)) }, uniquingKeysWith: { a, _ in a })
    var epicOwned: [EpicStore.Game] = [], epicInstalls: [String: String] = [:]
    let store = EpicStore(paths: paths)
    if epic, store.isAuthenticated {
        epicOwned = (try? store.ownedGames()) ?? []
        epicInstalls = EpicStore.installMap((try? store.installedGames()) ?? [])
    }
    let hasSteam = { (b: PeatKit.Bottle) in
        FileManager.default.fileExists(atPath: b.driveC.appending(path: "Program Files (x86)/Steam/steam.exe").path)
    }
    let home = bottles.first { $0.name == "Games" } ?? bottles.first(where: hasSteam) ?? bottles.first
    let battleNet = Dictionary(bottles.map { ($0.name, BattleNetLibrary.games(in: $0)) }, uniquingKeysWith: { a, _ in a })
    // GOG as the app reads it: installs from disk, and the launch choices that decide which
    // programs added by hand its tiles stand for, so both list the same ids.
    let gogStore = GOGStore(paths: paths)
    let gogInstalled = Dictionary(bottles.map { ($0.name, GOGStore.installedGames(driveC: $0.driveC)) }, uniquingKeysWith: { a, _ in a })
    // The owned list the app saved, then installed games it doesn't hold (an offline installer's).
    var gogGames: [GOGStore.Game] = []
    if epic {
        let owned = gogStore.isAuthenticated ? GOGStore.lastSeenOwnedGames(home: paths.home) : []
        let installedOnly = Set(gogInstalled.values.joined().map(\.id)).subtracting(owned.map(\.id))
        gogGames = owned + installedOnly.sorted().compactMap { gogStore.game($0) }
    }
    return LibraryIndex.build(bottles: bottles, steamByBottle: steam, steamOwnedByBottle: owned,
                              macInstalled: MacSteam.installedGames(), epicOwned: epicOwned, epicInstalls: epicInstalls,
                              gogGames: gogGames, gogInstalledByBottle: gogInstalled,
                              gogLaunchChoice: GOGSettings.load(gogStore).launchChoice,
                              battleNetByBottle: battleNet,
                              plays: LibraryStore(paths: paths).load(), defaultBottle: home?.name,
                              pinExists: { b, pin in FileManager.default.fileExists(atPath: pin.executableURL(driveC: b.driveC).path) })
}

/// Everything Peat started, ended in one go: what a frontend runs when it closes (highball#432),
/// since it knows games by id and has no idea which environment holds which. Every environment
/// with a live Wine server is stopped the way Stop all processes does it, then the app is asked
/// to quit, as Quit in its menu would. Nothing outside Peat's environments is touched.
struct QuitCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "quit",
        abstract: "Stop every program running in Peat's environments, Steam included, and quit Peat.",
        discussion: "For frontends such as ES-DE on exit. --keep-app leaves the Peat app open.")
    @Flag(help: "Stop the environments but leave the Peat app running.") var keepApp = false

    func run() async throws {
        let paths = PeatPaths()
        let engines = EngineStore(paths: paths)
        for b in (try? BottleStore(paths: paths).list()) ?? [] where ProcessTable.liveServer(forPrefix: b.url) != nil {
            guard let eng = try? engines.engine(b.settings.engineID) else { continue }
            _ = try? WineRunner(paths: paths, engine: eng, bottle: b).kill()
            print("stopped \(b.name)")
        }
        guard !keepApp else { return }
        let quit = Process()
        quit.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        quit.arguments = ["-e", "if application id \"\(PeatIdentity.bundleID)\" is running then tell application id \"\(PeatIdentity.bundleID)\" to quit"]
        try? quit.run()
        quit.waitUntilExit()
    }
}

struct LibraryCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "library",
        abstract: "List the library's games with the ids `peat play` takes.",
        discussion: "Each line lists the ID, name, environment and installation status, separated by tabs. Games waiting on their launcher remain installed. JSON marks them with needsSteamUpdate or needsBattleNetAttention.")
    @Flag(help: "Only installed games, including those waiting for a Steam update.") var installed = false
    @Flag(help: "Print JSON instead of lines.") var json = false

    func run() async throws {
        let paths = PeatPaths()
        let names = NameStore(paths: paths).names()
        let hiddenIDs = LibraryStore(paths: paths).hiddenIDs()
        let entries = currentLibrary(paths: paths, epic: true)
            .filter { !installed || $0.installedAnywhere }
            .map { LibraryListing.entry($0, title: NameStore.name(for: $0.id, in: names) ?? $0.title,
                                        hidden: LibraryStore.isHidden($0.id, in: hiddenIDs)) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        if json {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try enc.encode(entries), as: UTF8.self))
        } else {
            for entry in entries { print(LibraryListing.line(entry)) }
        }
    }
}

struct Play: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Start a library game through the Peat app, as its Play button does.",
        discussion: """
            The id is one `peat library` lists: steam:<appid>, epic:<app name>, gog:<product id>, \
            pin:<environment>:<uuid> or battlenet:<product code>, and launcher:<id> opens a launcher. Peat starts it with \
            the game's own settings and stays in the background, the way a game's Mac app does. \
            With --wait the command returns once the game has quit, for frontends such as ES-DE, \
            and Peat and Steam keep running. A game that isn't installed fails the command at once, \
            with or without --wait, after Peat shows what it can do with it. It follows the games Peat runs in its \
            environments and the Mac builds it starts, Steam for Mac's included.
            """)
    @Argument(help: "The game's library id, as `peat library` lists it (for example steam:620).") var id: String
    @Flag(help: "Return only once the game has quit.") var wait = false
    @Option(help: "With --wait, how many seconds the game has to start before the command gives up.") var startTimeout: Int = 600

    func run() async throws {
        guard let target = PlayLink.Target(libraryID: id) else {
            fail("\(id) is not a library id. `peat library` lists them: steam:<appid>, epic:<app name>, gog:<product id>, pin:<environment>:<uuid>, battlenet:<product code>.")
        }
        let paths = PeatPaths()
        // A typo fails here and now, not as an alert in the app and a wait that never ends.
        var notInstalled = false
        switch target {
        case .launcher:
            break
        case let .epic(name):
            let store = EpicStore(paths: paths)
            guard store.isAuthenticated, EpicStore.installMap((try? store.installedGames()) ?? [])[name] != nil else {
                fail("\(id) is not an installed Epic game in this Peat. `peat library --installed` lists what can be played.")
            }
        case .steam, .gog, .pin, .battlenet:
            guard let item = currentLibrary(paths: paths, epic: false).first(where: { $0.id == target.libraryID }) else {
                fail("\(id) is not in this Peat's library. `peat library` lists the ids.")
            }
            if let issue = item.installationIssue, !item.installedOnMac {
                let environment = item.bottleName ?? "Peat"
                switch issue {
                case .steamUpdate:
                    fail("\(id) is installed but needs an update. Open Steam in '\(environment)' and finish the update under Downloads.")
                case .battleNetAttention:
                    fail("\(id) is installed. Open Battle.net in '\(environment)' to check for updates or repairs before playing.")
                }
            }
            notInstalled = !item.installedAnywhere
        }
        // The link the game's Mac app opens, with this install's token, so the app starts it
        // without asking; -g keeps Peat behind the game (MacAppStub.launchScript).
        let url = PlayLink.url(for: target, token: PlayLink.token(in: paths))
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g"] + (InstalledPeat.enclosingApp().map { ["-a", $0.path] } ?? []) + [url.absoluteString]
        try open.run()
        open.waitUntilExit()
        guard open.terminationStatus == 0 else { fail("macOS could not open the Peat app (open exited with \(open.terminationStatus))") }
        // A game that isn't installed never starts: the app asks about it in its window, and the
        // wait used to run to --start-timeout. The question is up, so stop here, with or without
        // --wait, so a script sees the failure in the exit status (highball#432).
        if notInstalled { fail("\(id) is not installed, so it won't start. Peat shows what it can do with it in its window.") }
        guard wait else { return }
        if case .launcher = target { return }   // a launcher is not a game the app follows

        let started = Date()
        var phase = PlayWait.Phase.starting
        while true {
            try await Task.sleep(for: .seconds(2))
            switch PlayWait.step(phase, id: target.libraryID, running: RunningGames.current(paths: paths),
                                 waited: Date().timeIntervalSince(started), startTimeout: TimeInterval(startTimeout)) {
            case .keepWaiting(let next): phase = next
            case .ended: return
            case .neverStarted: fail("\(id) did not start within \(startTimeout) s. Peat may be asking something in its window.")
            }
        }
    }
}

struct BugReportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "bugreport", abstract: "Print a pre-filled GitHub bug-report URL (system info + newest log tail).")
    func run() async throws {
        print(BugReport.url(version: "CLI").absoluteString)
    }
}

extension PeatKit.Renderer: ExpressibleByArgument {}


struct Config: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Where Peat keeps engines and environments (#24): `config` shows it, `config home <folder>` moves there, `config home --default` goes back.")
    @Argument(help: "'home' to change the location.") var setting: String?
    @Argument(help: "A folder Peat can keep data in, or --default.") var value: String?
    @Flag(name: .customLong("default"), help: "Back to the default data directory for this build.") var useDefault = false

    func run() async throws {
        let paths = PeatPaths()
        guard let setting else {
            let source = switch paths.homeSource {
            case .standard: "default"
            case .configured: "chosen"
            case .environment: "PEAT_HOME"
            case .explicit: "explicit"
            }
            print("home: \(paths.home.path) (\(source))")
            if let missing = paths.unavailableConfiguredHome { print("chosen location not available right now: \(missing.path); running on the default meanwhile") }
            return
        }
        guard setting == "home" else { throw ValidationError("unknown setting \(setting); only 'home'") }
        guard paths.homeSource != .environment else {
            throw ValidationError("Unset PEAT_HOME before changing the saved location.")
        }
        if useDefault {
            let target = PeatPaths.defaultHome
            if paths.home.standardizedFileURL != target.standardizedFileURL, paths.hasData {
                print("moving data back to \(target.path)…"); try moveHomePrinting(from: paths.home, to: target)
            }
            try PeatPaths.setConfiguredHome(nil); print("home: \(target.path) (default)"); return
        }
        guard let value else { throw ValidationError("usage: peat config home <folder> | --default") }
        let target = URL(fileURLWithPath: value, isDirectory: true)
        if let why = PeatPaths.locationProblem(target) { throw ValidationError(why) }
        if let warning = PeatPaths.locationWarning(target) { print("warning: \(warning)") }
        if paths.hasData, target.standardizedFileURL != paths.home.standardizedFileURL {
            print("moving engines, environments and downloads to \(target.path)…")
            try moveHomePrinting(from: paths.home, to: target)
        }
        try PeatPaths.setConfiguredHome(target)
        print("home: \(target.path). Relaunch the Peat app to use it.")
    }
}

private func moveHomePrinting(from source: URL, to target: URL) throws {
    var last = ""
    try HomeMove.move(from: source, to: target) { name, _, _ in
        if name != last { last = name; print("  \(name)") }
    }
}
