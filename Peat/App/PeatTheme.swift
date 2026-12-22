import SwiftUI

/// The hot edge of the peat reads against charcoal. Use its deeper red behind ivory labels.
enum PeatTheme {
    static let accent = Color(.accent)
    static let action = Color(.rubyFill)
    static let onAction = Color(red: 1, green: 0.965, blue: 0.91)
    static let deepRuby = Color(red: 0.61, green: 0.075, blue: 0.055)
    static let ember = LinearGradient(colors: [action, deepRuby], startPoint: .top, endPoint: .bottom)
    static let ivory = Color(red: 0.96, green: 0.92, blue: 0.855)
    static let parchment = Color(red: 0.91, green: 0.84, blue: 0.73)
    static let muted = Color(red: 0.78, green: 0.75, blue: 0.705)
    static let brass = Color(red: 0.80, green: 0.675, blue: 0.48)
    static let ground = Color(red: 0.067, green: 0.047, blue: 0.047)
    static let surface = Color(red: 0.118, green: 0.09, blue: 0.086)
    static let card = ivory.opacity(0.06)
    static let hairline = brass.opacity(0.23)

    static let success = Color(red: 0.65, green: 0.82, blue: 0.67)
    static let warning = Color(red: 0.94, green: 0.72, blue: 0.46)
    static let error = Color(red: 1, green: 0.59, blue: 0.53)

    // Keep controls, game metadata and long passages in the system font.
    static let wordmark = Font.custom("Baskerville", size: 64, relativeTo: .largeTitle)
    static let title = Font.custom("Baskerville", size: 34, relativeTo: .largeTitle)
    static let heading = Font.custom("Baskerville", size: 25, relativeTo: .title)
    static let section = Font.custom("Baskerville", size: 21, relativeTo: .title2)

    static func eyebrow(_ text: String) -> some View {
        Text(text)
            .textCase(.uppercase)
            .font(.caption.weight(.semibold))
            .tracking(1.1)
            .foregroundStyle(brass)
    }
}

extension View {
    func peatHeading(_ font: Font = PeatTheme.section) -> some View {
        self.font(font).foregroundStyle(PeatTheme.ivory).accessibilityAddTraits(.isHeader)
    }

    // A filled button needs a deeper red under its label than a link on charcoal.
    func peatProminentButton() -> some View {
        buttonStyle(.borderedProminent).tint(PeatTheme.action)
    }

    func peatPanel() -> some View {
        background(PeatTheme.surface, in: .rect(cornerRadius: 8))
    }

    func peatSectionBreak() -> some View {
        padding(.top, 16)
            .overlay(alignment: .top) {
                Rectangle().fill(PeatTheme.hairline).frame(height: 1)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
    }
}

/// The landscape belongs to the window, so scrolling a long library never tiles it.
struct PeatBackdrop: View {
    enum Scene { case welcome, library, list, detail }
    var scene: Scene = .library
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        PeatTheme.ground.overlay {
            if !reduceTransparency && contrast == .standard {
                GeometryReader { proxy in
                    let size = proxy.size
                    if scene == .welcome {
                        // Keep both ridgelines in view even in a tall window.
                        let height = min(size.height, size.width * 0.51)
                        landscape(width: size.width, height: height)
                            .overlay {
                                // Light the mist across the loch, leaving the foreground dark.
                                RadialGradient(colors: [PeatTheme.action.opacity(0.24), .clear],
                                               center: UnitPoint(x: 0.68, y: 0.44),
                                               startRadius: 0, endRadius: height * 0.44)
                                    .blendMode(.screen)
                            }
                            .overlay {
                                RadialGradient(colors: [PeatTheme.ground.opacity(0.54), .clear],
                                               center: .center, startRadius: 0, endRadius: height * 0.52)
                            }
                            .frame(maxHeight: .infinity)
                    } else {
                        landscape(width: size.width, height: min(330, size.height))
                            // List controls and game notes need a quieter ridge behind them.
                            .opacity(scene == .library ? 0.86 : 0.34)
                        RadialGradient(colors: [PeatTheme.deepRuby.opacity(0.36), .clear],
                                       center: .topLeading, startRadius: 0, endRadius: min(680, size.width * 0.62))
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func landscape(width: CGFloat, height: CGFloat) -> some View {
        let ridge = Image(.highlands)
            .resizable().scaledToFill()
            .frame(width: width, height: height, alignment: scene == .welcome ? .center : .top)
            .clipped()
        return ridge
            .overlay {
                if scene == .library || scene == .list {
                    // Keep the skyline crisp. Blur the same crop into the mist below it.
                    ridge.blur(radius: 16, opaque: true)
                        .mask {
                            LinearGradient(colors: [.clear, .black],
                                           startPoint: UnitPoint(x: 0.5, y: 0.28),
                                           endPoint: UnitPoint(x: 0.5, y: 0.68))
                        }
                }
            }
            .mask {
                // Fade the last traces out before the edge of the image.
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.22),
                    .init(color: .black, location: scene == .welcome ? 0.54 : 0.28),
                    .init(color: .black.opacity(0.35), location: scene == .welcome ? 0.84 : 0.64),
                    .init(color: .black.opacity(0.06), location: scene == .welcome ? 0.95 : 0.84),
                    .init(color: .clear, location: 0.98)
                ], startPoint: .top, endPoint: .bottom)
            }
    }
}

/// An ember fading into a fine brass rule.
struct PeatRule: View {
    var centered = false

    var body: some View {
        HStack(spacing: 8) {
            if centered { line.rotationEffect(.degrees(180)) }
            Rectangle().fill(PeatTheme.action)
                .overlay { Rectangle().strokeBorder(PeatTheme.accent) }
                .frame(width: 6, height: 6).rotationEffect(.degrees(45))
                .shadow(color: PeatTheme.action.opacity(0.75), radius: 4)
            line
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var line: some View {
        LinearGradient(stops: [
            .init(color: PeatTheme.accent.opacity(0.88), location: 0),
            .init(color: PeatTheme.action.opacity(0.62), location: 0.22),
            .init(color: PeatTheme.brass.opacity(0.06), location: 1)
        ], startPoint: .leading, endPoint: .trailing)
            .frame(height: 1)
    }
}

/// Only primary actions and selected filters carry a permanent fill.
struct PeatButtonStyle: ButtonStyle {
    var prominent = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, prominent ? 18 : 12)
            .frame(minHeight: 42)
            .modifier(PeatButtonFace(prominent: prominent, pressed: configuration.isPressed))
    }
}

private struct PeatButtonFace: ViewModifier {
    let prominent: Bool
    let pressed: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        let highlight = hovering && enabled
        content
            .foregroundStyle(prominent || highlight ? PeatTheme.onAction : PeatTheme.parchment)
            .background {
                if prominent {
                    shape.fill(PeatTheme.ember)
                        .brightness(pressed ? -0.07 : (highlight ? 0.025 : 0))
                } else if pressed || highlight {
                    shape.fill(PeatTheme.action.opacity(pressed ? 0.28 : 0.16))
                }
            }
            .overlay {
                if prominent || contrast == .increased {
                    shape.strokeBorder(contrast == .increased ? PeatTheme.ivory : PeatTheme.accent.opacity(0.65))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.56)
            .onHover { hovering = $0 }
    }
}

struct PeatFilterStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .modifier(PeatButtonFace(prominent: selected, pressed: configuration.isPressed))
    }
}
