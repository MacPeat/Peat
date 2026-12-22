import SwiftUI
import PeatKit

/// A single full-size image and lazy thumbnails: no web view, video player, or slideshow timer.
struct GameMediaGallery: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: LibraryItem
    let details: SteamGameDetails?
    let width: CGFloat
    let maxHeight: CGFloat
    @Binding var coverAspectRatio: CGFloat?
    @Binding var selectedURL: URL?
    @Binding var choseImage: Bool
    @State private var coverDropTargeted = false
    @FocusState private var galleryFocused: Bool

    private var screenshots: [SteamGameDetails.Screenshot] { details?.screenshots ?? [] }
    private var customCover: NSImage? {
        guard let url = state.coverStore.coverURL(for: item.id) else { return nil }
        return NSImage(contentsOf: url)
    }
    private var artworkURL: URL? { item.artworkWide ?? details?.header ?? item.artworkTall }
    private var selection: Int { selectedURL.flatMap { url in screenshots.firstIndex { $0.full == url }.map { $0 + 1 } } ?? 0 }

    var body: some View {
        let cover = customCover
        VStack(spacing: 12) {
            GalleryImage(url: selectedURL ?? artworkURL, local: selectedURL == nil ? cover : nil) { aspect in
                if selectedURL == nil { coverAspectRatio = aspect }
            }
                .id("\(selectedURL?.absoluteString ?? "cover")-\(state.coverVersion)")
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(selectedURL == nil ? L("Game artwork") : String(format: L("Screenshot %d"), selection))
                // Clip and highlight the fitted image itself, before reserving any layout space.
                .clipShape(.rect(cornerRadius: 8))
                .overlay {
                    if coverDropTargeted {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(PeatTheme.accent, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
                .contentShape(.rect)
                .onDrop(of: [.image], isTargeted: $coverDropTargeted) { providers in
                    let accepted = state.acceptCoverDrop(providers, for: item)
                    if accepted { selectedURL = nil; choseImage = true }
                    return accepted
                }

            if !screenshots.isEmpty {
                HStack(spacing: 10) {
                    thumbnails(cover: cover)
                    navigation
                }
            }
        }
        .frame(width: width)
        .focusable(!screenshots.isEmpty)
        .focused($galleryFocused)
        .onKeyPress(.leftArrow) {
            guard !screenshots.isEmpty else { return .ignored }
            select((selection + screenshots.count) % (screenshots.count + 1))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard !screenshots.isEmpty else { return .ignored }
            select((selection + 1) % (screenshots.count + 1))
            return .handled
        }
        .onAppear { pickInitialImage() }
        .onChange(of: details?.appID) { _, _ in
            pickInitialImage()
        }
        .onChange(of: state.coverVersion) { _, _ in selectedURL = nil; choseImage = true }
    }

    private func pickInitialImage() {
        if !choseImage, customCover == nil { selectedURL = screenshots.first?.full }
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            Button { select((selection + screenshots.count) % (screenshots.count + 1)) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
            }.accessibilityLabel(L("Previous image"))
            Text("\(selection + 1) / \(screenshots.count + 1)").font(.caption.monospacedDigit())
            Button { select((selection + 1) % (screenshots.count + 1)) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect)
            }.accessibilityLabel(L("Next image"))
        }
        .buttonStyle(.plain).foregroundStyle(PeatTheme.parchment).fixedSize()
    }

    private func thumbnails(cover: NSImage?) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    thumbnail(index: 0, url: artworkURL, local: cover)
                    ForEach(Array(screenshots.enumerated()), id: \.element.full) { index, screenshot in
                        thumbnail(index: index + 1, url: screenshot.thumbnail)
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .frame(height: 84)
            .onChange(of: selection) { _, index in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { scroll.scrollTo(index, anchor: .center) }
            }
        }
    }

    private func thumbnail(index: Int, url: URL?, local: NSImage? = nil) -> some View {
        Button { select(index) } label: {
            GalleryImage(url: url, local: local, thumbnail: true)
                .clipShape(.rect(cornerRadius: 4))
                .overlay(alignment: .bottom) {
                    if index == selection {
                        Capsule().fill(PeatTheme.accent).frame(height: 2).offset(y: 5)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: 128, maxHeight: 72)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(index)
        .accessibilityLabel(index == 0 ? L("Game artwork") : String(format: L("Screenshot %d"), index))
        .accessibilityAddTraits(index == selection ? .isSelected : [])
    }

    private func select(_ index: Int) {
        choseImage = true
        galleryFocused = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            selectedURL = index == 0 ? nil : screenshots[index - 1].full
        }
    }
}

private struct GalleryImage: View {
    let url: URL?
    var local: NSImage? = nil
    var thumbnail = false
    var onAspectRatio: ((CGFloat) -> Void)? = nil
    @State private var remoteImage: NSImage?
    @State private var loading = true

    var body: some View {
        if let local = local ?? url.flatMap({ $0.isFileURL ? NSImage(contentsOf: $0) : nil }) {
            artwork(local)
        } else if let url {
            Group {
                if let remoteImage { artwork(remoteImage) }
                else if loading, !thumbnail { ProgressView().controlSize(.small) }
                else { placeholder }
            }
            .task(id: url) {
                remoteImage = nil
                loading = true
                let image = await CachedGalleryImageLoader.shared.image(at: url)
                guard !Task.isCancelled else { return }
                remoteImage = image
                loading = false
            }
        } else { placeholder }
    }

    private func artwork(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().scaledToFit()
            .onChange(of: image.size, initial: true) { _, size in
                guard size.width > 0, size.height > 0 else { return }
                onAspectRatio?(size.width / size.height)
            }
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "gamecontroller").font(thumbnail ? .body : .system(size: 40, weight: .light))
            if !thumbnail { Text(L("No image available")).font(.callout) }
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
