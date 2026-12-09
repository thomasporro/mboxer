import AppKit
import MboxCore
import PDFKit
import Quartz
import SwiftUI

/// Attachments page (S-100): every photo and document of the mailbox in a grid, newest first, each file once. The search
/// field filters it (`from:anna`, `after:2020/1/1`), the picker by kind; the reader shows the selected item's email.
struct GalleryView: View {
    @Environment(AppModel.self) var model
    @Environment(\.openSettings) private var openSettings
    @AppStorage(AppModel.galleryKey) private var galleryOn = false
    @FocusState private var focused: Bool
    @State private var columns = 1
    @State private var cursor: GalleryItem.ID?   // where the arrow keys move from
    @State private var monitor: Any?
    static let cell: CGFloat = 132

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.sm) {   // Save beside the title, the kind picker below: fits a half-screen window (S-113)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Attachments").scaledFont(.headline).lineLimit(1)
                            Text(model.galleryItems == nil || !galleryOn ? " " : "^[\(model.galleryShown.count) file](inflect: true)")
                                .scaledFont(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        if galleryOn {
                            Button(model.gallerySelection.isEmpty ? "Save All…" : "Save \(model.gallerySelection.count.formatted())…") {
                                model.saveGalleryItems(model.gallerySelection.isEmpty ? nil : model.gallerySelection)
                            }
                            .controlSize(.small)
                            .disabled(model.galleryShown.isEmpty || model.exportProgress != nil)
                            .help("Copy these files to a folder, each dated like its email")
                        }
                    }
                    if galleryOn {
                        HStack(spacing: Space.sm) {
                            ViewThatFits(in: .horizontal) {
                                kindPicker.pickerStyle(.segmented).fixedSize()
                                kindPicker.pickerStyle(.menu).fixedSize()
                            }
                            if model.galleryKind == .document, !model.galleryDocTypes.isEmpty {
                                typePicker.pickerStyle(.menu).fixedSize().help("Show only one type of document")
                            }
                        }
                        .labelsHidden().controlSize(.small)
                    }
                }
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.pane)
            }
            .paneCard()
    }

    private var kindPicker: some View {
        @Bindable var model = model
        return Picker("Kind", selection: $model.galleryKind) {
            Text("All").tag(GalleryItem.Kind?.none)
            Text("Photos").tag(GalleryItem.Kind?.some(.photo))
            Text("Documents").tag(GalleryItem.Kind?.some(.document))
            Text("Other").tag(GalleryItem.Kind?.some(.other))
        }
    }

    /// Beside Documents (S-149): only the types this mailbox has, each with its file count.
    private var typePicker: some View {
        @Bindable var model = model
        return Picker("Document Type", selection: $model.galleryDocType) {
            Text("All Types").tag(GalleryItem.DocumentType?.none)
            ForEach(model.galleryDocTypes, id: \.type) { t in
                typeLabel(t.type, t.count).tag(GalleryItem.DocumentType?.some(t.type))
            }
        }
    }

    private func typeLabel(_ type: GalleryItem.DocumentType, _ n: Int) -> Text {
        switch type {
        case .pdf: Text("PDF (\(n))")
        case .text: Text("Text Document (\(n))")
        case .spreadsheet: Text("Spreadsheet (\(n))")
        case .presentation: Text("Presentation (\(n))")
        case .plainText: Text("Plain Text (\(n))")
        }
    }

    @ViewBuilder var content: some View {
        if !galleryOn {   // off by default: no list, thumbnails or text reading until asked (S-112)
            ContentUnavailableView {
                Label("Attachments Are Off", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("See every photo and document in this mailbox in one place. The list is made once and kept on this Mac.")
            } actions: {
                Button("Turn On in Settings…") {
                    SettingsRequest.shared.show("attachments", highlight: "gallery")
                    openSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let p = model.galleryProgress {
            VStack(spacing: Space.md) {
                ProgressView(value: p).frame(width: 200).animation(Motion.progress, value: p)
                Text("Finding attachments \(Int(p * 100))%").scaledFont(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.galleryShown.isEmpty {
            ContentUnavailableView(model.searchText.isEmpty ? "No Attachments" : "No Attachments Found", systemImage: "paperclip",
                                   description: Text(model.searchText.isEmpty ? "No email in this mailbox has photos or documents attached."
                                                                              : "No email that matches the search has one."))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell, maximum: Self.cell * 1.4), spacing: Space.md)], spacing: Space.md) {
                        ForEach(model.galleryShown) { item in
                            GalleryCell(item: item, selected: model.gallerySelection.contains(item.id))
                                // one tap gesture: a separate count-2 gesture made every click wait for the double-click time (S-115)
                                .onTapGesture {
                                    if NSApp.currentEvent?.clickCount == 2 { model.previewGalleryItem(item) } else { select(item) }
                                }
                                .contextMenu {
                                    Button("Quick Look") { model.previewGalleryItem(item) }
                                    Button(model.gallerySelection.contains(item.id) && model.gallerySelection.count > 1
                                           ? "Save \(model.gallerySelection.count) Files…" : "Save to Folder…") {
                                        model.saveGalleryItems(model.gallerySelection.contains(item.id) ? model.gallerySelection : [item.id])
                                    }
                                }
                        }
                    }
                    .padding(Space.md)
                }
                .onGeometryChange(for: Int.self) { geo in   // how many cells a row holds, for ↑ and ↓
                    max(1, Int((geo.size.width - 2 * Space.md + Space.md) / (Self.cell + Space.md)))
                } action: { columns = $0 }
                .onChange(of: cursor) { _, id in if let id { proxy.scrollTo(id) } }
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.space) {   // Quick Look, as in Finder
                guard let id = model.gallerySelection.first, let item = model.galleryShown.first(where: { $0.id == id }) else { return .ignored }
                model.previewGalleryItem(item)
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                switch press.key {
                case .leftArrow: move(by: -1)
                case .rightArrow: move(by: 1)
                case .upArrow: move(by: -columns)
                default: move(by: columns)
                }
                return .handled
            }
            .onKeyPress(characters: ["a"], phases: .down) { press in   // ⌘A selects every file shown
                guard press.modifiers == .command else { return .ignored }
                model.gallerySelection = Set(model.galleryShown.map(\.id))
                return .handled
            }
            .overlay(alignment: .bottom) { StatusBar() }   // saving progress and Cancel
            .onAppear {
                focused = true
                // Quick Look's panel takes the keys while open; arrows there move through the files, as in Finder (S-115)
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [self] event in
                    guard event.window is QLPreviewPanel else { return event }
                    let code = event.keyCode
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        switch code {
                        case 123: move(by: -1, preview: true)
                        case 124: move(by: 1, preview: true)
                        case 126: move(by: -columns, preview: true)
                        case 125: move(by: columns, preview: true)
                        default: return false
                        }
                        return true
                    }
                    return handled ? nil : event
                }
            }
            .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        }
    }

    /// Moves the selection by `step` cells from the last one clicked or moved to; the reader, and Quick Look when
    /// `preview`, follow it.
    private func move(by step: Int, preview: Bool = false) {
        let shown = model.galleryShown
        guard !shown.isEmpty else { return }
        let from = (cursor ?? model.gallerySelection.first).flatMap { id in shown.firstIndex { $0.id == id } }
        let to = from.map { min(max($0 + step, 0), shown.count - 1) } ?? 0
        guard to != from else { return }
        let item = shown[to]
        model.gallerySelection = [item.id]
        cursor = item.id
        if preview { model.previewGalleryItem(item) }
    }

    private func select(_ item: GalleryItem) {
        focused = true
        if NSEvent.modifierFlags.contains(.command) {
            if model.gallerySelection.contains(item.id) { model.gallerySelection.remove(item.id) } else { model.gallerySelection.insert(item.id) }
        } else {
            model.gallerySelection = [item.id]
        }
        cursor = item.id
    }
}

