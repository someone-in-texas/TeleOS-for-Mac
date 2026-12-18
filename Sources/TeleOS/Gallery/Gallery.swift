import AppKit
import CartridgeKit

/// A gallery session owns only the visible page and a single large preview.
/// Full-resolution copies are made on the store actor from the file on disk.
@MainActor
final class Gallery: ObservableObject {
    enum Mode { case grid, viewer, filters }
    static let columns = 3
    static let pageSize = columns * 2
    static let effects = PhotoEffect.allCases.filter { $0 != .original }

    let store: PhotoStore
    @Published private(set) var photos: [Photo] = []
    @Published private(set) var order = PhotoOrder.newest
    @Published private(set) var cursor = 0
    @Published private(set) var mode = Mode.grid
    @Published private(set) var effect = PhotoEffect.sepia
    @Published private(set) var comparing = false
    @Published private(set) var clean = false
    @Published private(set) var image: CGImage?
    @Published private(set) var indexing = false
    @Published private(set) var rendering = false
    @Published private(set) var saving = false
    @Published private(set) var message: String?
    @Published private(set) var skipped = 0

    private var active = false
    private var scan: Task<Void, Never>?
    private var render: Task<Void, Never>?
    private var captures = 0
    private var onIdle: (() -> Void)?
    var shutter: (() -> Void)?
    var feedback: ((String, CGImage?, Bool) -> Void)?

    init(store: PhotoStore) { self.store = store }

    var selected: Photo? { photos.indices.contains(cursor) ? photos[cursor] : nil }
    var page: Int { cursor / Self.pageSize }
    var pages: Int { max(1, (photos.count + Self.pageSize - 1) / Self.pageSize) }
    var pageIndices: Range<Int> {
        let start = min(page * Self.pageSize, photos.count)
        return start..<min(start + Self.pageSize, photos.count)
    }
    var canSave: Bool { mode == .filters && !comparing && !saving && !rendering && image != nil }
    var writing: Bool { captures != 0 || saving }

    func open() {
        active = true
        grid()
        refresh()
    }

    func close() {
        active = false
        scan?.cancel()
        indexing = false
        grid()
    }

