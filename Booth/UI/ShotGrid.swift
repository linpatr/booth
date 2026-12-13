import SwiftUI

/// Every shot at once, in place of the camera. Click a shot to see it large.
///
/// There are no albums and no groups: one wall of pictures in date order, like All Photos in the Photos app.
/// As there, the oldest shots are at the top and the newest at the bottom, and the grid opens at the bottom.
/// Each shot keeps its own shape, so a strip shows whole (see `ShotGridLayout`).
struct ShotGrid: View {
    @Environment(AppModel.self) private var model
    /// How wide the grid is on screen, which is what the rows are fitted to.
    @State private var width: CGFloat = 0
    /// The row height when a pinch began. The pinch scales from there.
    @State private var pinchStart: CGFloat?
    /// Whether the grid has been laid out yet. Its width is not known until it is on screen.
    @State private var isLaidOut = false

    /// Names the end of the grid, under the last row, so the grid can be scrolled to it.
    private static let endID = "end of the grid"

    /// One row of the grid, with the shots in it.
    private struct ShotRow: Identifiable {
        /// The first shot's name. Rows are told apart by it when the grid scrolls to one.
        let id: LibraryItem.ID
        let items: ArraySlice<LibraryItem>
        let height: CGFloat
        let widths: [CGFloat]
    }

    var body: some View {
        let items = model.gridItems
        let layout = ShotGridLayout.rows(
            aspectRatios: items.map(\.aspectRatio),
            width: width - Metrics.gridPadding * 2,
            targetHeight: model.gridRowHeight,
            spacing: Metrics.gridSpacing
        )
        let rows = layout.map { ShotRow(id: items[$0.range.lowerBound].id, items: items[$0.range], height: $0.height, widths: $0.widths) }

        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: Metrics.gridSpacing) {
                    ForEach(rows) { row in
                        HStack(spacing: Metrics.gridSpacing) {
                            ForEach(Array(row.items.enumerated()), id: \.element.id) { place, item in
                                GridTile(
                                    item: item,
                                    size: CGSize(width: row.widths[place], height: row.height),
                                    isMarked: item.id == model.gridCursorID
                                )
                            }
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Metrics.gridPadding)
                .padding(.top, 2)

                if !items.isEmpty {
                    Text(model.gridShowsFavoritesOnly ? "\(Self.summary(of: items)) in Favorites" : Self.summary(of: items))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 18)
                        .padding(.bottom, 10)
                }

                Color.clear
                    .frame(height: 0)
                    .id(Self.endID)
            }
            // The shutter and its row float over the bottom of the grid. This keeps the last shots clear of them.
            .safeAreaPadding(.bottom, Metrics.controlHeight + 28)
            // The grid always opens at the bottom, where the newest shots are. It also holds on to the bottom when
            // its size changes: the rows are only laid out once the width is known, a moment after it first
            // appears. A grid with too few shots to scroll still starts at the top.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onScrollTargetVisibilityChange(idType: LibraryItem.ID.self, threshold: 0.3) { visible in
                let shown = rows.filter { visible.contains($0.id) }.flatMap(\.items)
                model.gridTitle = Self.title(for: shown.map(\.date))
            }
            .onChange(of: model.gridCursorID) { _, id in
                // Brings the marked shot into view: after an arrow key, and on coming back from a shot.
                guard let id, let row = rows.first(where: { row in row.items.contains { $0.id == id } }) else { return }
                withAnimation(.smooth(duration: 0.2)) { proxy.scrollTo(row.id) }
            }
            .onChange(of: rows.isEmpty, initial: true) { _, isEmpty in
                // Once the rows are first laid out, the grid is put at its end. The anchors above already open
                // it there. This makes sure of it, so that the grid opens at the bottom every time.
                guard !isEmpty, !isLaidOut else { return }
                isLaidOut = true
                Task { @MainActor in proxy.scrollTo(Self.endID, anchor: .bottom) }
            }
        }
        .overlay {
            if items.isEmpty, model.gridShowsFavoritesOnly {
                ContentUnavailableView(
                    "No Favorites",
                    systemImage: "heart",
                    description: Text("Press F on a shot, or right-click it and choose Favorite.")
                )
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No Shots Yet",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text("Photos, strips and videos you take show up here.")
                )
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: layout, initial: true) { _, layout in model.gridRows = layout }
        .onChange(of: items.isEmpty, initial: true) { _, isEmpty in
            if isEmpty { model.gridTitle = "" }
        }
        // A pinch on the trackpad makes the shots larger or smaller, as it does in Photos.
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    let start = pinchStart ?? model.gridRowHeight
                    pinchStart = start
                    let heights = AppModel.gridRowHeights
                    model.gridRowHeight = min(max(start * value.magnification, heights.lowerBound), heights.upperBound)
                }
                .onEnded { _ in pinchStart = nil }
        )
        .accessibilityLabel("All Shots")
    }

    /// "12 Photos, 3 Videos", the line under the last row.
    private static func summary(of items: [LibraryItem]) -> String {
        let videos = items.count { $0.kind == .video }
        let photos = items.count - videos
        var parts: [String] = []
        if photos > 0 { parts.append("\(photos.formatted()) \(photos == 1 ? "Photo" : "Photos")") }
        if videos > 0 { parts.append("\(videos.formatted()) \(videos == 1 ? "Video" : "Videos")") }
        return parts.joined(separator: ", ")
    }

    /// The day the shots on screen were taken, or the span of days when there is more than one.
    private static func title(for dates: [Date]) -> String {
        guard let earliest = dates.min(), let latest = dates.max() else { return "" }
        let style = Date.FormatStyle.dateTime.month(.wide).day().year()
        if Calendar.current.isDate(earliest, inSameDayAs: latest) { return latest.formatted(style) }
        return (earliest..<latest).formatted(.interval.month(.abbreviated).day().year())
    }
}