private struct GalleryCell: View {
    @Environment(AppModel.self) var model
    let item: GalleryItem
    let selected: Bool
    @State private var loaded = 0   // bumped when the thumbnail arrives; the picture itself lives only in the capped cache
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(spacing: Space.xs) {
            ZStack {
                let _ = loaded
                if let image = model.thumbnails.cached(item) {
                    Image(decorative: image, scale: scale).resizable().aspectRatio(contentMode: item.kind == .photo ? .fill : .fit)
                } else {
                    Image(nsImage: fileIcon(item.name)).resizable().aspectRatio(contentMode: .fit).padding(Space.xl)
                }
            }
            .frame(width: GalleryView.cell, height: GalleryView.cell)
            .clipShape(RoundedRectangle(cornerRadius: Space.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Space.sm, style: .continuous)
                    .strokeBorder(selected ? Palette.accent : Color.secondary.opacity(0.2), lineWidth: selected ? 3 : 1)
            }
            .overlay(alignment: .bottomTrailing) {   // a file from inside a .zip (S-152)
                if item.zip != nil {
                    Image(systemName: "doc.zipper").scaledFont(.caption).foregroundStyle(.secondary)
                        .padding(Space.xs).background(.regularMaterial, in: Circle()).padding(Space.xs)
                }
            }
            Text(item.name).scaledFont(.caption).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(selected ? Palette.accent : .primary)
                .frame(width: GalleryView.cell)
        }
        .contentShape(Rectangle())
        .help(item.zip.map { String(localized: "\(item.name) — in \($0)") } ?? item.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.zip.map { String(localized: "\(item.name), in \($0)") } ?? item.name)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .task(id: item.id) {
            guard item.kind != .other, let file = model.file, let meta = model.meta(item.message) else { return }
            if await model.thumbnails.image(item, file: file, meta: meta, pixels: Int(GalleryView.cell * scale)) != nil { loaded += 1 }
        }
    }
}

