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
    @State private var review: EngineReview?
    private var isUpdate: Bool { transition.updateFromID != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let review {
                let stale = !started && !review.isCurrent(state)
                VStack(alignment: .leading, spacing: 5) {
                    PeatTheme.eyebrow(L10n.format("“%@” environment", transition.bottleName))
                    Text(isUpdate ? L("Review Engine Update") : L("Switch Engine")).peatHeading(PeatTheme.heading)
                    if !started {
                        Text(scope(review)).foregroundStyle(PeatTheme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ReviewContent {
                    VStack(alignment: .leading, spacing: 14) {
                        VersionChangesView(changes: review.changes)
                        if !started { details(review) }
                        if started {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(review.plan.steps, id: \.self) { step in stepRow(step, in: review) }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .peatPanel()
                        }
                    }
                }
                if stale {
                    Label(L("Settings have changed. Close this review and check the new changes."), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(PeatTheme.warning)
                } else if started, state.engineSwitchSucceeded == false {
                    Text(L("The switch did not finish. The environment keeps the engine it had, and the message at the bottom of the window says why."))
                        .font(.callout).foregroundStyle(PeatTheme.error).fixedSize(horizontal: false, vertical: true)
                } else if !started, state.busy {
                    Text(L("Something else is running. The switch can start once it finishes."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if started && state.engineSwitchSucceeded == nil {
                        Text(L("You can close this page, the switch carries on at the bottom of the window."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !started {
                        Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                        Button(isUpdate ? L("Update Engine") : L("Switch Engine")) { beginSwitch(review) }
                            .keyboardShortcut(.defaultAction)
                            .peatProminentButton()
                            .disabled(state.busy || stale)
                    } else if state.engineSwitchSucceeded == nil {
                        Button(L("Hide")) { dismiss() }.keyboardShortcut(.cancelAction)
                    } else {
                        Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction).peatProminentButton()
                    }
                }
            } else {
                Text(L("The engine changed. Review the current version and try again."))
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
        .presentationBackground(PeatTheme.ground)
        .onAppear {
            if review == nil { review = EngineReview(state: state, transition: transition) }
        }
        .onChange(of: state.debugStartEngineTransition) { _, go in
            guard go, !started, let review else { return }
            state.debugStartEngineTransition = false
            beginSwitch(review)
        }
    }

    private func beginSwitch(_ review: EngineReview) {
        guard review.isCurrent(state), state.startEngineTransition(transition, review: review) else { return }
        started = true
    }

    private func scope(_ review: EngineReview) -> String {
        if review.games.count > 1 {
            return String(format: L("All %d games in this environment will use %@."), review.games.count, review.targetName)
        }
        return L10n.format("All programs in this environment will use %@.", review.targetName)
    }

    @ViewBuilder private func details(_ review: EngineReview) -> some View {
        let target = review.target
        let steps = review.plan.steps
        VStack(alignment: .leading, spacing: 10) {
            if target.family != .wine { Text(L("Renderer versions come with this engine.")) }
            if review.clearsVersions {
                Text(L("This switch clears environment renderer versions that the new engine doesn’t support."))
                    .foregroundStyle(PeatTheme.warning)
            }
            if !review.incompatibleGames.isEmpty {
                Text(L10n.format("Choose a compatible renderer version before playing %@ on this engine.",
                                 VersionChanges.list(review.incompatibleGames)))
                    .foregroundStyle(PeatTheme.warning)
            }
            Text(steps.contains(.windowsSetup)
                 ? L10n.format("Peat will close programs in “%@” and run Windows setup again. Your games and saves stay in place.", transition.bottleName)
                 : L10n.format("Peat will close programs in “%@”. Your games and saves stay in place.", transition.bottleName))
            if !started && steps.contains(.download) { Label(label(.download), systemImage: "arrow.down.circle") }
            if !started && steps.contains(.downloadRenderers) { Label(label(.downloadRenderers), systemImage: "arrow.down.circle") }
            let note = AppState.knownManifests.first { $0.id == target.id }?.notes?.first ?? target.notes?.first ?? ""
            let revision = state.engineMenu(currentID: target.id)?.current?.revisionLabel ?? review.targetName
            if !review.components.isEmpty || !note.isEmpty {
                DisclosureGroup(isUpdate ? L10n.format("What’s New in %@?", revision) : L("Engine Details")) {
                    VStack(alignment: .leading, spacing: 5) {
                        if !note.isEmpty { Text(note) }
                        if !review.components.isEmpty { Text(L10n.format("Changed components include %@.", review.components)) }
                        Text(L("Peat keeps the previous engine installed."))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
            }
        }
        .foregroundStyle(PeatTheme.muted)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func label(_ step: EngineSwitchPlan.Step) -> String {
        switch step {
        case .download:
            let size = review.map { GamePageCopy.downloadSize($0.target) } ?? ""
            return size.isEmpty ? L("Download the engine") : String(format: L("Download the engine, about %@"), size)
        case .downloadRenderers: return L("Download the required renderer versions")
        case .stopPrograms: return L("Stop what runs in this environment and switch")
        case .windowsSetup: return L("Run the Windows setup again, a minute or two")
        case .done: return L("Ready to play")
        }
    }

    @ViewBuilder private func stepRow(_ step: EngineSwitchPlan.Step, in review: EngineReview) -> some View {
        let steps = review.plan.steps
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
                .foregroundStyle(isCurrent ? .primary : .secondary)
            if isCurrent, step == .download, let p = state.busyProgress, let total = p.total, total > 0 {
                Spacer()
                Text(verbatim: "\(Int(Double(p.received) / Double(total) * 100)) %")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}
