import SwiftUI

/// The row of shots, newest first. It is the Booth album in Photos, or the Booth folder when Photos is not connected.
struct Filmstrip: View {
    @Environment(AppModel.self) private var model
    /// How wide the strip is on screen, which is what the shot being looked at is centered in.
    @State private var stripWidth: CGFloat = 0
    /// Where the strip is scrolled to. It is state, not a one-off scroll command, so a new target given while
    /// the strip is still moving (arrow keys pressed quickly) replaces the old one instead of being lost.
    @State private var position = ScrollPosition(idType: LibraryItem.ID.self)

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.shelfRadius, style: .continuous)
    }

    /// The space at each end of the row of shots.
    ///
    /// A scroll view cannot scroll past its ends, so the first and last shots could never reach the middle.
    /// While a shot is being looked at and the row is too long to show whole, each end gets half a strip of
    /// space, and then any shot can sit in the center.
    /// Puts the shot being looked at in the middle of the strip. With no shot, the strip returns to the newest ones.
    private func settle(on id: LibraryItem.ID?) {
        if let id {
            position.scrollTo(id: id, anchor: .center)
        } else {
            position.scrollTo(edge: .leading)
        }
    }

    private func endSpace(shots count: Int) -> CGFloat {
        let overflows = stripWidth > 0 && Metrics.shelfWidth(tiles: count) > stripWidth + 0.5
        guard model.selectedID != nil, overflows else { return Metrics.shelfPadding }
        return max(Metrics.shelfPadding, (stripWidth - Metrics.tileSize.width) / 2)
    }

    var body: some View {
        let items = model.library.items
        if items.isEmpty {
            Label(emptyText, systemImage: "photo.stack")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .frame(height: 40)
                .glassEffect(.regular, in: .capsule)
                .frame(maxHeight: .infinity)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(spacing: Metrics.tileSpacing) {
                    ForEach(items) { item in
                        ShotTile(item: item, isSelected: item.id == model.selectedID)
                            .id(item.id)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .scrollTargetLayout()
                .animation(.bouncy(duration: 0.45), value: items.map(\.id))
                .padding(.horizontal, endSpace(shots: items.count))
            }
            .scrollPosition($position, anchor: .center)
            .scrollIndicators(.never)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
            .onChange(of: model.selectedID) { _, id in
                withAnimation(.smooth(duration: 0.3)) { settle(on: id) }
            }
            .onChange(of: stripWidth) {
                // Resizing the window must not push the shot being looked at off center.
                if let id = model.selectedID { settle(on: id) }
            }
            .onChange(of: model.library.lastAddedID) { _, id in
                // A new shot arrives at the leading end. While a shot is being looked at, that shot stays put.
                if id != nil, model.selectedID == nil { withAnimation(.smooth) { settle(on: nil) } }
            }
            // The shelf is only as wide as its shots, like the Dock, until it runs out of room and scrolls.
            .frame(maxWidth: Metrics.shelfWidth(tiles: items.count))
            .frame(height: Metrics.shelfHeight)
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
        }
    }

    private var emptyText: String {
        model.library.storage == .photos
            ? "Your shots show up here, and in the Booth album in Photos"
            : "Your shots show up here"
    }
}

/// One shot in the filmstrip.
private struct ShotTile: View {
    @Environment(AppModel.self) private var model
    let item: LibraryItem
    let isSelected: Bool
    @State private var image: NSImage?
    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: Metrics.tileSize.width, height: Metrics.tileSize.height)
        .overlay(alignment: .bottomTrailing) {
            if item.kind == .video {
                Label(item.duration > 0 ? item.duration.clockText : "Video", systemImage: "video.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: .capsule)
                    .padding(4)
            }
        }
        .overlay(alignment: .topTrailing) {
            if item.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .padding(5)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(isSelected ? Color.white : Color.white.opacity(0.16), lineWidth: isSelected ? 2.5 : 0.5)
        }
        .scaleEffect(isHovering && !isSelected ? 1.04 : 1)
        .animation(.snappy(duration: 0.2), value: isHovering)
        .animation(.snappy(duration: 0.2), value: isSelected)
        .onHover { isHovering = $0 }
        .contentShape(shape)
        .onTapGesture {
            model.select(isSelected ? nil : item)
        }
        .accessibilityElement()
        .accessibilityLabel("\(item.kind == .video ? "Video" : "Photo"), \(item.date.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            model.select(isSelected ? nil : item)
        }
        .draggable(ShotFile(item: item, library: model.library))
        .contextMenu { ShotMenu(item: item, model: model) }
        .help(item.date.formatted(date: .abbreviated, time: .shortened))
        .task(id: item.cacheKey) {
            image = await model.library.thumbnail(for: item, size: Metrics.thumbnailPixels)
        }
    }
}