/// Small pictures of gallery items, made off the main thread, at most 6 at once, kept up to 64 MB (S-100).
@MainActor
final class Thumbnails {
    private let cache: NSCache<NSNumber, CGImage> = {
        let c = NSCache<NSNumber, CGImage>()
        c.totalCostLimit = 24 << 20   // ~85 thumbnails, two screens of the grid; 64 MB cost +45 MB footprint
        return c
    }()
    private let gate = Gate(3)

    func cached(_ item: GalleryItem) -> CGImage? { cache.object(forKey: NSNumber(value: item.id)) }

    func image(_ item: GalleryItem, file: MboxFile, meta: MessageMeta, pixels: Int) async -> CGImage? {
        let key = NSNumber(value: item.id)
        if let hit = cache.object(forKey: key) { return hit }
        await gate.enter()
        defer { gate.leave() }
        guard !Task.isCancelled else { return nil }   // scrolled away while waiting
        let made = await Task.detached(priority: .utility) { () -> CGImage? in
            // Concurrency threads don't drain autorelease pools between tasks: without this, ImageIO and PDFKit
            // objects pile up until the thread is reused.
            autoreleasepool {
                guard let data = AppModel.data(item, in: file, meta) else { return nil }
                return Self.render(data, kind: item.kind, name: item.name, pixels: pixels)
            }
        }.value
        guard let made else { return nil }
        cache.setObject(made, forKey: key, cost: made.bytesPerRow * made.height)   // CGImage, not NSImage: NSImage kept a drawn copy per cell
        return made
    }

    nonisolated static func render(_ data: Data, kind: GalleryItem.Kind, name: String, pixels: Int) -> CGImage? {
        if kind == .photo, let src = CGImageSourceCreateWithData(data as CFData, nil) {
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceThumbnailMaxPixelSize: pixels]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary)
        }
        if (name as NSString).pathExtension.lowercased() == "pdf", let page = PDFDocument(data: data)?.page(at: 0) {
            let thumb = page.thumbnail(of: NSSize(width: pixels, height: pixels), for: .mediaBox)
            return thumb.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return nil   // other documents show their file icon
    }
}