    func refresh() {
        guard active else { return }
        scan?.cancel()
        indexing = true
        message = nil
        scan = Task {
            do {
                let index = try await store.index()
                guard !Task.isCancelled else { return }
                let keep = selected?.id
                photos = order.ordered(index.photos)
                skipped = index.skipped
                if let keep, let i = photos.firstIndex(where: { $0.id == keep }) {
                    cursor = i
                } else {
                    cursor = 0
                    grid()
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = "Couldn’t read MyPhotos. Check access to the folder and refresh."
            }
            indexing = false
        }
    }

    private func include(_ photo: Photo, select: Bool) {
        guard active else { return }
        let id = select ? photo.id : (selected?.id ?? photo.id)
        if !photos.contains(where: { $0.id == photo.id }) { photos = order.ordered(photos + [photo]) }
        cursor = photos.firstIndex(where: { $0.id == id }) ?? 0
        // If the opening scan had an older view of the folder, don't let
        // its result drop a capture that just finished.
        if indexing { refresh() }
    }

    func sort(_ step: Int) {
        guard mode == .grid else { return }
        let orders = PhotoOrder.allCases
        let current = orders.firstIndex(of: order) ?? 0
        order = orders[(current + step + orders.count) % orders.count]
        photos = order.ordered(photos)
        cursor = 0
    }

    func focus(_ index: Int) {
        guard photos.indices.contains(index), index != cursor, !saving else { return }
        cursor = index
        if mode != .grid { load() }
    }

    func view(_ index: Int) {
        guard photos.indices.contains(index), !saving else { return }
        cursor = index
        mode = .viewer
        comparing = false
        clean = false
        load()
    }

    private func grid() {
        render?.cancel()
        rendering = false
        image = nil
        mode = .grid
        comparing = false
        clean = false
        message = nil
    }

    private func load(keepPreview: Bool = false) {
        render?.cancel()
        guard let selected else {
            grid()
            return
        }
        let applied = mode == .filters && !comparing ? effect : .original
        if !keepPreview { image = nil }
        rendering = true
        message = nil
        render = Task {
            do {
                let preview = try await store.preview(selected, effect: applied, maxSize: 4096)
                guard !Task.isCancelled else { return }
                image = preview
            } catch {
                guard !Task.isCancelled else { return }
                image = nil
                clean = false
                message = "Couldn’t open this photo. Return to the grid and refresh."
            }
            rendering = false
        }
    }

    func preview(_ value: PhotoEffect) {
        guard !saving, mode != .grid, value != .original else { return }
        guard mode != .filters || comparing || effect != value else { return }
        mode = .filters
        effect = value
        comparing = false
        load(keepPreview: true)
    }

    private func saveCopy() {
        guard canSave, let photo = selected else { return }
        let filter = effect
        saving = true
        message = nil
        Task {
            do {
                let copy = try await store.copy(photo, effect: filter)
                let stillHere = active && mode == .filters && selected?.id == photo.id
                include(copy, select: stillHere)
                if stillHere {
                    mode = .viewer
                    load(keepPreview: true)
                }
                feedback?("Copy saved", nil, true)
            } catch {
                feedback?("Couldn’t save copy", nil, false)
                if active { message = error.localizedDescription }
            }
            saving = false
            notifyIfIdle()
        }
    }

    func capture(origin: PhotoOrigin, at date: Date, pixels: @escaping @MainActor () async throws -> CGImage) {
        // Bound memory if several players press Capture at the same time.
        guard captures < 3 else {
            feedback?("Still saving photos", nil, false)
            return
        }
        captures += 1
        Task {
            defer {
                captures -= 1
                notifyIfIdle()
            }
            do {
                let image = try await pixels()
                let photo = try await store.capture(
                    image, origin: origin, consoleVersion: Resources.version, at: date)
                shutter?()
                include(photo, select: false)
                // Wait until the last frame is safe before showing a receipt.
                if captures == 1 { feedback?("Screenshot saved", image, true) }
            } catch {
                feedback?("Couldn’t save screenshot", nil, false)
                if active { message = error.localizedDescription }
            }
        }
    }

    func afterWrites(_ completion: @escaping () -> Void) {
        if writing { onIdle = completion } else { completion() }
    }

    private func notifyIfIdle() {
        guard !writing else { return }
        let callback = onIdle
        onIdle = nil
        callback?()
    }

    /// Returns true only for Back at the root of Gallery.
    func handle(_ action: ConsoleAction) -> Bool {
        guard !saving else { return false }
        if clean && [.back, .select, .close].contains(action) {
            clean = false
            return false
        }
        if action == .close, mode != .grid, image != nil {
            clean.toggle()
            return false
        }
        let step = [.left, .up, .previous].contains(action) ? -1 : 1
        switch mode {
        case .grid:
            switch action {
            case .back: return true
            case .details: sort(1)
            case .select: view(cursor)
            case .left, .right: focus(cursor + step)
            case .up: focus(cursor - Self.columns)
            case .down:
                if (cursor / Self.columns + 1) * Self.columns < photos.count {
                    focus(min(photos.count - 1, cursor + Self.columns))
                }
            case .previous, .next:
                guard (0..<pages).contains(page + step) else { return false }
                focus(min(photos.count - 1, cursor + step * Self.pageSize))
            default: break
            }
        case .viewer:
            switch action {
            case .back: grid()
            case .select: if image != nil { preview(effect) }
            case .left, .right, .previous, .next:
                if !photos.isEmpty { focus((cursor + step + photos.count) % photos.count) }
            default: break
            }
        case .filters:
            switch action {
            case .back:
                mode = .viewer
                comparing = false
                load(keepPreview: true)
            case .details:
                comparing.toggle()
                load(keepPreview: true)
            case .select:
                if comparing { preview(effect) } else { saveCopy() }
            case .left, .right, .previous, .next:
                let options = Self.effects
                let i = options.firstIndex(of: effect) ?? 0
                preview(options[(i + step + options.count) % options.count])
            default: break
            }
        }
        return false
    }
}
