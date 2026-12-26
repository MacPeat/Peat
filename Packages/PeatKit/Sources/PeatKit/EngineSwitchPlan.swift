import Foundation

/// What switching one environment to another engine involves, step by step, for the page a player
/// sees when they pick an engine themselves (highball#254, from PR #230). Pure, so the page and the
/// tests agree on the steps: the app runs the same work it always did (AppState.moveBottle).
public struct EngineSwitchPlan: Equatable, Sendable {
    public enum Step: String, CaseIterable, Sendable {
        /// The engine is only known from a bundled manifest: it downloads first.
        case download
        case downloadRenderers
        /// Programs running in the environment are stopped, so nothing keeps the old Wine open.
        case stopPrograms
        /// A different Wine build: the Windows first boot runs again in the environment.
        case windowsSetup
        case done
    }

    public let steps: [Step]

    public init(engineInstalled: Bool, refreshesWindows: Bool, downloadsRenderers: Bool = false) {
        var steps: [Step] = []
        if !engineInstalled { steps.append(.download) }
        if downloadsRenderers { steps.append(.downloadRenderers) }
        steps.append(.stopPrograms)
        if refreshesWindows { steps.append(.windowsSetup) }
        steps.append(.done)
        self.steps = steps
    }

    /// Release labels can be identical across rebuilds. Compare the actual
    /// archive identities, including additions and removals, for the review.
    public static func changedComponents(from source: EngineManifest, to target: EngineManifest) -> [String] {
        Set(source.components.keys).union(target.components.keys).filter {
            source.components[$0]?.sha256 != target.components[$0]?.sha256
        }.sorted()
    }
}
