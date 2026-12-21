import CryptoKit
import Foundation

/// A reviewed source file and its execution plan. The runner only receives the resolved
/// recipe. Exporting always keeps catalog keys, annotations and verification history.
public struct RecipeDocument: Identifiable, Sendable {
    public static let version = 1
    public static let byteLimit = 1_048_576
    public let source: Data
    public let resolved: Data
    public let recipe: Recipe
    public var id: String { recipe.id }
    /// Tracks the reviewed revision applied to an environment across reimports.
    public let revision: String

    private typealias Object = BundledData.Object

    init(_ data: Data, profiles: Set<String>, installers: BundledData.Object, importing: Bool = false) throws {
        guard data.count <= Self.byteLimit else { throw PeatError.invalid("Recipe exceeds 1 MiB.") }
        guard var input = try JSONSerialization.jsonObject(with: data) as? Object else {
            throw PeatError.invalid("Expected one recipe object.")
        }
        let legacy = input["schemaVersion"] == nil
        if legacy {
            input["schemaVersion"] = Self.version
            // Some Highball exports used a date instead of a verification record.
            if let date = input["lastVerified"] as? String { input["lastVerified"] = ["date": date] }
        }
        guard let version = input["schemaVersion"] as? NSNumber, !version.isBoolean,
              version == NSNumber(value: Self.version) else {
            throw PeatError.invalid("Unsupported recipe schemaVersion. Expected \(Self.version).")
        }
        guard let id = input["id"] as? String, Self.validID(id) else {
            throw PeatError.invalid("Invalid recipe id. Use lowercase letters, digits, dots, underscores or hyphens.")
        }
        try Self.checkShape(&input, legacyInstallers: legacy && importing ? installers : nil)
        source = try JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard source.count <= Self.byteLimit else { throw PeatError.invalid("Formatted recipe exceeds 1 MiB.") }
        revision = Data(SHA256.hash(data: source)).base64EncodedString()

        // Resolved CLI output is a diagnostic format, not a v1 source file.
        input.removeValue(forKey: "$schema")
        input.removeValue(forKey: "schemaVersion")
        let plan = try BundledData.resolve(input, id: id, profiles: profiles, installers: installers)
        resolved = try BundledData.json(plan)
        do {
            recipe = try JSONDecoder.peat.decode(Recipe.self, from: resolved)
        } catch DecodingError.keyNotFound(let key, let context) {
            throw PeatError.invalid("Missing field \(Self.field(context.codingPath + [key])).")
        } catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context),
                DecodingError.dataCorrupted(let context) {
            throw PeatError.invalid("Invalid value for \(Self.field(context.codingPath)). \(context.debugDescription)")
        }
        try Self.validate(recipe)
        if let preview = recipe.route { try Self.validate(preview) }
    }

    func checkReferences(in recipes: [String: Recipe]) throws {
        if let existing = recipes[id], existing.kind != recipe.kind {
            throw PeatError.invalid("\(id) is already a \(existing.kind.rawValue) recipe.")
        }
        var seen = Set<String>()
        for key in recipe.requires ?? [] {
            guard key != id, seen.insert(key).inserted, let dependency = recipes[key], dependency.kind != .game else {
                throw PeatError.invalid("\(id) requires a unique built-in launcher or tweak, got '\(key)'.")
            }
        }
    }

    static func validID(_ value: String) -> Bool {
        value.range(of: #"\A[a-z0-9][a-z0-9._-]{0,127}\z"#, options: .regularExpression) != nil
    }

    private static func field(_ path: [any CodingKey]) -> String {
        path.reduce("recipe") { name, key in
            name + (key.intValue.map { "[\($0)]" } ?? ".\(key.stringValue)")
        }
    }

    // Mirror schemas/recipe-v1.schema.json. Codable checks field types and required
    // values, but silently skips misspelled or out-of-place keys by default.
    private static let stepKeys: [String: Set<String>] = [
        "installer": ["package", "arguments", "label", "slow", "okExitCodes", "msi", "note"],
        "registry": ["key", "name", "valueType", "data"],
        "winetricks": ["verbs", "slow"],
        "environment": ["name", "value", "note"],
        "renderer": ["renderer"],
        "sync": ["sync"],
        "winver": ["winver"],
        "file": ["path", "contents"],
        "copy": ["from", "to", "asNative"],
        "pin": ["pin"],
        "note": ["text"],
        "dlloverride": ["value"],
        "framecap": ["value"],
        "dxvkconfig": ["exe", "options"]
    ]

    private static func check(_ object: Object, keys: Set<String>, at path: String,
                              nullable: Set<String> = []) throws {
        for (key, value) in object {
            guard keys.contains(key) else { throw PeatError.invalid("Unknown field \(path).\(key).") }
            if value is NSNull, !nullable.contains(key) { throw PeatError.invalid("\(path).\(key) cannot be null.") }
            if let string = value as? String, string.utf8.contains(0) {
                throw PeatError.invalid("Invalid NUL in \(path).\(key).")
            }
        }
    }

    private static func checkShape(_ input: inout Object, legacyInstallers: Object?) throws {
        let route: Set<String> = ["steps", "renderer", "gameRenderer", "engine", "minMemoryGB", "lastVerified", "knownIssues"]
        let root = route.union(["schemaVersion", "$schema", "kind", "id", "title", "requires", "optIn",
                                "flaky", "blocked", "installedMarkers", "previewRoute"])
        try check(input, keys: root, at: "recipe", nullable: ["engine", "renderer", "lastVerified"])
        if let hint = input["$schema"], !(hint is String) { throw PeatError.invalid("Expected a string for $schema.") }
        if let blocked = input["blocked"] as? Object { try check(blocked, keys: ["reason", "tracking"], at: "blocked") }
        if let flaky = input["flaky"] as? Object { try check(flaky, keys: ["reason"], at: "flaky") }
        for marker in input["installedMarkers"] as? [Object] ?? [] {
            try check(marker, keys: marker["file"] == nil ? ["registry", "value", "equals", "min"] : ["file"], at: "installedMarkers")
        }
        try checkRoute(&input, at: "recipe", legacyInstallers: legacyInstallers)
        if var preview = input["previewRoute"] as? Object {
            try check(preview, keys: route.union(["note", "verified"]), at: "previewRoute", nullable: ["renderer", "lastVerified"])
            if let info = preview["verified"] as? Object { try check(info, keys: ["chip", "macos", "engine", "fps"], at: "verified") }
            try checkRoute(&preview, at: "previewRoute", legacyInstallers: legacyInstallers)
            input["previewRoute"] = preview
        }
    }

    private static func checkRoute(_ route: inout Object, at path: String, legacyInstallers: Object?) throws {
        if let record = route["lastVerified"], !(record is NSNull) {
            guard let object = record as? Object else { throw PeatError.invalid("Expected an object for \(path).lastVerified.") }
            try check(object, keys: ["date", "engine", "macos", "chip", "result"], at: "\(path).lastVerified")
        }
        for issue in route["knownIssues"] as? [Object] ?? [] {
            try check(issue, keys: ["symptom", "cause", "fix"], at: "\(path).knownIssues")
        }
        guard var steps = route["steps"] as? [Object], (1...256).contains(steps.count) else {
            throw PeatError.invalid("\(path).steps must contain 1 to 256 steps.")
        }
        for i in steps.indices {
            let at = "\(path).steps[\(i)]"
            guard let type = steps[i]["type"] as? String, let keys = stepKeys[type] else {
                throw PeatError.invalid("Missing or unknown step type at \(at).")
            }
            // Accept old 'recipe show --json' output only for an exact catalog match.
            if type == "installer", let installers = legacyInstallers, let url = steps[i]["url"] as? String,
               steps[i]["package"] == nil,
               let match = installers.first(where: { _, value in
                   guard let source = value as? Object, source["url"] as? String == url else { return false }
                   return (source["sha256"] as? NSObject)?.isEqual(steps[i]["sha256"] ?? NSNull()) == true
               }) {
                steps[i]["package"] = match.key
                steps[i].removeValue(forKey: "url")
                steps[i].removeValue(forKey: "sha256")
            }
            try check(steps[i], keys: keys.union(["type"]), at: at)
            for key in ["msi", "asNative"] where steps[i][key] != nil {
                guard (steps[i][key] as? NSNumber)?.isBoolean == true else { throw PeatError.invalid("Expected a boolean at \(at).\(key).") }
            }
            if let note = steps[i]["note"], (note as? String)?.isBlank != false { throw PeatError.invalid("Invalid note at \(at).") }
            if let pin = steps[i]["pin"] as? Object {
                try check(pin, keys: ["id", "name", "path", "arguments", "environment", "renderer"], at: "\(at).pin")
            }
        }
        route["steps"] = steps
    }

    private static func validate(_ recipe: Recipe) throws {
        guard !recipe.title.isBlank, recipe.kind == .game || (recipe.gameRenderer == nil && recipe.previewRoute == nil) else {
            throw PeatError.invalid("A title is required. Only games can set gameRenderer or previewRoute.")
        }
        if let memory = recipe.minMemoryGB, !(1...65536).contains(memory) { throw PeatError.invalid("Invalid minMemoryGB.") }
        let labels = [recipe.blocked?.reason, recipe.flaky?.reason, recipe.lastVerified?.date, recipe.previewRoute?.note]
        guard !labels.contains(where: { $0?.isBlank == true }), !(recipe.knownIssues ?? []).contains(where: { $0.symptom.isBlank }) else {
            throw PeatError.invalid("Empty recipe metadata.")
        }
        for marker in recipe.installedMarkers ?? [] {
            if let file = marker.file { try checkPath(file) }
            else if marker.registry?.isBlank != false || marker.value == nil || !(0...Int(UInt32.max)).contains(marker.min ?? 0) {
                throw PeatError.invalid("Invalid registry marker.")
            }
        }
        for (i, step) in recipe.steps.enumerated() {
            let invalid = PeatError.invalid("\(recipe.id) has an invalid value at step \(i + 1).")
            switch step {
            case let .environment(name, value):
                try checkVariable(name, value)
            case let .file(path, _):
                try checkPath(path)
            case let .copy(from, to, _):
                try checkPath(from)
                try checkPath(to)
            case let .pin(pin):
                try checkPath(pin.path)
                guard !pin.name.isBlank, !pin.arguments.contains(where: { $0.utf8.contains(0) }) else { throw invalid }
                for (key, value) in pin.environment { try checkVariable(key, value) }
            case let .winetricks(verbs, slow):
                guard !verbs.isEmpty, slow?.isBlank != true, verbs.allSatisfy({
                    $0.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil
                }) else { throw invalid }
            case let .registry(key, _, type, _):
                guard validKey(key), ["REG_SZ", "REG_DWORD"].contains(type) else { throw invalid }
            case let .installer(_, _, arguments, label, slow, _):
                guard !label.isBlank, slow?.isBlank != true, !arguments.contains(where: { $0.utf8.contains(0) }) else { throw invalid }
            case let .dxvkConfig(exe, options):
                guard !exe.isBlank, !([exe] + options.keys + options.values).contains(where: {
                    $0.rangeOfCharacter(from: .controlCharacters) != nil
                }) else { throw invalid }
            case let .note(text), let .dllOverride(text):
                guard !text.isBlank else { throw invalid }
            case let .frameCap(value):
                guard (0...1000).contains(value) else { throw invalid }
            case .renderer, .sync, .winver: break
            }
        }
    }

    private static func checkVariable(_ name: String, _ value: String) throws {
        let upper = name.uppercased()
        guard name.range(of: #"\A[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil,
              !value.utf8.contains(0), !upper.hasPrefix("DYLD_"), !upper.hasPrefix("LD_"),
              !["PATH", "HOME", "WINEPREFIX", "WINESERVER", "WINELOADER", "WINEDLLPATH", "BASH_ENV", "ENV"].contains(upper) else {
            throw PeatError.invalid("Invalid or reserved recipe variable '\(name)'.")
        }
    }

    private static func checkPath(_ path: String) throws {
        guard !path.contains("\\"), !path.contains(":"), path.rangeOfCharacter(from: .controlCharacters) == nil,
              path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PeatError.invalid("Expected a relative recipe path, got '\(path)'.")
        }
    }

    private static func validKey(_ key: String) -> Bool {
        (key.hasPrefix("HKCU\\") || key.hasPrefix("HKLM\\")) && key.count > 5
    }
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

private extension NSNumber {
    var isBoolean: Bool { CFGetTypeID(self) == CFBooleanGetTypeID() }
}
