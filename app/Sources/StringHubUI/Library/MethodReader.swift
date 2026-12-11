import AppKit
import PDFKit
import enum ReaderPDF.DarkPages
import enum ReaderPDF.MemoryRelief
import enum ReaderPDF.ThumbnailRenderer
import StringHubDesign
import StringHubKit
import SwiftUI

// MARK: Reader

/// A method PDF: header strip (title, page, dark inversion, Mark exercise) over PDFKit. One document
/// is open per pane; closing the pane releases it (`MemoryRelief.trim`).
struct MethodReader: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(\.colorScheme) private var scheme
    @AppStorage("invertPDFInDark") private var invert = true
    let path: String
    let page: Int
    @State private var doc: PDFDocument?
    @State private var current = 1
    @State private var failed = false
    private var kind: MethodFormat { MethodFormat(path) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HubIcon("book.closed", size: 16, filled: true)
                    .foregroundStyle(Tokens.hueMethods.color)
                Text(lib.titleOf(path)).font(.hub(TypeScale.body, .semibold)).lineLimit(1)
                if let d = doc {
                    Text("p. \(current) of \(d.pageCount)")
                        .font(.ui(12, .semibold))
                        .foregroundStyle(Tokens.hueMethods.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Tokens.washMethods.color, in: Capsule())
                }
                Spacer()
                if kind != .other {
                    IconButton(symbol: "circle.lefthalf.filled",
                               label: kind == .pdf ? (invert ? "Dark pages: on (dark mode only)" : "Dark pages: off") : (invert ? "Dark images: on (dark mode only)" : "Dark images: off"),
                               active: invert, hue: Tokens.hueMethods) { invert.toggle() }
                    Button { lib.showMarkExercise = true } label: {
                        HStack(spacing: 5) {
                            HubIcon("bookmark", size: 14, filled: true)
                            Text("Mark exercise")
                        }
                        .font(.ui(12, .semibold))
                        .foregroundStyle(Tokens.hueMethods.color)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Tokens.washMethods.color, in: .rect(cornerRadius: Radius.xs))
                    }
                    .buttonStyle(.plain)
                    .help("Mark exercise  ⌘B")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: Metrics.headerStrip)
            .background(Tokens.surfacePanel.color.opacity(0.55))
            Hairline()
            if kind == .epub {
                EPUBReader(path: path, section: page)
            } else if kind == .other {
                ReaderMessage(symbol: "book", title: "Stringed Hands cannot read \(URL(fileURLWithPath: path).pathExtension.uppercased()) books.",
                              detail: "In Calibre, select the book and use Convert books › EPUB. The new format shows up here after the next rescan.")
            } else if failed {
                Text("This PDF could not be opened. Check that it is not damaged or password-protected.")
                    .font(.hub(TypeScale.body))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let doc {
                PDFPane(document: doc, page: page, dark: invert && scheme == .dark) { p in
                    current = p
                    lib.setPage(p, of: path, count: doc.pageCount)
                }
            } else {
                Color.clear
            }
        }
        .background(Tokens.surfaceCanvas.color)
        .task(id: path) {
            guard kind == .pdf else { return }
            let u = lib.url(path)
            let d = PDFDocument(url: u)
            doc = d
            failed = d == nil
            current = page
        }
        .onDisappear {
            doc = nil
            MemoryRelief.trim()
        }
    }
}

enum MethodFormat {
    case pdf, epub, other
    init(_ path: String) {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "pdf": self = .pdf
        case "epub": self = .epub
        default: self = .other
        }
    }
}

/// PDFView with continuous scroll. Page changes come back through `onPage` (1-based).
struct PDFPane: NSViewRepresentable {
    let document: PDFDocument
    let page: Int
    let dark: Bool
    let onPage: (Int) -> Void

    final class Coordinator: NSObject {
        var onPage: (Int) -> Void
        var shownPage = 0
        var document: PDFDocument?
        init(onPage: @escaping (Int) -> Void) { self.onPage = onPage }

