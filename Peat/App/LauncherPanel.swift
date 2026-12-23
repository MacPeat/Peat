import PeatKit
import SwiftUI

extension LauncherGroup {
    @MainActor static func installed(in state: AppState) -> [Self] {
        installed(environments: state.destinations.map(\.name), steamForMac: state.steamForMacInstalled,
                  hasLauncher: state.hasLauncher)
    }
}

private extension LauncherDestination {
    var location: String {
        switch self {
        case .windows(_, let name): name
        case .steamForMac: "Mac"
        case .choose: L("Choose environment…")
        }
    }

    var locationSymbol: String {
        self == .steamForMac ? "apple.logo" : "cylinder.split.1x2"
    }
}

struct LauncherPanelRequest: Identifiable {
    let id = UUID()
    var expanded: GameLauncher?
}

private struct LauncherPanel: View {
    let state: AppState
    @State private var expanded: GameLauncher?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: AppState, expanded: GameLauncher?) {
        self.state = state
        _expanded = State(initialValue: expanded)
    }

    private func close() { state.launcherPanel = nil }

    private func open(_ destination: LauncherDestination) {
        guard !state.busy else { return }
        close()
        destination.open(in: state)
    }

    var body: some View {
        let groups = LauncherGroup.installed(in: state)
        let columns = groups.count > 4 ? (groups.count + 1) / 2 : max(1, groups.count)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Launchers")).peatHeading(PeatTheme.heading)
                Spacer()
                if state.busy { ProgressView().controlSize(.small) }
                Button(action: close) {
                    Image(systemName: "xmark").font(.caption.weight(.semibold))
                        .foregroundStyle(PeatTheme.muted)
                        .frame(width: 24, height: 24)
                        .background(PeatTheme.card, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Close"))
                .help(L("Close"))
            }
            .padding(.horizontal, 6)
            if groups.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text(L("No launchers installed.")).foregroundStyle(PeatTheme.muted)
                    Button(L("Add Games"), systemImage: "plus") {
                        close()
                        state.showAddGames = true
                    }
                    .labelStyle(.titleAndIcon)
                    .peatProminentButton()
                    .disabled(state.busy || state.needsOnboarding || state.homeUnavailable != nil)
                }
                .padding(6)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: columns),
                          spacing: 6) {
                    ForEach(groups) { group in
                        tile(group)
                    }
                }
                .disabled(state.busy)
                if let group = groups.first(where: { $0.client == expanded && $0.copies.count > 1 }) {
                    choices(group).disabled(state.busy)
                }
            }
        }
        .padding(16)
        .frame(width: max(288, CGFloat(columns) * 98 + 32))
        .fixedSize(horizontal: false, vertical: true)
        .background(PeatBackdrop(scene: .list))
        .tint(PeatTheme.accent)
        .preferredColorScheme(.dark)
        .onExitCommand {
            if expanded != nil { expanded = nil } else { close() }
        }
    }

    private func tile(_ group: LauncherGroup) -> some View {
        let client = group.client
        let isExpanded = expanded == client && group.onlyCopy == nil
        let hint = group.onlyCopy?.help ?? L("Choose an environment")
        return Button {
            if let destination = group.onlyCopy {
                open(destination)
            } else {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    expanded = isExpanded ? nil : client
                }
            }
        } label: {
            VStack(spacing: 8) {
                LauncherGlassIcon(symbol: client.symbol, installed: true, busy: state.busy)
                    .background(PeatTheme.ember.opacity(0.7), in: .circle)
                VStack(spacing: 4) {
                    Text(client.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PeatTheme.ivory)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if let destination = group.onlyCopy {
                        HStack(spacing: 4) {
                            Image(systemName: destination.locationSymbol)
                            Text(destination.location).lineLimit(1).truncationMode(.middle)
                        }
                        .foregroundStyle(PeatTheme.muted)
                    } else {
                        HStack(spacing: 4) {
                            Text(String(format: L("%@ copies"), String(group.copies.count)))
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold)).accessibilityHidden(true)
                        }
                        .foregroundStyle(PeatTheme.warning)
                    }
                }
                .font(.system(size: 12))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(LauncherButtonStyle(selected: isExpanded))
        .accessibilityAddTraits(isExpanded ? .isSelected : [])
        .accessibilityHint(hint)
        .help(hint)
    }

    private func choices(_ group: LauncherGroup) -> some View {
        let heading = Text(String(format: L("Open %@"), group.client.name))
            .font(.headline).foregroundStyle(PeatTheme.ivory).accessibilityAddTraits(.isHeader)
        let buttons = ForEach(group.copies, id: \.self) { destination in
            choice(destination)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                heading.fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: 6) { buttons }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                heading
                HStack(spacing: 6) { buttons }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                heading
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) { buttons }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(156, CGFloat(group.copies.count) * 38))
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .peatSectionBreak()
        .padding(.horizontal, 4)
    }

    private func choice(_ destination: LauncherDestination) -> some View {
        Button {
            open(destination)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: destination.locationSymbol)
                Text(destination.location).lineLimit(2).truncationMode(.middle)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(PeatTheme.ivory)
            .padding(.horizontal, 11)
            .frame(minHeight: 31)
            .background(PeatTheme.card, in: .capsule)
            .overlay { Capsule().strokeBorder(PeatTheme.hairline) }
            .glassEffect(.clear.interactive(), in: .capsule)
            .clipShape(.capsule)
            .contentShape(.capsule)
        }
        .help(destination.help)
        .accessibilityLabel(destination.help)
    }
}

private struct LauncherButtonStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(selected || hovered ? PeatTheme.card : .clear, in: .rect(cornerRadius: 14))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 14).strokeBorder(PeatTheme.hairline) }
            }
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            .onHover { hovered = $0 }
    }
}

/// The library toolbar owns the popover, including requests from File and ⇧⌘S.
struct LaunchersButton: View {
    @Bindable var state: AppState

    var body: some View {
        Button(L("Launchers"), systemImage: "square.grid.2x2") {
            state.launcherPanel = state.launcherPanel == nil ? LauncherPanelRequest() : nil
        }
        .disabled(state.busy)
        .popover(item: $state.launcherPanel, arrowEdge: .bottom) { request in
            LauncherPanel(state: state, expanded: request.expanded)
        }
    }
}
