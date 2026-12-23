import AppKit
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

struct LauncherPanel: View {
    let state: AppState
    let close: () -> Void
    let revealLibrary: () -> Void
    @State private var expanded: GameLauncher?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(state: AppState, close: @escaping () -> Void, revealLibrary: @escaping () -> Void,
         expanded: GameLauncher? = nil) {
        self.state = state
        self.close = close
        self.revealLibrary = revealLibrary
        _expanded = State(initialValue: expanded)
    }

    private func open(_ destination: LauncherDestination) {
        guard !state.busy else { return }
        close()
        if destination != .steamForMac { revealLibrary() }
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
                        revealLibrary()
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

/// The library toolbar and the system menu bar share one panel.
struct LaunchersMenu: View {
    let state: AppState
    @State private var presented = false

    var body: some View {
        Button(L("Launchers"), systemImage: "square.grid.2x2") { presented.toggle() }
            .disabled(state.busy)
            .popover(isPresented: $presented, arrowEdge: .bottom) {
                LauncherPanel(state: state, close: { presented = false }, revealLibrary: {})
            }
    }
}

@MainActor
final class LauncherStatus: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let state: AppState
    private let revealLibrary: () -> Void

    init(state: AppState, revealLibrary: @escaping () -> Void) {
        self.state = state
        self.revealLibrary = revealLibrary
        super.init()
        let title = "\(PeatIdentity.name) · \(L("Launchers"))"
        item.button?.image = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: title)
        item.button?.toolTip = title
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.behavior = .transient
    }

    @objc func toggle() {
        if popover.isShown { popover.performClose(nil); return }
        show()
    }

    /// File menu shortcuts should offer the same copies as clicking the client.
    func open(_ client: GameLauncher) {
        guard !state.busy, let group = LauncherGroup.installed(in: state).first(where: { $0.client == client }) else { return }
        if let destination = group.onlyCopy {
            if popover.isShown { popover.performClose(nil) }
            if destination != .steamForMac { revealLibrary() }
            destination.open(in: state)
        } else {
            show(expanded: client)
        }
    }

    private func show(expanded: GameLauncher? = nil) {
        guard let button = item.button else { return }
        let panel = LauncherPanel(state: state, close: { [weak self] in self?.popover.performClose(nil) },
                                  revealLibrary: revealLibrary, expanded: expanded)
        let controller = NSHostingController(rootView: panel)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}
