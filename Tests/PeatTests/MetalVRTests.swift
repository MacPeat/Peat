import XCTest
@testable import PeatKit

final class MetalVRTests: XCTestCase {
    private func write(_ text: String, to file: URL, executable: Bool = false) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
    }

    /// Keep the native daemon and Windows registry local to a disposable environment.
    /// No headset, network listener or Wine installation is needed for these tests.
    private func fixture(native: Bool = true) throws -> WineRunner {
        let home = FileManager.default.temporaryDirectory.appending(path: "VR 测试 \(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let paths = PeatPaths(home: home)
        let manifest = try XCTUnwrap(BundledData.shared.engines.first { $0.family == .metalSharp && $0.isNativeARM64 == native })
        let engine = InstalledEngine(manifest: manifest, root: paths.engine(manifest.id))
        let bottle = Bottle(url: paths.bottle("Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
        try FileManager.default.createDirectory(at: bottle.driveC, withIntermediateDirectories: true)
        try bottle.save()
        let lib = engine.engineDir.appending(path: "lib")
        try write("{}", to: lib.appending(path: "metalvr/x86_64-windows/metalvr_openxr.json"))
        try write("", to: lib.appending(path: "metalvr/x86_64-windows/metalvr_openxr.dll"))
        let base = native ? "mullion/aarch64" : "dxmt/x86_64"
        try write("", to: lib.appending(path: "\(base)-unix/winemetal.so"))
        for dll in ["dxgi.dll", "d3d11.dll", "d3d12.dll"] {
            try write("", to: lib.appending(path: "\(base)-windows/\(dll)"))
        }
        try write(#"""
            #!/bin/sh
            echo "[metalvrd] listening on 127.0.0.1:37913, driver 'sim'"
            exec /bin/sleep 10
            """#, to: engine.binDir.appending(path: "metalvrd"), executable: true)
        try write(#"""
            #!/bin/sh
            set -eu
            [ "$1" = reg ]
            for last do :; done
            [ "$last" = /reg:64 ]
            runtime="$WINEPREFIX/ActiveRuntime"
            case "$2" in
              export)
                path=$(printf '%s' "$4" | /usr/bin/sed 's/^Z://;s|\\|/|g')
                {
                  printf '[%s]\r\n' "$3" "$3\OpenXR\1"
                  if [ -f "$runtime" ]; then
                    printf '"ActiveRuntime"="%s"\r\n' "$(/usr/bin/sed 's|\\|\\\\|g' "$runtime")"
                  fi
                } | /usr/bin/iconv -f UTF-8 -t UTF-16 > "$path" ;;
              add) [ "$5" = ActiveRuntime ] && [ ! -e "$runtime" ] && printf '%s' "$9" > "$runtime" ;;
              delete) [ "$5" = ActiveRuntime ] && /bin/rm "$runtime" ;;
              *) exit 2 ;;
            esac
            """#, to: engine.wineBinary, executable: true)
        return WineRunner(paths: paths, engine: engine, bottle: bottle)
    }

    func testInstalledBundlesOnlyAndNoAutomaticSelection() throws {
        for native in [true, false] {
            let runner = try fixture(native: native)
            let engine = runner.engine, bottle = runner.bottle
            let runtime = try XCTUnwrap(engine.metalVR)
            XCTAssertFalse(engine.manifest.graphicsChoices(in: engine.rendererStore).contains { $0.mode == .metalvr })
            let choice = try XCTUnwrap(engine.graphicsChoices.first { $0.mode == .metalvr })
            XCTAssertEqual(choice.name, "Mullion + MetalVR")
            XCTAssertNil(choice.download)
            XCTAssertEqual(Renderer.defaultMode(for: engine), .mullion)
            XCTAssertEqual(Renderer.forDirect3D12Only(chosen: .metalvr, engine: engine), .metalvr)
            XCTAssertFalse(engine.manifest.adapter.fallbackOrder.contains(.metalvr))
            XCTAssertEqual(try JSONDecoder().decode(Renderer.self, from: Data(#""metalvr""#.utf8)), .metalvr)
            let normal = try bottle.environment(engine: engine, renderer: .mullion)
            XCTAssertNil(normal["MULLION_METALVR"])
            XCTAssertEqual(SteamRestart.rendererName(ofLive: normal), "mullion")
            let vr = try bottle.environment(engine: engine, renderer: .metalvr, extra: [
                "WINEPREFIX": "/unrelated", "GRAPHICS_BACKEND": "dxvk", "DXMT_RUNTIME_DIR": "/other",
                "XR_RUNTIME_JSON": "wrong.json", "MULLION_METALVR": "0", "METALVR_PORT": "10"
            ])
            XCTAssertEqual(vr["WINEPREFIX"], bottle.url.path)
            XCTAssertEqual(vr["GRAPHICS_BACKEND"], "dxmt")
            XCTAssertEqual(vr["MULLION_METALVR"], "1")
            XCTAssertEqual(vr["METALVR_PORT"], "37913")
            XCTAssertEqual(vr["METALVR_HEADSET_WAIT"], "15")
            XCTAssertEqual(vr["DXMT_WINEMETAL_UNIXLIB"], "winemetal.so")
            XCTAssertEqual(vr["DXMT_RUNTIME_DIR"], engine.engineDir.appending(path: native ? "lib/mullion" : "lib/dxmt").path)
            XCTAssertNil(vr["XR_RUNTIME_JSON"])
            XCTAssertNil(vr["WINEDLLPATH_PREPEND"])
            XCTAssertFalse(WineRunner.headerSwitchLines(vr).contains(runner.paths.home.path))
            XCTAssertEqual(SteamRestart.rendererName(ofLive: vr), "metalvr")
            XCTAssertNotNil(SteamRestart.reason(live: normal, wanted: vr, wantedRenderer: "metalvr"))
            XCTAssertNotNil(SteamRestart.reason(live: vr, wanted: normal, wantedRenderer: "mullion"))
            XCTAssertNil(SteamRestart.reason(live: vr, wanted: vr, wantedRenderer: "metalvr"))
            for key in ["DXMT_RUNTIME_DIR", "DXMT_WINEMETAL_UNIXLIB", "METALVR_PORT"] {
                XCTAssertNotNil(SteamRestart.reason(live: vr.filter { $0.key != key }, wanted: vr, wantedRenderer: "metalvr"))
            }
            for file in [runtime.server, runtime.manifest, runtime.manifest.deletingPathExtension().appendingPathExtension("dll"),
                         runtime.mullion.appending(path: native ? "aarch64-windows/d3d11.dll" : "x86_64-windows/d3d11.dll")] {
                let moved = file.appendingPathExtension("missing")
                try FileManager.default.moveItem(at: file, to: moved)
                XCTAssertEqual(Renderer.metalvr.availability(in: engine), .notShipped)
                XCTAssertFalse(engine.graphicsChoices.contains { $0.mode == .metalvr })
                XCTAssertThrowsError(try Renderer.metalvr.environment(engine: engine))
                try FileManager.default.moveItem(at: moved, to: file)
            }
        }
        let data = try BundledData.shared
        for manifest in data.engines where manifest.family != .metalSharp {
            XCTAssertNil(manifest.adapter.source(for: .metalvr))
        }
        var overlay = try XCTUnwrap(data.rendererPackages.first { $0.mode == .mullion }?.manifest)
        overlay.renderer = .metalvr
        XCTAssertThrowsError(try overlay.validate())
    }

    func testOnlyNamedALVRClientsMayBeTrusted() throws {
        let config = URL(fileURLWithPath: "/tmp/vr test")
        let driver = MetalVRRuntime.Driver.alvr
        XCTAssertEqual(try driver.arguments(trust: " 1234.client.local. ", config: config),
                       ["--driver", "alvr", "--port", "37913", "--config-dir", config.path, "--trust", "1234.client.local."])
        for invalid in ["", " ", "*", "...", "--all", "a b", "a\nb", String(repeating: "a", count: 254)] {
            XCTAssertThrowsError(try driver.arguments(trust: invalid, config: config))
        }
        for other in MetalVRRuntime.Driver.allCases where other != .alvr {
            XCTAssertThrowsError(try other.arguments(trust: "client.wired", config: config))
            XCTAssertFalse(try other.arguments(trust: "", config: config).contains("--trust"))
        }
    }

    func testRegistryParserRequiresTheCorrectKeyAndType() throws {
        let manifest = URL(fileURLWithPath: "/Users/玩家/VR app/runtime.json")
        let root = #"[HKEY_LOCAL_MACHINE\Software\Khronos]"# + "\r\n"
        let key = #"[HKEY_LOCAL_MACHINE\SOFTWARE\Khronos\OpenXR\1]"# + "\r\n"
        let matching = #""activeruntime"="Z:\\Users\\玩家\\VR app\\runtime.json""#
        XCTAssertThrowsError(try MetalVRRegistration.value(in: "malformed export", manifest: manifest))
        XCTAssertEqual(try MetalVRRegistration.value(in: root + matching, manifest: manifest), .missing)
        XCTAssertEqual(try MetalVRRegistration.value(in: root + key + matching, manifest: manifest), .matching)
        XCTAssertEqual(try MetalVRRegistration.value(in: root + key + #""ActiveRuntime"=hex(2):00"#, manifest: manifest), .other)
    }

    func testRegistrationStaysInTheOriginalPrefix() async throws {
        let original = try fixture()
        var bottle = original.bottle
        let other = original.paths.bottle("Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        bottle.settings.environment["WINEPREFIX"] = other.path
        let runner = WineRunner(paths: original.paths, engine: original.engine, bottle: bottle)
        let manifest = try XCTUnwrap(original.engine.metalVR?.manifest)
        let registration = try MetalVRRegistration(runner: runner, manifest: manifest)
        let ownsValue = try await registration.activate()
        XCTAssertTrue(ownsValue)
        let value = bottle.url.appending(path: "ActiveRuntime")
        XCTAssertTrue(FileManager.default.fileExists(atPath: value.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.appending(path: "ActiveRuntime").path))
        try FileManager.default.moveItem(at: bottle.url, to: original.paths.bottle("Moved"))
        try write(MetalVRRuntime.windowsPath(manifest), to: value)
        do {
            try await registration.deactivate()
            XCTFail("Cleanup must not launch Wine in a replacement environment")
        } catch { XCTAssertTrue(FileManager.default.fileExists(atPath: value.path)) }
    }

    @MainActor
    func testServerFailureDoesNotRegisterOrLaunch() async throws {
        let runner = try fixture()
        let server = MetalVRServer()
        let executable = try XCTUnwrap(runner.engine.metalVR?.server)
        try write("#!/bin/sh\nexit 1\n", to: executable, executable: true)
        do {
            try await server.serve(runner, driver: .sim) { XCTFail("Server did not start") }
            XCTFail("Expected failure before registration")
        } catch { XCTAssertEqual(server.phase, .idle) }
        XCTAssertFalse(runner.bottle.metalVRInUse)
        XCTAssertFalse(runner.bottle.metalVRReady)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runner.bottle.url.appending(path: "ActiveRuntime").path))
        do {
            _ = try await runner.run(["cmd"], renderer: .metalvr)
            XCTFail("A command-line launch also requires a live session")
        } catch { XCTAssertTrue(String(describing: error).contains("MetalVR")) }
    }

    @MainActor
    func testCancellationCleansUpTheRegistration() async throws {
        let runner = try fixture()
        let server = MetalVRServer()
        let (ready, signal) = AsyncStream<Void>.makeStream()
        let serving = Task {
            defer { signal.finish() }
            try await server.serve(runner, driver: .sim) { signal.yield(()) }
        }
        for await _ in ready {
            XCTAssertTrue(runner.bottle.metalVRReady)
            serving.cancel()
            break
        }
        do {
            try await serving.value
            XCTFail("Expected the session to be cancelled")
        } catch is CancellationError { }
        XCTAssertEqual(server.phase, .idle)
        XCTAssertFalse(runner.bottle.metalVRInUse)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runner.bottle.url.appending(path: "ActiveRuntime").path))
    }

    @MainActor
    func testSessionOwnsRegistrationOnlyWhileReady() async throws {
        let runner = try fixture()
        let server = MetalVRServer()
        let store = BottleStore(paths: runner.paths)
        let bottle = runner.bottle
        let runtime = bottle.url.appending(path: "ActiveRuntime")
        XCTAssertThrowsError(try runner.requireMetalVRServer(for: .metalvr))
        XCTAssertNoThrow(try runner.requireMetalVRServer(for: .mullion))
        var ready = false
        func checkSession() {
            ready = true
            XCTAssertEqual(server.phase, .running)
            XCTAssertEqual(server.bottleName, bottle.name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: runtime.path))
            XCTAssertNoThrow(try runner.requireMetalVRServer(for: .metalvr))
            XCTAssertThrowsError(try bottle.requireMetalVRStopped())
            XCTAssertThrowsError(try store.duplicate(bottle.name))
            XCTAssertThrowsError(try store.delete(bottle.name))
            server.stop()
            XCTAssertFalse(bottle.metalVRReady)
            XCTAssertTrue(bottle.metalVRInUse, "Cleanup still owns the environment")
        }
        try await server.serve(runner, driver: .sim, onReady: checkSession)
        XCTAssertTrue(ready)
        XCTAssertEqual(server.phase, .idle)
        XCTAssertNil(server.bottleName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runtime.path))
        XCTAssertThrowsError(try runner.requireMetalVRServer(for: .metalvr), "An unlocked file cannot authorize a launch")
        XCTAssertNoThrow(try bottle.requireMetalVRStopped())
    }

    @MainActor
    func testServerPreservesForeignAndPreexistingRegistrations() async throws {
        let runner = try fixture()
        let server = MetalVRServer()
        let value = runner.bottle.url.appending(path: "ActiveRuntime")
        let matching = MetalVRRuntime.windowsPath(try XCTUnwrap(runner.engine.metalVR).manifest)
        let other = #"C:\Other\runtime.json"#
        try write(other, to: value)
        do {
            try await server.serve(runner, driver: .sim) { XCTFail("Conflicting runtime"); server.stop() }
            XCTFail("Expected a conflict")
        } catch { XCTAssertEqual(server.phase, .idle) }
        XCTAssertEqual(try String(contentsOf: value, encoding: .utf8), other)
        try write(matching, to: value)
        try await server.serve(runner, driver: .sim) { server.stop() }
        XCTAssertEqual(try String(contentsOf: value, encoding: .utf8), matching)
        try FileManager.default.removeItem(at: value)
        try await server.serve(runner, driver: .sim) {
            do { try Data(other.utf8).write(to: value) }
            catch { XCTFail("Could not change the live runtime: \(error)") }
            server.stop()
        }
        XCTAssertEqual(try String(contentsOf: value, encoding: .utf8), other)
    }
}
