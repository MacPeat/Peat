import SwiftUI
import PeatKit

/// The page a player sees after picking another engine on an environment's page (highball#254,
/// from PR #230 by @matiasmg-ok): what moves, what stays, the steps, and then the steps as they
/// happen. The work itself is the usual move on the activity strip, so closing the page never
/// stops anything (UX plan 0.5: what takes time lives on the strip, never modal).
struct EngineTransitionSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let transition: AppState.EngineTransition
    @State private var started = false
    /// The steps as they were when Switch was pressed: afterwards the environment is on the new
    /// engine and the engine is installed, so a fresh plan would drop the steps that just ran.
    @State private var frozen: EngineSwitchPlan?
    @State private var fromID: String?
    @State private var pinVersion: Bool?
    @State private var reviewedChanges: String?

    private var isUpdate: Bool { transition.updateFromID != nil }
    private var bottle: Bottle? { state.bottles.first { $0.name == transition.bottleName } }
    private var keepVersion: Bool {
        pinVersion ?? (!isUpdate && (bottle?.settings.engineVersionPinned == true
            || state.engineMenu()?.isHistorical(transition.targetID) == true))
    }
    private var target: EngineManifest? {
        state.engines.first { $0.id == transition.targetID }?.manifest
            ?? AppState.knownManifests.first { $0.id == transition.targetID }
    }
    private var installed: Bool { state.engines.contains { $0.id == transition.targetID && $0.isComplete } }
    private var setupRenderers: [RendererPackage] {
        guard let target, let bottle else { return [] }
        return target.setupRenderers(in: state.rendererPackages, pins: bottle.settings.rendererPackages)
    }
    private var plan: EngineSwitchPlan { frozen ?? livePlan }
    private var livePlan: EngineSwitchPlan {
        let current = bottle.flatMap { b in state.engines.first { $0.id == b.settings.engineID }?.manifest }
        let refreshes = target.map { EngineManifest.needsPrefixRefresh(from: current, to: $0) } ?? true
        return EngineSwitchPlan(engineInstalled: installed, refreshesWindows: refreshes,
                                downloadsRenderers: setupRenderers.contains { !state.installedRendererIDs.contains($0.id) })
    }
    private var programs: [String] { bottle.map { state.programNames(in: $0) } ?? [] }

    private var changes: String {
        guard let target, let bottle,
              let current = state.engines.first(where: { $0.id == bottle.settings.engineID })?.manifest else { return "" }
        let components = EngineSwitchPlan.changedComponents(from: current, to: target)
        var names = components.map { key -> String in
            switch key {
            case "wine": return "Wine"
            case "runtime": return L("Support libraries")
            case "winetricks": return "Winetricks"
            case "vulkan": return "Vulkan"
            default: return Renderer(rawValue: key).map(target.rendererTypeName) ?? key
            }
        }
        for package in setupRenderers {
            let previous = bottle.rendererPackages[package.mode.rawValue]
            guard previous != package.id else { continue }
            if let old = state.rendererPackages.first(where: { $0.id == previous }) {
                names.append("\(old.displayName) → \(package.displayName)")
            } else {
                names.append(package.displayName)
            }
        }
        let summary = names.formatted(.list(type: .and))
        // A rebuild can have the same Wine label. Include the catalog's
        // short release note when one is available for this update.
        if isUpdate, let note = AppState.knownManifests.first(where: { $0.id == target.id })?.notes?.first,
           !note.isEmpty, note.count <= 220 {
            return [summary, note].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return summary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                PeatTheme.eyebrow(L("Engine"))
                Text(isUpdate ? L10n.format("Update the Engine for ‘%@’", transition.bottleName)
                              : L10n.format("Switch '%@' to %@", transition.bottleName, targetName))
                    .peatHeading(PeatTheme.heading)
                if let currentID = fromID ?? bottle?.settings.engineID {
                    let current = state.engineMenu(currentID: currentID)?.assignmentLabel ?? currentID
                    Text(String(format: L("From %@ to %@"), current, targetName))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            let summary = reviewedChanges ?? changes
            if !summary.isEmpty { section(L("What changes"), summary) }
            section(L("What moves"), programs.isEmpty
                    ? L("The environment and everything in it. Programs installed later run on the new engine too.")
                    : String(format: L("Everything in this environment moves to the new engine, including %@."), programList))
            section(L("What stays"), L("Your installed programs, saves and Steam sign-in stay in this environment. Peat keeps the previous engine installed."))
            if let target {
                if target.family != .wine {
                    let detail = target.components["d3dmetal"] == nil ? "" : " \(target.graphicsName(.d3dmetal))"
                    Text(L("Renderer versions come with this engine.") + detail)
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let bottle, bottle.settings.rendererPackages.contains(where: { key, id in
                    guard let mode = Renderer(rawValue: key) else { return true }
                    return !target.rendererVersions(for: mode, in: state.rendererPackages).contains { $0.id == id }
                }) {
                    Text(L("This switch clears incompatible renderer versions pinned to the environment. Games keep their own pins."))
                        .font(.callout).foregroundStyle(PeatTheme.warning).fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L("Steps")).font(.callout.weight(.medium))
                ForEach(plan.steps, id: \.self) { step in
                    stepRow(step)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .peatPanel()

            if !started && !isUpdate {
                KeepEngineVersionToggle(isOn: Binding(get: { keepVersion }, set: { pinVersion = $0 }))
            }
            if started, state.engineSwitchSucceeded == false {
                Text(L("The switch did not finish. The environment keeps the engine it had, and the message at the bottom of the window says why."))
                    .font(.callout).foregroundStyle(PeatTheme.error).fixedSize(horizontal: false, vertical: true)
            } else if !started, state.busy {
                Text(L("Something else is running. The switch can start once it finishes."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                if started && state.engineSwitchSucceeded == nil {
                    Text(L("You can close this page, the switch carries on at the bottom of the window."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !started {
                    Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(isUpdate ? L("Update") : L("Switch"), action: beginSwitch)
                        .keyboardShortcut(.defaultAction)
                        .peatProminentButton()
                        .disabled(state.busy || bottle == nil || target == nil)
                } else if state.engineSwitchSucceeded == nil {
                    Button(L("Hide")) { dismiss() }.keyboardShortcut(.cancelAction)
                } else {
                    Button(L("Done")) { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .peatProminentButton()
                }
            }
        }
        .padding(22)
        .frame(width: 520)
        .presentationBackground(PeatTheme.ground)
        .onChange(of: state.debugStartEngineTransition) { _, go in
            guard go, !started else { return }
            state.debugStartEngineTransition = false
            beginSwitch()
        }
    }

    private func beginSwitch() {
        let original = bottle?.settings.engineID
        let steps = livePlan
        let summary = changes
        guard state.startEngineTransition(transition, pinVersion: keepVersion) else { return }
        reviewedChanges = summary
        fromID = original
        frozen = steps
        started = true
    }

    private var targetName: String {
        guard let menu = state.engineMenu(), let group = menu.familyGroup(for: transition.targetID),
              let choice = menu.exactChoice(for: transition.targetID) else {
            return target.map(GamePageCopy.shortEngineName) ?? transition.targetID
        }
        return [group.name, choice.revisionLabel, group.variants.count > 1 ? choice.cpuName : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Up to four names, then how many more, so a big library does not turn into a wall of text.
    private var programList: String {
        let shown = programs.prefix(4).joined(separator: ", ")
        let rest = programs.count - min(programs.count, 4)
        return rest > 0 ? String(format: L("%@ and %d more"), shown, rest) : shown
    }

    @ViewBuilder private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout.weight(.medium))
            Text(body).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func label(_ step: EngineSwitchPlan.Step) -> String {
        switch step {
        case .download:
            let size = target.map(GamePageCopy.downloadSize) ?? ""
            return size.isEmpty ? L("Download the engine") : String(format: L("Download the engine, about %@"), size)
        case .downloadRenderers: return L("Download the required renderer versions")
        case .stopPrograms: return L("Stop what runs in this environment and switch")
        case .windowsSetup: return L("Run the Windows setup again, a minute or two")
        case .done: return L("Ready to play")
        }
    }

    @ViewBuilder private func stepRow(_ step: EngineSwitchPlan.Step) -> some View {
        let steps = plan.steps
        let currentIndex = state.engineSwitchStep.flatMap { steps.firstIndex(of: $0) }
        let index = steps.firstIndex(of: step) ?? 0
        let finished = state.engineSwitchSucceeded == true
        let isDone = started && (finished || (currentIndex.map { index < $0 } ?? false))
        let isCurrent = started && !finished && currentIndex == index && state.engineSwitchSucceeded == nil
        HStack(spacing: 10) {
            Group {
                if isDone {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(PeatTheme.success)
                } else if isCurrent {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 18)
            Text(label(step))
                .font(.callout)
                .foregroundStyle(isCurrent ? .primary : (isDone ? .secondary : .secondary))
            if isCurrent, step == .download, let p = state.busyProgress, let total = p.total, total > 0 {
                Spacer()
                Text(verbatim: "\(Int(Double(p.received) / Double(total) * 100)) %")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}