        @MainActor @objc func changed(_ n: Notification) {
            guard let v = n.object as? PDFView, let p = v.currentPage, let d = v.document else { return }
            onPage(d.index(for: p) + 1)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage) }

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.backgroundColor = Tokens.surfaceCanvas.nsColor
        v.wantsLayer = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.changed(_:)), name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {
        context.coordinator.onPage = onPage
        if context.coordinator.document !== document {
            v.document = document
            context.coordinator.document = document
            context.coordinator.shownPage = 0
        }
        if context.coordinator.shownPage != page, let p = document.page(at: max(0, page - 1)) {
            context.coordinator.shownPage = page
            v.go(to: p)
        }
        // Dark inversion on the GPU (ReaderCore's filters), never re-rendering the pages.
        let filters = dark ? DarkPages.layerFilters() : []
        if let dv = v.documentView, (dv.contentFilters.isEmpty) != filters.isEmpty {
            dv.wantsLayer = true
            dv.contentFilters = filters
        }
    }

    static func dismantleNSView(_ v: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        v.document = nil
    }
}

// MARK: Mark exercise (⌘B)

struct MarkExerciseSheet: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(\.dismiss) private var dismiss
    let method: String
    @State private var name = ""
    @State private var page = 1
    @State private var bpm = ""
    @State private var crop = false
    @State private var top = 0.0
    @State private var bottom = 100.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mark exercise").font(.hub(TypeScale.heading, .semibold))
            Text(lib.titleOf(method)).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
            Form {
                TextField("Name", text: $name, prompt: Text("Spider, 1-2-3-4"))
                Stepper("\(MethodFormat(method) == .epub ? "Section" : "Page") \(page)", value: $page, in: 1...max(1, lib.pageCounts[method] ?? 9999))
                TextField("Target tempo (bpm)", text: $bpm, prompt: Text("optional"))
                if MethodFormat(method) == .pdf { Toggle("Only part of the page", isOn: $crop) }
                if crop {
                    Slider(value: $top, in: 0...95, step: 1) { Text("From \(Int(top)) %") }
                    Slider(value: $bottom, in: 5...100, step: 1) { Text("To \(Int(bottom)) %") }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { page = lib.pages[method] ?? 1 }
    }

    private func save() {
        let e = MethodExercise(page: UInt32(page), name: name.trimmingCharacters(in: .whitespaces), bpm: UInt32(bpm.trimmingCharacters(in: .whitespaces)),
                               cropTop: crop && bottom > top ? top / 100 : nil, cropBottom: crop && bottom > top ? bottom / 100 : nil)
        lib.write { try $0.addExercise(method: method, exercise: e) }
        dismiss()
    }
}

// MARK: Shelf

/// Methods as a rich shelf of 3:4 covers (first page, rendered once and cached on disk).
struct MethodShelf: View {
    @Environment(LibraryModel.self) private var lib
    @State private var filter = ""
    @State private var folder: [String] = []