/// The right-click menu for a shot. It is the same on a filmstrip tile and on the large picture.
///
/// The model is passed in, because a menu is built outside the window's views and does not see their environment.
struct ShotMenu: View {
    let item: LibraryItem
    let model: AppModel

    var body: some View {
        Group {
            Button("Copy", systemImage: "doc.on.doc") { model.copy(item) }
            if model.library.canFavorite(item) {
                Button(item.isFavorite ? "Remove from Favorites" : "Favorite", systemImage: item.isFavorite ? "heart.slash" : "heart") {
                    model.toggleFavorite(item)
                }
            }
            ShareLink(item: ShotFile(item: item, library: model.library), preview: SharePreview(item.kind == .video ? "Video" : "Photo")) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            Button(item.isInPhotos ? "Show in Photos" : "Show in Finder", systemImage: item.isInPhotos ? "photo.on.rectangle.angled" : "folder") {
                model.reveal(item)
            }
            Divider()
            Button(item.isInPhotos ? "Delete…" : "Move to Trash", systemImage: "trash", role: .destructive) { model.delete(item) }
        }
        // Share always carries its symbol, so the others show theirs too and the titles line up.
        .labelStyle(.titleAndIcon)
    }
}

/// Every effect as a small live picture. Picking one changes the preview at once.
struct EffectsTray: View {
    @Environment(AppModel.self) private var model

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.shelfRadius, style: .continuous)
    }

    var body: some View {
        let groups = Effect.Group.allCases
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: Metrics.tileSpacing) {
                    ForEach(groups) { group in
                        if group != groups.first {
                            Capsule()
                                .fill(.white.opacity(0.18))
                                .frame(width: 1.5, height: 30)
                                .padding(.horizontal, 5)
                        }
                        ForEach(group.effects) { effect in
                            Button {
                                model.choose(effect)
                            } label: {
                                EffectTile(effect: effect, isSelected: model.camera.effect == effect, preview: model.effectPreviews[effect])
                            }
                            .buttonStyle(.plain)
                            .id(effect)
                        }
                    }
                }
            }
            .contentMargins(.horizontal, Metrics.shelfPadding, for: .scrollContent)
            .scrollIndicators(.never)
            .onAppear {
                if model.camera.effect != .none { proxy.scrollTo(model.camera.effect, anchor: .center) }
            }
        }
        .frame(maxWidth: Metrics.shelfWidth(tiles: Effect.allCases.count, extra: CGFloat(groups.count - 1) * (11.5 + Metrics.tileSpacing)))
        .frame(height: Metrics.shelfHeight)
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
    }
}

private struct EffectTile: View {
    let effect: Effect
    let isSelected: Bool
    let preview: CGImage?
    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let preview {
                Image(decorative: preview, scale: 2)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: Metrics.tileSize.width, height: Metrics.tileSize.height)
        .overlay(alignment: .bottom) {
            Text(effect.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.8), radius: 2, y: 0.5)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(isSelected ? Color.yellow : Color.white.opacity(0.16), lineWidth: isSelected ? 2.5 : 0.5)
        }
        .scaleEffect(isHovering && !isSelected ? 1.04 : 1)
        .animation(.snappy(duration: 0.2), value: isHovering)
        .animation(.snappy(duration: 0.2), value: isSelected)
        .onHover { isHovering = $0 }
        .contentShape(shape)
        .accessibilityElement()
        .accessibilityLabel(effect.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
