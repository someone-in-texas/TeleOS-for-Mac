import AppKit
import CartridgeKit
import SwiftUI

struct GalleryScreen: View {
    @ObservedObject var console: Console
    @ObservedObject var gallery: Gallery
    let l: Layout

    private var s: CGFloat { l.s }
    private var pad: Bool { console.usingPad }
    private let pink = Color(red: 1, green: 0.69, blue: 0.84)
    private var width: CGFloat { 1236 * s }

    var body: some View {
        ZStack {
            Color.night.opacity(0.81)
            if gallery.mode == .grid {
                grid
            } else if let photo = gallery.selected {
                if gallery.clean {
                    ZStack {
                        Color.black
                        picture
                    }
                    .contentShape(Rectangle()).onTapGesture { console.handle(.back) }
                    .accessibilityLabel("Show controls")
                } else {
                    viewer(photo)
                }
            }
        }
        .frame(width: l.w, height: l.h)
        .buttonStyle(.plain)
        .onDisappear {
            if case .gallery = console.panel { return }
            gallery.close()
        }
    }

    private var grid: some View {
        VStack(spacing: 18 * s) {
            HStack(spacing: 18 * s) {
                Image(systemName: HomeTool.gallery.icon).font(l.font(34, .semibold)).foregroundStyle(pink)
                Text("Gallery").font(l.font(38, .bold))
                if !gallery.photos.isEmpty {
                    Text("\(gallery.photos.count)").font(l.font(18, .bold)).monospacedDigit()
                        .padding(.horizontal, 14 * s).padding(.vertical, 6 * s)
                        .background(.white.opacity(0.13), in: Capsule())
                }
                Spacer()
                if gallery.photos.count > 1 {
                    Text("Sort by").font(l.font(18)).foregroundStyle(Color.mist)
                    OrderControl(l: l, label: gallery.order.rawValue, previous: { sort(-1) }, next: { sort(1) })
                }
                if console.allowsDesktop {
                    icon("folder", "Show MyPhotos in Finder") { showFolder() }
                }
                icon("arrow.clockwise", "Refresh Gallery") { gallery.refresh() }
                chip("Home", key: pad ? "B" : "Esc", action: .back)
            }
            .frame(height: 54 * s)
            Divider()
            Group {
                if gallery.photos.isEmpty {
                    empty
                } else {
                    cards
                }
            }
            .frame(height: 560 * s, alignment: .top)
            HStack(spacing: 18 * s) {
                if let message = gallery.message {
                    warning(message)
                } else if gallery.skipped > 0 {
                    warning("\(gallery.skipped) unrecognized or duplicate files skipped")
                } else if !gallery.photos.isEmpty {
                    Image(systemName: "camera").foregroundStyle(Color.ice)
                    Text(pad ? "Press Capture for a screenshot" : "⇧⌘S  Screenshot")
                        .foregroundStyle(Color.mist).font(l.font(18, .semibold))
                }
                Spacer()
                if gallery.pages > 1 {
                    icon("chevron.left", "Previous page", enabled: gallery.page > 0) { console.handle(.previous) }
                    Text("\(gallery.page + 1) / \(gallery.pages)").font(l.font(18, .semibold)).monospacedDigit()
                    icon("chevron.right", "Next page", enabled: gallery.page + 1 < gallery.pages) {
                        console.handle(.next)
                    }
                    Spacer()
                }
                if gallery.photos.count > 1 { chip("Sort", key: pad ? "X" : "I", action: .details) }
                if !gallery.photos.isEmpty {
                    chip("View", key: pad ? "A" : "↵", action: .select, primary: true)
                }
            }
            .frame(height: 48 * s)
        }
        .frame(width: width)
        .padding(.top, 18 * s)
    }

    private func sort(_ step: Int) {
        console.resetPointer()
        gallery.sort(step)
        console.audio.play(.move)
    }