    private var filtered: [LibraryItem] {
        let all = lib.list(.method)
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.lowercased().contains(q) || $0.tags.contains { $0.lowercased().contains(q) } }
    }

    var body: some View {
        let found = filtered
        let browsing = filter.trimmingCharacters(in: .whitespaces).isEmpty
        let methods = browsing ? found.filter { FolderExplorer.dir(of: $0) == folder } : found
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    HubBadgeIcon("books.vertical", hue: Tokens.hueMethods, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 10) {
                            Text("Methods").font(.hub(24, .semibold))
                            Text("\(found.count)")
                                .font(.hub(TypeScale.small, .semibold))
                                .foregroundStyle(Tokens.hueMethods.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Tokens.washMethods.color, in: Capsule())
                        }
                        Text("PDF and EPUB method books from your Guitar folder and Calibre")
                            .font(.hub(TypeScale.small))
                            .foregroundStyle(Tokens.inkMuted.color)
                    }
                    Spacer()

                    HStack(spacing: 8) {
                        HubIcon("magnifyingglass", size: 14).foregroundStyle(Tokens.inkMuted.color)
                        TextField("Filter books…", text: $filter)
                            .textFieldStyle(.plain)
                            .font(.hub(TypeScale.small))
                            .frame(width: 160)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Tokens.surfaceFloating.color, in: .rect(cornerRadius: Radius.sm))
                    .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Tokens.borderStrong.color, lineWidth: 1))

                    IconButton(symbol: "folder", label: "Show Methods folder in Finder") {
                        NSWorkspace.shared.open(lib.root.appendingPathComponent("Methods", isDirectory: true))
                    }
                }

                if browsing && !found.isEmpty {
                    FolderExplorer(section: .methods, rootName: "Methods", items: found, folder: $folder)
                }

                if found.isEmpty {
                    VStack(spacing: 10) {
                        HubBadgeIcon("books.vertical", hue: Tokens.hueMethods, size: 44)
                        Text(filter.isEmpty ? "No method books yet" : "No books match “\(filter)”")
                            .font(.hub(TypeScale.heading, .semibold))
                        Text("Put PDF or EPUB methods in \(lib.root.lastPathComponent)/Methods, or link your Calibre library in Settings › Library.")
                            .font(.hub(TypeScale.body))
                            .foregroundStyle(Tokens.inkMuted.color)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                        Button("Show Methods folder") { NSWorkspace.shared.open(lib.root.appendingPathComponent("Methods", isDirectory: true)) }
                            .buttonStyle(.bordered)
                    }
                    .padding(36)
                    .frame(maxWidth: .infinity)
                    .hubCard(tint: Tokens.hueMethods)
                } else if !methods.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 156, maximum: 196), spacing: 22, alignment: .top)], alignment: .leading, spacing: 26) {
                        ForEach(methods, id: \.path) { m in
                            Button { lib.open(m) } label: { cover(m) }
                                .buttonStyle(HomeTileStyle())
                                .contextMenu { TagMenu(item: m) }
                                .draggable(m.path) { Label(m.title, systemImage: "book").padding(6) }
                        }
                    }
                }
            }
            .frame(maxWidth: 1240, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.surfaceCanvas.color)
    }

    private func cover(_ m: LibraryItem) -> some View {
        let fmt = MethodFormat(m.path)
        let ext = URL(fileURLWithPath: m.path).pathExtension.uppercased()
        return VStack(alignment: .leading, spacing: 7) {
            CoverImage(url: lib.url(m.path))
                .aspectRatio(3 / 4, contentMode: .fit)
                .clipShape(.rect(cornerRadius: Radius.md))
                .opacity(fmt == .other ? 0.68 : 1)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md)
                        .strokeBorder(fmt == .other ? Tokens.borderStrong.color : Tokens.borderHairline.color,
                                      style: StrokeStyle(lineWidth: 1, dash: fmt == .other ? [5, 3] : []))
                )
                .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
            Text(m.title)
                .font(.hub(TypeScale.body, .semibold))
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(ext.isEmpty ? "BOOK" : ext)
                    .font(.ui(10.5, .semibold))
                    .foregroundStyle(fmt == .other ? Tokens.statusWarn.color : Tokens.hueMethods.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background((fmt == .other ? Tokens.statusWarn.wash() : Tokens.washMethods).color, in: .rect(cornerRadius: 4))
                Text(progress(m))
                    .font(.ui(12))
                    .foregroundStyle(Tokens.inkMuted.color)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func progress(_ m: LibraryItem) -> String {
        let f = MethodFormat(m.path)
        if f == .other { return "\(URL(fileURLWithPath: m.path).pathExtension.uppercased()) · convert in Calibre" }
        guard let p = lib.pages[m.path] else { return f == .epub ? "EPUB · not opened" : "Not opened yet" }
        let unit = f == .epub ? "§" : "p."
        if let n = lib.pageCounts[m.path] { return "\(unit) \(p) of \(n)" }
        return "Last \(f == .epub ? "section" : "page") \(p)"
    }
}