/// One shot in the grid.
private struct GridTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let item: LibraryItem
    let size: CGSize
    let isMarked: Bool
    @State private var image: NSImage?
    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.gridTileRadius, style: .continuous)
    }

    /// The size the picture is asked for at. It follows the shot's own shape and one of a few fixed heights,
    /// and not the tile's exact size, so resizing the window does not make every picture again.
    private var pixelSize: CGSize {
        let height = ShotGridLayout.thumbnailPixelHeight(tileHeight: size.height, scale: displayScale)
        return CGSize(width: (height * ShotGridLayout.drawnAspectRatio(item.aspectRatio)).rounded(.up), height: height)
    }

    var body: some View {
        let pixelSize = pixelSize
        ZStack {
            if let image = image ?? model.library.cachedThumbnail(for: item, size: pixelSize) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottomTrailing) {
            if item.kind == .video {
                Label(item.duration > 0 ? item.duration.clockText : "Video", systemImage: "video.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(.black.opacity(0.55), in: .capsule)
                    .padding(5)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if item.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .padding(6)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                isMarked ? Color.white : Color.white.opacity(isHovering ? 0.55 : 0.1),
                lineWidth: isMarked ? 3 : 1
            )
        }
        .animation(.snappy(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        .contentShape(shape)
        .onTapGesture {
            model.open(item)
        }
        .accessibilityElement()
        .accessibilityLabel("\(item.kind == .video ? "Video" : "Photo"), \(item.date.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityAddTraits(isMarked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            model.open(item)
        }
        .draggable(ShotFile(item: item, library: model.library))
        .contextMenu { ShotMenu(item: item, model: model) }
        .help(item.date.formatted(date: .abbreviated, time: .shortened))
        .task(id: "\(item.cacheKey)@\(Int(pixelSize.height))") {
            if let loaded = await model.library.thumbnail(for: item, size: pixelSize) { image = loaded }
        }
    }
}

/// The heart next to the size slider: shows only the favorites in the grid, or every shot again.
struct FavoritesOnlyButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let isOn = model.gridShowsFavoritesOnly
        Button {
            model.toggleFavoritesOnly()
        } label: {
            GlassIconLabel(symbol: isOn ? "heart.fill" : "heart", isOn: isOn)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .help(isOn ? "Showing only favorites. Click to show every shot." : "Show only favorites")
        .accessibilityLabel("Favorites Only")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// The slider that sets how large the shots in the grid are drawn. It takes the place of the timer, flash and
/// effects buttons while the grid is open.
struct GridSizeControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 9) {
            Image(systemName: "photo")
                .font(.system(size: 10, weight: .medium))
            Slider(value: $model.gridRowHeight, in: AppModel.gridRowHeights)
                .controlSize(.small)
                .frame(width: 130)
            Image(systemName: "photo")
                .font(.system(size: 16, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: Metrics.iconButton)
        .glassEffect(.regular, in: .capsule)
        .help("How large the shots are drawn. A pinch on the trackpad does the same.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shot Size")
    }
}