    private func showFolder() {
        guard console.allowsDesktop else { return }
        let folder = gallery.store.folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if NSWorkspace.shared.open(folder) { return }
        } catch {}
        console.host?.captureNotice.show("Can’t open MyPhotos", nil, false)
    }

    private var empty: some View {
        VStack(spacing: 21 * s) {
            if gallery.indexing {
                ProgressView()
                Text("Opening Gallery…").font(l.font(21))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 19 * s).fill(pink.opacity(0.17))
                        .frame(width: 142 * s, height: 124 * s).rotationEffect(.degrees(-13))
                    RoundedRectangle(cornerRadius: 19 * s).fill(Color.ice.opacity(0.16))
                        .frame(width: 142 * s, height: 124 * s).rotationEffect(.degrees(9))
                    Image(systemName: "camera.fill").font(l.font(60, .medium)).foregroundStyle(Color.ice)
                }.padding(.bottom, 18 * s)
                Text("Your screenshots will appear here").font(l.font(32, .bold))
                Text(
                    "Press Capture on your controller or ⇧⌘S on your keyboard.\nTake a photo in a game or on any TeleOS menu."
                )
                .font(l.font(22)).foregroundStyle(Color.mist)
                .multilineTextAlignment(.center).lineSpacing(7 * s)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // Snapshot the selection along with these six cards. Lazy index-keyed
    // cells could retain a previous border after an insertion or a refresh.
    private var cards: some View {
        let photos = gallery.photos[gallery.pageIndices]
        let selected = gallery.selected?.id
        let width = (self.width - CGFloat(Gallery.columns - 1) * 24 * s) / CGFloat(Gallery.columns)
        let rows = Array(stride(from: photos.startIndex, to: photos.endIndex, by: Gallery.columns))
        return VStack(alignment: .leading, spacing: 22 * s) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 24 * s) {
                    ForEach(photos[row..<min(row + Gallery.columns, photos.endIndex)]) { photo in
                        tile(photo, active: selected == photo.id).frame(width: width)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tile(_ photo: Photo, active: Bool) -> some View {
        let data = photo.metadata
        let shape = RoundedRectangle(cornerRadius: 17 * s, style: .continuous)
        return Button {
            guard let index = gallery.photos.firstIndex(where: { $0.id == photo.id }) else { return }
            gallery.view(index)
            console.audio.play(.select)
        } label: {
            VStack(spacing: 0) {
                PhotoThumbnail(store: gallery.store, photo: photo, effect: .original, size: 768)
                    .frame(height: 202 * s)
                    .overlay(alignment: .topTrailing) {
                        if data.effect != .original {
                            Label(data.effect.rawValue, systemImage: "wand.and.stars")
                                .font(l.font(15, .bold)).foregroundStyle(pink)
                                .padding(.horizontal, 12 * s).padding(.vertical, 6 * s)
                                .background(Color.night.opacity(0.92), in: Capsule()).padding(12 * s)
                        }
                    }
                VStack(alignment: .leading, spacing: 2 * s) {
                    Text(data.origin.label).font(l.font(20, .bold)).foregroundStyle(active ? Color.ice : .white)
                    Text(data.dateLabel()).font(l.font(16)).foregroundStyle(Color.mist)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 17 * s)
                .frame(maxWidth: .infinity, minHeight: 65 * s, alignment: .leading)
                .background(.white.opacity(active ? 0.10 : 0.045))
            }
            .background(Color.night.opacity(0.85))
            .clipShape(shape)
            .overlay(shape.strokeBorder(active ? Color.ice : .white.opacity(0.22), lineWidth: (active ? 3 : 1) * s))
            .shadow(color: active ? Color.ice.opacity(0.24) : .black.opacity(0.2), radius: 13 * s, y: 5 * s)
            .contentShape(shape)
        }
        .accessibilityLabel("\(data.origin.label), \(data.dateLabel()), \(data.effect.rawValue)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { over in
            guard over, console.pointerNavigation, gallery.mode == .grid,
                let index = gallery.photos.firstIndex(where: { $0.id == photo.id }),
                gallery.pageIndices.contains(index)
            else { return }
            gallery.focus(index)
        }
    }

    private func viewer(_ photo: Photo) -> some View {
        let filters = gallery.mode == .filters
        let data = photo.metadata
        let version = data.origin.version.map { "v" + $0 } ?? ""
        return VStack(spacing: 16 * s) {
            HStack(spacing: 18 * s) {
                VStack(alignment: .leading, spacing: 4 * s) {
                    HStack(spacing: 17 * s) {
                        Text(data.origin.label).font(l.font(28, .bold))
                        if data.effect != .original {
                            Label(data.effect.rawValue + " copy", systemImage: "wand.and.stars")
                                .font(l.font(17, .bold)).foregroundStyle(pink)
                        }
                    }
                    Text(
                        [version, data.dateLabel(seconds: true), "\(data.width) × \(data.height)"]
                            .filter { !$0.isEmpty }.joined(separator: "   ·   ")
                    )
                    .font(l.font(18)).foregroundStyle(Color.mist)
                }
                .lineLimit(1).minimumScaleFactor(0.72)
                Spacer()
                if filters {
                    Label(gallery.comparing ? "Before" : gallery.effect.rawValue, systemImage: "camera.filters")
                        .foregroundStyle(Color.ice).font(l.font(23, .bold))
                } else {
                    Text("\(gallery.cursor + 1) / \(gallery.photos.count)").font(l.font(20, .semibold))
                        .foregroundStyle(Color.mist).monospacedDigit()
                }
                chip(filters ? "Cancel" : "Gallery", key: pad ? "B" : "Esc", action: .back)
            }
            .frame(height: 64 * s)
            ZStack {
                picture
                    .clipShape(RoundedRectangle(cornerRadius: 9 * s))
                    .shadow(color: .black.opacity(0.60), radius: 20 * s, y: 8 * s)
                    .padding(.horizontal, 66 * s)
                if gallery.photos.count > 1 || filters {
                    HStack {
                        icon("chevron.left", filters ? "Previous filter" : "Previous photo") {
                            console.handle(.left)
                        }
                        Spacer()
                        icon("chevron.right", filters ? "Next filter" : "Next photo") { console.handle(.right) }
                    }
                }
            }.frame(height: (filters ? 447 : 574) * s)
            if filters { strip(photo).frame(height: 111 * s) }
            HStack(spacing: 19 * s) {
                if let message = gallery.message {
                    warning(message)
                } else if filters {
                    Text("Copies keep the original intact.").font(l.font(17)).foregroundStyle(Color.mist)
                } else if data.origin.source == .game {
                    Text("TeleOS  \(data.consoleVersion)").font(l.font(17)).foregroundStyle(Color.mist)
                }
                Spacer()
                chip("Hide controls", key: pad ? "Y" : "H", action: .close, enabled: gallery.image != nil)
                if filters {
                    chip(gallery.comparing ? "After" : "Before", key: pad ? "X" : "I", action: .details)
                    chip(
                        gallery.saving ? "Saving…" : "Save a Copy", key: pad ? "A" : "↵",
                        action: .select, primary: true, enabled: gallery.canSave)
                } else {
                    chip(
                        "Filters", key: pad ? "A" : "↵", action: .select, primary: true,
                        enabled: gallery.image != nil)
                }
            }
            .frame(height: 52 * s)
        }
        .frame(width: min(l.w - l.margin * 1.4, 1510 * s))
        .padding(.top, 24 * s)
        .disabled(gallery.saving)
    }

    private var picture: some View {
        ZStack {
            if let image = gallery.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
            } else if !gallery.rendering {
                Image(systemName: "photo.badge.exclamationmark").font(l.font(56)).foregroundStyle(Color.mist)
            }
            if gallery.rendering || gallery.saving {
                ProgressView().padding(15 * s).background(Color.night.opacity(0.75), in: Circle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func strip(_ photo: Photo) -> some View {
        HStack(spacing: 14 * s) {
            ForEach(Gallery.effects, id: \.self) { option in
                let chosen = gallery.effect == option
                Button {
                    gallery.preview(option)
                    console.audio.play(.move)
                } label: {
                    VStack(spacing: 6 * s) {
                        let shape = RoundedRectangle(cornerRadius: 11 * s)
                        PhotoThumbnail(store: gallery.store, photo: photo, effect: option, size: 240)
                            .frame(height: 77 * s)
                            .clipShape(shape)
                            .overlay(
                                shape.strokeBorder(
                                    chosen ? Color.ice : .white.opacity(0.18),
                                    lineWidth: (chosen ? 3 : 1) * s))
                        Text(option.rawValue).font(l.font(17, chosen ? .bold : .medium))
                            .foregroundStyle(chosen ? Color.ice : .mist)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                }.accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }.frame(width: width)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(l.font(17, .medium)).foregroundStyle(Color.amber)
            .lineLimit(2).minimumScaleFactor(0.8)
    }

    private func icon(_ name: String, _ label: String, enabled: Bool = true, _ action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: name).font(l.font(20, .semibold))
                .frame(width: 46 * s, height: 46 * s).background(.white.opacity(0.12), in: Circle())
        }
        .help(label).accessibilityLabel(label).disabled(!enabled).opacity(enabled ? 1 : 0.38)
    }

    private func chip(
        _ label: String, key: String, action: ConsoleAction, primary: Bool = false,
        enabled: Bool = true
    ) -> some View {
        Button {
            console.handle(action)
        } label: {
            HStack(spacing: 10 * s) {
                Text(key).font(l.font(15, .heavy)).frame(minWidth: 26 * s, minHeight: 26 * s)
                    .padding(.horizontal, 3 * s)
                    .background(primary ? Color.night : .white.opacity(0.17), in: Capsule())
                    .foregroundStyle(primary ? Color.ice : .white)
                Text(label).font(l.font(19, .bold)).lineLimit(1)
            }
            .padding(.leading, 11 * s).padding(.trailing, 19 * s)
            .frame(height: 46 * s)
            .foregroundStyle(primary ? Color.night : .white)
            .background(primary ? Color.ice : .white.opacity(0.12), in: Capsule())
        }
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

struct PhotoThumbnail: View {
    let store: PhotoStore
    let photo: Photo
    let effect: PhotoEffect
    let size: Int
    var revision = ""
    private final class Reading: ObservableObject {
        @Published var image: CGImage?
        @Published var failed = false
    }
    @StateObject private var reading = Reading()

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
            if let image = reading.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: reading.failed ? "exclamationmark.triangle" : "photo")
                    .foregroundStyle(Color.mist.opacity(0.5))
            }
        }
        .task(id: photo.id.uuidString + revision) {
            reading.failed = false
            reading.image = nil
            do {
                let result = try await store.preview(photo, effect: effect, maxSize: size, revision: revision)
                if !Task.isCancelled { reading.image = result }
            } catch {
                if !Task.isCancelled { reading.failed = true }
            }
        }
    }
}