/// First page of a PDF, 3:4, rendered off the main thread and cached in Caches/String Hub/covers.
struct CoverImage: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Tokens.surfacePanel.color
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                HubIcon("book.closed", size: 30).foregroundStyle(Tokens.inkMuted.color)
            }
        }
        .clipped()
        .task(id: url) { image = await CoverCache.cover(for: url) }
    }
}

enum CoverCache {
    static var dir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("String Hub/covers", isDirectory: true)
    }

    static func cover(for url: URL) async -> CGImage? {
        return await Task.detached(priority: .utility) { () -> CGImage? in
            // Calibre keeps a cover.jpg next to every book (library/Author/Title (id)/): use it as is.
            let folder = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("metadata.db").path),
               let img = thumbnail(CGImageSourceCreateWithURL(folder.appendingPathComponent("cover.jpg") as CFURL, nil)) {
                return img
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "pdf" || ext == "epub" else { return nil }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let stamp = "\(url.path)|\((attrs?[.size] as? Int) ?? 0)|\(((attrs?[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970)"
            // FNV-1a of path + size + mtime: stable across launches (`hashValue` is not).
            let stable = dir.appendingPathComponent("\(fnv(stamp)).png")
            if let src = CGImageSourceCreateWithURL(stable as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { return img }
            let rendered: CGImage?
            if ext == "epub" {
                rendered = (try? EpubBook.open(path: url.path))?.cover().flatMap { thumbnail(CGImageSourceCreateWithData(Data($0.data) as CFData, nil)) }
            } else if let doc = PDFDocument(url: url), let page = doc.page(at: 0) {
                rendered = ThumbnailRenderer.render(page: page, pixelWidth: 380)
            } else {
                rendered = nil
            }
            guard let img = rendered else { return nil }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let d = CGImageDestinationCreateWithURL(stable as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(d, img, nil)
                CGImageDestinationFinalize(d)
            }
            return img
        }.value
    }

    nonisolated static func thumbnail(_ src: CGImageSource?) -> CGImage? {
        guard let src else { return nil }
        let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 520, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts)
    }

    static func fnv(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}

// MARK: Resource column for a method

/// Left column › Resource for a method: the PDF's outline and the marked exercises.
struct MethodIndexColumn: View {
    @Environment(LibraryModel.self) private var lib
    let path: String
    @State private var chapters: [Chapter] = []
    @State private var exercises: [MethodExercise] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                section("Exercises")
                if exercises.isEmpty {
                    Text("None yet. Mark one with ⌘B.").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color).padding(.horizontal, 16).padding(.bottom, 8)
                }
                ForEach(Array(exercises.enumerated()), id: \.offset) { _, e in
                    row(e.name, detail: "\(unit) \(e.page)\(e.bpm.map { " · \($0) bpm" } ?? "")") { go(Int(e.page)) }
                }
                section("Contents")
                if chapters.isEmpty {
                    Text(MethodFormat(path) == .epub ? "This book has no table of contents." : "This PDF has no outline.").font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color).padding(.horizontal, 16)
                }
                ForEach(Array(chapters.enumerated()), id: \.offset) { _, c in
                    row(c.title, detail: "\(c.page)") { go(Int(c.page)) }
                }
            }
        }
        .task(id: "\(path)-\(lib.version)") {
            exercises = (try? lib.store?.exercises(method: path)) ?? []
            let u = lib.url(path)
            chapters = await Task.detached(priority: .userInitiated) { LibraryModel.outline(of: u) }.value
        }
    }

    private var unit: String { MethodFormat(path) == .epub ? "§" : "p." }

    private func go(_ p: Int) { lib.show(.method(path, page: p)) }

    private func section(_ t: String) -> some View {
        Text(t).font(.hub(TypeScale.small, .medium)).foregroundStyle(Tokens.inkMuted.color)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    private func row(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.hub(TypeScale.body)).lineLimit(1)
                Spacer(minLength: 6)
                Text(detail).font(.hub(TypeScale.small)).foregroundStyle(Tokens.inkMuted.color)
            }
            .padding(.horizontal, 16)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
